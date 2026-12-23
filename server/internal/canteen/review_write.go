package canteen

import (
	"encoding/json"
	"errors"
	"strings"
	"time"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// MaxReviewDishes 是一条到店评价最多关联的菜品数：一顿饭常吃两三样，可以一次评完。
const MaxReviewDishes = 3

var ErrReviewDishConflict = errors.New("review_dish_conflict")
var ErrReviewDishPendingLimit = errors.New("review_dish_pending_limit")

type reviewDishInput struct {
	DishID       uint   `json:"dish_id"`
	DishName     string `json:"dish_name,omitempty"`
	TasteScore   int    `json:"taste_score"`
	ValueScore   int    `json:"value_score"`
	PortionScore int    `json:"portion_score"`
	Comment      string `json:"comment"`
	PhotoFileIDs []uint `json:"photo_file_ids,omitempty"`
}

type ReviewInput struct {
	TasteScore   int      `json:"taste_score"`
	ValueScore   int      `json:"value_score"`
	QueueScore   int      `json:"queue_score"`
	HygieneScore int      `json:"hygiene_score"`
	ServiceScore int      `json:"service_score"`
	Comment      string   `json:"comment"`
	Images       []string `json:"images"`
	Tags         []string `json:"tags"`
	// DishIDs 表示“推荐/吃过”的菜品关系；DishReviews 只表示用户主动填写的菜品评分。
	// 两者拆开后，推荐菜不再因为没有填写三项分数而被静默丢弃。
	DishIDs     []uint            `json:"dish_ids"`
	DishNames   []string          `json:"dish_names"`
	DishReviews []reviewDishInput `json:"dish_reviews"`
	// Dishes 是新客户端的一次提交载荷，携带菜名、可选三维评分和绑定的实拍 file_id。
	// 旧字段继续保留，便于旧版本客户端平滑升级。
	Dishes        []reviewDishInput `json:"dishes"`
	BaseUpdatedAt *time.Time        `json:"base_updated_at"`
}

var (
	ErrReviewForbidden          = errors.New("review_forbidden")
	ErrReviewNotActive          = errors.New("review_not_active")
	ErrReviewNotLatest          = errors.New("review_not_latest")
	ErrReviewConflict           = errors.New("review_conflict")
	ErrReviewDishInvalid        = errors.New("review_dish_invalid")
	ErrDishReviewEventInvalid   = errors.New("dish_review_event_invalid")
	ErrDishReviewEventForbidden = errors.New("dish_review_event_forbidden")
	ErrDishReviewEventDishLimit = errors.New("dish_review_event_dish_limit")
)

var ErrCanteenOffline = errors.New("canteen_offline")

// EnsureCanteenNotOffline 只读校验商家仍在营业，用于投票这类不需要串行化的轻量写入。
func EnsureCanteenNotOffline(tx *gorm.DB, canteenID uint) error {
	var canteen models.Canteen
	if err := tx.Select("id", "operating_status").First(&canteen, canteenID).Error; err != nil {
		return err
	}
	canteen.NormalizeOperatingStatus()
	if canteen.IsOffline {
		return ErrCanteenOffline
	}
	return nil
}

// lockActiveCanteen 在写入事务内锁定并校验营业状态。
// 事务外的预检查只能改善错误提示，不能防止“下架”和“提交”并发穿透。
func lockActiveCanteen(tx *gorm.DB, canteenID uint) (models.Canteen, error) {
	var canteen models.Canteen
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
		Where("id = ? AND verified = ?", canteenID, true).
		First(&canteen).Error; err != nil {
		return canteen, err
	}
	canteen.NormalizeOperatingStatus()
	if canteen.IsOffline {
		return canteen, ErrCanteenOffline
	}
	return canteen, nil
}

var ErrVoteOwnRating = errors.New("cannot vote on own rating")

func RatingVoteDeltas(oldVote, nextVote string) (int, int) {
	helpfulDelta := 0
	unhelpfulDelta := 0
	if oldVote == "up" {
		helpfulDelta--
	} else if oldVote == "down" {
		unhelpfulDelta--
	}
	if nextVote == "up" {
		helpfulDelta++
	} else if nextVote == "down" {
		unhelpfulDelta++
	}
	return helpfulDelta, unhelpfulDelta
}

func NonNegativeCountExpr(db *gorm.DB, column string, delta int) clause.Expr {
	if db.Dialector.Name() == "sqlite" {
		return gorm.Expr("CASE WHEN "+column+" + ? < 0 THEN 0 ELSE "+column+" + ? END", delta, delta)
	}
	return gorm.Expr("GREATEST("+column+" + ?, 0)", delta)
}

func encodeStringList(values []string) string {
	data, _ := json.Marshal(values)
	return string(data)
}

func DecodeStringList(raw string) []string {
	var values []string
	if strings.TrimSpace(raw) == "" {
		return values
	}
	if err := json.Unmarshal([]byte(raw), &values); err != nil {
		return values
	}
	return values
}

func CreateReview(db *gorm.DB, cid, userID uint, input ReviewInput) (models.CanteenReviewEvent, error) {
	var saved models.CanteenReviewEvent
	err := db.Transaction(func(tx *gorm.DB) error {
		// 锁定食堂行作为同一用户/食堂创建评价的轻量串行闸门，兼容 SQLite/PostgreSQL。
		var canteen models.Canteen
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&canteen, cid).Error; err != nil {
			return err
		}
		canteen.NormalizeOperatingStatus()
		if canteen.IsOffline {
			return ErrCanteenOffline
		}
		if err := EnsureLegacyReviewEvent(tx, cid, userID); err != nil {
			return err
		}

		now := time.Now()
		saved = models.CanteenReviewEvent{
			CanteenID: cid, UserID: userID,
			TasteScore: input.TasteScore, ValueScore: input.ValueScore, QueueScore: input.QueueScore,
			HygieneScore: input.HygieneScore, ServiceScore: input.ServiceScore,
			OverallScore: services.ComputeVisitOverall(services.VisitScores{
				Taste: input.TasteScore, Value: input.ValueScore, Queue: input.QueueScore,
				Hygiene: input.HygieneScore, Service: input.ServiceScore,
			}),
			Comment: input.Comment, Images: encodeStringList(input.Images), Tags: encodeStringList(input.Tags),
			Status: models.ReviewEventStatusActive, ScoreVersion: 2, CreatedAt: now, UpdatedAt: now,
		}
		if err := tx.Create(&saved).Error; err != nil {
			return err
		}
		resolvedDishes, selectedDishIDs, err := resolveReviewDishInputs(tx, cid, userID, input.DishIDs, input.DishNames, input.DishReviews, input.Dishes)
		if err != nil {
			return err
		}
		if err := syncDishReviews(tx, userID, saved.ID, selectedDishIDs, resolvedDishes); err != nil {
			return err
		}
		if err := syncDishPhotos(tx, userID, saved.ID, resolvedDishes); err != nil {
			return err
		}
		if err := RecomputeCanteenUserSummary(tx, cid, userID); err != nil {
			return err
		}
		return services.ClaimPublicImagePathsForUser(tx, userID, input.Images...)
	})
	if err == nil {
		populateSingleReviewPublicFields(db, &saved)
	}
	return saved, err
}

