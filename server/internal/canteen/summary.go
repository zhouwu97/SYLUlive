package canteen

import (
	"errors"
	"math"
	"time"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// EnsureLegacyReviewEvent 在用户第一次进入 V2 时把旧 /rate 摘要复制成独立历史事件。
// 该事件只用于保留历史、访问次数和旧客户端兼容，不参与 V2 五维有效评分。
func EnsureLegacyReviewEvent(tx *gorm.DB, canteenID, userID uint) error {
	var legacyEvent models.CanteenReviewEvent
	if err := tx.Where("canteen_id = ? AND user_id = ? AND score_version = ?", canteenID, userID, 1).
		First(&legacyEvent).Error; err == nil {
		return nil
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return err
	}

	var rating models.CanteenRating
	if err := tx.Where("canteen_id = ? AND user_id = ? AND (status = ? OR status IS NULL OR status = '')",
		canteenID, userID, models.ReviewEventStatusActive).First(&rating).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil
		}
		return err
	}
	if rating.ScoreVersion >= 2 {
		return nil
	}
	createdAt := rating.CreatedAt
	if createdAt.IsZero() {
		createdAt = rating.UpdatedAt
	}
	if createdAt.IsZero() {
		createdAt = time.Now()
	}
	updatedAt := rating.UpdatedAt
	if updatedAt.IsZero() {
		updatedAt = createdAt
	}
	return tx.Create(&models.CanteenReviewEvent{
		CanteenID: canteenID, UserID: userID,
		OverallScore: float64(rating.Star), Comment: rating.Comment, Images: rating.Images, Tags: rating.Tags,
		Status: models.ReviewEventStatusActive, ScoreVersion: 1, CreatedAt: createdAt, UpdatedAt: updatedAt,
	}).Error
}

func RecomputeCanteenUserSummary(tx *gorm.DB, canteenID, userID uint) error {
	var events []models.CanteenReviewEvent
	if err := tx.Where("canteen_id = ? AND user_id = ? AND status = ?", canteenID, userID, models.ReviewEventStatusActive).
		Order("created_at DESC, id DESC").Find(&events).Error; err != nil {
		return err
	}
	effective := services.ComputeEffectiveUserRating(events)
	var summary models.CanteenRating
	err := tx.Where("canteen_id = ? AND user_id = ?", canteenID, userID).First(&summary).Error
	if effective.UsedEventCount == 0 {
		var legacy *models.CanteenReviewEvent
		for i := range events {
			if events[i].ScoreVersion == 1 {
				legacy = &events[i]
				break
			}
		}
		if legacy != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				summary = models.CanteenRating{CanteenID: canteenID, UserID: userID}
			} else if err != nil {
				return err
			}
			summary.Star = int(math.Round(legacy.OverallScore))
			summary.Status = models.ReviewEventStatusActive
			summary.EffectiveScore = 0
			summary.TasteScore, summary.ValueScore, summary.QueueScore = 0, 0, 0
			summary.HygieneScore, summary.ServiceScore = 0, 0
			summary.ReviewEventCount = effective.TotalEventCount
			summary.LatestReviewEventID = nil
			summary.ScoreVersion = 1
			summary.Comment, summary.Images, summary.Tags = legacy.Comment, legacy.Images, legacy.Tags
			summary.UpdatedAt = time.Now()
			if summary.ID == 0 {
				return tx.Create(&summary).Error
			}
			return tx.Save(&summary).Error
		}
		// 旧 /rate 摘要没有对应历史事件，继续保留；V2 摘要则必须移除，避免隐藏评价继续参与聚合。
		if errors.Is(err, gorm.ErrRecordNotFound) || summary.ScoreVersion < 2 {
			return nil
		}
		if err != nil {
			return err
		}
		return tx.Delete(&summary).Error
	}
	if errors.Is(err, gorm.ErrRecordNotFound) {
		summary = models.CanteenRating{CanteenID: canteenID, UserID: userID}
	} else if err != nil {
		return err
	}
	var latest models.CanteenReviewEvent
	// LatestEventID 来自同一事务内的查询结果，正常路径查得到；但这里必须检查错误：
	// First 失败时 latest 是零值，若继续执行会把摘要里的评语/图片/标签静默清空，
	// 失败方向是破坏性的，只能返回错误。
	if err := tx.First(&latest, effective.LatestEventID).Error; err != nil {
		return err
	}
	summary.Status = models.ReviewEventStatusActive
	summary.Star = int(math.Round(effective.Overall))
	summary.EffectiveScore = effective.Overall
	summary.TasteScore, summary.ValueScore, summary.QueueScore = effective.Taste, effective.Value, effective.Queue
	summary.HygieneScore, summary.ServiceScore = effective.Hygiene, effective.Service
	summary.ReviewEventCount, summary.LatestReviewEventID = effective.TotalEventCount, &effective.LatestEventID
	summary.ScoreVersion = 2
	summary.Comment, summary.Images, summary.Tags = latest.Comment, latest.Images, latest.Tags
	summary.UpdatedAt = time.Now()
	if summary.ID == 0 {
		return tx.Create(&summary).Error
	}
	return tx.Save(&summary).Error
}

