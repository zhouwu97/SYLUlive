package canteen

import (
	"errors"
	"slices"
	"sort"
	"time"

	"shenliyuan/internal/models"

	"gorm.io/gorm"
)

// LatestReviewPayload 返回编辑器所需的事件级数据。
//
// my_rating 是旧摘要模型，只适合旧客户端展示，不能作为 V2 编辑请求的权威来源；
// 这里把事件、选中的菜以及该事件下的菜品评分一次性返回，避免编辑保存时把未回填的
// 菜品关系误判为用户主动删除。
func LatestReviewPayload(db *gorm.DB, canteenID, userID uint) (map[string]interface{}, error) {
	if !db.Migrator().HasTable(&models.CanteenReviewEvent{}) {
		return nil, nil
	}
	var event models.CanteenReviewEvent
	if err := db.Where("canteen_id = ? AND user_id = ? AND (score_version >= ? OR score_version = ?)", canteenID, userID, 2, 0).
		Order("created_at DESC, id DESC").First(&event).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) || IsCanteenReviewSchemaMissing(err) {
			return nil, nil
		}
		return nil, err
	}
	if event.Status != models.ReviewEventStatusActive {
		// 已删除或隐藏的事件不能进入编辑器；创建新评价不再受时间冷却限制。
		return nil, nil
	}

	type selectedDishRow struct {
		DishID       uint   `gorm:"column:dish_id"`
		Name         string `gorm:"column:name"`
		Status       string `gorm:"column:status"`
		RejectReason string `gorm:"column:reject_reason"`
	}
	selectedDishes := make([]selectedDishRow, 0, 3)
	if db.Migrator().HasTable(&models.CanteenReviewEventDish{}) {
		if err := db.Table("canteen_review_event_dishes AS relation").
			Select("relation.dish_id, dish.name, dish.status, dish.reject_reason").
			Joins("JOIN canteen_dishes AS dish ON dish.id = relation.dish_id").
			Where("relation.review_event_id = ?", event.ID).
			Order("relation.id ASC").Find(&selectedDishes).Error; err != nil && !IsCanteenReviewSchemaMissing(err) {
			return nil, err
		}
	}

	dishNames := make(map[uint]string, len(selectedDishes))
	recommendedDishes := make([]map[string]interface{}, 0, len(selectedDishes))
	recommendedDishDetails := make([]map[string]interface{}, 0, len(selectedDishes))
	for _, dish := range selectedDishes {
		dishNames[dish.DishID] = dish.Name
		recommendedDishes = append(recommendedDishes, map[string]interface{}{
			"dish_id": dish.DishID, "name": dish.Name,
		})
		recommendedDishDetails = append(recommendedDishDetails, map[string]interface{}{
			"dish_id": dish.DishID, "name": dish.Name, "status": dish.Status, "reject_reason": dish.RejectReason,
		})
	}

	type dishReviewPayload struct {
		DishID       uint   `json:"dish_id"`
		DishName     string `json:"dish_name,omitempty"`
		TasteScore   int    `json:"taste_score"`
		ValueScore   int    `json:"value_score"`
		PortionScore int    `json:"portion_score"`
		Comment      string `json:"comment"`
	}
	dishReviews := make([]dishReviewPayload, 0, len(selectedDishes))
	if db.Migrator().HasTable(&models.CanteenDishReviewEvent{}) {
		var events []models.CanteenDishReviewEvent
		if err := db.Where("canteen_review_event_id = ? AND status <> ?", event.ID, models.ReviewEventStatusDeleted).
			Order("id ASC").Find(&events).Error; err != nil && !IsCanteenReviewSchemaMissing(err) {
			return nil, err
		} else if err == nil {
			for _, item := range events {
				dishReviews = append(dishReviews, dishReviewPayload{
					DishID: item.DishID, DishName: dishNames[item.DishID],
					TasteScore: item.TasteScore, ValueScore: item.ValueScore,
					PortionScore: item.PortionScore, Comment: item.Comment,
				})
			}
		}
	}

	return map[string]interface{}{
		"review_event_id":          event.ID,
		"id":                       event.ID,
		"canteen_id":               event.CanteenID,
		"user_id":                  event.UserID,
		"star":                     event.OverallScore,
		"overall_score":            event.OverallScore,
		"taste_score":              event.TasteScore,
		"value_score":              event.ValueScore,
		"queue_score":              event.QueueScore,
		"hygiene_score":            event.HygieneScore,
		"service_score":            event.ServiceScore,
		"comment":                  event.Comment,
		"images":                   event.Images,
		"tags":                     event.Tags,
		"score_version":            event.ScoreVersion,
		"created_at":               event.CreatedAt,
		"updated_at":               event.UpdatedAt,
		"recommended_dishes":       recommendedDishes,
		"recommended_dish_details": recommendedDishDetails,
		"dish_reviews":             dishReviews,
		"dish_photos":              reviewPhotos(db, []uint{event.ID})[event.ID],
	}, nil
}