func UpdateReview(db *gorm.DB, reviewID, userID uint, input ReviewInput) (models.CanteenReviewEvent, error) {
	var review models.CanteenReviewEvent
	err := db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&review, reviewID).Error; err != nil {
			return err
		}
		if review.UserID != userID {
			return ErrReviewForbidden
		}
		if review.Status != models.ReviewEventStatusActive {
			return ErrReviewNotActive
		}
		// 编辑也必须与商家下架串行化；否则下架与保存并发时可能留下半条公开链路。
		if _, err := lockActiveCanteen(tx, review.CanteenID); err != nil {
			return err
		}
		var latest models.CanteenReviewEvent
		// 只能修改用户在该店创建的最新 V2 事件；status 仅决定该事件当前是否可操作。
		if err := tx.Where("canteen_id = ? AND user_id = ? AND (score_version >= ? OR score_version = ?)", review.CanteenID, review.UserID, 2, 0).
			Order("created_at DESC, id DESC").First(&latest).Error; err != nil {
			return err
		}
		if latest.ID != review.ID {
			return ErrReviewNotLatest
		}
		if input.BaseUpdatedAt != nil && review.UpdatedAt.After(*input.BaseUpdatedAt) {
			return ErrReviewConflict
		}
		oldImages := DecodeStringList(review.Images)
		oldImageFileIDs, err := services.FileIDsByPublicPaths(tx, oldImages...)
		if err != nil {
			return err
		}
		review.TasteScore, review.ValueScore, review.QueueScore = input.TasteScore, input.ValueScore, input.QueueScore
		review.HygieneScore, review.ServiceScore = input.HygieneScore, input.ServiceScore
		review.OverallScore = services.ComputeVisitOverall(services.VisitScores{Taste: input.TasteScore, Value: input.ValueScore, Queue: input.QueueScore, Hygiene: input.HygieneScore, Service: input.ServiceScore})
		review.Comment, review.Images, review.Tags = input.Comment, encodeStringList(input.Images), encodeStringList(input.Tags)
		review.UpdatedAt = time.Now()
		if err := tx.Save(&review).Error; err != nil {
			return err
		}
		resolvedDishes, selectedDishIDs, err := resolveReviewDishInputs(tx, review.CanteenID, userID, input.DishIDs, input.DishNames, input.DishReviews, input.Dishes)
		if err != nil {
			return err
		}
		if err := syncDishReviews(tx, review.UserID, review.ID, selectedDishIDs, resolvedDishes); err != nil {
			return err
		}
		if err := syncDishPhotos(tx, userID, review.ID, resolvedDishes); err != nil {
			return err
		}
		if err := RecomputeCanteenUserSummary(tx, review.CanteenID, review.UserID); err != nil {
			return err
		}
		if err := services.ClaimPublicImagePathsForUser(tx, userID, input.Images...); err != nil {
			return err
		}
		return services.ReconcileFilePublicAccess(tx, oldImageFileIDs...)
	})
	if err == nil {
		populateSingleReviewPublicFields(db, &review)
	}
	return review, err
}

