package handlers

import (
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
)

// 只有重新确认当前可见性后才能返回原正文。查询失败交由幂等中间件处理，不重做业务写入。
func canReplay(c *gin.Context, q *gorm.DB) (bool, error) {
	var count int64
	err := q.WithContext(c.Request.Context()).Count(&count).Error
	return count == 1, err
}

func (h *UserCalendarHandler) CanReplayEvent(c *gin.Context, id uint) (bool, error) {
	return canReplay(c, h.ownedEvents(c.GetUint("user_id")).Where("id = ?", id))
}

func (h *UserCalendarHandler) CanReplayReminder(c *gin.Context, id uint) (bool, error) {
	// 事件软删不级联提醒。与 ListReminders 一样同时确认所属事件可见。
	owner := c.GetUint("user_id")
	event := h.ownedEvents(owner).Select("id").Where("id = ?", c.Param("id"))
	return canReplay(c, h.db.Model(&models.UserCalendarReminder{}).Where("id = ? AND user_id = ? AND event_id IN (?)", id, owner, event))
}

func (h *FeedbackTicketHandler) CanReplayTicket(c *gin.Context, id uint) (bool, error) {
	return canReplay(c, h.ownedTickets(c.GetUint("user_id")).Where("id = ?", id))
}

func replayOperator(c *gin.Context) models.User {
	return models.User{ID: c.GetUint("user_id"), Role: models.Role(c.GetString("role"))}
}

// 删除回执只对仍有删除权限的作者或管理员可见，不要求已删除资源保持公开。
func canReplayDeletion(c *gin.Context, deleted *gorm.DB) (bool, error) {
	operator := replayOperator(c)
	if !operator.IsAdmin() {
		deleted = deleted.Where("author_id = ?", operator.ID)
	}
	return canReplay(c, deleted)
}

func (h *PostHandler) CanReplayPost(c *gin.Context, id uint) (bool, error) {
	if c.Request.Method == http.MethodDelete {
		return canReplayDeletion(c, h.db.Model(&models.Post{}).Where("id = ? AND status = ?", id, models.PostStatusDeleted))
	}
	operator := replayOperator(c)
	query := h.db.Model(&models.Post{}).Where("id = ? AND status IN ?", id, models.PublicPostStatuses())
	if c.Request.Method != http.MethodPut || !operator.IsAdmin() {
		query = query.Where("author_id = ?", operator.ID)
	}
	return canReplay(c, query)
}

func (h *ReplyHandler) CanReplayReply(c *gin.Context, id uint) (bool, error) {
	if c.Request.Method == http.MethodDelete {
		return canReplayDeletion(c, h.db.Model(&models.Reply{}).Where("id = ? AND status = ?", id, models.ReplyStatusDeleted))
	}
	return canReplay(c, h.db.Model(&models.Reply{}).
		Joins("JOIN posts ON posts.id = replies.post_id").
		Where("replies.id = ? AND replies.post_id = ? AND replies.author_id = ? AND replies.status = ? AND posts.status IN ?", id, c.Param("id"), c.GetUint("user_id"), models.ReplyStatusNormal, models.PublicPostStatuses()))
}

func (h *PollHandler) CanReplayPoll(c *gin.Context, id uint) (bool, error) {
	if c.Request.Method == http.MethodDelete {
		poll := h.db.Model(&models.Poll{}).Select("post_id").Where("id = ? AND status = ?", id, models.PollStatusDeleted)
		return canReplayDeletion(c, h.db.Model(&models.Post{}).Where("id IN (?) AND status = ?", poll, models.PostStatusDeleted))
	}
	// 路径是投票 ID，回执是帖子 ID。投票人可读公开结果，修改和关闭还要求作者或管理员。
	query := h.db.Model(&models.Post{}).Joins("JOIN polls ON polls.post_id = posts.id").
		Where("posts.id = ? AND posts.content_kind = ? AND posts.status IN ? AND polls.status <> ?", id, models.PostContentKindPoll, models.PublicPostStatuses(), models.PollStatusDeleted)
	if pollID := c.Param("id"); pollID != "" {
		query = query.Where("polls.id = ?", pollID)
	}
	operator := replayOperator(c)
	if c.FullPath() != "/api/polls/:id/ballot" && !operator.IsAdmin() {
		query = query.Where("posts.author_id = ?", operator.ID)
	}
	return canReplay(c, query)
}

func (h *MessageHandler) CanReplayMessage(c *gin.Context, id uint) (bool, error) {
	sender, target := c.GetUint("user_id"), c.Param("user_id")
	return canReplay(c, h.db.Model(&models.Message{}).
		Joins("JOIN conversations AS conv ON conv.id = messages.conversation_id").
		Where("messages.id = ? AND messages.sender_id = ?", id, sender).
		Where("(conv.user1_id = ? AND conv.user2_id = ?) OR (conv.user1_id = ? AND conv.user2_id = ?)", sender, target, target, sender))
}