// 编辑器保留所有审核状态。左连接让文件或菜品缺失时仍能返回绑定本身。
func reviewPhotos(db *gorm.DB, ids []uint) map[uint][]map[string]interface{} {
	result := make(map[uint][]map[string]interface{}, len(ids))
	for _, id := range ids {
		result[id] = []map[string]interface{}{}
	}
	var rows []struct {
		models.CanteenDishPhoto
		Image    *string
		DishName *string
	}
	db.Table("canteen_dish_photos AS p").Select("p.*, f.path AS image, d.name AS dish_name").
		Joins("LEFT JOIN files f ON f.id = p.file_id").Joins("LEFT JOIN canteen_dishes d ON d.id = p.dish_id").
		Where("p.review_event_id IN ?", ids).Order("p.id ASC").Find(&rows)
	for _, photo := range rows {
		item := map[string]interface{}{
			"id": photo.ID, "dish_id": photo.DishID, "file_id": photo.FileID,
			"status": photo.Status, "reject_reason": photo.RejectReason,
			"created_at": photo.CreatedAt,
		}

		if photo.Image != nil {
			item["image"] = *photo.Image
		}
		if photo.DishName != nil {
			item["dish_name"] = *photo.DishName
		}
		id := *photo.ReviewEventID
		result[id] = append(result[id], item)
	}
	return result
}

// ReviewAction 返回详情页创建/编辑入口的服务端权威状态。
// Legacy 摘要只代表历史兼容数据，不会被标记为可编辑的 V2 事件。
func ReviewAction(db *gorm.DB, canteenID, userID uint) (map[string]interface{}, error) {
	action := map[string]interface{}{
		"can_create":       true,
		"can_edit_latest":  false,
		"latest_review_id": nil,
	}
	if !db.Migrator().HasTable(&models.CanteenReviewEvent{}) {
		return action, nil
	}

	var latest models.CanteenReviewEvent
	err := db.Where(
		"canteen_id = ? AND user_id = ? AND (score_version >= ? OR score_version = ?)",
		canteenID, userID, 2, 0,
	).Order("created_at DESC, id DESC").First(&latest).Error
	if errors.Is(err, gorm.ErrRecordNotFound) || IsCanteenReviewSchemaMissing(err) {
		return action, nil
	}
	if err != nil {
		return nil, err
	}

	action["latest_review_id"] = latest.ID
	action["can_edit_latest"] = latest.Status == models.ReviewEventStatusActive
	return action, nil
}

func ReviewHistory(db *gorm.DB, cid, userID, viewerID uint) ([]models.CanteenReviewEvent, error) {
	var events []models.CanteenReviewEvent
	if err := db.Where("canteen_id = ? AND user_id = ? AND status = ?", cid, userID, models.ReviewEventStatusActive).
		Order("created_at DESC, id DESC").Find(&events).Error; err != nil {
		return nil, err
	}
	var latestEvent models.CanteenReviewEvent
	_ = db.Where("canteen_id = ? AND user_id = ? AND (score_version >= ? OR score_version = ?)", cid, userID, 2, 0).
		Order("created_at DESC, id DESC").First(&latestEvent).Error
	var canteen models.Canteen
	_ = db.Select("id", "operating_status").First(&canteen, cid).Error
	canteen.NormalizeOperatingStatus()
	isOwner := viewerID != 0 && viewerID == userID
	if err := populateReviewPublicFields(db, events); err != nil {
		return nil, err
	}
	var legacyRatingID *uint
	if slices.ContainsFunc(events, func(e models.CanteenReviewEvent) bool { return e.ScoreVersion < 2 }) {
		var legacy models.CanteenRating
		if err := legacyRatings(db, cid, "all").Where("user_id = ?", userID).First(&legacy).Error; err == nil {
			legacyRatingID = &legacy.ID
		}
	}
	for i := range events {
		events[i].CanDelete = isOwner
		events[i].CanEdit = isOwner && events[i].ScoreVersion >= 2 &&
			events[i].ID == latestEvent.ID && !canteen.IsOffline
		if events[i].ScoreVersion >= 2 {
			events[i].Source = "v2"
		} else {
			events[i].Source = "legacy"
			events[i].LegacyRatingID = legacyRatingID
		}
	}
	PopulateReviewDishNamesForViewer(db, events, viewerID)
	populateReviewDishPhotosForViewer(db, events, viewerID)
	return events, nil
}

