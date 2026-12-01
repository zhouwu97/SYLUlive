package campuscats

import (
	"context"
	"errors"
	"net/http"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"shenliyuan/internal/ai"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/models"
)

const (
	recognitionLifetime = 30 * time.Minute
	userTaskLimit       = 6
	queueSize           = 4
	ballotLifetime      = 24 * time.Hour
	stagedCropLimit     = 64 << 20
	confirmed           = "confirmed"
	pending             = "pending"
	unresolved          = "unresolved"
	awaitingReview      = "review"
	rejected            = "rejected"
)

var (
	errAccountUnavailable = errors.New("账号不可用")
	errBallotClosed       = errors.New("投票已截止")
	errInvalidOption      = errors.New("投票选项无效")
	errReviewClosed       = errors.New("投稿已处理")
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
			&models.CampusCatOption{}, &models.CampusCatVote{})
	})
}

func Register(ctx context.Context, r *gin.Engine, db *gorm.DB, jwtSecret string, vision *ai.OpenAICompatibleProvider) {
	service := &Service{
		db: db, vision: vision, queue: make(chan work, queueSize),
		slots: make(chan struct{}, queueSize), jobs: make(map[taskKey]*task),
	}
	go service.run(ctx)
	go service.maintain(ctx)

	public := r.Group("/cats")
	public.GET("/api/home", service.home)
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
	account.DELETE("/sightings/:id", service.withdraw)

	admin := r.Group("/api/admin/campus-cats", middleware.AuthMiddleware(db, jwtSecret), middleware.AdminMiddleware(), noStore)
	admin.GET("/reviews", service.reviews)
	admin.GET("/reviews/:id/photo", service.reviewPhoto)
	admin.POST("/reviews/:id", service.review)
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
	case errors.Is(err, errBallotClosed):
		writeError(c, http.StatusConflict, "campus_cat_ballot_closed", "投票已截止。")
	case errors.Is(err, errInvalidOption):
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_option", "请选择当前投票中可用的选项。")
	case errors.Is(err, errReviewClosed):
		writeError(c, http.StatusConflict, "campus_cat_review_closed", "这条投稿已处理，请刷新列表。")
	default:
		writeError(c, http.StatusServiceUnavailable, "campus_cat_service_unavailable", "校园猫服务暂时不可用。")
	}
}
