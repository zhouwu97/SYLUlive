package handlers

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	canteenbiz "shenliyuan/internal/canteen"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

var errReportAlreadyHandled = errors.New("report already handled")

type reportGovernanceReasonError struct {
	code    string
	message string
}

func (e *reportGovernanceReasonError) Error() string { return e.message }

var canteenGovernanceReasonCodes = map[string]map[string]struct{}{
	"canteen_review": {
		"fabricated": {}, "false": {}, "unrelated": {}, "unrelated_content": {},
		"spam": {}, "abuse": {}, "harassment": {}, "malicious": {}, "malicious_repeat": {},
	},
	"canteen_rating": {
		"fabricated": {}, "false": {}, "unrelated": {}, "unrelated_content": {},
		"spam": {}, "abuse": {}, "harassment": {}, "malicious": {}, "malicious_repeat": {},
	},
	"canteen_dish_review": {
		"fabricated": {}, "false": {}, "unrelated": {}, "unrelated_content": {}, "fake_dish": {},
		"spam": {}, "abuse": {}, "harassment": {}, "malicious": {}, "malicious_repeat": {},
	},
	"canteen_dish_photo": {
		"unrelated_photo": {}, "stolen_photo": {}, "spam": {}, "abuse": {},
		"harassment": {}, "malicious": {}, "malicious_repeat": {},
	},
}

func isCanteenGovernanceTarget(targetType string) bool {
	_, ok := canteenGovernanceReasonCodes[targetType]
	return ok
}

func isValidCanteenGovernanceReason(targetType, reasonCode string) bool {
	allowed, ok := canteenGovernanceReasonCodes[targetType]
	if !ok {
		return true
	}
	_, ok = allowed[strings.ToLower(strings.TrimSpace(reasonCode))]
	return ok
}

// ReportHandler 举报处理器
type ReportHandler struct {
	db *gorm.DB
}

// NewReportHandler 创建举报处理器
func NewReportHandler(db *gorm.DB) *ReportHandler {
	return &ReportHandler{db: db}
}

// CreateReportInput 创建举报输入
type CreateReportInput struct {
	TargetType string `json:"target_type" binding:"required"` // post/reply/teacher_rating/major_rating/canteen_review/canteen_rating/canteen_dish_review/canteen_dish_photo/theme
	TargetID   uint   `json:"target_id"`
	TargetKey  string `json:"target_key"`
	ReasonCode string `json:"reason_code"`
	Reason     string `json:"reason" binding:"required"`
}

func (in *CreateReportInput) UnmarshalJSON(data []byte) error {
	var raw struct {
		TargetType string          `json:"target_type"`
		TargetID   json.RawMessage `json:"target_id"`
		TargetKey  string          `json:"target_key"`
		ReasonCode string          `json:"reason_code"`
		Reason     string          `json:"reason"`
	}
	if err := json.Unmarshal(data, &raw); err != nil {
		return err
	}
	in.TargetType = raw.TargetType
	in.TargetKey = strings.TrimSpace(raw.TargetKey)
	in.ReasonCode = raw.ReasonCode
	in.Reason = raw.Reason
	if len(raw.TargetID) > 0 && string(raw.TargetID) != "null" {
		var numID uint
		if err := json.Unmarshal(raw.TargetID, &numID); err == nil {
			in.TargetID = numID
		} else {
			var strID string
			if err := json.Unmarshal(raw.TargetID, &strID); err == nil {
				in.TargetKey = strings.TrimSpace(strID)
			} else {
				return err
			}
		}
	}
	return nil
}

type reportCreateError struct {
	status  int
	code    string
	message string
}

func (e *reportCreateError) Error() string { return e.message }

// Create 创建举报
func (h *ReportHandler) Create(c *gin.Context) {
	userID := c.GetUint("user_id")

	var input CreateReportInput
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	report, err := createReport(h.db, userID, input)
	if err != nil {
		writeReportCreateError(c, err)
		return
	}
	c.JSON(http.StatusCreated, report)
}

