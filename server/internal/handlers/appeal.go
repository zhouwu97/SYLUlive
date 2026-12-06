package handlers

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"strconv"
	"strings"
	"time"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// AppealHandler 申诉处理器
type AppealHandler struct {
	db        *gorm.DB
	uploadDir string
}

var errAppealParticipantCannotReview = errors.New("当事人或原处理管理员不能复核本案")

// NewAppealHandler 创建申诉处理器
func NewAppealHandler(db *gorm.DB) *AppealHandler {
	return &AppealHandler{db: db}
}

func (h *AppealHandler) SetUploadDir(uploadDir string) {
	h.uploadDir = uploadDir
}

// RetiredCourt 让旧版本客户端明确区分功能下线和网络故障。
func RetiredCourt(c *gin.Context) {
	c.JSON(http.StatusGone, gin.H{"code": "public_court_retired", "error": "公众法庭已下线；隐藏帖子仍可编辑后提交整改复审。"})
}

func sendAppealNotification(db *gorm.DB, toUserID, appealID uint, notificationType, content, dedupKey string) {
	if err := CreateAppealNotification(db, toUserID, appealID, notificationType, content, dedupKey); err != nil {
		log.Printf("[APPEAL_NOTIFICATION_FAILED] to_user_id=%d appeal_id=%d type=%s dedup=%s err=%v",
			toUserID, appealID, notificationType, dedupKey, err)
	}
}

// writeAppealAppellantNotification 在结案事务内写入申诉人的主通知。
//
// 具体规则集中在 models.ResolveAppealAppellantNotification：到期兜底结案
// （tasks/appeal_finalizer.go）走的是同一份规则，两条路径不能各自推导。
//
// 站内通知必须与结案原子：事务外 `_ = Create...` 会让「帖子已恢复、作者永远收不到
// 通知」静默发生，而接口照样返回成功。dedupKey + ON CONFLICT DO NOTHING 保证事务
// 重试与定时任务重跑都不会重复提醒。
func writeAppealAppellantNotification(tx *gorm.DB, appeal models.Appeal, closedByHumanReview bool) error {
	notification := models.ResolveAppealAppellantNotification(appeal, closedByHumanReview)
	if notification.PostScoped {
		return CreatePostModerationResultNotification(
			tx, appeal.AppellantID, appeal.PostID,
			notification.Type, notification.Content, notification.DedupKey,
		)
	}
	return CreateAppealNotification(
		tx, appeal.AppellantID, appeal.ID,
		notification.Type, notification.Content, notification.DedupKey,
	)
}

// GetList 获取申诉列表
func (h *AppealHandler) GetList(c *gin.Context) {
	userID := c.GetUint("user_id")
	role, _ := c.Get("role")
	status := c.Query("status")

	query := h.db.Model(&models.Appeal{}).Preload("Appellant").Preload("Admin").Preload("Post")
	if role != string(models.RoleSuperAdmin) {
		query = query.Where("appellant_id = ? OR admin_id = ?", userID, userID)
	}
	if status != "" {
		query = query.Where("status = ?", status)
	}
	query = query.Order("created_at DESC")

	var appeals []models.Appeal
	if err := query.Find(&appeals).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取申诉列表失败"})
		return
	}

	responses := make([]models.AppealResponse, 0, len(appeals))
	for _, appeal := range appeals {
		responses = append(responses, h.appealResponseForUser(appeal, userID))
	}
	c.JSON(http.StatusOK, responses)
}

// GetEvidenceFile 仅向案件参与者返回被冻结快照中的图片，避免直接暴露已删除内容的公开 URL。
func (h *AppealHandler) GetEvidenceFile(c *gin.Context) {
	appealID, err := strconv.ParseUint(c.Param("id"), 10, strconv.IntSize)
	if err != nil {
		c.Status(http.StatusNotFound)
		return
	}
	fileID, err := strconv.ParseUint(c.Param("file_id"), 10, strconv.IntSize)
	if err != nil || h.uploadDir == "" {
		c.Status(http.StatusNotFound)
		return
	}
	var appeal models.Appeal
	if err := h.db.First(&appeal, appealID).Error; err != nil || !h.canViewArchive(c, appeal) {
		c.Status(http.StatusNotFound)
		return
	}
	var snapshot struct {
		ImageFileIDs []uint `json:"image_file_ids"`
	}
	if json.Unmarshal([]byte(appeal.EvidenceSnapshot), &snapshot) != nil {
		c.Status(http.StatusNotFound)
		return
	}
	allowed := false
	for _, id := range snapshot.ImageFileIDs {
		if id == uint(fileID) {
			allowed = true
			break
		}
	}
	if !allowed {
		c.Status(http.StatusNotFound)
		return
	}
	var file models.File
	if err := h.db.First(&file, fileID).Error; err != nil {
		c.Status(http.StatusNotFound)
		return
	}
	path, err := services.ResolveUploadPath(h.uploadDir, file.Path)
	if err != nil {
		c.Status(http.StatusNotFound)
		return
	}
	c.Header("Cache-Control", "private, no-store")
	c.Header("Content-Type", file.MimeType)
	c.File(path)
}

