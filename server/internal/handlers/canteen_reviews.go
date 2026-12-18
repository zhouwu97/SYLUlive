package handlers

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"strings"

	canteenbiz "shenliyuan/internal/canteen"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

// CreateReview 创建一次新的到店评价。旧 /rate 接口继续保留给旧客户端。
// POST /api/canteens/:id/reviews
func (h *CanteenHandler) CreateReview(c *gin.Context) {
	cid, ok := parseCanteenID(c)
	if !ok {
		return
	}
	var input canteenbiz.ReviewInput
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "请求参数错误"})
		return
	}
	if !services.ValidateVisitScores(services.VisitScores{
		Taste: input.TasteScore, Value: input.ValueScore, Queue: input.QueueScore,
		Hygiene: input.HygieneScore, Service: input.ServiceScore,
	}) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "五个评分维度均需为1到5分"})
		return
	}
	if len([]rune(input.Comment)) > 500 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "评价文字不能超过500字"})
		return
	}
	userID, ok := requireAcademicConfig(c, h.db, "评价")
	if !ok {
		return
	}
	if muted, err := services.IsCanteenMuted(h.db, userID); err == nil && muted {
		c.JSON(http.StatusForbidden, gin.H{"code": "canteen_submission_muted", "error": "因已确认的食堂内容违规，暂时不能提交食堂评价或菜品投稿"})
		return
	}
	if !h.ensureVerifiedCanteen(c, cid) {
		return
	}
	if !h.ensureCanteenOperatingActive(c, cid) {
		return
	}
	cleanedImages, err := cleanReviewImages(input.Images)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	cleanedTags, err := cleanReviewTags(input.Tags)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	if len(input.Dishes) > canteenbiz.MaxReviewDishes || len(input.DishReviews) > canteenbiz.MaxReviewDishes || len(input.DishIDs) > canteenbiz.MaxReviewDishes || len(input.DishNames) > canteenbiz.MaxReviewDishes {
		c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_review_dish", "error": "每条评价最多选择3道菜品"})
		return
	}

	input.Images, input.Tags = cleanedImages, cleanedTags
	saved, err := canteenbiz.CreateReview(h.db, cid, userID, input)
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			c.JSON(http.StatusNotFound, gin.H{"error": "食堂不存在"})
			return
		}
		if errors.Is(err, canteenbiz.ErrCanteenOffline) {
			c.JSON(http.StatusConflict, gin.H{"code": "canteen_offline", "error": "该店当前已下架，暂不能发布新的评价"})
			return
		}
		if errors.Is(err, canteenbiz.ErrReviewDishInvalid) {
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_review_dish", "error": err.Error()})
			return
		}
		if errors.Is(err, canteenbiz.ErrReviewDishConflict) {
			c.JSON(http.StatusConflict, gin.H{"code": "review_dish_conflict", "error": err.Error()})
			return
		}
		if errors.Is(err, canteenbiz.ErrReviewDishPendingLimit) {
			c.JSON(http.StatusConflict, gin.H{"code": "dish_pending_limit", "error": err.Error()})
			return
		}
		if errors.Is(err, services.ErrInvalidImageFileReference) {
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_review_image", "error": err.Error()})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": "保存评价失败"})
		return
	}
	canteenDiscoveryCache.Invalidate()
	c.JSON(http.StatusCreated, gin.H{"message": "评价已保存", "review": saved})
}