func DeleteReview(db *gorm.DB, reviewID, userID uint) (bool, error) {
	alreadyDeleted := false
	err := db.Transaction(func(tx *gorm.DB) error {
		var review models.CanteenReviewEvent
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&review, reviewID).Error; err != nil {
			return err
		}
		if review.UserID != userID {
			return ErrReviewForbidden
		}
		if review.Status == models.ReviewEventStatusDeleted {
			alreadyDeleted = true
			return nil
		}
		if review.Status != models.ReviewEventStatusActive {
			return ErrReviewNotActive
		}
		// 下架商家的评价只读：用户不能自行删除，由管理员处理。
		if _, err := lockActiveCanteen(tx, review.CanteenID); err != nil {
			return err
		}

		oldImageFileIDs, err := services.FileIDsByPublicPaths(tx, DecodeStringList(review.Images)...)
		if err != nil {
			return err
		}
		// 菜品实拍属于独立社区资产：已审核图片脱离评价后继续公开；尚未审核的
		// 评价证据随评价删除并归档，之后用户仍可重新提交。
		var boundPhotos []models.CanteenDishPhoto
		if tx.Migrator().HasTable(&models.CanteenDishPhoto{}) {
			if err := tx.Where("review_event_id = ?", review.ID).Find(&boundPhotos).Error; err != nil {
				return err
			}
		}
		var approved, archived []uint
		for _, photo := range boundPhotos {
			if photo.Status == models.DishPhotoStatusApproved {
				approved = append(approved, photo.ID)
			} else {
				archived = append(archived, photo.ID)
				oldImageFileIDs = append(oldImageFileIDs, photo.FileID)
			}
		}
		if len(approved) > 0 {
			if err := tx.Model(&models.CanteenDishPhoto{}).Where("id IN ?", approved).Update("review_event_id", nil).Error; err != nil {
				return err
			}
		}
		if len(archived) > 0 {
			if err := tx.Model(&models.CanteenDishPhoto{}).Where("id IN ?", archived).Updates(map[string]interface{}{
				"status": models.DishPhotoStatusArchived, "review_event_id": nil, "reject_reason": "评价已删除",
			}).Error; err != nil {
				return err
			}
		}

		var linked []models.CanteenDishReviewEvent
		if err := tx.Where("canteen_review_event_id = ?", review.ID).Find(&linked).Error; err != nil {
			return err
		}
		affectedDishIDs := make(map[uint]struct{}, len(linked))
		for _, dishReview := range linked {
			affectedDishIDs[dishReview.DishID] = struct{}{}
		}
		var reviewRelations []models.CanteenReviewEventDish
		if err := tx.Where("review_event_id = ?", review.ID).Find(&reviewRelations).Error; err != nil {
			return err
		}
		for _, relation := range reviewRelations {
			affectedDishIDs[relation.DishID] = struct{}{}
		}
		if len(reviewRelations) > 0 {
			if err := tx.Where("review_event_id = ?", review.ID).Delete(&models.CanteenReviewEventDish{}).Error; err != nil {
				return err
			}
		}
		if len(linked) > 0 {
			if err := tx.Model(&models.CanteenDishReviewEvent{}).
				Where("canteen_review_event_id = ?", review.ID).
				Update("status", models.ReviewEventStatusDeleted).Error; err != nil {
				return err
			}
		}
		if err := tx.Model(&models.CanteenReviewEvent{}).
			Where("id = ?", review.ID).
			Update("status", models.ReviewEventStatusDeleted).Error; err != nil {
			return err
		}
		if err := RecomputeCanteenUserSummary(tx, review.CanteenID, review.UserID); err != nil {
			return err
		}
		var ids []uint
		var authors []DishAuthor
		for dishID := range affectedDishIDs {
			ids = append(ids, dishID)
			authors = append(authors, DishAuthor{dishID, review.UserID})
		}
		if err := RecomputeDishSummaries(tx, authors); err != nil {
			return err
		}
		live, err := liveDishes(tx, ids, true)
		if err != nil {
			return err
		}
		var archive []uint
		for _, id := range ids {
			if !live[id] {
				archive = append(archive, id)
			}
		}
		// 仅撤回本人创建且已失去全部证据的可见菜品，保留管理员的治理结果。
		if len(archive) > 0 {
			if err := tx.Model(&models.CanteenDish{}).Where("id IN ? AND created_by = ? AND status IN ?", archive, review.UserID, []string{models.DishStatusPending, models.DishStatusActive}).Updates(map[string]interface{}{"status": models.DishStatusArchived, "reject_reason": "唯一评价证据已删除"}).Error; err != nil {
				return err
			}
		}
		return services.ReconcileFilePublicAccess(tx, oldImageFileIDs...)
	})
	return alreadyDeleted, err
}

