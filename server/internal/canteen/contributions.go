package canteen

import (
	"fmt"
	"strings"
	"time"

	"shenliyuan/internal/models"

	"gorm.io/gorm"
)

func Contributions(db *gorm.DB, userID uint) ([]map[string]interface{}, error) {
	type dishRow struct {
		DishID             uint      `gorm:"column:dish_id"`
		CanteenID          uint      `gorm:"column:canteen_id"`
		CanteenName        string    `gorm:"column:canteen_name"`
		DishName           string    `gorm:"column:dish_name"`
		DishStatus         string    `gorm:"column:dish_status"`
		DishReason         string    `gorm:"column:dish_reason"`
		MergedIntoDishID   *uint     `gorm:"column:merged_into_dish_id"`
		MergedIntoDishName string    `gorm:"column:merged_into_dish_name"`
		CreatedAt          time.Time `gorm:"column:created_at"`
	}
	var dishes []dishRow
	if err := db.Table("canteen_dishes d").
		Joins("JOIN canteens c ON c.id = d.canteen_id").
		Joins("LEFT JOIN canteen_dishes merged_target ON merged_target.id = d.merged_into_dish_id").
		Select("d.id AS dish_id, d.canteen_id, c.name AS canteen_name, d.name AS dish_name, d.status AS dish_status, d.reject_reason AS dish_reason, d.merged_into_dish_id, merged_target.name AS merged_into_dish_name, d.created_at").
		Where("d.created_by = ?", userID).Order("d.created_at DESC, d.id DESC").Find(&dishes).Error; err != nil {
		return nil, err
	}
	items := make([]map[string]interface{}, 0)
	// 提交的商家：待审核的店在公开列表里搜不到，提交人只能在这里看到进度和驳回原因。
	var submittedCanteens []models.Canteen
	if err := db.Select("id", "name", "location_area", "location_floor", "verified", "rejected_at", "reject_reason", "operating_status", "created_at").
		Where("created_by = ?", userID).Order("created_at DESC, id DESC").Find(&submittedCanteens).Error; err != nil {
		return nil, err
	}
	for _, canteen := range submittedCanteens {
		canteen.NormalizeOperatingStatus()
		status := "pending"
		switch {
		case canteen.Verified:
			status = "approved"
		case canteen.IsRejected():
			status = "rejected"
		}
		item := map[string]interface{}{
			"type": "canteen", "canteen_id": canteen.ID, "canteen_name": canteen.Name,
			"location_area": canteen.LocationArea, "location_floor": canteen.LocationFloor,
			"status": status, "is_offline": canteen.IsOffline, "submitted_at": canteen.CreatedAt,
		}
		if status == "rejected" {
			item["reject_reason"] = canteen.RejectReason
			item["reviewed_at"] = canteen.RejectedAt
		}
		items = append(items, item)
	}
	// 当前用户的实拍、对应文件路径一次性批量读取，避免每道菜、每张图各查一次。
	var myPhotos []models.CanteenDishPhoto
	_ = db.Where("user_id = ? AND status <> ?", userID, models.DishPhotoStatusArchived).
		Order("created_at DESC, id DESC").Find(&myPhotos).Error
	photosByDish := make(map[uint][]models.CanteenDishPhoto, len(myPhotos))
	fileIDs := make([]uint, 0, len(myPhotos))
	for _, photo := range myPhotos {
		photosByDish[photo.DishID] = append(photosByDish[photo.DishID], photo)
		fileIDs = append(fileIDs, photo.FileID)
	}
	pathByFile := make(map[uint]string, len(fileIDs))
	if len(fileIDs) > 0 {
		var files []models.File
		_ = db.Select("id", "path").Where("id IN ?", fileIDs).Find(&files).Error
		for _, file := range files {
			pathByFile[file.ID] = file.Path
		}
	}
	var checkIDs []uint
	for _, dish := range dishes {
		if dish.DishStatus == models.DishStatusActive && len(photosByDish[dish.DishID]) == 0 {
			checkIDs = append(checkIDs, dish.DishID)
		}
	}
	live, err := liveDishes(db, checkIDs, false)
	if err != nil {
		return nil, err
	}
	seen := make(map[string]struct{})
	seenDishContributions := make(map[uint]struct{}, len(dishes))
	for _, dish := range dishes {
		if dish.DishStatus == models.DishStatusArchived {
			continue
		}
		photos := photosByDish[dish.DishID]
		if len(photos) == 0 {
			if dish.DishStatus == models.DishStatusActive && !live[dish.DishID] {
				continue
			}
			seenDishContributions[dish.DishID] = struct{}{}
			item := map[string]interface{}{
				"type": "dish", "dish_id": dish.DishID, "dish_name": dish.DishName,
				"canteen_id": dish.CanteenID, "canteen_name": dish.CanteenName,
				"status": dish.DishStatus, "reject_reason": dish.DishReason, "submitted_at": dish.CreatedAt,
			}
			if dish.MergedIntoDishID != nil {
				item["merged_into_dish_id"] = *dish.MergedIntoDishID
				item["merged_into_dish_name"] = dish.MergedIntoDishName
			}
			items = append(items, item)
			continue
		}
		seenDishContributions[dish.DishID] = struct{}{}
		for _, photo := range photos {
			key := fmt.Sprintf("%d:%d", dish.DishID, photo.ID)
			seen[key] = struct{}{}
			item := map[string]interface{}{
				"type": "dish_photo", "photo_id": photo.ID, "dish_id": dish.DishID, "dish_name": dish.DishName, "file_id": photo.FileID,
				"canteen_id": dish.CanteenID, "canteen_name": dish.CanteenName,
				"status": photo.Status, "reject_reason": photo.RejectReason, "submitted_at": photo.CreatedAt,
			}
			if path, ok := pathByFile[photo.FileID]; ok {
				item["image"] = path
			}
			items = append(items, item)
		}
	}
	// 用户也可以给已有 active 菜补图，此时菜品不是 created_by 本人，只返回其图片贡献。
	otherDishIDs := make([]uint, 0)
	for _, photo := range myPhotos {
		if _, exists := seen[fmt.Sprintf("%d:%d", photo.DishID, photo.ID)]; !exists {
			otherDishIDs = append(otherDishIDs, photo.DishID)
		}
	}
	dishByID := make(map[uint]models.CanteenDish, len(otherDishIDs))
	canteenNameByID := make(map[uint]string)
	if len(otherDishIDs) > 0 {
		var otherDishes []models.CanteenDish
		_ = db.Where("id IN ?", otherDishIDs).Find(&otherDishes).Error
		canteenIDs := make([]uint, 0, len(otherDishes))
		for _, dish := range otherDishes {
			dishByID[dish.ID] = dish
			canteenIDs = append(canteenIDs, dish.CanteenID)
		}
		if len(canteenIDs) > 0 {
			var canteens []models.Canteen
			_ = db.Select("id", "name").Where("id IN ?", canteenIDs).Find(&canteens).Error
			for _, canteen := range canteens {
				canteenNameByID[canteen.ID] = canteen.Name
			}
		}
	}
	for _, photo := range myPhotos {
		key := fmt.Sprintf("%d:%d", photo.DishID, photo.ID)
		if _, exists := seen[key]; exists {
			continue
		}
		dish, ok := dishByID[photo.DishID]
		if !ok || dish.Status == models.DishStatusArchived {
			continue
		}
		canteenName, ok := canteenNameByID[dish.CanteenID]
		if !ok {
			continue
		}
		item := map[string]interface{}{
			"type": "dish_photo", "photo_id": photo.ID, "dish_id": dish.ID, "dish_name": dish.Name, "file_id": photo.FileID,
			"canteen_id": dish.CanteenID, "canteen_name": canteenName,
			"status": photo.Status, "reject_reason": photo.RejectReason, "submitted_at": photo.CreatedAt,
		}
		if path, ok := pathByFile[photo.FileID]; ok {
			item["image"] = path
		}
		items = append(items, item)
	}
	// 菜品候选可能由其他同学先创建，但当前用户通过评价关联/补充了它；这类
	// pending/rejected 候选也必须出现在“我的食堂贡献”，否则用户会看不到自己的证据。
	if db.Migrator().HasTable(&models.CanteenReviewEventDish{}) {
		var reviewDishes []struct {
			DishID             uint      `gorm:"column:dish_id"`
			CanteenID          uint      `gorm:"column:canteen_id"`
			CanteenName        string    `gorm:"column:canteen_name"`
			DishName           string    `gorm:"column:dish_name"`
			DishStatus         string    `gorm:"column:dish_status"`
			DishReason         string    `gorm:"column:dish_reason"`
			MergedIntoDishID   *uint     `gorm:"column:merged_into_dish_id"`
			MergedIntoDishName string    `gorm:"column:merged_into_dish_name"`
			SubmittedAt        time.Time `gorm:"column:submitted_at"`
		}
		if err := db.Table("canteen_review_event_dishes r").
			Joins("JOIN canteen_review_events e ON e.id = r.review_event_id").
			Joins("JOIN canteen_dishes d ON d.id = r.dish_id").
			Joins("JOIN canteens c ON c.id = d.canteen_id").
			Joins("LEFT JOIN canteen_dishes merged_target ON merged_target.id = d.merged_into_dish_id").
			Select("r.dish_id, d.canteen_id, c.name AS canteen_name, d.name AS dish_name, d.status AS dish_status, d.reject_reason AS dish_reason, d.merged_into_dish_id, merged_target.name AS merged_into_dish_name, e.created_at AS submitted_at").
			Where("e.user_id = ? AND e.status = ? AND d.status <> ? AND d.status <> ?", userID, models.ReviewEventStatusActive, models.DishStatusActive, models.DishStatusArchived).
			Order("e.created_at DESC, r.id DESC").Find(&reviewDishes).Error; err == nil {
			for _, dish := range reviewDishes {
				if _, exists := seenDishContributions[dish.DishID]; exists {
					continue
				}
				seenDishContributions[dish.DishID] = struct{}{}
				item := map[string]interface{}{
					"type": "dish_review", "dish_id": dish.DishID, "dish_name": dish.DishName,
					"canteen_id": dish.CanteenID, "canteen_name": dish.CanteenName,
					"status": dish.DishStatus, "reject_reason": dish.DishReason,
					"submitted_at": dish.SubmittedAt,
				}
				if dish.MergedIntoDishID != nil {
					item["merged_into_dish_id"] = *dish.MergedIntoDishID
					item["merged_into_dish_name"] = dish.MergedIntoDishName
				}
				items = append(items, item)
			}
		}
	}
	return items, nil
}