// UpdateReview 修改自己最近的一次到店评价。
// PATCH /api/canteens/reviews/:reviewId
func (h *CanteenHandler) UpdateReview(c *gin.Context) {
	reviewID, err := strconv.ParseUint(c.Param("reviewId"), 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效评价ID"})
		return
	}
	var input canteenbiz.ReviewInput
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "请求参数错误"})
		return
	}
	if !services.ValidateVisitScores(services.VisitScores{Taste: input.TasteScore, Value: input.ValueScore, Queue: input.QueueScore, Hygiene: input.HygieneScore, Service: input.ServiceScore}) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "五个评分维度均需为1到5分"})
		return
	}
	userID, ok := requireAcademicConfig(c, h.db, "修改评价")
	if !ok {
		return
	}
	if muted, err := services.IsCanteenMuted(h.db, userID); err == nil && muted {
		c.JSON(http.StatusForbidden, gin.H{"code": "canteen_submission_muted", "error": "因已确认的食堂内容违规，暂时不能提交食堂评价或菜品投稿"})
		return
	}
	cleanedImages, err := cleanReviewImages(input.Images)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	if len(input.Dishes) > canteenbiz.MaxReviewDishes || len(input.DishReviews) > canteenbiz.MaxReviewDishes || len(input.DishIDs) > canteenbiz.MaxReviewDishes || len(input.DishNames) > canteenbiz.MaxReviewDishes {
		c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_review_dish", "error": "每条评价最多选择3道菜品"})
		return
	}
	cleanedTags, err := cleanReviewTags(input.Tags)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	input.Images, input.Tags = cleanedImages, cleanedTags
	review, err := canteenbiz.UpdateReview(h.db, uint(reviewID), userID, input)
	if err != nil {
		switch {
		case errors.Is(err, gorm.ErrRecordNotFound):
			c.JSON(http.StatusNotFound, gin.H{"error": "评价不存在"})
		case errors.Is(err, canteenbiz.ErrReviewForbidden):
			c.JSON(http.StatusForbidden, gin.H{"error": "只能修改自己的评价"})
		case errors.Is(err, canteenbiz.ErrReviewNotActive):
			c.JSON(http.StatusConflict, gin.H{"error": "该评价当前不可修改"})
		case errors.Is(err, canteenbiz.ErrCanteenOffline):
			respondCanteenOfflineReadonly(c)
		case errors.Is(err, canteenbiz.ErrReviewNotLatest):
			c.JSON(http.StatusConflict, gin.H{"code": "review_not_latest", "error": "只能修改最近一次评价，请刷新后重试"})
		case errors.Is(err, canteenbiz.ErrReviewDishConflict):
			c.JSON(http.StatusConflict, gin.H{"code": "review_dish_conflict", "error": err.Error()})
		case errors.Is(err, canteenbiz.ErrReviewDishPendingLimit):
			c.JSON(http.StatusConflict, gin.H{"code": "dish_pending_limit", "error": err.Error()})
		case errors.Is(err, canteenbiz.ErrReviewConflict):
			c.JSON(http.StatusConflict, gin.H{"code": "review_conflict", "error": "评价已在其他设备更新，请刷新后重试", "remote_updated_at": review.UpdatedAt})
		case errors.Is(err, canteenbiz.ErrReviewDishInvalid):
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_review_dish", "error": err.Error()})
		case errors.Is(err, services.ErrInvalidImageFileReference):
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_review_image", "error": err.Error()})
		default:
			c.JSON(http.StatusInternalServerError, gin.H{"error": "保存评价失败"})
		}
		return
	}
	canteenDiscoveryCache.Invalidate()
	c.JSON(http.StatusOK, gin.H{"message": "评价已保存", "review": review})
}

// DeleteReview 软删除用户自己的 V2 到店评价，并同步清理关联菜品评价与摘要。
// DELETE /api/canteens/reviews/:reviewId
func (h *CanteenHandler) DeleteReview(c *gin.Context) {
	reviewID, err := strconv.ParseUint(c.Param("reviewId"), 10, strconv.IntSize)
	if err != nil || reviewID == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效评价ID"})
		return
	}
	userID, ok := authenticatedUserID(c)
	if !ok {
		return
	}

	alreadyDeleted, err := canteenbiz.DeleteReview(h.db, uint(reviewID), userID)
	if err != nil {
		switch {
		case errors.Is(err, gorm.ErrRecordNotFound):
			c.JSON(http.StatusNotFound, gin.H{"error": "评价不存在"})
		case errors.Is(err, canteenbiz.ErrReviewForbidden):
			c.JSON(http.StatusForbidden, gin.H{"code": "review_forbidden", "error": "只能删除自己的评价"})
		case errors.Is(err, canteenbiz.ErrCanteenOffline):
			respondCanteenOfflineReadonly(c)
		case errors.Is(err, canteenbiz.ErrReviewNotActive):
			c.JSON(http.StatusConflict, gin.H{"code": "review_not_active", "error": "评价当前不可操作"})
		default:
			c.JSON(http.StatusInternalServerError, gin.H{"error": "删除评价失败"})
		}
		return
	}
	canteenDiscoveryCache.Invalidate()
	c.JSON(http.StatusOK, gin.H{"message": "评价已删除", "already_deleted": alreadyDeleted})
}

