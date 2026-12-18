package canteen

import (
	"time"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"

	"gorm.io/gorm"
)

// PopulateReviewDishNamesForViewer 按查看者过滤菜品关系：active/pending 可用于公共
// 评价回显，rejected/archived/hidden/merged 只允许评价作者看见，避免把后台否决的
// 菜名伪装成公共菜品或继续显示“待收录”。
func PopulateReviewDishNamesForViewer(db *gorm.DB, reviews []models.CanteenReviewEvent, viewerID uint) {
	for i := range reviews {
		reviews[i].RecommendedDishNames = nil
		reviews[i].RecommendedDishDetails = nil
	}
	ids := make([]uint, 0, len(reviews))
	ownerByReview := make(map[uint]uint, len(reviews))
	for _, review := range reviews {
		if review.ID != 0 {
			ids = append(ids, review.ID)
			ownerByReview[review.ID] = review.UserID
		}
	}
	if len(ids) == 0 {
		return
	}
	type dishNameRow struct {
		ReviewEventID uint   `gorm:"column:review_event_id"`
		DishID        uint   `gorm:"column:dish_id"`
		Name          string `gorm:"column:name"`
		Status        string `gorm:"column:status"`
		RejectReason  string `gorm:"column:reject_reason"`
	}
	var rows []dishNameRow
	if err := db.Table("canteen_review_event_dishes AS r").
		Select("r.review_event_id, r.dish_id, d.name, d.status, d.reject_reason").
		Joins("JOIN canteen_dishes d ON d.id = r.dish_id").
		Where("r.review_event_id IN ?", ids).
		Order("r.id ASC").Find(&rows).Error; err != nil {
		return
	}
	byReview := make(map[uint][]string, len(rows))
	detailsByReview := make(map[uint][]map[string]interface{}, len(rows))
	for _, row := range rows {
		isPublic := row.Status == models.DishStatusActive
		isOwner := viewerID != 0 && ownerByReview[row.ReviewEventID] == viewerID
		if !isPublic && !isOwner {
			continue
		}
		byReview[row.ReviewEventID] = append(byReview[row.ReviewEventID], row.Name)
		detailsByReview[row.ReviewEventID] = append(detailsByReview[row.ReviewEventID], map[string]interface{}{
			"dish_id": row.DishID, "name": row.Name, "status": row.Status, "reject_reason": row.RejectReason,
		})
	}
	for i := range reviews {
		reviews[i].RecommendedDishNames = byReview[reviews[i].ID]
		reviews[i].RecommendedDishDetails = detailsByReview[reviews[i].ID]
	}
}