// 删除评价时待审实拍也支撑菜品。贡献列表只统计已公开的实拍。
func liveDishes(db *gorm.DB, ids []uint, includePending bool) (map[uint]bool, error) {
	live := map[uint]bool{}
	if len(ids) == 0 {
		return live, nil
	}
	var evidence []string
	var args []any
	if db.Migrator().HasTable(&models.CanteenReviewEventDish{}) {
		evidence = append(evidence, "EXISTS (SELECT 1 FROM canteen_review_event_dishes r JOIN canteen_review_events e ON e.id = r.review_event_id WHERE r.dish_id = d.id AND e.status = ?)")
		args = append(args, models.ReviewEventStatusActive)
	}
	if db.Migrator().HasTable(&models.CanteenDishPhoto{}) {
		statuses := []string{models.DishPhotoStatusApproved}
		if includePending {
			statuses = append(statuses, models.DishPhotoStatusPending)
		}
		evidence = append(evidence, "EXISTS (SELECT 1 FROM canteen_dish_photos p WHERE p.dish_id = d.id AND p.status IN ?)")
		args = append(args, statuses)
	}
	if db.Migrator().HasTable(&models.CanteenDishReviewEvent{}) {
		evidence = append(evidence, "EXISTS (SELECT 1 FROM canteen_dish_review_events r WHERE r.dish_id = d.id AND r.status = ?)")
		args = append(args, models.ReviewEventStatusActive)
	}
	if db.Migrator().HasTable(&models.CanteenRatingDishRecommendation{}) && db.Migrator().HasTable(&models.CanteenRating{}) {
		evidence = append(evidence, "EXISTS (SELECT 1 FROM canteen_rating_dish_recommendations rec JOIN canteen_ratings cr ON cr.id = rec.rating_id WHERE rec.dish_id = d.id AND cr.status <> ?)")
		args = append(args, models.ReviewEventStatusDeleted)
	}
	if len(evidence) == 0 {
		return live, nil
	}
	var found []uint
	if err := db.Table("canteen_dishes AS d").Where("d.id IN ?", ids).Where(strings.Join(evidence, " OR "), args...).Pluck("d.id", &found).Error; err != nil {
		return nil, err
	}
	for _, id := range found {
		live[id] = true
	}
	return live, nil
}
