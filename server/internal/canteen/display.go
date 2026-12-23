package canteen

import (
	"shenliyuan/internal/models"

	"gorm.io/gorm"
)

type DisplayPage struct {
	Items   []map[string]interface{}
	Total   int
	Ratings []models.CanteenRating
	Reviews []models.CanteenReviewEvent
}

func legacyRatings(db *gorm.DB, canteenID uint, filter string) *gorm.DB {
	ratingQuery := db.Model(&models.CanteenRating{}).Where("canteen_id = ? AND (status = ? OR status IS NULL OR status = '')", canteenID, models.ReviewEventStatusActive)
	switch filter {
	case "with_image":
		ratingQuery = ratingQuery.Where("images IS NOT NULL AND images <> '' AND images <> '[]'")
	case "high":
		ratingQuery = ratingQuery.Where("star >= ?", 4)
	case "low":
		ratingQuery = ratingQuery.Where("star <= ?", 2)
	}
	return ratingQuery
}

func populateLegacyFields(db *gorm.DB, ratings []models.CanteenRating, viewerID uint) {
	var ratingIDs []uint
	for i := range ratings {
		ratingIDs = append(ratingIDs, ratings[i].ID)
	}
	voteByRatingID := map[uint]string{}
	if viewerID != 0 && len(ratingIDs) > 0 {
		var votes []models.CanteenRatingVote
		if err := db.Where("rating_id IN ? AND user_id = ?", ratingIDs, viewerID).Find(&votes).Error; err == nil {
			for _, vote := range votes {
				voteByRatingID[vote.RatingID] = vote.VoteType
			}
		}
	}

	type ratingDishRecRow struct {
		RatingID uint   `gorm:"column:rating_id"`
		DishName string `gorm:"column:dish_name"`
	}
	recsByRatingID := map[uint][]string{}
	if len(ratingIDs) > 0 {
		var recRows []ratingDishRecRow
		if err := db.Table("canteen_rating_dish_recommendations").
			Select("rating_id, dish_name").
			Where("rating_id IN ?", ratingIDs).
			Order("id ASC").
			Find(&recRows).Error; err == nil {
			for _, row := range recRows {
				recsByRatingID[row.RatingID] = append(recsByRatingID[row.RatingID], row.DishName)
			}
		}
	}

	for i := range ratings {
		if vote, ok := voteByRatingID[ratings[i].ID]; ok {
			ratings[i].MyVote = &vote
		}
		if recs, ok := recsByRatingID[ratings[i].ID]; ok {
			ratings[i].RecommendedDishNames = recs
		}
	}
}

type displayRow struct {
	models.CanteenReviewEvent
	IsEvent int
	Total   int
}

// V2 在筛选前覆盖同一作者的旧评分。两张表各自分配 ID，不能只按 ID 合并。
func displayQuery(db *gorm.DB, cid, viewerID uint, filter string) *gorm.DB {
	const common = "id, canteen_id, user_id, comment, images, tags, helpful_count, unhelpful_count, created_at, updated_at, "
	legacy := legacyRatings(db, cid, filter).Select(common + "0 AS is_event, star AS overall_score, 1 AS score_version, 0 AS taste_score, 0 AS value_score, 0 AS queue_score, 0 AS hygiene_score, 0 AS service_score")
	if filter == "with_image" {
		legacy = legacy.Where(imageCondition(db))
	}
	if !db.Migrator().HasTable(&models.CanteenReviewEvent{}) {
		return db.Table("(?) AS feed", legacy)
	}
	legacy = legacy.Where("user_id NOT IN (?)", activeEvents(db, cid).Select("user_id"))
	events := filteredEvents(db, cid, viewerID, false, filter).Select(common + "1 AS is_event, overall_score, score_version, taste_score, value_score, queue_score, hygiene_score, service_score")
	return db.Table("(? UNION ALL ?) AS feed", events, legacy)
}

