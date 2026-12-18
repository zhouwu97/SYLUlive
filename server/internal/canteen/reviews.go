package canteen

import (
	"strings"
	"time"

	"shenliyuan/internal/models"

	"gorm.io/gorm"
)

func IsCanteenReviewSchemaMissing(err error) bool {
	if err == nil {
		return false
	}
	lower := strings.ToLower(err.Error())
	return strings.Contains(lower, "no such table") || strings.Contains(lower, "does not exist")
}

type ReviewCursor struct {
	Sort      string    `json:"sort"`
	Filter    string    `json:"filter"`
	History   bool      `json:"history"`
	Overall   float64   `json:"overall"`
	CreatedAt time.Time `json:"created_at"`
	ID        uint      `json:"id"`
}

// reviewScoreEpsilon 容忍五维加权分的浮点误差：五项都打 2 分时综合分实际是
// 2.0000000000000004，不加容差会被“低分”筛选漏掉（4 分边界同理）。
const reviewScoreEpsilon = 1e-6

func VerifiedCanteen(db *gorm.DB, id uint) (models.Canteen, error) {
	var shop models.Canteen
	err := db.Select("id", "name", "verified").Where("verified = ?", true).First(&shop, id).Error
	return shop, err
}

func ActiveDish(db *gorm.DB, id uint) (models.CanteenDish, error) {
	var dish models.CanteenDish
	err := db.Where("status = ?", models.DishStatusActive).First(&dish, id).Error
	return dish, err
}

func EditContext(db *gorm.DB, id, userID uint) (map[string]interface{}, error) {
	var event models.CanteenReviewEvent
	if err := db.Where("id = ? AND user_id = ?", id, userID).First(&event).Error; err != nil {
		return nil, gorm.ErrRecordNotFound
	}
	if event.Status != models.ReviewEventStatusActive {
		return nil, ErrReviewNotActive
	}
	payload, err := LatestReviewPayload(db, event.CanteenID, userID)
	if err != nil || payload["review_event_id"] != id {
		return nil, err
	}
	return payload, nil
}

// 先挑选每位作者最新的可见评价，再筛选和翻页，避免旧评价重新入选。
func activeEvents(db *gorm.DB, cid uint) *gorm.DB {
	return db.Model(&models.CanteenReviewEvent{}).Where("canteen_id = ? AND status = ? AND (score_version >= 2 OR score_version = 0)", cid, models.ReviewEventStatusActive)
}

func filteredEvents(db *gorm.DB, cid, viewerID uint, history bool, filter string) *gorm.DB {
	events := activeEvents(db, cid)
	if !history {
		events = events.Select("*, ROW_NUMBER() OVER (PARTITION BY user_id ORDER BY created_at DESC, id DESC) AS rn")
	}
	query := db.Table("(?) AS e", events)
	if !history {
		query = query.Where("rn = 1")
	}
	switch filter {
	case "high":
		return query.Where("overall_score >= ?", 4-reviewScoreEpsilon)
	case "low":
		return query.Where("overall_score <= ?", 2+reviewScoreEpsilon)
	case "with_image":
		images := imageCondition(db)
		if !db.Migrator().HasTable(&models.CanteenDishPhoto{}) || !db.Migrator().HasTable(&models.CanteenDish{}) || !db.Migrator().HasTable(&models.File{}) {
			return query.Where(images)
		}
		photos := db.Table("canteen_dish_photos AS p").Select("1").
			Joins("JOIN canteen_dishes d ON d.id = p.dish_id").
			Joins("JOIN files f ON f.id = p.file_id").
			Where("p.review_event_id = e.id")
		return query.Where("("+images+" OR EXISTS (?))", visiblePhotos(photos, viewerID))
	}
	return query
}

func visiblePhotos(query *gorm.DB, viewerID uint) *gorm.DB {
	const public = "p.status = ? AND d.status = ?"
	if viewerID == 0 {
		return query.Where(public, models.DishPhotoStatusApproved, models.DishStatusActive)
	}
	return query.Where("("+public+") OR e.user_id = ?", models.DishPhotoStatusApproved, models.DishStatusActive, viewerID)
}

// 与 strings.TrimSpace 保持一致，含制表符、换行和全角空格。
func trimmed(db *gorm.DB, column string) string {
	const spaces = " \t\n\v\f\r\u0085\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000"
	fn := "TRIM"
	if db.Dialector.Name() == "postgres" {
		fn = "BTRIM"
	}
	return fn + "(" + column + ", '" + spaces + "')"
}

func imageCondition(db *gorm.DB) string {
	return trimmed(db, "images") + " NOT IN ('', '[]', 'null')"
}

func readEvents(db *gorm.DB, cid uint, sortBy, filter string, history bool, cursor *ReviewCursor, limit int) ([]models.CanteenReviewEvent, error) {
	events := []models.CanteenReviewEvent{}
	if !db.Migrator().HasTable(&models.CanteenReviewEvent{}) {
		return events, nil
	}
	// /reviews 的有图筛选只看公开实拍，取页后才补作者自己的审核记录。
	query := filteredEvents(db, cid, 0, history, filter)
	if sortBy == "best" {
		query = query.Order("overall_score DESC")
	}
	if cursor != nil {
		if sortBy == "best" {
			query = query.Where("(overall_score, created_at, id) < (?, ?, ?)", cursor.Overall, cursor.CreatedAt, cursor.ID)
		} else {
			query = query.Where("(created_at, id) < (?, ?)", cursor.CreatedAt, cursor.ID)
		}
	}
	if limit > 0 {
		query = query.Limit(limit)
	}
	err := query.Order("created_at DESC, id DESC").Find(&events).Error
	return events, err
}

func populateViewerFields(db *gorm.DB, events []models.CanteenReviewEvent, viewerID uint) {
	PopulateReviewDishNamesForViewer(db, events, viewerID)
	populateReviewDishPhotosForViewer(db, events, viewerID)
	populateReviewVotes(db, events, viewerID)
}

func Reviews(db *gorm.DB, cid, viewerID uint, sortBy, filter string, history bool, cursor *ReviewCursor, limit int) ([]models.CanteenReviewEvent, bool, error) {
	events, err := readEvents(db, cid, sortBy, filter, history, cursor, limit+1)
	if err != nil {
		return nil, false, err
	}
	more := len(events) > limit
	if more {
		events = events[:limit]
	}
	if err := populateReviewPublicFields(db, events); err != nil {
		return nil, false, err
	}
	populateViewerFields(db, events, viewerID)
	return events, more, nil
}
