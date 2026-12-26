package handlers

import (
	"errors"
	"log"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
)

type applicationReasonInput struct {
	Reason string `json:"reason" form:"reason"`
}

type reviewInput struct {
	Reason        string `json:"reason" form:"reason"`
	IsMalicious   bool   `json:"is_malicious" form:"is_malicious"`
	PenaltyPoints int    `json:"penalty_points" form:"penalty_points"`
}

func parseUintParam(c *gin.Context, name string) (uint, bool) {
	id, err := strconv.ParseUint(c.Param(name), 10, 64)
	if err != nil || id == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效的ID"})
		return 0, false
	}
	return uint(id), true
}

func currentUserID(c *gin.Context) (uint, bool) {
	raw, ok := c.Get("user_id")
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "请先登录", "code": "authentication_required"})
		return 0, false
	}
	id, ok := raw.(uint)
	if !ok || id == 0 {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "登录状态无效", "code": "authentication_required"})
		return 0, false
	}
	return id, true
}

func lockingClause() clause.Locking {
	return clause.Locking{Strength: "UPDATE"}
}

func (h *PostHandler) GetFeaturedList(c *gin.Context) {
	page, limit, offset := ParsePagination(c, 20, 50)

	query := h.db.Model(&models.Post{}).
		Where("status != ? AND is_featured = ?", models.PostStatusDeleted, true).
		Preload("Author").Preload("Images").Preload("Images.File").Scopes(withPostImageVariants)

	boardIDStr := c.Query("board")
	if boardIDStr != "" {
		boardID, err := strconv.Atoi(boardIDStr)
		if err == nil {
			query = query.Where("board_id = ?", boardID)
		}
	}

	var total int64
	query.Count(&total)

	var posts []models.Post
	now := time.Now()
	if err := applyPinnedOrder(query, now).
		Order("featured_at DESC NULLS LAST").
		Order("created_at DESC").
		Offset(offset).Limit(limit).Find(&posts).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取精华列表失败"})
		return
	}
	h.fillLikes(c, posts)
	_ = services.LoadTopicsForPosts(h.db, posts)
	if posts == nil {
		posts = []models.Post{}
	}
	c.JSON(http.StatusOK, gin.H{"posts": posts, "total": total, "page": page, "limit": limit})
}

func (h *PostHandler) CreateFeaturedApplication(c *gin.Context) {
	userID, ok := currentUserID(c)
	if !ok {
		return
	}
	postID, ok := parseUintParam(c, "id")
	if !ok {
		return
	}
	var input applicationReasonInput
	_ = c.ShouldBind(&input)
	input.Reason = strings.TrimSpace(input.Reason)
	if input.Reason == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "请填写申请理由"})
		return
	}

	var post models.Post
	if err := h.db.First(&post, postID).Error; err != nil || post.Status == models.PostStatusDeleted {
		c.JSON(http.StatusNotFound, gin.H{"error": "帖子不存在"})
		return
	}
	if post.IsFeatured {
		c.JSON(http.StatusBadRequest, gin.H{"error": "该帖子已经是精华"})
		return
	}
	if post.ContentKind == models.PostContentKindPoll {
		c.JSON(http.StatusBadRequest, gin.H{"code": "poll_featured_application_unsupported", "error": "投票暂不支持申请精华"})
		return
	}

	// 先明确查询是否已有待审核申请，再插入；不能把所有 INSERT 错误都当成“重复申请”。
	var existing models.FeaturedApplication
	existingErr := h.db.Where("post_id = ? AND status = ?", postID, "pending").First(&existing).Error
	switch {
	case existingErr == nil:
		c.JSON(http.StatusConflict, gin.H{"error": "该帖子已有待审核精华申请"})
		return
	case !errors.Is(existingErr, gorm.ErrRecordNotFound):
		log.Printf("[featured_application] 查询待审核申请失败 post_id=%d: %v", postID, existingErr)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "查询申请状态失败"})
		return
	}

	app := models.FeaturedApplication{
		PostID: post.ID, ApplicantID: userID, Reason: input.Reason, Status: "pending",
	}
	if err := h.db.Create(&app).Error; err != nil {
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23505" {
			// 并发申请被 partial unique index（一帖一条 pending）拦截，等价于已有待审核申请
			c.JSON(http.StatusConflict, gin.H{"error": "该帖子已有待审核精华申请"})
			return
		}
		log.Printf("[featured_application] 创建申请失败 post_id=%d user_id=%d: %v", postID, userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "提交精华申请失败，请稍后重试"})
		return
	}
	c.JSON(http.StatusCreated, app)
}