// 版主资格可单独撤销，角色和令牌保持不变。
func (h *WaterSectionHandler) CanReplaySection(c *gin.Context, id uint) (bool, error) {
	active, err := canReplay(c, h.db.Model(&models.WaterSection{}).
		Where("id = ? AND slug = ? AND status = ?", id, c.Param("slug"), "active"))
	if err != nil || !active {
		return false, err
	}
	operator := replayOperator(c)
	return services.NewWaterPermissionService(h.db.WithContext(c.Request.Context())).CanEditSection(id, &operator), nil
}

func (h *WaterTeamHandler) CanReplayRecruitment(c *gin.Context, id uint) (bool, error) {
	statuses := models.PublicPostStatuses()
	if c.Request.Method == http.MethodDelete {
		statuses = []models.PostStatus{models.PostStatusDeleted}
	}
	return canReplay(c, h.db.Model(&models.WaterTeamRecruitment{}).
		Joins("JOIN posts ON posts.id = water_team_recruitments.post_id").
		Where("water_team_recruitments.id = ? AND posts.author_id = ? AND posts.status IN ?", id, c.GetUint("user_id"), statuses))
}

func (h *WaterTeamHandler) visibleApplication(id uint) *gorm.DB {
	return h.db.Model(&models.WaterTeamApplication{}).
		Joins("JOIN posts ON posts.id = water_team_applications.post_id").
		Where("water_team_applications.id = ? AND posts.status IN ?", id, models.PublicPostStatuses())
}

func (h *WaterTeamHandler) CanReplayApplication(c *gin.Context, id uint) (bool, error) {
	return canReplay(c, h.visibleApplication(id).Where("applicant_id = ?", c.GetUint("user_id")))
}

func (h *WaterTeamHandler) CanReplayApplicationReview(c *gin.Context, id uint) (bool, error) {
	return canReplay(c, h.visibleApplication(id).Where("water_team_applications.owner_id = posts.author_id AND posts.author_id = ?", c.GetUint("user_id")))
}

func (h *CanteenHandler) CanReplayReview(c *gin.Context, id uint) (bool, error) {
	return h.ownsActiveReview(c, &models.CanteenReviewEvent{}, id)
}

func (h *CanteenHandler) CanReplayDishReview(c *gin.Context, id uint) (bool, error) {
	return h.ownsActiveReview(c, &models.CanteenDishReviewEvent{}, id)
}

func (h *CanteenHandler) ownsActiveReview(c *gin.Context, model any, id uint) (bool, error) {
	return canReplay(c, h.db.Model(model).Where("id = ? AND user_id = ? AND status = ?", id, c.GetUint("user_id"), models.ReviewEventStatusActive))
}

func (h *FeedbackTicketHandler) CanReplayTicketMessage(c *gin.Context, id uint) (bool, error) {
	owner := c.GetUint("user_id")
	ticket := h.ownedTickets(owner).Select("id").Where("id = ?", c.Param("id"))
	return canReplay(c, h.feedbackMessages(true).Where("id = ? AND sender_id = ? AND ticket_id IN (?)", id, owner, ticket))
}

func (h *FeedbackTicketHandler) CanReplayAdminTicket(c *gin.Context, id uint) (bool, error) {
	// 管理员路由先核验当前角色，内部消息不走用户侧可见性。
	return canReplay(c, h.db.Model(&models.FeedbackTicket{}).Where("id = ? AND id = ?", id, c.Param("id")))
}

func (h *CourseEvaluationHandler) CanReplaySubmission(c *gin.Context, id uint) (bool, error) {
	return h.service.CanReadSubmission(c.Request.Context(), c.GetUint("user_id"), id)
}

func (h *CompetitionHandler) CanReplayCalendar(c *gin.Context, id uint) (bool, error) {
	return canReplay(c, h.ownedCalendars(c.GetUint("user_id")).Where("id = ?", id))
}

func (h *CompetitionHandler) CanReplayCalendarItem(c *gin.Context, id uint) (bool, error) {
	owner := c.GetUint("user_id")
	calendars := h.ownedCalendars(owner).Select("id")
	return canReplay(c, h.db.Model(&models.UserCompetitionCalendarItem{}).Where("id = ? AND user_id = ? AND calendar_id IN (?)", id, owner, calendars))
}

func (h *ReportHandler) CanReplayReport(c *gin.Context, id uint) (bool, error) {
	return canReplay(c, h.db.Model(&models.Report{}).Where("id = ? AND reporter_id = ?", id, c.GetUint("user_id")))
}

func (h *MessageHandler) CanReplayRead(c *gin.Context, id uint) (bool, error) {
	_, allowed, err := h.readConversation(c, id, c.GetUint("user_id"))
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return false, nil
	}
	return allowed, err
}

func (h *LotteryHandler) CanReplayJoin(c *gin.Context, id uint) (bool, error) {
	return canReplay(c, h.participation(id, c.GetUint("user_id")))
}
