package canteen

import (
	"sort"
	"strings"
	"time"

	"shenliyuan/internal/models"
	"shenliyuan/internal/utils"

	"gorm.io/gorm"
)

type suggestion struct {
	DishID      uint   `json:"dish_id"`
	Name        string `json:"name"`
	MatchType   string `json:"match_type"`
	RatingCount int    `json:"rating_count"`
}

func DishSuggestions(db *gorm.DB, cid uint, raw string) ([]suggestion, error) {
	query := utils.NormalizeDishName(raw)
	var dishes []models.CanteenDish
	if err := db.Where("canteen_id = ? AND status = ?", cid, models.DishStatusActive).Find(&dishes).Error; err != nil {
		return nil, err
	}
	var aliases []models.CanteenDishAlias
	_ = db.Where("canteen_id = ?", cid).Find(&aliases).Error
	aliasByDish := map[uint][]string{}
	for _, alias := range aliases {
		aliasByDish[alias.DishID] = append(aliasByDish[alias.DishID], alias.NormalizedAlias)
	}
	// 评分人数一次分组统计，不再每道菜单独 COUNT。
	ratingCounts := make(map[uint]int, len(dishes))
	if len(dishes) > 0 {
		dishIDs := make([]uint, 0, len(dishes))
		for _, dish := range dishes {
			dishIDs = append(dishIDs, dish.ID)
		}
		var countRows []struct {
			DishID uint `gorm:"column:dish_id"`
			Count  int  `gorm:"column:count"`
		}
		_ = db.Model(&models.CanteenDishRatingSummary{}).Select("dish_id, COUNT(*) AS count").
			Where("dish_id IN ?", dishIDs).Group("dish_id").Scan(&countRows).Error
		for _, row := range countRows {
			ratingCounts[row.DishID] = row.Count
		}
	}
	results := make([]suggestion, 0, len(dishes))
	for _, dish := range dishes {
		matchType := ""
		normalized := utils.NormalizeDishName(dish.Name)
		if query == "" {
			matchType = "popular"
		} else if query == normalized {
			matchType = "exact"
		} else {
			for _, alias := range aliasByDish[dish.ID] {
				if query == alias {
					matchType = "alias"
					break
				}
			}
			if matchType == "" && (strings.Contains(normalized, query) || strings.Contains(query, normalized) || runeEditDistance(query, normalized) <= 1) {
				matchType = "possible"
			}
		}
		if matchType == "" {
			continue
		}
		results = append(results, suggestion{DishID: dish.ID, Name: dish.Name, MatchType: matchType, RatingCount: ratingCounts[dish.ID]})
	}
	sort.SliceStable(results, func(i, j int) bool {
		priority := map[string]int{"exact": 0, "alias": 1, "possible": 2, "popular": 3}
		if priority[results[i].MatchType] != priority[results[j].MatchType] {
			return priority[results[i].MatchType] < priority[results[j].MatchType]
		}
		return results[i].RatingCount > results[j].RatingCount
	})
	if len(results) > 8 {
		results = results[:8]
	}
	return results, nil
}