func (h *PostHandler) GetFeaturedApplicationStatus(c *gin.Context) {
	userID, ok := currentUserID(c)
	if !ok {
		return
	}
	postID, ok := parseUintParam(c, "id")
	if !ok {
		return
	}
	var app models.FeaturedApplication
	err := h.db.Where("post_id = ? AND status = ?", postID, "pending").First(&app).Error
	switch {
	case err == nil:
		c.JSON(http.StatusOK, gin.H{
			"has_pending":    true,
			"is_mine":        app.ApplicantID == userID,
			"source":         app.Source,
			"application_id": app.ID,
			"status":         "pending",
		})
	case errors.Is(err, gorm.ErrRecordNotFound):
		c.JSON(http.StatusOK, gin.H{"has_pending": false})
	default:
		log.Printf("[featured_application] 查询状态失败 post_id=%d: %v", postID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "查询申请状态失败"})
	}
}

func (h *PostHandler) GetMyFeaturedApplications(c *gin.Context) {
	userID, ok := currentUserID(c)
	if !ok {
		return
	}
	var apps []models.FeaturedApplication
	if err := h.db.Where("applicant_id = ?", userID).
		Preload("Post").Preload("Reviewer").
		Order("created_at DESC").Find(&apps).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取申请列表失败"})
		return
	}
	c.JSON(http.StatusOK, apps)
}

func (h *PostHandler) AdminGetFeaturedApplications(c *gin.Context) {
	status := strings.TrimSpace(c.DefaultQuery("status", "pending"))
	query := h.db.Model(&models.FeaturedApplication{}).
		Preload("Post").Preload("Post.Author").Preload("Applicant").Preload("Reviewer")
	if status != "" && status != "all" {
		query = query.Where("status = ?", status)
	}
	var apps []models.FeaturedApplication
	if err := query.Order("created_at DESC").Find(&apps).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取精华申请失败"})
		return
	}
	c.JSON(http.StatusOK, apps)
}

// 版块和首页共用一次结算；首次加精时未认证也记为已处理，取消后再加精不会补发。
func settleFeaturedCard(tx *gorm.DB, post models.Post) error {
	result := tx.Model(&models.Post{}).Where("id = ? AND featured_card_settled = ?", post.ID, false).
		UpdateColumn("featured_card_settled", true)
	if result.Error != nil || result.RowsAffected == 0 || post.AuthorID == 0 {
		return result.Error
	}
	var author models.User
	if err := tx.Select("id").Clauses(lockingClause()).First(&author, post.AuthorID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil
		}
		return err
	}
	now, err := shanghaiNow()
	if err != nil {
		return err
	}
	return services.RewardCommunityCard(tx, author.ID, now)
}