func (h *AppealHandler) canViewArchive(c *gin.Context, appeal models.Appeal) bool {
	userID := c.GetUint("user_id")
	if userID == appeal.AppellantID || userID == appeal.AdminID {
		return true
	}
	role := c.GetString("role")
	return role == string(models.RoleSuperAdmin) || (role == string(models.RoleAdmin) &&
		(needsArchivedAppealReview(appeal.Status) || (appeal.ReviewedByID != nil && userID == *appeal.ReviewedByID)))
}

func needsArchivedAppealReview(status models.AppealStatus) bool {
	return status == models.AppealStatusPending || status == models.AppealStatusReview
}

// AdminGetReviewList 把停留下来的陪审记录和原人工复核记录交由独立管理员处理。
func (h *AppealHandler) AdminGetReviewList(c *gin.Context) {
	userID := c.GetUint("user_id")
	var appeals []models.Appeal
	if err := h.db.Where("status IN (?, ?) AND admin_id <> ? AND appellant_id <> ?",
		models.AppealStatusPending, models.AppealStatusReview, userID, userID).
		Preload("Appellant").Preload("Admin").Preload("Post").Order("created_at ASC").Find(&appeals).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取待复核案件失败"})
		return
	}
	responses := make([]models.AppealResponse, 0, len(appeals))
	for _, appeal := range appeals {
		responses = append(responses, h.appealResponseForUser(appeal, userID))
	}
	c.JSON(http.StatusOK, responses)
}

// AdminResolveReview 只允许独立管理员收尾未结案的历史案件。
func (h *AppealHandler) AdminResolveReview(c *gin.Context) {
	appealID, err := strconv.ParseUint(c.Param("id"), 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效的申诉ID"})
		return
	}
	var input struct {
		Decision string `json:"decision"`
		Reason   string `json:"reason"`
	}
	if err := c.ShouldBindJSON(&input); err != nil || (input.Decision != "pass" && input.Decision != "reject") {
		c.JSON(http.StatusBadRequest, gin.H{"error": "decision 必须是 pass 或 reject"})
		return
	}
	input.Reason = strings.TrimSpace(input.Reason)
	if input.Reason == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "请填写人工复核理由"})
		return
	}
	var appeal models.Appeal
	reviewerID := c.GetUint("user_id")
	if err := h.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&appeal, appealID).Error; err != nil {
			return err
		}
		if !needsArchivedAppealReview(appeal.Status) {
			return fmt.Errorf("该案件不在待人工复核状态")
		}
		if appeal.AdminID == reviewerID || appeal.AppellantID == reviewerID {
			return errAppealParticipantCannotReview
		}
		now := time.Now()
		appeal.ReviewedByID = &reviewerID
		appeal.ReviewReason = input.Reason
		appeal.ReviewedAt = &now
		appeal.Status = models.AppealStatus(input.Decision)
		appeal.Result = input.Reason
		appeal.ClosedAt = &now
		appeal.ClosedReason = "manual_review"
		if input.Decision == "pass" {
			if err := applyAppealPass(tx, appeal); err != nil {
				return err
			}
			if err := models.PenalizeAdminExpOnAppealPass(tx, appeal.AdminID); err != nil {
				return err
			}
		} else if err := tx.Model(&models.User{}).Where("id = ?", appeal.AdminID).
			Update("admin_exp", gorm.Expr("admin_exp + 5")).Error; err != nil {
			return err
		}
		if err := tx.Create(&models.AdminActionLog{
			AdminID: reviewerID, Action: "review_appeal", TargetType: "appeal", TargetID: appeal.ID,
			Detail: fmt.Sprintf("人工复核申诉：决定=%s，理由=%s，原治理管理员=%d", input.Decision, input.Reason, appeal.AdminID),
		}).Error; err != nil {
			return err
		}
		if err := tx.Save(&appeal).Error; err != nil {
			return err
		}
		// 人工复核结论与申诉人主通知同事务：复核成功但作者收不到结果，是治理链路里
		// 最容易被忽略的静默失败。
		return writeAppealAppellantNotification(tx, appeal, true)
	}); err != nil {
		if errors.Is(err, errAppealParticipantCannotReview) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	sendAppealNotification(h.db, appeal.AdminID, appeal.ID, models.NotificationTypeAppealResult,
		"历史申诉已完成人工复核。", fmt.Sprintf("appeal-result:%d:admin", appeal.ID))
	c.JSON(http.StatusOK, gin.H{"message": "人工复核已完成", "appeal": appealResponse(appeal)})
}

// GetOne 获取申诉详情
func (h *AppealHandler) GetOne(c *gin.Context) {
	appealIDStr := c.Param("id")
	appealID, err := strconv.ParseUint(appealIDStr, 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效的申诉ID"})
		return
	}

	var appeal models.Appeal
	if err := h.db.Preload("Appellant").Preload("Admin").Preload("Post").First(&appeal, appealID).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "申诉不存在"})
		return
	}
	if !h.canViewArchive(c, appeal) {
		c.JSON(http.StatusForbidden, gin.H{"error": "无权查看此申诉"})
		return
	}
	response := h.appealResponseForUser(appeal, c.GetUint("user_id"))
	c.JSON(http.StatusOK, gin.H{
		"appeal":    response,
		"votes":     []models.AppealVoteResponse{},
		"has_voted": false,
	})
}