// populateReviewDishPhotosForViewer 回显评价绑定的菜品实拍。approved 是公共资产；
// pending/rejected/archived 仅返回给评价作者，使“我的评价/我的贡献”可以追踪而不泄露
// 未审核图片。菜品被隐藏或合并后，公共图片也不再从评价流暴露。
func populateReviewDishPhotosForViewer(db *gorm.DB, reviews []models.CanteenReviewEvent, viewerID uint) {
	for i := range reviews {
		reviews[i].DishPhotos = nil
	}
	if len(reviews) == 0 || !db.Migrator().HasTable(&models.CanteenDishPhoto{}) ||
		!db.Migrator().HasTable(&models.CanteenReviewEvent{}) ||
		!db.Migrator().HasTable(&models.CanteenDish{}) {
		return
	}
	ids := make([]uint, 0, len(reviews))
	indexByReview := make(map[uint]int, len(reviews))
	for i, review := range reviews {
		if review.ID == 0 {
			continue
		}
		ids = append(ids, review.ID)
		indexByReview[review.ID] = i
	}
	if len(ids) == 0 {
		return
	}
	type dishPhotoRow struct {
		ID            uint      `gorm:"column:id"`
		ReviewEventID uint      `gorm:"column:review_event_id"`
		DishID        uint      `gorm:"column:dish_id"`
		DishName      string    `gorm:"column:dish_name"`
		FileID        uint      `gorm:"column:file_id"`
		Image         string    `gorm:"column:image"`
		Status        string    `gorm:"column:status"`
		RejectReason  string    `gorm:"column:reject_reason"`
		SortOrder     int       `gorm:"column:sort_order"`
		CreatedAt     time.Time `gorm:"column:created_at"`
		DishStatus    string    `gorm:"column:dish_status"`
		ReviewUserID  uint      `gorm:"column:review_user_id"`
	}
	query := db.Table("canteen_dish_photos AS p").
		Select("p.id, p.review_event_id, p.dish_id, d.name AS dish_name, p.file_id, f.path AS image, p.status, p.reject_reason, p.sort_order, p.created_at, d.status AS dish_status, e.user_id AS review_user_id").
		Joins("JOIN canteen_review_events e ON e.id = p.review_event_id").
		Joins("JOIN canteen_dishes d ON d.id = p.dish_id").
		Joins("JOIN files f ON f.id = p.file_id").
		Where("p.review_event_id IN ?", ids)
	query = visiblePhotos(query, viewerID)
	var rows []dishPhotoRow
	if err := query.Order("p.review_event_id, p.sort_order, p.created_at, p.id").Find(&rows).Error; err != nil {
		return
	}
	for _, row := range rows {
		index, ok := indexByReview[row.ReviewEventID]
		if !ok {
			continue
		}
		reviews[index].DishPhotos = append(reviews[index].DishPhotos, map[string]interface{}{
			"id": row.ID, "review_event_id": row.ReviewEventID, "dish_id": row.DishID,
			"dish_name": row.DishName, "file_id": row.FileID, "image": row.Image,
			"status": row.Status, "reject_reason": row.RejectReason,
			"sort_order": row.SortOrder, "created_at": row.CreatedAt,
		})
	}
}

func populateReviewVotes(db *gorm.DB, reviews []models.CanteenReviewEvent, userID uint) {
	if userID == 0 || len(reviews) == 0 {
		return
	}
	ids := make([]uint, 0, len(reviews))
	for _, review := range reviews {
		ids = append(ids, review.ID)
	}
	var votes []models.CanteenReviewEventVote
	if err := db.Where("review_event_id IN ? AND user_id = ?", ids, userID).Find(&votes).Error; err != nil {
		return
	}
	byReview := make(map[uint]string, len(votes))
	for _, vote := range votes {
		byReview[vote.ReviewEventID] = vote.VoteType
	}
	for i := range reviews {
		if vote, ok := byReview[reviews[i].ID]; ok {
			reviews[i].MyVote = &vote
		}
	}
}

// 首页会同时展示多家店，同一用户在不同店的历史次数必须分别统计。
type reviewPair struct {
	UserID, CanteenID uint
}

type reviewPublicBatch struct {
	users  map[uint]*models.User
	counts map[reviewPair]int
}

func newReviewPublicBatch() reviewPublicBatch {
	return reviewPublicBatch{users: make(map[uint]*models.User), counts: make(map[reviewPair]int)}
}

func (b reviewPublicBatch) add(userID uint, user *models.User) {
	if b.users[userID] == nil {
		b.users[userID] = user
	}
}

func (b reviewPublicBatch) load(db *gorm.DB) error {
	var missing []uint
	for id, user := range b.users {
		if user == nil {
			missing = append(missing, id)
		}
	}
	if len(missing) > 0 {
		var users []models.User
		if err := db.Select("id", "nickname", "avatar", "credit_score").Where("id IN ?", missing).Find(&users).Error; err != nil {
			return err
		}
		for i := range users {
			b.users[users[i].ID] = &users[i]
		}
	}
	if len(b.counts) == 0 {
		return nil
	}
	pairs := make([][]interface{}, 0, len(b.counts))
	for key := range b.counts {
		pairs = append(pairs, []interface{}{key.UserID, key.CanteenID})
	}
	var rows []struct {
		UserID, CanteenID uint
		Total             int
	}
	if err := db.Model(&models.CanteenReviewEvent{}).
		Select("user_id, canteen_id, COUNT(*) AS total").
		Where("status = ? AND (user_id, canteen_id) IN ?", models.ReviewEventStatusActive, pairs).
		Group("user_id, canteen_id").Scan(&rows).Error; err != nil {
		return err
	}
	for _, row := range rows {
		b.counts[reviewPair{row.UserID, row.CanteenID}] = row.Total
	}
	return nil
}