// DeleteLegacyRating 软删除旧版 /rate 评价。旧评价没有修改入口，但仍然必须允许用户管理和删除。
// DELETE /api/canteens/ratings/:ratingId
func (h *CanteenHandler) DeleteLegacyRating(c *gin.Context) {
	ratingID, err := strconv.ParseUint(c.Param("ratingId"), 10, strconv.IntSize)
	if err != nil || ratingID == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效评价ID"})
		return
	}
	userID, ok := authenticatedUserID(c)
	if !ok {
		return
	}

	alreadyDeleted, err := canteenbiz.DeleteLegacyRating(h.db, uint(ratingID), userID)
	if err != nil {
		switch {
		case errors.Is(err, gorm.ErrRecordNotFound):
			c.JSON(http.StatusNotFound, gin.H{"error": "评价不存在"})
		case errors.Is(err, canteenbiz.ErrReviewForbidden):
			c.JSON(http.StatusForbidden, gin.H{"code": "review_forbidden", "error": "只能删除自己的评价"})
		case errors.Is(err, canteenbiz.ErrCanteenOffline):
			respondCanteenOfflineReadonly(c)
		case errors.Is(err, canteenbiz.ErrReviewNotActive):
			c.JSON(http.StatusConflict, gin.H{"code": "review_not_active", "error": "评价当前不可操作"})
		default:
			c.JSON(http.StatusInternalServerError, gin.H{"error": "删除评价失败"})
		}
		return
	}
	canteenDiscoveryCache.Invalidate()
	c.JSON(http.StatusOK, gin.H{"message": "评价已删除", "already_deleted": alreadyDeleted})
}

// VoteReview 给 V2 到店评价投有用/无用票，协议与旧评价保持一致。
// PUT /api/canteens/reviews/:reviewId/vote
func (h *CanteenHandler) VoteReview(c *gin.Context) {
	userID, ok := c.Get("user_id")
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "请先登录后操作"})
		return
	}
	uid, valid := userID.(uint)
	if !valid || uid == 0 {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "登录状态无效"})
		return
	}
	reviewID, err := strconv.ParseUint(c.Param("reviewId"), 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效评价ID"})
		return
	}
	var input struct {
		Vote string `json:"vote" binding:"required"`
	}
	if err := c.ShouldBindJSON(&input); err != nil || (input.Vote != "up" && input.Vote != "down" && input.Vote != "none") {
		c.JSON(http.StatusBadRequest, gin.H{"error": "投票类型不合法"})
		return
	}

	updated, myVote, err := canteenbiz.VoteReview(h.db, uint(reviewID), uid, input.Vote)
	if err != nil {
		switch {
		case errors.Is(err, gorm.ErrRecordNotFound):
			c.JSON(http.StatusNotFound, gin.H{"error": "评价不存在"})
		case errors.Is(err, canteenbiz.ErrReviewNotActive):
			c.JSON(http.StatusConflict, gin.H{"error": "评价当前不可投票"})
		case errors.Is(err, canteenbiz.ErrCanteenOffline):
			respondCanteenOfflineReadonly(c)
		case errors.Is(err, canteenbiz.ErrVoteOwnRating):
			c.JSON(http.StatusBadRequest, gin.H{"error": "不能给自己的评价投票"})
		default:
			c.JSON(http.StatusInternalServerError, gin.H{"error": "投票失败"})
		}
		return
	}
	var voteValue interface{}
	if myVote != "" {
		voteValue = myVote
	}
	c.JSON(http.StatusOK, gin.H{"message": "操作成功", "review_id": updated.ID, "helpful_count": updated.HelpfulCount, "unhelpful_count": updated.UnhelpfulCount, "my_vote": voteValue})
}