func DeleteLegacyRating(db *gorm.DB, ratingID, userID uint) (bool, error) {
	alreadyDeleted := false
	err := db.Transaction(func(tx *gorm.DB) error {
		var rating models.CanteenRating
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&rating, ratingID).Error; err != nil {
			return err
		}
		if rating.UserID != userID {
			return ErrReviewForbidden
		}
		if rating.Status == models.ReviewEventStatusDeleted {
			alreadyDeleted = true
			return nil
		}
		if rating.Status != "" && rating.Status != models.ReviewEventStatusActive {
			return ErrReviewNotActive
		}
		if _, err := lockActiveCanteen(tx, rating.CanteenID); err != nil {
			return err
		}

		oldImageFileIDs, err := services.FileIDsByPublicPaths(tx, DecodeStringList(rating.Images)...)
		if err != nil {
			return err
		}
		if err := tx.Model(&models.CanteenRating{}).Where("id = ?", rating.ID).
			Update("status", models.ReviewEventStatusDeleted).Error; err != nil {
			return err
		}
		// 若该旧评价曾被 V2 迁移为 score_version=1 的历史事件，同步软删除，
		// 防止它在历史/兼容接口中重新出现。
		if tx.Migrator().HasTable(&models.CanteenReviewEvent{}) {
			if err := tx.Model(&models.CanteenReviewEvent{}).
				Where("canteen_id = ? AND user_id = ? AND score_version = ? AND status = ?", rating.CanteenID, rating.UserID, 1, models.ReviewEventStatusActive).
				Update("status", models.ReviewEventStatusDeleted).Error; err != nil {
				return err
			}
			if err := RecomputeCanteenUserSummary(tx, rating.CanteenID, rating.UserID); err != nil {
				return err
			}
		}
		return services.ReconcileFilePublicAccess(tx, oldImageFileIDs...)
	})
	return alreadyDeleted, err
}