func DisplayReviews(db *gorm.DB, shop models.Canteen, viewerID uint, sortBy, filter string, offset, limit int) (DisplayPage, error) {
	page := DisplayPage{Ratings: []models.CanteenRating{}, Reviews: []models.CanteenReviewEvent{}}
	query := displayQuery(db, shop.ID, viewerID, filter)
	// 原稳定排序先放 V2，再放旧评分。同一来源以 ID 消除时间相同的翻页歧义。
	order := "created_at DESC, is_event DESC, id DESC"
	if sortBy == "best" {
		order = "(helpful_count - 2 * unhelpful_count) DESC, CASE WHEN " + trimmed(db, "comment") + " <> '' THEN 1 ELSE 0 END DESC, helpful_count DESC, overall_score DESC, " + order
	}
	var rows []displayRow
	ordered := query.Session(&gorm.Session{}).Select("feed.*, COUNT(*) OVER () AS total").Order(order)
	if limit > 0 {
		ordered = ordered.Limit(limit).Offset(offset)
	}
	if err := ordered.Find(&rows).Error; err != nil {
		return page, err
	}
	if len(rows) > 0 {
		page.Total = rows[0].Total
	} else if offset > 0 {
		var total int64
		if err := query.Count(&total).Error; err != nil {
			return page, err
		}
		page.Total = int(total)
	}
	var events []models.CanteenReviewEvent
	var legacy []models.CanteenRating
	for _, row := range rows {
		if row.IsEvent == 1 {
			events = append(events, row.CanteenReviewEvent)
			continue
		}
		legacy = append(legacy, models.CanteenRating{
			ID: row.ID, CanteenID: row.CanteenID, UserID: row.UserID, Star: int(row.OverallScore),
			Comment: row.Comment, Images: row.Images, Tags: row.Tags, HelpfulCount: row.HelpfulCount, UnhelpfulCount: row.UnhelpfulCount,
			CreatedAt: row.CreatedAt, UpdatedAt: row.UpdatedAt,
		})
	}
	populateViewerFields(db, events, viewerID)
	populateLegacyFields(db, legacy, viewerID)
	page.Items = make([]map[string]interface{}, 0, len(rows))
	for _, row := range rows {
		if row.IsEvent == 1 {
			page.Items = append(page.Items, eventItem(shop.Name, events[0]))
			events = events[1:]
		} else {
			page.Items = append(page.Items, legacyItem(shop.Name, legacy[0]))
			legacy = legacy[1:]
		}
	}
	// 未指定分页的旧端详情仍需独立的 ratings 和 reviews 数组。
	if limit == 0 {
		ratings := legacyRatings(db, shop.ID, filter)
		if sortBy == "best" {
			ratings = ratings.Order("(helpful_count - unhelpful_count * 2) DESC").Order("CASE WHEN comment IS NOT NULL AND TRIM(comment) <> '' THEN 1 ELSE 0 END DESC").Order("helpful_count DESC").Order("star DESC")
		}
		if err := ratings.Order("created_at DESC").Find(&page.Ratings).Error; err != nil {
			return page, err
		}
		populateLegacyFields(db, page.Ratings, viewerID)
		var err error
		page.Reviews, err = readEvents(db, shop.ID, sortBy, filter, false, nil, 0)
		if err != nil {
			return page, err
		}
		populateViewerFields(db, page.Reviews, viewerID)
	}
	err := populateDisplayReviewPage(db, shop.ID, page.Items, page.Ratings, page.Reviews)
	return page, err
}