// createReport 是统一举报写入逻辑，供新接口和旧兼容接口共同使用。
// 兼容接口只负责解析 HTTP 输入，不直接调用另一个 Gin Handler。
func createReport(db *gorm.DB, userID uint, input CreateReportInput) (models.Report, error) {
	if input.TargetType != "post" && input.TargetType != "reply" && input.TargetType != "teacher_rating" && input.TargetType != "major_rating" && input.TargetType != "canteen_review" && input.TargetType != "canteen_rating" && input.TargetType != "canteen_dish_review" && input.TargetType != "canteen_dish_photo" && input.TargetType != "theme" {
		return models.Report{}, &reportCreateError{status: http.StatusBadRequest, code: "invalid_target_type", message: "不支持的 target_type"}
	}
	if input.TargetType == "theme" {
		input.TargetKey = strings.ToLower(strings.TrimSpace(input.TargetKey))
		if input.TargetKey == "" {
			return models.Report{}, &reportCreateError{status: http.StatusBadRequest, code: "invalid_target_id", message: "缺少主题 ID"}
		}
		input.TargetID = 0
	} else {
		input.TargetKey = ""
		if input.TargetID == 0 {
			return models.Report{}, &reportCreateError{status: http.StatusBadRequest, code: "invalid_target_id", message: "缺少 target_id"}
		}
	}
	if reasonLength := len([]rune(strings.TrimSpace(input.Reason))); reasonLength < 2 || reasonLength > 500 {
		return models.Report{}, &reportCreateError{status: http.StatusBadRequest, code: "invalid_report_reason", message: "举报理由长度需在 2 到 500 个字符之间"}
	}
	var targetOwner uint
	var snapshot string

	switch input.TargetType {
	case "post":
		var post models.Post
		if err := db.Preload("Images").First(&post, input.TargetID).Error; err != nil || post.Status == models.PostStatusDeleted {
			return models.Report{}, &reportCreateError{status: http.StatusNotFound, code: "target_not_found", message: "帖子不存在或已删除"}
		}
		targetOwner = post.AuthorID
		imageFileIDs := make([]uint, 0, len(post.Images))
		for _, image := range post.Images {
			imageFileIDs = append(imageFileIDs, image.FileID)
		}
		payload, err := json.Marshal(gin.H{
			"title": post.Title, "content": post.Content, "image_file_ids": imageFileIDs,
			"original_status": post.Status, "created_at": post.CreatedAt,
		})
		if err != nil {
			return models.Report{}, err
		}
		snapshot = string(payload)
	case "reply":
		var reply models.Reply
		if err := db.Preload("Images").Select("id", "post_id", "author_id", "status", "content", "created_at").First(&reply, input.TargetID).Error; err != nil || reply.Status != models.ReplyStatusNormal {
			return models.Report{}, &reportCreateError{status: http.StatusNotFound, code: "target_not_found", message: "回复不存在或已删除"}
		}
		targetOwner = reply.AuthorID
		imageFileIDs := make([]uint, 0, len(reply.Images))
		for _, image := range reply.Images {
			imageFileIDs = append(imageFileIDs, image.FileID)
		}
		// post_id 让管理端举报处理页能直接跳转到回复所在的帖子详情。
		payload, err := json.Marshal(gin.H{"content": reply.Content, "post_id": reply.PostID, "image_file_ids": imageFileIDs, "original_status": reply.Status, "created_at": reply.CreatedAt})
		if err != nil {
			return models.Report{}, err
		}
		snapshot = string(payload)
	case "teacher_rating":
		var tr models.TeacherRating
		if err := db.First(&tr, input.TargetID).Error; err != nil || tr.Status != "normal" || tr.DeletedAt.Valid {
			return models.Report{}, &reportCreateError{status: http.StatusNotFound, code: "target_not_found", message: "评价不存在或已删除"}
		}
		targetOwner = tr.UserID
		payload, err := json.Marshal(gin.H{"star": tr.Star, "comment": tr.Comment})
		if err != nil {
			return models.Report{}, err
		}
		snapshot = string(payload)
	case "major_rating":
		var mr models.MajorRating
		if err := db.First(&mr, input.TargetID).Error; err != nil || mr.Status != "normal" || mr.DeletedAt.Valid {
			return models.Report{}, &reportCreateError{status: http.StatusNotFound, code: "target_not_found", message: "评价不存在或已删除"}
		}
		targetOwner = mr.UserID
		payload, err := json.Marshal(gin.H{"star": mr.Star, "comment": mr.Comment})
		if err != nil {
			return models.Report{}, err
		}
		snapshot = string(payload)
	case "canteen_review":
		var review models.CanteenReviewEvent
		if err := db.Where("id = ? AND status = ?", input.TargetID, models.ReviewEventStatusActive).First(&review).Error; err != nil {
			return models.Report{}, &reportCreateError{status: http.StatusNotFound, code: "target_not_found", message: "食堂评价不存在或已隐藏"}
		}
		targetOwner = review.UserID
		payload, err := json.Marshal(gin.H{"overall_score": review.OverallScore, "comment": review.Comment, "canteen_id": review.CanteenID})
		if err != nil {
			return models.Report{}, err
		}
		snapshot = string(payload)
	case "canteen_rating":
		var rating models.CanteenRating
		if err := db.Where("id = ? AND (status = ? OR status IS NULL OR status = '')", input.TargetID, models.ReviewEventStatusActive).First(&rating).Error; err != nil {
			return models.Report{}, &reportCreateError{status: http.StatusNotFound, code: "target_not_found", message: "历史评价不存在或已隐藏"}
		}
		targetOwner = rating.UserID
		payload, err := json.Marshal(gin.H{"star": rating.Star, "comment": rating.Comment, "canteen_id": rating.CanteenID})
		if err != nil {
			return models.Report{}, err
		}
		snapshot = string(payload)
	case "canteen_dish_review":
		var review models.CanteenDishReviewEvent
		if err := db.Where("id = ? AND status = ?", input.TargetID, models.ReviewEventStatusActive).First(&review).Error; err != nil {
			return models.Report{}, &reportCreateError{status: http.StatusNotFound, code: "target_not_found", message: "菜品评价不存在或已隐藏"}
		}
		targetOwner = review.UserID
		payload, err := json.Marshal(gin.H{"dish_id": review.DishID, "overall_score": review.OverallScore, "comment": review.Comment})
		if err != nil {
			return models.Report{}, err
		}
		snapshot = string(payload)
	case "canteen_dish_photo":
		var photo models.CanteenDishPhoto
		if err := db.Where("id = ? AND status IN ?", input.TargetID, []string{models.DishPhotoStatusPending, models.DishPhotoStatusApproved}).First(&photo).Error; err != nil {
			return models.Report{}, &reportCreateError{status: http.StatusNotFound, code: "target_not_found", message: "菜品实拍不存在或已下架"}
		}
		targetOwner = photo.UserID
		payload, err := json.Marshal(gin.H{"dish_id": photo.DishID, "file_id": photo.FileID})
		if err != nil {
			return models.Report{}, err
		}
		snapshot = string(payload)
	case "theme":
		var pack models.ThemePack
		if err := db.Where("family_id = ? AND status = ?", input.TargetKey, models.ThemeStatusApproved).First(&pack).Error; err != nil {
			return models.Report{}, &reportCreateError{status: http.StatusNotFound, code: "target_not_found", message: "主题不存在或已下架"}
		}
		var root models.ThemePack
		if err := db.Select("id", "status").First(&root, "id = ?", input.TargetKey).Error; err != nil || root.Status == models.ThemeStatusRemoved || root.Status == models.ThemeStatusWithdrawn {
			return models.Report{}, &reportCreateError{status: http.StatusNotFound, code: "target_not_found", message: "主题不存在或已下架"}
		}
		targetOwner = pack.AuthorUserID
		payload, err := json.Marshal(gin.H{
			"family_id": pack.FamilyID,
			"version":   pack.Version,
			"name":      pack.Name,
		})
		if err != nil {
			return models.Report{}, err
		}
		snapshot = string(payload)
	}
	if targetOwner == userID {
		return models.Report{}, &reportCreateError{status: http.StatusBadRequest, code: "self_report_forbidden", message: "不能举报自己的内容"}
	}
	var existing models.Report
	if err := db.Where("reporter_id = ? AND target_type = ? AND target_id = ? AND target_key = ? AND status = ?", userID, input.TargetType, input.TargetID, input.TargetKey, models.ReportStatusPending).First(&existing).Error; err == nil {
		return models.Report{}, &reportCreateError{status: http.StatusConflict, code: "report_already_pending", message: "请勿重复举报"}
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return models.Report{}, err
	}

	report := models.Report{
		ReporterID:     userID,
		TargetType:     input.TargetType,
		TargetID:       input.TargetID,
		TargetKey:      input.TargetKey,
		ReasonCode:     input.ReasonCode,
		Reason:         input.Reason,
		TargetAuthorID: &targetOwner,
		TargetSnapshot: snapshot,
		Status:         models.ReportStatusPending,
	}

	if err := db.Create(&report).Error; err != nil {
		if strings.Contains(strings.ToLower(err.Error()), "uq_pending_report_target") {
			return models.Report{}, &reportCreateError{status: http.StatusConflict, code: "report_already_pending", message: "请勿重复举报"}
		}
		return models.Report{}, err
	}
	return report, nil
}

