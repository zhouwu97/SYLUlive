package campuscats

import (
	"context"
	"errors"
	"net/http"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/ai"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/models"
)

const (
	recognitionLifetime = 30 * time.Minute
	userTaskLimit       = 6
	queueSize           = 8
	workerCount         = 2
	ballotLifetime      = 24 * time.Hour
	minBallotVotes      = 2
	stagedCropLimit     = 64 << 20
	confirmed           = "confirmed"
	pending             = "pending"
	unresolved          = "unresolved"
	awaitingReview      = "review"
	rejected            = "rejected"
	suggestionPending   = "pending"
	suggestionApproved  = "approved"
	suggestionRejected  = "rejected"
)

var (
	errAccountUnavailable      = errors.New("账号不可用")
	errBallotClosed            = errors.New("投票已截止")
	errInvalidOption           = errors.New("投票选项无效")
	errSelfVoteForbidden       = errors.New("不能给自己的投稿投票")
	errCandidateChanged        = errors.New("候选档案已变化")
	errReviewClosed            = errors.New("投稿已处理")
	errSuggestionClosed        = errors.New("资料建议已处理")
	errPendingSuggestionExists = errors.New("已有待审核的资料建议")
	errCatMergeConflict        = errors.New("同一张照片不能同时归入目标档案")
)

type Service struct {
	db          *gorm.DB
	vision      *ai.OpenAICompatibleProvider
	queue       chan work
	slots       chan struct{}
	mu          sync.Mutex
	jobs        map[taskKey]*task
	stagedBytes int
}

func Migrate(db *gorm.DB) error {
	return db.Transaction(func(tx *gorm.DB) error {
		// 多个新实例启动时顺序创建表和索引。
		if err := tx.Exec("SELECT pg_advisory_xact_lock(?)", int64(2082116025)).Error; err != nil {
			return err
		}
		return tx.AutoMigrate(&models.CampusCat{}, &models.CampusCatSighting{},
			&models.CampusCatOption{}, &models.CampusCatVote{}, &models.CampusCatProfileSuggestion{}, &models.CampusCatMerge{})
	})
}

func Register(ctx context.Context, r *gin.Engine, db *gorm.DB, jwtSecret string, vision *ai.OpenAICompatibleProvider) func() {
	service := &Service{
		db: db, vision: vision, queue: make(chan work, queueSize),
		slots: make(chan struct{}, queueSize), jobs: make(map[taskKey]*task),
	}
	var workers sync.WaitGroup
	for range workerCount {
		workers.Go(func() { service.run(ctx) })
	}
	workers.Go(func() { service.maintain(ctx) })

	public := r.Group("/cats")
	RegisterMap(r, true)
	public.GET("/api/home", service.home)
	public.GET("/api/feed", service.feed)
	public.GET("/api/cats/:id", service.detail)
	public.GET("/media/:kind/:file", service.publicPhoto)
	public.HEAD("/media/:kind/:file", service.publicPhoto)

	account := r.Group("/api/campus-cats", middleware.AuthMiddleware(db, jwtSecret), noStore)
	account.PUT("/recognitions/:id", service.submit)
	account.GET("/recognitions/latest", service.latest)
	account.GET("/recognitions/:id", service.get)
	account.GET("/recognitions/:id/crops/:region", service.recognitionCrop)
	account.POST("/recognitions/:id/publish", service.publishRecognition)
	account.GET("/ballots", service.ballots)
	account.GET("/ballots/:id/photo", service.ballotPhoto)
	account.POST("/ballots/:id/vote", service.vote)
	account.GET("/sightings", service.ownSightings)
	account.GET("/sightings/:id/thumb", service.ownSightingThumb)
	account.DELETE("/sightings/:id", service.withdraw)
	account.POST("/cats/:id/suggestions", service.createSuggestion)
	account.GET("/suggestions", service.ownSuggestions)

	admin := r.Group("/api/admin/campus-cats", middleware.AuthMiddleware(db, jwtSecret), middleware.AdminMiddleware(), noStore)
	admin.GET("/reviews", service.reviews)
	admin.GET("/reviews/:id/photo", service.reviewPhoto)
	admin.POST("/reviews/:id", service.review)
	admin.GET("/suggestions", service.adminSuggestions)
	admin.POST("/suggestions/:id", service.reviewSuggestion)
	admin.GET("/cats", service.adminCats)
	admin.GET("/cats/:id/sightings", service.adminCatSightings)
	admin.PATCH("/cats/:id", service.adminUpdateCat)
	admin.POST("/cats/:id/merge", service.adminMergeCat)
	admin.DELETE("/sightings/:id", service.adminDeleteSighting)
	return workers.Wait
}