func eventItem(canteenName string, review models.CanteenReviewEvent) map[string]interface{} {
	return map[string]interface{}{
		"id": review.ID, "review_id": review.ID, "source": "v2", "review_source": "v2", "is_v2": true,
		"canteen_name": canteenName, "canteen_id": review.CanteenID, "user_id": review.UserID,
		"user_name": review.UserName, "user_avatar": review.UserAvatar, "credit_score": review.CreditScore,
		"credit_weight": review.CreditWeight, "history_count": review.HistoryCount,
		"star": review.OverallScore, "overall_score": review.OverallScore,
		"taste_score": review.TasteScore, "value_score": review.ValueScore, "queue_score": review.QueueScore,
		"hygiene_score": review.HygieneScore, "service_score": review.ServiceScore,
		"dimension_scores": map[string]int{"taste": review.TasteScore, "value": review.ValueScore, "queue": review.QueueScore, "hygiene": review.HygieneScore, "service": review.ServiceScore},
		"comment":          review.Comment, "images": review.Images, "tags": review.Tags,
		"recommended_dishes": review.RecommendedDishNames, "recommended_dish_details": review.RecommendedDishDetails,
		"dish_photos": review.DishPhotos, "helpful_count": review.HelpfulCount,
		"unhelpful_count": review.UnhelpfulCount, "my_vote": review.MyVote, "score_version": review.ScoreVersion,
		"created_at": review.CreatedAt, "updated_at": review.UpdatedAt,
	}
}

func legacyItem(canteenName string, rating models.CanteenRating) map[string]interface{} {
	return map[string]interface{}{
		"id": rating.ID, "review_id": rating.ID, "source": "legacy", "review_source": "legacy", "is_v2": false,
		"canteen_name": canteenName, "canteen_id": rating.CanteenID, "user_id": rating.UserID,
		"user_name": rating.UserName, "user_avatar": rating.UserAvatar, "credit_score": rating.CreditScore,
		"credit_weight": rating.CreditWeight, "history_count": rating.HistoryCount,
		"star": rating.Star, "overall_score": rating.Star, "comment": rating.Comment,
		"images": rating.Images, "tags": rating.Tags, "recommended_dishes": rating.RecommendedDishNames,
		"helpful_count": rating.HelpfulCount, "unhelpful_count": rating.UnhelpfulCount,
		"my_vote": rating.MyVote, "score_version": 1, "created_at": rating.CreatedAt, "updated_at": rating.UpdatedAt,
	}
}

// 非 compact 详情还包含两份旧端列表，三份响应共用同一批作者与历史次数。
func populateDisplayReviewPage(db *gorm.DB, canteenID uint, page []map[string]interface{}, ratings []models.CanteenRating, reviews []models.CanteenReviewEvent) error {
	b := newReviewPublicBatch()
	b.addReviews(reviews)
	for i := range ratings {
		b.add(ratings[i].UserID, ratings[i].User)
	}
	for _, item := range page {
		id := item["user_id"].(uint)
		b.add(id, nil)
		if item["source"] == "v2" {
			b.counts[reviewPair{id, canteenID}] = 0
		}
	}
	if err := b.load(db); err != nil {
		return err
	}
	b.fillReviews(reviews)
	for i := range ratings {
		if user := b.users[ratings[i].UserID]; user != nil {
			ratings[i].UserName, ratings[i].UserAvatar = user.Nickname, user.Avatar
		}
	}
	for _, item := range page {
		id := item["user_id"].(uint)
		v2 := item["source"] == "v2"
		b.fillItem(item, id, v2)
		if v2 {
			item["history_count"] = b.counts[reviewPair{id, canteenID}]
		}
	}
	return nil
}

func MyRating(db *gorm.DB, cid, uid uint) *models.CanteenRating {
	var ratings []models.CanteenRating
	if err := legacyRatings(db, cid, "all").Where("user_id = ?", uid).Order("id ASC").Limit(1).Find(&ratings).Error; err != nil || len(ratings) == 0 {
		return nil
	}
	var user models.User
	if err := db.Select("nickname", "avatar").First(&user, uid).Error; err == nil {
		ratings[0].UserName, ratings[0].UserAvatar = user.Nickname, user.Avatar
	}
	populateLegacyFields(db, ratings, 0)
	return &ratings[0]
}