// GetReviews 默认每位用户只展示最近一次，history=1 时返回该店所有有效事件。
// GET /api/canteens/:id/reviews
func (h *CanteenHandler) GetReviews(c *gin.Context) {
	cid, ok := parseCanteenID(c)
	if !ok {
		return
	}
	if !h.ensureVerifiedCanteen(c, cid) {
		return
	}
	sortBy := strings.ToLower(strings.TrimSpace(c.DefaultQuery("sort", "latest")))
	if sortBy != "latest" && sortBy != "best" {
		c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_review_sort", "error": "评价排序不合法"})
		return
	}
	filter := strings.ToLower(strings.TrimSpace(c.DefaultQuery("filter", "all")))
	if !isReviewFilter(filter) {
		c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_review_filter", "error": "评价筛选不合法"})
		return
	}
	history := c.Query("history") == "1"
	var cursor *canteenbiz.ReviewCursor
	if rawCursor := strings.TrimSpace(c.Query("cursor")); rawCursor != "" {
		decoded, err := decodeReviewCursor(rawCursor)
		if err != nil || decoded.Sort != sortBy || decoded.Filter != filter || decoded.History != history {
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_review_cursor", "error": "评价分页游标无效或已改变筛选条件"})
			return
		}
		cursor = &decoded
	}
	limit := 50
	if parsed, err := strconv.Atoi(c.DefaultQuery("limit", "50")); err == nil && parsed > 0 {
		if parsed > 100 {
			parsed = 100
		}
		limit = parsed
	}
	uid := c.GetUint("user_id")
	events, hasMore, err := canteenbiz.Reviews(h.db, cid, uid, sortBy, filter, history, cursor, limit)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取评价失败"})
		return
	}
	response := gin.H{"items": events, "count": len(events)}
	if hasMore && len(events) > 0 {
		response["next_cursor"] = encodeReviewCursor(canteenbiz.ReviewCursor{
			Sort: sortBy, Filter: filter, History: history,
			Overall:   events[len(events)-1].OverallScore,
			CreatedAt: events[len(events)-1].CreatedAt, ID: events[len(events)-1].ID,
		})
	}
	c.JSON(http.StatusOK, response)
}

func isReviewFilter(filter string) bool {
	switch filter {
	case "all", "with_image", "high", "low":
		return true
	default:
		return false
	}
}

func encodeReviewCursor(cursor canteenbiz.ReviewCursor) string {
	payload, _ := json.Marshal(cursor)
	return base64.RawURLEncoding.EncodeToString(payload)
}

func decodeReviewCursor(raw string) (canteenbiz.ReviewCursor, error) {
	var cursor canteenbiz.ReviewCursor
	payload, err := base64.RawURLEncoding.DecodeString(raw)
	if err != nil {
		return cursor, err
	}
	err = json.Unmarshal(payload, &cursor)
	if err == nil && (cursor.Sort == "" || cursor.Filter == "" || cursor.CreatedAt.IsZero() || cursor.ID == 0) {
		err = errors.New("incomplete review cursor")
	}
	return cursor, err
}