// 合并独占身份变更；普通投票、审核、结算可并行，不能与搬票交错。
func lockCatIdentities(tx *gorm.DB, merge bool) error {
	const key = int64(2082116026)
	if merge {
		return tx.Exec("SELECT pg_advisory_xact_lock(?)", key).Error
	}
	return tx.Exec("SELECT pg_advisory_xact_lock_shared(?)", key).Error
}

func noStore(c *gin.Context) {
	c.Header("Cache-Control", "no-store")
	c.Next()
}

func writeError(c *gin.Context, status int, code, message string) {
	c.JSON(status, gin.H{"code": code, "message": message})
}

func writeDBError(c *gin.Context, err error) {
	switch {
	case errors.Is(err, gorm.ErrRecordNotFound):
		writeError(c, http.StatusNotFound, "campus_cat_not_found", "档案、照片或投票不存在。")
	case errors.Is(err, errAccountUnavailable):
		writeError(c, http.StatusForbidden, "campus_cat_account_unavailable", "当前账号不能执行此操作。")
	case errors.Is(err, errSelfVoteForbidden):
		writeError(c, http.StatusForbidden, "campus_cat_self_vote_forbidden", "不能给自己的投稿投票。")
	case errors.Is(err, errBallotClosed):
		writeError(c, http.StatusConflict, "campus_cat_ballot_closed", "投票已截止。")
	case errors.Is(err, errInvalidOption):
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_option", "请选择当前投票中可用的选项。")
	case errors.Is(err, errCandidateChanged):
		writeError(c, http.StatusConflict, "campus_cat_candidate_changed", "候选档案已变化，请刷新后手动选择归档或投票。")
	case errors.Is(err, errReviewClosed):
		writeError(c, http.StatusConflict, "campus_cat_review_closed", "这条投稿已处理，请刷新列表。")
	case errors.Is(err, errSuggestionClosed):
		writeError(c, http.StatusConflict, "campus_cat_suggestion_closed", "这条资料建议已处理，请刷新列表。")
	case errors.Is(err, errPendingSuggestionExists):
		writeError(c, http.StatusConflict, "campus_cat_suggestion_pending", "你对这只猫已有待审核的资料建议。")
	case errors.Is(err, errCatMergeConflict):
		writeError(c, http.StatusConflict, "campus_cat_merge_conflict", "源档案与目标档案包含同一张照片的目击，无法直接合并。")
	default:
		writeError(c, http.StatusServiceUnavailable, "campus_cat_service_unavailable", "校园猫服务暂时不可用。")
	}
}

// notifyCatOwner 在主库存在 notifications 表时写入去重站内通知。
func notifyCatOwner(tx *gorm.DB, userID, relatedID uint, dedupKey, content string) error {
	if userID == 0 || !tx.Migrator().HasTable(&models.Notification{}) {
		return nil
	}
	return tx.Clauses(clause.OnConflict{
		Columns:     []clause.Column{{Name: "user_id"}, {Name: "type"}, {Name: "dedup_key"}},
		TargetWhere: clause.Where{Exprs: []clause.Expression{clause.Expr{SQL: "dedup_key <> ''"}}},
		DoNothing:   true,
	}).Create(&models.Notification{
		UserID:    userID,
		Type:      models.NotificationTypeCampusCatResult,
		Content:   content,
		RelatedID: relatedID,
		DedupKey:  dedupKey,
	}).Error
}