type DishAuthor struct{ DishID, UserID uint }

func RecomputeDishSummaries(tx *gorm.DB, authors []DishAuthor) error {
	if len(authors) == 0 {
		return nil
	}
	pairs := make([][]any, 0, len(authors))
	groups := make(map[DishAuthor][]models.CanteenDishReviewEvent, len(authors))
	for _, a := range authors {
		pairs = append(pairs, []any{a.DishID, a.UserID})
		groups[a] = nil
	}
	var events []models.CanteenDishReviewEvent
	if err := tx.Where("(dish_id, user_id) IN ? AND status = ?", pairs, models.ReviewEventStatusActive).Order("created_at DESC, id DESC").Find(&events).Error; err != nil {
		return err
	}
	for _, e := range events {
		key := DishAuthor{e.DishID, e.UserID}
		groups[key] = append(groups[key], e)
	}
	var removed [][]any
	var summaries []models.CanteenDishRatingSummary
	for author, events := range groups {
		if len(events) == 0 {
			removed = append(removed, []any{author.DishID, author.UserID})
			continue
		}
		summaries = append(summaries, dishSummary(author, events))
	}
	if len(removed) > 0 {
		if err := tx.Where("(dish_id,user_id) IN ?", removed).Delete(&models.CanteenDishRatingSummary{}).Error; err != nil {
			return err
		}
	}
	if len(summaries) == 0 {
		return nil
	}
	return tx.Clauses(clause.OnConflict{
		Columns:   []clause.Column{{Name: "dish_id"}, {Name: "user_id"}},
		DoUpdates: clause.AssignmentColumns([]string{"effective_score", "taste_score", "value_score", "portion_score", "latest_review_event_id", "review_event_count", "updated_at"}),
	}).Create(&summaries).Error
}

func dishSummary(author DishAuthor, events []models.CanteenDishReviewEvent) models.CanteenDishRatingSummary {
	summary := models.CanteenDishRatingSummary{DishID: author.DishID, UserID: author.UserID, LatestReviewEventID: &events[0].ID, ReviewEventCount: len(events)}
	weights := []float64{0.6, 0.3, 0.1}
	active := events[:min(len(weights), len(events))]
	weightSum := 0.0
	for i := range active {
		weightSum += weights[i]
	}
	for i, event := range active {
		if event.OverallScore <= 0 {
			event.OverallScore = services.ComputeDishOverall(services.DishScores{Taste: event.TasteScore, Value: event.ValueScore, Portion: event.PortionScore})
		}
		weight := weights[i] / weightSum
		summary.EffectiveScore += event.OverallScore * weight
		summary.TasteScore += float64(event.TasteScore) * weight
		summary.ValueScore += float64(event.ValueScore) * weight
		summary.PortionScore += float64(event.PortionScore) * weight
	}
	return summary
}