func writeReportCreateError(c *gin.Context, err error) {
	var createErr *reportCreateError
	if errors.As(err, &createErr) {
		c.JSON(createErr.status, gin.H{"code": createErr.code, "error": createErr.message})
		return
	}
	c.JSON(http.StatusInternalServerError, gin.H{"code": "report_create_failed", "error": "创建举报失败"})
}

// GetList 获取举报列表（仅管理员）
func (h *ReportHandler) GetList(c *gin.Context) {
	status := c.Query("status")

	query := h.db.Model(&models.Report{}).Preload("Reporter").Preload("Handler")
	if status != "" {
		query = query.Where("status = ?", status)
	}
	query.Order("created_at DESC")

	var reports []models.Report
	if err := query.Find(&reports).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取举报列表失败"})
		return
	}

	c.JSON(http.StatusOK, reports)
}

// HandleReportInput 处理举报输入
type HandleReportInput struct {
	Status              string `json:"status" binding:"required"` // handled/ignored
	Action              string `json:"action"`                    // warn/moderated_hidden/delete
	Result              string `json:"result"`
	DeleteReason        string `json:"delete_reason"`
	ConfirmedReasonCode string `json:"confirmed_reason_code"`
}

// Handle 处理举报
func (h *ReportHandler) Handle(c *gin.Context) {
	userID, _ := c.Get("user_id")
	reportIDStr := c.Param("id")
	reportID, err := strconv.ParseUint(reportIDStr, 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效的举报ID"})
		return
	}

	var input HandleReportInput
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	if input.Status != string(models.ReportStatusHandled) && input.Status != string(models.ReportStatusIgnored) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "status 仅支持 handled 或 ignored"})
		return
	}
	input.DeleteReason = strings.TrimSpace(input.DeleteReason)
	input.Action = strings.ToLower(strings.TrimSpace(input.Action))
	if input.Status == string(models.ReportStatusHandled) && input.Action == "" {
		// 兼容旧管理员端：确认违规默认进入可整改的治理隐藏，而不是把帖子误当成作者删除。
		input.Action = models.ReportActionModeratedHidden
	}
	if input.Action != "" && input.Action != models.ReportActionWarn && input.Action != models.ReportActionModeratedHidden && input.Action != models.ReportActionDelete {
		c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_governance_action", "error": "action 仅支持 warn、moderated_hidden 或 delete"})
		return
	}
	input.ConfirmedReasonCode = strings.ToLower(strings.TrimSpace(input.ConfirmedReasonCode))
	if input.Status == string(models.ReportStatusHandled) && input.DeleteReason == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":  "governance_reason_required",
			"error": "确认违规并治理必须填写治理原因",
		})
		return
	}
	if input.Status == string(models.ReportStatusIgnored) {
		input.DeleteReason = ""
		input.ConfirmedReasonCode = ""
		input.Action = ""
	}
	var report models.Report
	var governedUserID uint
	var governedPostID uint
	err = h.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&report, reportID).Error; err != nil {
			return err
		}
		if report.Status != models.ReportStatusPending {
			return errReportAlreadyHandled
		}
		if input.Status == string(models.ReportStatusHandled) &&
			isCanteenGovernanceTarget(report.TargetType) &&
			!isValidCanteenGovernanceReason(report.TargetType, input.ConfirmedReasonCode) {
			return &reportGovernanceReasonError{code: "confirmed_reason_code_required", message: "食堂内容确认治理必须选择有效的确认原因"}
		}
		now := time.Now()
		report.Status = models.ReportStatus(input.Status)
		report.HandlerID = new(uint)
		*report.HandlerID = userID.(uint)
		report.Result, report.DeleteReason, report.Action, report.HandledAt = input.Result, input.DeleteReason, input.Action, &now
		if err := tx.Save(&report).Error; err != nil {
			return err
		}

		if input.Status == string(models.ReportStatusHandled) {
			var targetUserID uint
			switch report.TargetType {
			case "post":
				var post models.Post
				if err := tx.First(&post, report.TargetID).Error; err != nil {
					return err
				}
				if post.Revision < 1 {
					post.Revision = 1
				}
				switch input.Action {
				case models.ReportActionWarn:
					// 仅记录警告，不改变公开权限。
				case models.ReportActionDelete:
					if err := tx.Model(&post).Update("status", models.PostStatusDeleted).Error; err != nil {
						return err
					}
					var rows []models.PostImage
					var fileIDs []uint
					if err := tx.Select("file_id").Where("post_id = ?", post.ID).Find(&rows).Error; err == nil && len(rows) > 0 {
						fileIDs = make([]uint, 0, len(rows))
						for _, r := range rows {
							fileIDs = append(fileIDs, r.FileID)
						}
					}
					modSnapshot, _ := json.Marshal(gin.H{
						"title":              post.Title,
						"content":            post.Content,
						"image_file_ids":     fileIDs,
						"original_status":    post.Status,
						"created_at":         post.CreatedAt,
						"moderated_revision": post.Revision,
					})
					report.ModeratedSnapshot = string(modSnapshot)
					report.ModeratedRevision = post.Revision
					if len(fileIDs) > 0 {
						if err := services.ReconcileFilePublicAccess(tx, fileIDs...); err != nil {
							return err
						}
					}
				default:
					if err := tx.Model(&post).Updates(map[string]interface{}{
						"status":               models.PostStatusModeratedHidden,
						"moderation_rule_code": input.ConfirmedReasonCode,
						"moderation_reason":    input.DeleteReason,
						"moderated_by_id":      userID.(uint),
						"moderated_at":         now,
					}).Error; err != nil {
						return err
					}
					var rows []models.PostImage
					var fileIDs []uint
					if err := tx.Select("file_id").Where("post_id = ?", post.ID).Find(&rows).Error; err == nil && len(rows) > 0 {
						fileIDs = make([]uint, 0, len(rows))
						for _, r := range rows {
							fileIDs = append(fileIDs, r.FileID)
						}
					}
					modSnapshot, _ := json.Marshal(gin.H{
						"title":              post.Title,
						"content":            post.Content,
						"image_file_ids":     fileIDs,
						"original_status":    post.Status,
						"created_at":         post.CreatedAt,
						"moderated_revision": post.Revision,
					})
					report.ModeratedSnapshot = string(modSnapshot)
					report.ModeratedRevision = post.Revision
					if len(fileIDs) > 0 {
						if err := services.ReconcileFilePublicAccess(tx, fileIDs...); err != nil {
							return err
						}
					}
				}
				targetUserID = post.AuthorID
				governedPostID = post.ID
			case "reply":
				var reply models.Reply
				if err := tx.First(&reply, report.TargetID).Error; err != nil {
					return err
				}
				if _, err := services.LockPostStatusForReply(tx, reply.PostID); err != nil {
					return err
				}
				if err := tx.Model(&reply).Update("status", models.ReplyStatusDeleted).Error; err != nil {
					return err
				}
				if err := recalculatePostReplyStats(tx, reply.PostID); err != nil {
					return err
				}
				targetUserID = reply.AuthorID
				governedPostID = reply.PostID
			case "teacher_rating":
				var tr models.TeacherRating
				if err := tx.First(&tr, report.TargetID).Error; err != nil {
					return err
				}
				if err := tx.Model(&tr).Updates(map[string]interface{}{
					"status":            "hidden",
					"moderated_by":      userID.(uint),
					"moderation_reason": input.DeleteReason,
					"moderated_at":      time.Now(),
				}).Error; err != nil {
					return err
				}
				targetUserID = tr.UserID
			case "major_rating":
				var mr models.MajorRating
				if err := tx.First(&mr, report.TargetID).Error; err != nil {
					return err
				}
				if err := tx.Model(&mr).Updates(map[string]interface{}{
					"status":            "hidden",
					"moderated_by":      userID.(uint),
					"moderation_reason": input.DeleteReason,
					"moderated_at":      time.Now(),
				}).Error; err != nil {
					return err
				}
				targetUserID = mr.UserID
			case "canteen_review":
				var review models.CanteenReviewEvent
				if err := tx.First(&review, report.TargetID).Error; err != nil {
					return err
				}
				if err := services.RequireCanteenArchiveWrite(tx, review.CanteenID, userID.(uint)); err != nil {
					return err
				}
				oldImageFileIDs, err := services.FileIDsByPublicPaths(tx, canteenbiz.DecodeStringList(review.Images)...)
				if err != nil {
					return err
				}
				var linkedDishReviews []models.CanteenDishReviewEvent
				if err := tx.Where("canteen_review_event_id = ? AND status = ?", review.ID, models.ReviewEventStatusActive).Find(&linkedDishReviews).Error; err != nil {
					return err
				}
				if err := tx.Model(&review).Update("status", models.ReviewEventStatusHidden).Error; err != nil {
					return err
				}
				if err := tx.Model(&models.CanteenDishReviewEvent{}).
					Where("canteen_review_event_id = ?", review.ID).
					Update("status", models.ReviewEventStatusHidden).Error; err != nil {
					return err
				}
				targetUserID = review.UserID
				if err := canteenbiz.RecomputeCanteenUserSummary(tx, review.CanteenID, review.UserID); err != nil {
					return err
				}
				authors := make([]canteenbiz.DishAuthor, 0, len(linkedDishReviews))
				for _, dishReview := range linkedDishReviews {
					authors = append(authors, canteenbiz.DishAuthor{DishID: dishReview.DishID, UserID: dishReview.UserID})
				}
				if err := canteenbiz.RecomputeDishSummaries(tx, authors); err != nil {
					return err
				}
				if err := services.ReconcileFilePublicAccess(tx, oldImageFileIDs...); err != nil {
					return err
				}
			case "canteen_rating":
				var rating models.CanteenRating
				if err := tx.First(&rating, report.TargetID).Error; err != nil {
					return err
				}
				if err := services.RequireCanteenArchiveWrite(tx, rating.CanteenID, userID.(uint)); err != nil {
					return err
				}
				oldImageFileIDs, err := services.FileIDsByPublicPaths(tx, canteenbiz.DecodeStringList(rating.Images)...)
				if err != nil {
					return err
				}
				if err := tx.Model(&rating).Update("status", "hidden").Error; err != nil {
					return err
				}
				// Legacy 摘要被治理时，之前为兼容 V2 创建的 score_version=1
				// 历史副本也必须同步隐藏，避免下一次发 V2 时把违规内容复活。
				if err := tx.Model(&models.CanteenReviewEvent{}).
					Where("canteen_id = ? AND user_id = ? AND score_version = ? AND status = ?",
						rating.CanteenID, rating.UserID, 1, models.ReviewEventStatusActive).
					Update("status", models.ReviewEventStatusHidden).Error; err != nil {
					return err
				}
				if err := canteenbiz.RecomputeCanteenUserSummary(tx, rating.CanteenID, rating.UserID); err != nil {
					return err
				}
				if err := services.ReconcileFilePublicAccess(tx, oldImageFileIDs...); err != nil {
					return err
				}
				targetUserID = rating.UserID
				canteenDiscoveryCache.Invalidate()
			case "canteen_dish_review":
				var dishReview models.CanteenDishReviewEvent
				if err := tx.First(&dishReview, report.TargetID).Error; err != nil {
					return err
				}
				if err := requireDishArchiveWrite(tx, dishReview.DishID, userID.(uint)); err != nil {
					return err
				}
				if err := tx.Model(&dishReview).Update("status", models.ReviewEventStatusHidden).Error; err != nil {
					return err
				}
				if err := canteenbiz.RecomputeDishSummaries(tx, []canteenbiz.DishAuthor{{DishID: dishReview.DishID, UserID: dishReview.UserID}}); err != nil {
					return err
				}
				targetUserID = dishReview.UserID
			case "canteen_dish_photo":
				var photo models.CanteenDishPhoto
				if err := tx.First(&photo, report.TargetID).Error; err != nil {
					return err
				}
				if err := requireDishArchiveWrite(tx, photo.DishID, userID.(uint)); err != nil {
					return err
				}
				now := time.Now()
				if err := tx.Model(&photo).Updates(map[string]interface{}{
					"status":        models.DishPhotoStatusArchived,
					"reviewed_by":   userID.(uint),
					"reviewed_at":   &now,
					"reject_reason": input.DeleteReason,
				}).Error; err != nil {
					return err
				}
				targetUserID = photo.UserID
				if err := services.ReconcileFilePublicAccess(tx, photo.FileID); err != nil {
					return err
				}
			case "theme":
				var root models.ThemePack
				if err := tx.First(&root, "id = ?", report.TargetKey).Error; err != nil {
					return err
				}
				targetUserID = root.AuthorUserID
				if input.Action != models.ReportActionWarn {
					reasonCode := input.ConfirmedReasonCode
					if _, ok := services.ThemeReviewReasonMessages[reasonCode]; !ok {
						reasonCode = "content"
					}
					var handlerUser models.User
					_ = tx.Select("nickname").First(&handlerUser, userID.(uint)).Error
					if err := services.RemoveThemeFamilyInTx(tx, report.TargetKey, userID.(uint), handlerUser.Nickname, reasonCode, input.DeleteReason); err != nil {
						return err
					}
				}
			default:
				return fmt.Errorf("invalid_target_type")
			}
			if report.ModeratedRevision > 0 || report.ModeratedSnapshot != "" {
				updates := map[string]interface{}{}
				if report.ModeratedRevision > 0 {
					updates["moderated_revision"] = report.ModeratedRevision
				}
				if report.ModeratedSnapshot != "" {
					updates["moderated_snapshot"] = report.ModeratedSnapshot
				}
				if err := tx.Model(&report).Updates(updates).Error; err != nil {
					return err
				}
			}
			if err := tx.Model(&models.User{}).Where("id = ?", targetUserID).Update("report_count", gorm.Expr("report_count + 1")).Error; err != nil {
				return err
			}
			governedUserID = targetUserID
			if isCanteenGovernanceTarget(report.TargetType) {
				_, err := services.ApplyCanteenSanction(tx, report.ID, report.TargetType, report.TargetID, targetUserID, userID.(uint), input.ConfirmedReasonCode)
				if err != nil {
					return err
				}
				if err := tx.Create(&models.AdminLog{
					AdminID: userID.(uint),
					Action:  "食堂内容举报确认",
					Target:  fmt.Sprintf("%s#%d", report.TargetType, report.TargetID),
					Detail:  fmt.Sprintf("确认举报并治理，原因 %s，扣诚信 %d", input.ConfirmedReasonCode, services.CanteenPenaltyForReason(input.ConfirmedReasonCode)),
				}).Error; err != nil {
					return err
				}
			}
			// 同一目标的其他待处理举报不能再次触发删除、计数或申诉。
			if err := tx.Model(&models.Report{}).
				Where("target_type = ? AND target_id = ? AND target_key = ? AND status = ? AND id <> ?", report.TargetType, report.TargetID, report.TargetKey, models.ReportStatusPending, report.ID).
				Updates(map[string]interface{}{
					"status":     models.ReportStatusIgnored,
					"handler_id": userID.(uint),
					"handled_at": &now,
					"result":     fmt.Sprintf("目标已通过举报 #%d 完成治理", report.ID),
				}).Error; err != nil {
				return err
			}
		}
		if governedUserID > 0 && governedPostID > 0 && input.Action == models.ReportActionModeratedHidden {
			if err := CreateContentGovernedNotification(tx, governedUserID, report.ID, governedPostID, report.DeleteReason); err != nil {
				return err
			}
		}
		if err := tx.Create(&models.AdminActionLog{AdminID: userID.(uint), Action: "handle_report", TargetType: "report", TargetID: uint(reportID), Detail: fmt.Sprintf("处理举报: %s, 结果: %s, 动作: %s", report.Reason, input.Status, input.Action)}).Error; err != nil {
			return err
		}
		return tx.Model(&models.User{}).Where("id = ?", userID).UpdateColumn("admin_exp", gorm.Expr("COALESCE(admin_exp, 0) + 1")).Error
	})
	if err != nil {
		switch {
		case errors.Is(err, gorm.ErrRecordNotFound):
			c.JSON(http.StatusNotFound, gin.H{"error": "举报或目标内容不存在"})
		case errors.Is(err, errReportAlreadyHandled):
			c.JSON(http.StatusConflict, gin.H{"error": "举报已处理，请勿重复提交"})
		case errors.Is(err, services.ErrCanteenArchiveSuperAdminRequired):
			respondCanteenArchivePermission(c, err)
		default:
			var governanceErr *reportGovernanceReasonError
			if errors.As(err, &governanceErr) {
				c.JSON(http.StatusBadRequest, gin.H{"code": governanceErr.code, "error": governanceErr.message})
				return
			}
			c.JSON(http.StatusInternalServerError, gin.H{"error": "处理举报失败"})
		}
		return
	}
	c.JSON(http.StatusOK, report)
}