// GetReviewEditContext 返回单条评价的权威编辑上下文。所有客户端编辑入口都应先读取此接口，
// 不允许从评价列表的裁剪字段拼装保存请求。
// GET /api/canteens/reviews/:reviewId/edit-context
func (h *CanteenHandler) GetReviewEditContext(c *gin.Context) {
	reviewID, err := strconv.ParseUint(c.Param("reviewId"), 10, strconv.IntSize)
	if err != nil || reviewID == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效评价ID"})
		return
	}
	userID, ok := authenticatedUserID(c)
	if !ok {
		return
	}
	payload, err := canteenbiz.EditContext(h.db, uint(reviewID), userID)
	if errors.Is(err, gorm.ErrRecordNotFound) {
		c.JSON(http.StatusNotFound, gin.H{"error": "评价不存在"})
		return
	}
	if errors.Is(err, canteenbiz.ErrReviewNotActive) {
		c.JSON(http.StatusConflict, gin.H{"code": "review_not_active", "error": "该评价当前不可编辑"})
		return
	}
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取评价编辑上下文失败"})
		return
	}
	if payload == nil {
		c.JSON(http.StatusConflict, gin.H{"code": "review_not_latest", "error": "只能编辑最近一次评价，请刷新后重试"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"review": payload})
}

// GetReviewHistory 获取某个用户在某店的历史到店评价。
// GET /api/canteens/:id/reviews/history/:userId
func (h *CanteenHandler) GetReviewHistory(c *gin.Context) {
	cid, ok := parseCanteenID(c)
	if !ok {
		return
	}
	if !h.ensureVerifiedCanteen(c, cid) {
		return
	}
	userID, err := strconv.ParseUint(c.Param("userId"), 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效用户ID"})
		return
	}
	// 视图者身份必须先确定：该 handler 挂在可选鉴权的公开路由上，匿名用户也能
	// 读到任意用户的历史评价，权限字段若不按视图者判定，就会给访客显示
	// 自己无权执行的删除/编辑入口。
	viewerID := uint(0)
	if rawViewerID, exists := c.Get("user_id"); exists {
		viewerID, _ = rawViewerID.(uint)
	}
	events, err := canteenbiz.ReviewHistory(h.db, cid, uint(userID), viewerID)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取评价历史失败"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"items": events, "count": len(events)})
}

// GetMyCanteenReviews 返回当前登录用户发布过的全部食堂评价，兼容 V2 与仅存在于旧表的评价。
// GET /api/user/canteen-reviews?limit=20&cursor=...
func (h *CanteenHandler) GetMyCanteenReviews(c *gin.Context) {
	userID, ok := authenticatedUserID(c)
	if !ok {
		return
	}
	limit := 20
	if raw := strings.TrimSpace(c.Query("limit")); raw != "" {
		if parsed, err := strconv.Atoi(raw); err == nil && parsed > 0 {
			limit = parsed
		}
	}
	if limit > 50 {
		limit = 50
	}

	var cursor *canteenbiz.MyReviewCursor
	if raw := strings.TrimSpace(c.Query("cursor")); raw != "" {
		decoded, err := decodeMyCanteenReviewCursor(raw)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_review_cursor", "error": "评价分页游标无效"})
			return
		}
		cursor = &decoded
	}

	items, hasMore, err := canteenbiz.MyReviews(h.db, userID, cursor, limit)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取我的食堂评价失败"})
		return
	}
	response := gin.H{"items": make([]map[string]interface{}, 0, len(items)), "count": len(items), "has_more": hasMore}
	for _, item := range items {
		response["items"] = append(response["items"].([]map[string]interface{}), item.Payload)
	}
	if hasMore && len(items) > 0 {
		response["next_cursor"] = encodeMyCanteenReviewCursor(canteenbiz.MyReviewCursor{
			CreatedAt: items[len(items)-1].CreatedAt,
			ID:        items[len(items)-1].ID,
		})
	}
	c.JSON(http.StatusOK, response)
}

// GetMyCanteenContributions 返回用户提交且仍然有效的菜品与实拍，
// 让投稿不会在评价发布后失去追踪入口。
// 评价被删除后归档的实拍、只剩孤立菜品的记录不再返回，避免已删除内容继续显示。
// GET /api/user/canteen-contributions
func (h *CanteenHandler) GetMyCanteenContributions(c *gin.Context) {
	userID, ok := authenticatedUserID(c)
	if !ok {
		return
	}
	items, err := canteenbiz.Contributions(h.db, userID)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取食堂贡献失败"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"items": items})
}