type MyReviewCursor struct {
	CreatedAt time.Time `json:"created_at"`
	ID        uint      `json:"id"`
}

type MyReviewItem struct {
	event     *models.CanteenReviewEvent
	CreatedAt time.Time
	ID        uint
	Payload   map[string]interface{}
}

func MyReviews(db *gorm.DB, userID uint, cursor *MyReviewCursor, limit int) ([]MyReviewItem, bool, error) {
	items := make([]MyReviewItem, 0)
	var events []models.CanteenReviewEvent
	latest := map[uint]uint{}
	if db.Migrator().HasTable(&models.CanteenReviewEvent{}) {
		if err := db.Where("user_id = ? AND (score_version >= 2 OR score_version = 0)", userID).Order("created_at DESC, id DESC").Find(&events).Error; err != nil && !IsCanteenReviewSchemaMissing(err) {
			return nil, false, err
		}
		for i := range events {
			e := &events[i]
			if latest[e.CanteenID] == 0 {
				latest[e.CanteenID] = e.ID
			}
			if e.Status == models.ReviewEventStatusActive {
				items = append(items, MyReviewItem{ID: e.ID, CreatedAt: e.CreatedAt, event: e})
			}
		}
	}
	var ratings []models.CanteenRating
	if db.Migrator().HasTable(&models.CanteenRating{}) {
		if err := db.Where("user_id = ? AND (status = ? OR status IS NULL OR status = '')", userID, models.ReviewEventStatusActive).Order("created_at DESC,id DESC").Find(&ratings).Error; err != nil {
			return nil, false, err
		}
		for _, rating := range ratings {
			if latest[rating.CanteenID] == 0 {
				items = append(items, MyReviewItem{ID: rating.ID, CreatedAt: rating.CreatedAt, Payload: myLegacyReviewPayload(rating)})
			}
		}
	}
	sort.SliceStable(items, func(i, j int) bool {
		if !items[i].CreatedAt.Equal(items[j].CreatedAt) {
			return items[i].CreatedAt.After(items[j].CreatedAt)
		}
		return items[i].ID > items[j].ID
	})
	if cursor != nil {
		filtered := items[:0]
		for _, item := range items {
			if item.CreatedAt.Before(cursor.CreatedAt) ||
				(item.CreatedAt.Equal(cursor.CreatedAt) && item.ID < cursor.ID) {
				filtered = append(filtered, item)
			}
		}
		items = filtered
	}

	hasMore := len(items) > limit
	if hasMore {
		items = items[:limit]
	}

	var page []models.CanteenReviewEvent
	var ids, shopIDs []uint
	for _, item := range items {
		if item.event != nil {
			page = append(page, *item.event)
			ids = append(ids, item.ID)
			shopIDs = append(shopIDs, item.event.CanteenID)
		} else {
			shopIDs = append(shopIDs, item.Payload["canteen_id"].(uint))
		}
	}
	var shops []models.Canteen
	if len(shopIDs) > 0 {
		if err := db.Where("id IN ?", shopIDs).Find(&shops).Error; err != nil {
			return nil, false, err
		}
	}
	byID := map[uint]models.Canteen{}
	for _, shop := range shops {
		shop.NormalizeOperatingStatus()
		byID[shop.ID] = shop
	}
	var photos, dishes map[uint][]map[string]interface{}
	if len(ids) > 0 {
		PopulateReviewDishNamesForViewer(db, page, userID)
		photos = reviewPhotos(db, ids)
		dishes = reviewDishes(db, ids)
	}
	for i := range items {
		item := &items[i]
		canteen := byID[shopIDs[i]]
		if item.event != nil {
			e := page[0]
			page = page[1:]
			item.Payload = myV2ReviewPayload(e)
			item.Payload["can_edit"] = latest[e.CanteenID] == e.ID && !canteen.IsOffline && e.ScoreVersion >= 2
			item.Payload["dish_photos"] = photos[e.ID]
			item.Payload["dish_reviews"] = dishes[e.ID]
		}
		items[i].Payload["canteen"] = map[string]interface{}{
			"id": canteen.ID, "name": canteen.Name, "image": canteen.Image,
			"operating_status": canteen.OperatingStatus, "is_offline": canteen.IsOffline,
		}
	}
	return items, hasMore, nil
}