func appealUserResponse(user models.User) models.PublicAppealUserResponse {
	return models.PublicAppealUserResponse{ID: user.ID, Nickname: user.Nickname, Avatar: user.Avatar}
}

func appealResponse(appeal models.Appeal) models.AppealResponse {
	return models.AppealResponse{
		ID: appeal.ID, ReportID: appeal.ReportID, TargetType: appeal.TargetType, TargetID: appeal.TargetID, PostID: appeal.PostID,
		AppellantReason: appeal.AppellantReason, EvidenceSnapshot: appeal.EvidenceSnapshot,
		OriginalPostStatus: appeal.OriginalPostStatus, OriginalTargetStatus: appeal.OriginalTargetStatus,
		AdminReason: appeal.AdminReason,
		Status:      appeal.Status, Result: appeal.Result, VotingDeadline: appeal.VotingDeadline,
		RequiredVotes: appeal.RequiredVotes, ClosedReason: appeal.ClosedReason, EscalationReason: appeal.EscalationReason,
		CreatedAt: appeal.CreatedAt, ClosedAt: appeal.ClosedAt,
		ReviewedByID: appeal.ReviewedByID, ReviewReason: appeal.ReviewReason, ReviewedAt: appeal.ReviewedAt,
		Appellant: appealUserResponse(appeal.Appellant), Admin: appealUserResponse(appeal.Admin),
		Post: models.AppealPostResponse{ID: appeal.Post.ID, Title: appeal.Post.Title, Content: appeal.Post.Content, Status: appeal.Post.Status},
	}
}

// appealResponseForUser 保持历史兼容，并在独立复核时隐藏当事人身份。
func (h *AppealHandler) appealResponseForUser(appeal models.Appeal, userID uint) models.AppealResponse {
	response := appealResponse(appeal)
	response.IsAppellant = appeal.AppellantID == userID
	response.IsAdmin = appeal.AdminID == userID
	if needsArchivedAppealReview(appeal.Status) && !response.IsAppellant && !response.IsAdmin {
		response.Appellant = models.PublicAppealUserResponse{}
		response.Admin = models.PublicAppealUserResponse{}
	}
	return response
}

func applyAppealPass(tx *gorm.DB, appeal models.Appeal) error {
	if appeal.TargetType == "reply" {
		if _, err := services.LockPostStatusForReply(tx, appeal.PostID); err != nil {
			return err
		}
		originalStatus := appeal.OriginalTargetStatus
		if originalStatus == "" {
			originalStatus = string(models.ReplyStatusNormal)
		}
		if err := tx.Model(&models.Reply{}).Where("id = ?", appeal.TargetID).Update("status", originalStatus).Error; err != nil {
			return err
		}
		if err := recalculatePostReplyStats(tx, appeal.PostID); err != nil {
			return err
		}
	} else {
		originalStatus := appeal.OriginalPostStatus
		if originalStatus == "" {
			originalStatus = models.PostStatusNormal
		}
		if err := tx.Model(&models.Post{}).Where("id = ?", appeal.PostID).Updates(map[string]interface{}{
			"status":               originalStatus,
			"moderation_rule_code": "",
			"moderation_reason":    "",
		}).Error; err != nil {
			return err
		}
		var rows []models.PostImage
		if err := tx.Select("file_id").Where("post_id = ?", appeal.PostID).Find(&rows).Error; err == nil && len(rows) > 0 {
			fileIDs := make([]uint, 0, len(rows))
			for _, r := range rows {
				fileIDs = append(fileIDs, r.FileID)
			}
			if err := services.ReconcileFilePublicAccess(tx, fileIDs...); err != nil {
				return err
			}
		}
		now := time.Now()
		if err := tx.Model(&models.PostRectificationReview{}).
			Where("post_id = ? AND status = ?", appeal.PostID, models.RectificationReviewPending).
			Updates(map[string]interface{}{
				"status":        models.RectificationReviewApproved,
				"review_reason": "申诉通过自动解除治理并归档整改复审",
				"reviewed_at":   &now,
			}).Error; err != nil {
			return err
		}
	}
	if appeal.ReportID == nil {
		return nil
	}
	var report models.Report
	if err := tx.First(&report, *appeal.ReportID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil
		}
		return err
	}
	if report.Status != models.ReportStatusHandled {
		return nil
	}
	if err := tx.Model(&report).Updates(map[string]interface{}{"status": models.ReportStatusOverturned, "result": "申诉通过，撤销原治理决定"}).Error; err != nil {
		return err
	}
	if report.TargetAuthorID != nil {
		return tx.Model(&models.User{}).Where("id = ?", *report.TargetAuthorID).
			Update("report_count", gorm.Expr("CASE WHEN report_count > 0 THEN report_count - 1 ELSE 0 END")).Error
	}
	return nil
}