func encodeMyCanteenReviewCursor(cursor canteenbiz.MyReviewCursor) string {
	payload, _ := json.Marshal(cursor)
	return base64.RawURLEncoding.EncodeToString(payload)
}

func decodeMyCanteenReviewCursor(raw string) (canteenbiz.MyReviewCursor, error) {
	var cursor canteenbiz.MyReviewCursor
	payload, err := base64.RawURLEncoding.DecodeString(raw)
	if err != nil {
		return cursor, err
	}
	if err := json.Unmarshal(payload, &cursor); err != nil {
		return cursor, err
	}
	if cursor.CreatedAt.IsZero() || cursor.ID == 0 {
		return cursor, errors.New("incomplete my canteen review cursor")
	}
	return cursor, nil
}

// GetDishSuggestions 返回精确/别名/模糊候选。模糊候选永远只提示，不自动合并。
// GET /api/canteens/:id/dish-suggestions?q=...
func (h *CanteenHandler) GetDishSuggestions(c *gin.Context) {
	cid, ok := parseCanteenID(c)
	if !ok {
		return
	}
	if !h.ensureVerifiedCanteen(c, cid) {
		return
	}
	results, err := canteenbiz.DishSuggestions(h.db, cid, c.Query("q"))
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取菜品候选失败"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"items": results})
}

// CreateDishReview 创建独立菜品评价。
// POST /api/canteens/dishes/:dishId/reviews
func (h *CanteenHandler) CreateDishReview(c *gin.Context) {
	dishID, err := strconv.ParseUint(c.Param("dishId"), 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效菜品ID"})
		return
	}
	var input canteenbiz.DishReviewInput
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "请求参数错误"})
		return
	}
	if !services.ValidateDishScores(services.DishScores{Taste: input.TasteScore, Value: input.ValueScore, Portion: input.PortionScore}) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "菜品评分均需为1到5分"})
		return
	}
	userID, ok := requireAcademicConfig(c, h.db, "评价菜品")
	if !ok {
		return
	}
	if muted, err := services.IsCanteenMuted(h.db, userID); err == nil && muted {
		c.JSON(http.StatusForbidden, gin.H{"code": "canteen_submission_muted", "error": "因已确认的食堂内容违规，暂时不能提交食堂评价或菜品投稿"})
		return
	}
	dish, err := canteenbiz.ActiveDish(h.db, uint(dishID))
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "菜品不存在"})
		return
	}
	if !h.ensureCanteenOperatingActive(c, dish.CanteenID) {
		return
	}
	event, err := canteenbiz.CreateDishReview(h.db, dish, userID, input)
	if err != nil {
		switch {
		case errors.Is(err, gorm.ErrRecordNotFound):
			c.JSON(http.StatusNotFound, gin.H{"error": "菜品不存在"})
		case errors.Is(err, canteenbiz.ErrDishReviewEventForbidden):
			c.JSON(http.StatusForbidden, gin.H{"code": "review_event_forbidden", "error": "只能关联自己的到店评价"})
		case errors.Is(err, canteenbiz.ErrDishReviewEventInvalid):
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_canteen_review_event", "error": "到店评价不存在、已隐藏或不属于该食堂"})
		case errors.Is(err, canteenbiz.ErrDishReviewEventDishLimit):
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_review_dish", "error": "每条评价最多选择3道菜品"})
		case errors.Is(err, canteenbiz.ErrCanteenOffline):
			c.JSON(http.StatusConflict, gin.H{"code": "canteen_offline", "error": "该店当前已下架，暂不能发布新的评价"})
		default:
			c.JSON(http.StatusInternalServerError, gin.H{"error": "保存菜品评价失败"})
		}
		return
	}
	canteenDiscoveryCache.Invalidate()
	c.JSON(http.StatusCreated, gin.H{"message": "菜品评价已保存", "review": event})
}