func (h *PostHandler) AdminApproveFeaturedApplication(c *gin.Context) {
	reviewerID, ok := currentUserID(c)
	if !ok {
		return
	}
	appID, ok := parseUintParam(c, "id")
	if !ok {
		return
	}
	var input reviewInput
	_ = c.ShouldBind(&input)
	now := time.Now()

	if err := h.db.Transaction(func(tx *gorm.DB) error {
		var app models.FeaturedApplication
		if err := tx.Clauses(lockingClause()).First(&app, appID).Error; err != nil {
			return err
		}
		if app.Status != "pending" {
			return gorm.ErrInvalidData
		}
		var post models.Post
		if err := tx.Clauses(lockingClause()).First(&post, app.PostID).Error; err != nil {
			return err
		}
		if post.Status == models.PostStatusDeleted || post.IsFeatured {
			return gorm.ErrInvalidData
		}
		if err := tx.Model(&app).Updates(map[string]interface{}{
			"status": "approved", "reviewer_id": reviewerID,
			"review_reason": strings.TrimSpace(input.Reason), "reviewed_at": &now,
		}).Error; err != nil {
			return err
		}
		if err := settleFeaturedCard(tx, post); err != nil {
			return err
		}
		return tx.Model(&post).Updates(map[string]interface{}{
			"is_featured": true, "featured_at": &now, "featured_by": reviewerID,
			"featured_reason": strings.TrimSpace(input.Reason),
		}).Error
	}); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "精华申请不可通过或已被处理"})
		return
	}

	var app models.FeaturedApplication
	h.db.First(&app, appID)
	var post models.Post
	h.db.First(&post, app.PostID)
	CreateFeaturedApplicationResultNotification(h.jpushAppKey, h.jpushMasterSecret, h.db, app.ApplicantID, post.ID, app.ID, "approved", post.Title, "", 0)

	c.JSON(http.StatusOK, gin.H{"message": "已通过精华申请"})
}

func (h *PostHandler) AdminRejectFeaturedApplication(c *gin.Context) {
	reviewerID, ok := currentUserID(c)
	if !ok {
		return
	}
	appID, ok := parseUintParam(c, "id")
	if !ok {
		return
	}
	var input reviewInput
	_ = c.ShouldBind(&input)
	if !input.IsMalicious {
		input.PenaltyPoints = 0
	} else if input.PenaltyPoints < 0 {
		input.PenaltyPoints = 0
	}
	now := time.Now()

	if err := h.db.Transaction(func(tx *gorm.DB) error {
		var app models.FeaturedApplication
		if err := tx.Clauses(lockingClause()).First(&app, appID).Error; err != nil {
			return err
		}
		if app.Status != "pending" {
			return gorm.ErrInvalidData
		}
		if err := tx.Model(&app).Updates(map[string]interface{}{
			"status": "rejected", "reviewer_id": reviewerID,
			"review_reason": strings.TrimSpace(input.Reason), "is_malicious": input.IsMalicious,
			"penalty_points": input.PenaltyPoints, "reviewed_at": &now,
		}).Error; err != nil {
			return err
		}
		if input.IsMalicious && input.PenaltyPoints > 0 {
			if err := tx.Model(&models.User{}).Where("id = ?", app.ApplicantID).
				UpdateColumn("credit_score", gorm.Expr("GREATEST(credit_score - ?, 0)", input.PenaltyPoints)).Error; err != nil {
				return err
			}
			return tx.Create(&models.ReputationLog{
				UserID: app.ApplicantID, OperatorID: reviewerID, Action: "featured_application_reject",
				Delta: -input.PenaltyPoints, Reason: strings.TrimSpace(input.Reason),
				RefType: "featured_application", RefID: app.ID,
			}).Error
		}
		return nil
	}); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "精华申请不可驳回或已被处理"})
		return
	}

	var app models.FeaturedApplication
	h.db.First(&app, appID)
	var post models.Post
	h.db.First(&post, app.PostID)
	CreateFeaturedApplicationResultNotification(h.jpushAppKey, h.jpushMasterSecret, h.db, app.ApplicantID, post.ID, app.ID, "rejected", post.Title, input.Reason, input.PenaltyPoints)

	c.JSON(http.StatusOK, gin.H{"message": "已驳回精华申请"})
}

func (h *PostHandler) AdminUnfeaturePost(c *gin.Context) {
	postID, ok := parseUintParam(c, "id")
	if !ok {
		return
	}
	if err := h.db.Model(&models.Post{}).Where("id = ?", postID).Updates(map[string]interface{}{
		"is_featured": false, "featured_at": nil, "featured_by": 0, "featured_reason": "",
	}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "取消精华失败"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"message": "已取消精华"})
}