func DishReviews(db *gorm.DB, dishID uint, history bool, offset, limit int) ([]map[string]interface{}, int, error) {
	type relationRow struct {
		ReviewEventID uint      `gorm:"column:review_event_id"`
		CreatedAt     time.Time `gorm:"column:created_at"`
	}
	type responseItem struct {
		userID    uint
		createdAt time.Time
		id        uint
		payload   map[string]interface{}
	}

	items := make([]responseItem, 0)
	parentByID := make(map[uint]models.CanteenReviewEvent)
	parentIncluded := make(map[uint]struct{})
	if db.Migrator().HasTable(&models.CanteenReviewEvent{}) &&
		db.Migrator().HasTable(&models.CanteenReviewEventDish{}) {
		var relations []relationRow
		if err := db.Table("canteen_review_event_dishes AS relation").
			Select("relation.review_event_id, review.created_at").
			Joins("JOIN canteen_review_events AS review ON review.id = relation.review_event_id").
			Where("relation.dish_id = ? AND review.status = ?", dishID, models.ReviewEventStatusActive).
			Order("review.created_at DESC, review.id DESC").Find(&relations).Error; err != nil {
			return nil, 0, err
		}
		parentIDs := make([]uint, 0, len(relations))
		seenParentIDs := make(map[uint]struct{}, len(relations))
		for _, relation := range relations {
			if _, exists := seenParentIDs[relation.ReviewEventID]; exists {
				continue
			}
			seenParentIDs[relation.ReviewEventID] = struct{}{}
			parentIDs = append(parentIDs, relation.ReviewEventID)
		}
		if len(parentIDs) > 0 {
			var parents []models.CanteenReviewEvent
			if err := db.Where("id IN ?", parentIDs).Find(&parents).Error; err != nil {
				return nil, 0, err
			}
			for _, parent := range parents {
				parentByID[parent.ID] = parent
			}
		}

		var dishReviews []models.CanteenDishReviewEvent
		if len(parentIDs) > 0 && db.Migrator().HasTable(&models.CanteenDishReviewEvent{}) {
			if err := db.Where("dish_id = ? AND status = ? AND canteen_review_event_id IN ?", dishID, models.ReviewEventStatusActive, parentIDs).
				Find(&dishReviews).Error; err != nil && len(parentIDs) > 0 {
				return nil, 0, err
			}
		}
		childByParent := make(map[uint]models.CanteenDishReviewEvent, len(dishReviews))
		for _, dishReview := range dishReviews {
			if dishReview.CanteenReviewEventID != nil {
				childByParent[*dishReview.CanteenReviewEventID] = dishReview
			}
		}
		for _, relation := range relations {
			parent, exists := parentByID[relation.ReviewEventID]
			if !exists {
				continue
			}
			payload := map[string]interface{}{
				"id":                      parent.ID,
				"review_id":               parent.ID,
				"dish_id":                 uint(dishID),
				"user_id":                 parent.UserID,
				"user_name":               parent.UserName,
				"user_avatar":             parent.UserAvatar,
				"credit_score":            parent.CreditScore,
				"credit_weight":           parent.CreditWeight,
				"history_count":           parent.HistoryCount,
				"taste_score":             parent.TasteScore,
				"value_score":             parent.ValueScore,
				"queue_score":             parent.QueueScore,
				"hygiene_score":           parent.HygieneScore,
				"service_score":           parent.ServiceScore,
				"portion_score":           0,
				"overall_score":           parent.OverallScore,
				"comment":                 parent.Comment,
				"images":                  DecodeStringList(parent.Images),
				"tags":                    DecodeStringList(parent.Tags),
				"status":                  parent.Status,
				"score_version":           parent.ScoreVersion,
				"canteen_review_event_id": parent.ID,
				"parent_review_event_id":  parent.ID,
				"created_at":              parent.CreatedAt,
				"updated_at":              parent.UpdatedAt,
				"review_source":           "canteen_review_event",
			}
			if child, ok := childByParent[parent.ID]; ok {
				payload["dish_review_id"] = child.ID
				payload["portion_score"] = child.PortionScore
				payload["dish_taste_score"] = child.TasteScore
				payload["dish_value_score"] = child.ValueScore
				payload["dish_overall_score"] = child.OverallScore
			}
			parentIncluded[parent.ID] = struct{}{}
			items = append(items, responseItem{
				userID: parent.UserID, createdAt: parent.CreatedAt, id: parent.ID, payload: payload,
			})
		}
	}

	// 保留没有主评价关系的历史独立菜品评价，避免升级期间丢失旧数据。
	if db.Migrator().HasTable(&models.CanteenDishReviewEvent{}) {
		var legacyEvents []models.CanteenDishReviewEvent
		if err := db.Where("dish_id = ? AND status = ?", dishID, models.ReviewEventStatusActive).
			Order("created_at DESC, id DESC").Find(&legacyEvents).Error; err != nil {
			return nil, 0, err
		}
		for _, event := range legacyEvents {
			if event.CanteenReviewEventID != nil {
				if _, represented := parentIncluded[*event.CanteenReviewEventID]; represented {
					continue
				}
			}
			items = append(items, responseItem{
				userID: event.UserID, createdAt: event.CreatedAt, id: event.ID,
				payload: map[string]interface{}{
					"id": event.ID, "dish_review_id": event.ID, "dish_id": event.DishID,
					"user_id": event.UserID, "user_name": event.UserName, "user_avatar": event.UserAvatar,
					"credit_score": event.CreditScore, "credit_weight": event.CreditWeight,
					"taste_score": event.TasteScore, "value_score": event.ValueScore,
					"portion_score": event.PortionScore, "overall_score": event.OverallScore,
					"comment": event.Comment, "status": event.Status, "score_version": event.ScoreVersion,
					"canteen_review_event_id": event.CanteenReviewEventID,
					"parent_review_event_id":  event.CanteenReviewEventID,
					"created_at":              event.CreatedAt, "updated_at": event.UpdatedAt,
					"review_source": "canteen_dish_review",
				},
			})
		}
	}

	sort.SliceStable(items, func(i, j int) bool {
		if items[i].createdAt.Equal(items[j].createdAt) {
			return items[i].id > items[j].id
		}
		return items[i].createdAt.After(items[j].createdAt)
	})
	if !history {
		seenUsers := make(map[uint]struct{}, len(items))
		latest := items[:0]
		for _, item := range items {
			if _, seen := seenUsers[item.userID]; seen {
				continue
			}
			seenUsers[item.userID] = struct{}{}
			latest = append(latest, item)
		}
		items = latest
	}
	total := len(items)
	// 分页可选：不传 limit 时保持旧行为返回全部；传了就按 offset/limit 截取并返回 has_more。
	pageItems := items
	if limit > 0 {
		if offset >= total {
			pageItems = items[:0]
		} else {
			end := total
			if offset+limit < total {
				end = offset + limit
			}
			pageItems = items[offset:end]
		}
	}
	batch := newReviewPublicBatch()
	for _, item := range pageItems {
		batch.add(item.userID, nil)
		if item.payload["review_source"] == "canteen_review_event" {
			batch.counts[reviewPair{item.userID, parentByID[item.id].CanteenID}] = 0
		}
	}
	if err := batch.load(db); err != nil {
		return nil, 0, err
	}
	response := make([]map[string]interface{}, 0, len(pageItems))
	for _, item := range pageItems {
		batch.fillItem(item.payload, item.userID, true)
		if item.payload["review_source"] == "canteen_review_event" {
			item.payload["history_count"] = batch.counts[reviewPair{item.userID, parentByID[item.id].CanteenID}]
		}
		response = append(response, item.payload)
	}
	return response, total, nil
}

func runeEditDistance(a, b string) int {
	ar, br := []rune(a), []rune(b)
	prev := make([]int, len(br)+1)
	for j := range prev {
		prev[j] = j
	}
	for i, ra := range ar {
		cur := make([]int, len(br)+1)
		cur[0] = i + 1
		for j, rb := range br {
			cost := 0
			if ra != rb {
				cost = 1
			}
			cur[j+1] = minEditInt(cur[j]+1, prev[j+1]+1, prev[j]+cost)
		}
		prev = cur
	}
	return prev[len(br)]
}

func minEditInt(values ...int) int {
	minimum := values[0]
	for _, value := range values[1:] {
		if value < minimum {
			minimum = value
		}
	}
	return minimum
}