func (b reviewPublicBatch) fillItem(item map[string]interface{}, userID uint, withCredit bool) {
	if user := b.users[userID]; user != nil {
		item["user_name"], item["user_avatar"] = user.Nickname, user.Avatar
		if withCredit {
			item["credit_score"], item["credit_weight"] = user.CreditScore, services.ComputeCreditWeight(user.CreditScore)
		}
	}
}

func (b reviewPublicBatch) addReviews(reviews []models.CanteenReviewEvent) {
	for i := range reviews {
		r := &reviews[i]
		b.add(r.UserID, r.User)
		b.counts[reviewPair{r.UserID, r.CanteenID}] = 0
	}
}

func (b reviewPublicBatch) fillReviews(reviews []models.CanteenReviewEvent) {
	for i := range reviews {
		r := &reviews[i]
		if user := b.users[r.UserID]; user != nil {
			r.UserName, r.UserAvatar, r.CreditScore = user.Nickname, user.Avatar, user.CreditScore
			r.CreditWeight = services.ComputeCreditWeight(user.CreditScore)
		}
		r.HistoryCount = b.counts[reviewPair{r.UserID, r.CanteenID}]
	}
}

func populateReviewPublicFields(db *gorm.DB, reviews []models.CanteenReviewEvent) error {
	b := newReviewPublicBatch()
	b.addReviews(reviews)
	err := b.load(db)
	b.fillReviews(reviews)
	return err
}

func populateSingleReviewPublicFields(db *gorm.DB, review *models.CanteenReviewEvent) {
	reviews := []models.CanteenReviewEvent{*review}
	_ = populateReviewPublicFields(db, reviews)
	*review = reviews[0]
}

func populateDishReviewPublicFields(db *gorm.DB, review *models.CanteenDishReviewEvent) {
	if review.User != nil {
		review.UserName, review.UserAvatar, review.CreditScore = review.User.Nickname, review.User.Avatar, review.User.CreditScore
		review.CreditWeight = services.ComputeCreditWeight(review.CreditScore)
		return
	}
	var user models.User
	if db.Select("id", "nickname", "avatar", "credit_score").First(&user, review.UserID).Error == nil {
		review.UserName, review.UserAvatar, review.CreditScore = user.Nickname, user.Avatar, user.CreditScore
		review.CreditWeight = services.ComputeCreditWeight(user.CreditScore)
	}
}

// HomeReview 是首页“同学最近在吃”卡片的稳定响应契约。
// source=legacy 时只提供旧评价确实拥有的综合分和文本，不补造五维数据。
type HomeReview struct {
	Source            string             `json:"source"`
	ReviewID          uint               `json:"review_id"`
	CanteenID         uint               `json:"canteen_id"`
	CanteenName       string             `json:"canteen_name"`
	UserID            uint               `json:"user_id"`
	UserName          string             `json:"user_name"`
	UserAvatar        string             `json:"user_avatar,omitempty"`
	CreditScore       int                `json:"credit_score,omitempty"`
	OverallScore      float64            `json:"overall_score"`
	DimensionScores   map[string]float64 `json:"dimension_scores,omitempty"`
	Comment           string             `json:"comment,omitempty"`
	RecommendedDishes []string           `json:"recommended_dishes,omitempty"`
	HistoryCount      int                `json:"history_count,omitempty"`
	CreatedAt         time.Time          `json:"created_at"`
}

func PopulateHomeReviews(db *gorm.DB, page []HomeReview) error {
	b := newReviewPublicBatch()
	for _, item := range page {
		b.add(item.UserID, nil)
		if item.Source == "v2" {
			b.counts[reviewPair{item.UserID, item.CanteenID}] = 0
		}
	}
	if err := b.load(db); err != nil {
		return err
	}
	for i := range page {
		item := &page[i]
		if user := b.users[item.UserID]; user != nil {
			item.UserName, item.UserAvatar, item.CreditScore = user.Nickname, user.Avatar, user.CreditScore
		}
		if item.Source == "v2" {
			item.HistoryCount = b.counts[reviewPair{item.UserID, item.CanteenID}]
		}
	}
	return nil
}