// GetDishReviews 获取菜品评价，默认按用户去重展示最近一条。
// 菜品详情的评论正文以主到店评价为准；菜品三维评分只是可选扩展，不能
// 因为没有 CanteenDishReviewEvent 就把主评价评论过滤掉。
func (h *CanteenHandler) GetDishReviews(c *gin.Context) {
	dishID, err := strconv.ParseUint(c.Param("dishId"), 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效菜品ID"})
		return
	}
	var limit, offset int
	if rawLimit := strings.TrimSpace(c.Query("limit")); rawLimit != "" {
		parsedLimit, limitErr := strconv.Atoi(rawLimit)
		parsedOffset, offsetErr := strconv.Atoi(c.DefaultQuery("offset", "0"))
		if limitErr != nil || parsedLimit < 1 || parsedLimit > 50 || offsetErr != nil || parsedOffset < 0 {
			c.JSON(http.StatusBadRequest, gin.H{"error": "分页参数无效"})
			return
		}
		limit, offset = parsedLimit, parsedOffset
	}
	response, total, err := canteenbiz.DishReviews(h.db, uint(dishID), c.Query("history") == "1", offset, limit)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取菜品评价失败"})
		return
	}
	body := gin.H{"items": response, "count": len(response), "total": total}
	if limit > 0 {
		body["has_more"] = offset+len(response) < total
	}
	c.JSON(http.StatusOK, body)
}

func authenticatedUserID(c *gin.Context) (uint, bool) {
	value, exists := c.Get("user_id")
	userID, valid := value.(uint)
	if !exists || !valid || userID == 0 {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "请先登录后操作", "code": "authentication_required"})
		return 0, false
	}
	return userID, true
}

func parseCanteenID(c *gin.Context) (uint, bool) {
	id, err := strconv.ParseUint(c.Param("id"), 10, strconv.IntSize)
	if err != nil || id == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效ID"})
		return 0, false
	}
	return uint(id), true
}

func requireAcademicConfig(c *gin.Context, db *gorm.DB, action string) (uint, bool) {
	value, exists := c.Get("user_id")
	userID, valid := value.(uint)
	if !exists || !valid || userID == 0 {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "请先登录后" + action, "code": "authentication_required"})
		return 0, false
	}
	configured, err := models.HasAcademicConfig(db, userID)
	if err != nil {
		c.JSON(http.StatusServiceUnavailable, gin.H{"error": "教务配置暂时无法读取，请重试"})
		return 0, false
	}
	if !configured {
		c.JSON(http.StatusForbidden, gin.H{"error": "请先登记教务配置后" + action, "code": "edu_binding_required"})
		return 0, false
	}
	return userID, true
}

func (h *CanteenHandler) ensureVerifiedCanteen(c *gin.Context, id uint) bool {
	if _, err := canteenbiz.VerifiedCanteen(h.db, id); err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "食堂不存在"})
		return false
	}
	return true
}

func cleanReviewImages(images []string) ([]string, error) {
	if len(images) > 3 {
		return nil, errors.New("最多只能上传3张评价图片")
	}
	cleaned := make([]string, 0, len(images))
	for _, image := range images {
		image = strings.TrimSpace(image)
		if image == "" {
			continue
		}
		if len([]rune(image)) > 500 {
			return nil, errors.New("图片路径长度过长")
		}
		cleaned = append(cleaned, image)
	}
	return cleaned, nil
}

func cleanReviewTags(tags []string) ([]string, error) {
	if len(tags) > 6 {
		return nil, errors.New("最多选择6个体验标签")
	}
	cleaned := make([]string, 0, len(tags))
	seen := map[string]bool{}
	for _, tag := range tags {
		tag = strings.TrimSpace(tag)
		if tag == "" || seen[tag] {
			continue
		}
		if _, ok := validCanteenTags[tag]; !ok {
			return nil, errors.New("评价标签不合法")
		}
		seen[tag] = true
		cleaned = append(cleaned, tag)
	}
	return cleaned, nil
}