func myV2ReviewPayload(event models.CanteenReviewEvent) map[string]interface{} {
	return map[string]interface{}{
		"id": event.ID, "source": "v2", "review_source": "v2", "canteen_id": event.CanteenID,
		"user_id": event.UserID, "overall_score": event.OverallScore, "star": event.OverallScore,
		"taste_score": event.TasteScore, "value_score": event.ValueScore, "queue_score": event.QueueScore,
		"hygiene_score": event.HygieneScore, "service_score": event.ServiceScore,
		"comment": event.Comment, "images": DecodeStringList(event.Images), "tags": DecodeStringList(event.Tags),
		"recommended_dishes": event.RecommendedDishNames, "recommended_dish_details": event.RecommendedDishDetails,
		"created_at": event.CreatedAt, "updated_at": event.UpdatedAt,
		"is_edited":  event.UpdatedAt.Sub(event.CreatedAt).Abs() > time.Second,
		"can_delete": event.Status == models.ReviewEventStatusActive,
	}
}

func reviewDishes(db *gorm.DB, ids []uint) map[uint][]map[string]interface{} {
	var rows []struct {
		ReviewID     uint
		DishID       uint   `gorm:"column:dish_id"`
		DishName     string `gorm:"column:dish_name"`
		TasteScore   int    `gorm:"column:taste_score"`
		ValueScore   int    `gorm:"column:value_score"`
		PortionScore int    `gorm:"column:portion_score"`
		Comment      string `gorm:"column:comment"`
	}
	result := make(map[uint][]map[string]interface{}, len(ids))
	for _, id := range ids {
		result[id] = []map[string]interface{}{}
	}
	db.Table("canteen_dish_review_events AS r").
		Select("r.canteen_review_event_id AS review_id,r.dish_id,d.name AS dish_name,r.taste_score,r.value_score,r.portion_score,r.comment").
		Joins("JOIN canteen_dishes d ON d.id = r.dish_id").
		Where("r.canteen_review_event_id IN ? AND r.status <> ?", ids, models.ReviewEventStatusDeleted).
		Order("r.id ASC").Scan(&rows)
	for _, row := range rows {
		result[row.ReviewID] = append(result[row.ReviewID], map[string]interface{}{
			"dish_id": row.DishID, "dish_name": row.DishName,
			"taste_score": row.TasteScore, "value_score": row.ValueScore,
			"portion_score": row.PortionScore, "comment": row.Comment,
		})
	}
	return result
}

func myLegacyReviewPayload(rating models.CanteenRating) map[string]interface{} {
	return map[string]interface{}{
		"id": rating.ID, "source": "legacy", "review_source": "legacy", "canteen_id": rating.CanteenID,
		"user_id": rating.UserID, "overall_score": float64(rating.Star), "star": rating.Star,
		"taste_score": rating.TasteScore, "value_score": rating.ValueScore, "queue_score": rating.QueueScore,
		"hygiene_score": rating.HygieneScore, "service_score": rating.ServiceScore,
		"comment": rating.Comment, "images": DecodeStringList(rating.Images), "tags": DecodeStringList(rating.Tags),
		"recommended_dishes": rating.RecommendedDishNames, "created_at": rating.CreatedAt, "updated_at": rating.UpdatedAt,
		"is_edited": rating.UpdatedAt.Sub(rating.CreatedAt).Abs() > time.Second,
		"can_edit":  false, "can_delete": true,
	}
}