func VoteReview(db *gorm.DB, reviewID, uid uint, vote string) (models.CanteenReviewEvent, string, error) {
	var updated models.CanteenReviewEvent
	myVote := vote
	err := db.Transaction(func(tx *gorm.DB) error {
		var review models.CanteenReviewEvent
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&review, reviewID).Error; err != nil {
			return err
		}
		if review.Status != models.ReviewEventStatusActive {
			return ErrReviewNotActive
		}
		if review.UserID == uid {
			return ErrVoteOwnRating
		}
		if err := EnsureCanteenNotOffline(tx, review.CanteenID); err != nil {
			return err
		}
		var oldVote models.CanteenReviewEventVote
		oldType := ""
		voteErr := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("review_event_id = ? AND user_id = ?", review.ID, uid).First(&oldVote).Error
		if voteErr == nil {
			oldType = oldVote.VoteType
		} else if !errors.Is(voteErr, gorm.ErrRecordNotFound) {
			return voteErr
		}
		next := vote
		if oldType == vote {
			next = "none"
		}
		helpfulDelta, unhelpfulDelta := RatingVoteDeltas(oldType, next)
		switch {
		case next == "none" && oldType != "":
			if err := tx.Delete(&oldVote).Error; err != nil {
				return err
			}
			myVote = ""
		case next != "none" && oldType == "":
			if err := tx.Create(&models.CanteenReviewEventVote{ReviewEventID: review.ID, UserID: uid, VoteType: next}).Error; err != nil {
				return err
			}
			myVote = next
		case next != "none":
			if err := tx.Model(&oldVote).Update("vote_type", next).Error; err != nil {
				return err
			}
			myVote = next
		}
		updates := map[string]interface{}{}
		if helpfulDelta != 0 {
			updates["helpful_count"] = NonNegativeCountExpr(tx, "helpful_count", helpfulDelta)
		}
		if unhelpfulDelta != 0 {
			updates["unhelpful_count"] = NonNegativeCountExpr(tx, "unhelpful_count", unhelpfulDelta)
		}
		if len(updates) > 0 {
			if err := tx.Model(&models.CanteenReviewEvent{}).Where("id = ?", review.ID).Updates(updates).Error; err != nil {
				return err
			}
		}
		return tx.First(&updated, review.ID).Error
	})
	return updated, myVote, err
}

type DishReviewInput struct {
	TasteScore           int    `json:"taste_score"`
	ValueScore           int    `json:"value_score"`
	PortionScore         int    `json:"portion_score"`
	Comment              string `json:"comment"`
	CanteenReviewEventID *uint  `json:"canteen_review_event_id"`
}

func CreateDishReview(db *gorm.DB, dish models.CanteenDish, userID uint, input DishReviewInput) (models.CanteenDishReviewEvent, error) {
	event := models.CanteenDishReviewEvent{
		DishID: dish.ID, UserID: userID, TasteScore: input.TasteScore, ValueScore: input.ValueScore,
		PortionScore: input.PortionScore,
		OverallScore: services.ComputeDishOverall(services.DishScores{Taste: input.TasteScore, Value: input.ValueScore, Portion: input.PortionScore}),
		Comment:      input.Comment, Status: models.ReviewEventStatusActive, ScoreVersion: 1,
		CanteenReviewEventID: input.CanteenReviewEventID,
	}
	err := db.Transaction(func(tx *gorm.DB) error {
		// 与 CreateReview 保持相同的加锁顺序：先锁食堂，再锁菜品，避免并发死锁。
		if _, err := lockActiveCanteen(tx, dish.CanteenID); err != nil {
			return err
		}
		var lockedDish models.CanteenDish
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id = ? AND status = ?", dish.ID, models.DishStatusActive).First(&lockedDish).Error; err != nil {
			return err
		}
		if input.CanteenReviewEventID != nil {
			var parent models.CanteenReviewEvent
			if err := tx.First(&parent, *input.CanteenReviewEventID).Error; err != nil {
				if errors.Is(err, gorm.ErrRecordNotFound) {
					return ErrDishReviewEventInvalid
				}
				return err
			}
			if parent.UserID != userID {
				return ErrDishReviewEventForbidden
			}
			if parent.CanteenID != lockedDish.CanteenID || parent.Status != models.ReviewEventStatusActive {
				return ErrDishReviewEventInvalid
			}
			// 与到店评价接口一致：一条到店评价最多关联 MaxReviewDishes 道菜，已关联的菜可以重复打分。
			var linked []uint
			if err := tx.Model(&models.CanteenReviewEventDish{}).
				Where("review_event_id = ?", parent.ID).Distinct("dish_id").Pluck("dish_id", &linked).Error; err != nil {
				return err
			}
			alreadyLinked := false
			for _, id := range linked {
				if id == lockedDish.ID {
					alreadyLinked = true
					break
				}
			}
			if !alreadyLinked && len(linked) >= MaxReviewDishes {
				return ErrDishReviewEventDishLimit
			}
		}
		if err := tx.Create(&event).Error; err != nil {
			return err
		}
		if input.CanteenReviewEventID != nil {
			if err := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&models.CanteenReviewEventDish{
				ReviewEventID: *input.CanteenReviewEventID, DishID: dish.ID, Relation: models.DishReviewRelationAte,
			}).Error; err != nil {
				return err
			}
		}
		return RecomputeDishSummaries(tx, []DishAuthor{{event.DishID, event.UserID}})
	})
	if err == nil {
		populateDishReviewPublicFields(db, &event)
	}
	return event, err
}
