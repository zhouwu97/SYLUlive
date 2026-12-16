package handlers

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"shenliyuan/internal/models"

	"github.com/gin-gonic/gin"
	"github.com/glebarez/sqlite"
	"gorm.io/gorm"
)

func setupTestFeedbackDB(t *testing.T) (*gorm.DB, *FeedbackTicketHandler) {
	gin.SetMode(gin.TestMode)
	uploadDir := t.TempDir()

	db, err := gorm.Open(sqlite.Open("file:"+strings.ReplaceAll(t.Name(), "/", "_")+"?mode=memory&cache=shared"), &gorm.Config{})
	if err != nil {
		t.Fatal(err)
	}

	err = db.AutoMigrate(
		&models.User{},
		&models.File{},
		&models.FileUploadGrant{},
		&models.Notification{},
		&models.FeedbackTicket{},
		&models.FeedbackMessage{},
		&models.FeedbackAttachment{},
		&models.FeedbackStatusHistory{},
	)
	if err != nil {
		t.Fatal(err)
	}

	// 创建测试用户与管理员
	user := models.User{ID: 10, StudentID: "20220001", Nickname: "普通同学", Role: models.RoleUser}
	admin := models.User{ID: 99, StudentID: "admin01", Nickname: "管理员小林", Role: models.RoleAdmin}
	if err := db.Create(&user).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&admin).Error; err != nil {
		t.Fatal(err)
	}

	handler := NewFeedbackTicketHandler(db, uploadDir, nil)
	return db, handler
}

func TestFeedbackSnippetForColumnLimitsRunes(t *testing.T) {
	value := strings.Repeat("管理员状态说明", 60)
	snippet := feedbackSnippetForColumn(value, 255)
	if len([]rune(snippet)) > 255 {
		t.Fatalf("摘要超过数据库列长度: %d", len([]rune(snippet)))
	}
	if !strings.HasSuffix(snippet, "...") {
		t.Fatalf("超长摘要应保留截断标记: %q", snippet[len(snippet)-minInt(len(snippet), 10):])
	}
}

func TestFeedbackConversationReadNotifications(t *testing.T) {
	for _, admin := range []bool{false, true} {
		for _, arrivesDuringRead := range []bool{false, true} {
			t.Run(fmt.Sprintf("admin=%v/late=%v", admin, arrivesDuringRead), func(t *testing.T) {
				db, h := setupTestFeedbackDB(t)
				ticket := models.FeedbackTicket{UserID: 10, TicketNo: "READ-1", AdminViewed: true, UserUnreadCount: 2}
				other := models.FeedbackTicket{UserID: 10, TicketNo: "READ-2"}
				for _, item := range []*models.FeedbackTicket{&ticket, &other} {
					if err := db.Create(item).Error; err != nil {
						t.Fatal(err)
					}
				}
				recipient, notificationType, sender := uint(10), "feedback_update", "admin"
				if admin {
					recipient, notificationType, sender = 99, "feedback_admin_update", "user"
				}
				message := models.FeedbackMessage{TicketID: ticket.ID, SenderType: sender, SenderID: 10, Content: "已加载的消息", VisibleToUser: true}
				if err := db.Create(&message).Error; err != nil {
					t.Fatal(err)
				}
				notifications := []models.Notification{
					{UserID: recipient, Type: notificationType, RelatedID: ticket.ID},
					{UserID: recipient, Type: notificationType, RelatedID: ticket.ID},
					{UserID: recipient, Type: notificationType, RelatedID: other.ID},
					{UserID: recipient + 1, Type: notificationType, RelatedID: ticket.ID},
					{UserID: recipient, Type: "reply", RelatedID: ticket.ID},
				}
				if err := db.Create(&notifications).Error; err != nil {
					t.Fatal(err)
				}
				var late models.Notification
				if arrivesDuringRead {
					inserted := false
					if err := db.Callback().Query().After("gorm:query").Register("test:late_feedback", func(tx *gorm.DB) {
						if inserted || tx.Statement.Table != "feedback_messages" {
							return
						}
						inserted = true
						incoming := models.FeedbackMessage{TicketID: ticket.ID, SenderType: sender, SenderID: 10, Content: "读取期间新消息", VisibleToUser: true}
						if err := db.Create(&incoming).Error; err != nil {
							t.Fatal(err)
						}
						late = models.Notification{UserID: recipient, Type: notificationType, RelatedID: ticket.ID}
						if err := db.Create(&late).Error; err != nil {
							t.Fatal(err)
						}
						if admin {
							db.Model(&ticket).UpdateColumn("admin_viewed", false)
						} else {
							db.Model(&ticket).UpdateColumn("user_unread_count", gorm.Expr("user_unread_count + 1"))
						}
					}); err != nil {
						t.Fatal(err)
					}
				}
				before := ticket.UpdatedAt
				w := httptest.NewRecorder()
				c, _ := gin.CreateTestContext(w)
				c.Set("user_id", recipient)
				c.Params = gin.Params{{Key: "id", Value: fmt.Sprint(ticket.ID)}}
				c.Request = httptest.NewRequest(http.MethodGet, "/feedback/tickets/1", nil)
				if admin {
					h.AdminGetTicketDetail(c)
				} else {
					h.GetTicketDetail(c)
				}
				if w.Code != http.StatusOK {
					t.Fatalf("status=%d body=%s", w.Code, w.Body.String())
				}
				for index, notification := range notifications {
					var got models.Notification
					if err := db.First(&got, notification.ID).Error; err != nil {
						t.Fatal(err)
					}
					if got.IsRead != (index < 2) {
						t.Errorf("notification %d read=%v", index, got.IsRead)
					}
				}
				var stored models.FeedbackTicket
				if err := db.First(&stored, ticket.ID).Error; err != nil {
					t.Fatal(err)
				}
				if !stored.UpdatedAt.Equal(before) {
					t.Error("已读操作不能改变工单更新时间")
				}
				if arrivesDuringRead {
					var got models.Notification
					db.First(&got, late.ID)
					if got.IsRead {
						t.Error("读取期间的新通知被误标已读")
					}
					if admin && stored.AdminViewed {
						t.Error("新用户消息的未查看状态被覆盖")
					}
					if !admin && stored.UserUnreadCount == 0 {
						t.Error("新回复未读被覆盖")
					}
				} else if !admin && stored.UserUnreadCount != 0 {
					t.Error("已加载回复仍未读")
				}
			})
		}
	}
}

func TestFeedbackAdminUnreadCountsAndGeneralReadIsolation(t *testing.T) {
	db, h := setupTestFeedbackDB(t)
	tickets := []models.FeedbackTicket{
		{UserID: 10, TicketNo: "COUNT-1", AdminViewed: true},
		{UserID: 10, TicketNo: "COUNT-2", AdminViewed: true},
	}
	if err := db.Create(&tickets).Error; err != nil {
		t.Fatal(err)
	}
	notifications := []models.Notification{
		{UserID: 99, Type: models.NotificationTypeFeedbackAdminUpdate, RelatedID: tickets[0].ID},
		{UserID: 99, Type: models.NotificationTypeFeedbackAdminUpdate, RelatedID: tickets[0].ID},
		{UserID: 99, Type: models.NotificationTypeFeedbackAdminUpdate, RelatedID: tickets[1].ID},
		{UserID: 100, Type: models.NotificationTypeFeedbackAdminUpdate, RelatedID: tickets[0].ID},
		{UserID: 99, Type: models.NotificationTypeFeedbackAdminUpdate, RelatedID: 999},
		{UserID: 99, Type: "reply", RelatedID: tickets[0].ID},
	}
	if err := db.Create(&notifications).Error; err != nil {
		t.Fatal(err)
	}
	router := gin.New()
	router.Use(func(c *gin.Context) { c.Set("user_id", uint(99)); c.Next() })
	router.GET("/admin/feedback/tickets/stats", h.AdminGetStats)
	router.GET("/admin/feedback/tickets", h.AdminListTickets)
	router.GET("/admin/feedback/tickets/:id", h.AdminGetTicketDetail)
	router.POST("/notifications/read", NewNotificationHandler(db).MarkAllRead)
	server := httptest.NewServer(router)
	t.Cleanup(server.Close)
	request := func(method, path string) []byte {
		req, err := http.NewRequest(method, server.URL+path, nil)
		if err != nil {
			t.Fatal(err)
		}
		response, err := server.Client().Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer response.Body.Close()
		body, err := io.ReadAll(response.Body)
		if err != nil {
			t.Fatal(err)
		}
		if response.StatusCode != http.StatusOK {
			t.Fatalf("status=%d body=%s", response.StatusCode, body)
		}
		return body
	}
	check := func(want int) {
		stats := request(http.MethodGet, "/admin/feedback/tickets/stats")
		var counts map[string]int
		if err := json.Unmarshal(stats, &counts); err != nil {
			t.Fatal(err)
		}
		if counts["unread_count"] != want {
			t.Fatalf("stats=%v want unread_count=%d", counts, want)
		}
	}
	check(2)
	list := request(http.MethodGet, "/admin/feedback/tickets")
	var page struct {
		Tickets []models.FeedbackTicket `json:"tickets"`
	}
	if err := json.Unmarshal(list, &page); err != nil {
		t.Fatal(err)
	}
	for _, ticket := range page.Tickets {
		want := int64(1)
		if ticket.ID == tickets[0].ID {
			want = 2
		}
		if ticket.AdminUnreadCount != want {
			t.Fatalf("ticket=%d unread=%d want=%d", ticket.ID, ticket.AdminUnreadCount, want)
		}
	}
	request(http.MethodPost, "/notifications/read")
	check(2)
	request(http.MethodGet, fmt.Sprintf("/admin/feedback/tickets/%d", tickets[0].ID))
	check(1)
	var other models.Notification
	if err := db.First(&other, notifications[3].ID).Error; err != nil {
		t.Fatal(err)
	}
	if other.IsRead {
		t.Error("清除了其他管理员的未读")
	}
}

func TestFeedbackReadFailureKeepsUnread(t *testing.T) {
	for _, failure := range []string{"permission", "load", "read_write"} {
		t.Run(failure, func(t *testing.T) {
			db, h := setupTestFeedbackDB(t)
			ticket := models.FeedbackTicket{UserID: 10, TicketNo: "FAIL-1", UserUnreadCount: 2}
			if err := db.Create(&ticket).Error; err != nil {
				t.Fatal(err)
			}
			notification := models.Notification{UserID: 10, Type: models.NotificationTypeFeedbackUpdate, RelatedID: ticket.ID}
			if err := db.Create(&notification).Error; err != nil {
				t.Fatal(err)
			}
			uid, wantStatus := uint(10), http.StatusInternalServerError
			switch failure {
			case "permission":
				uid, wantStatus = 99, http.StatusNotFound
			case "load":
				if err := db.Migrator().DropTable(&models.FeedbackStatusHistory{}); err != nil {
					t.Fatal(err)
				}
			case "read_write":
				if err := db.Callback().Update().Before("gorm:update").Register("test:read_failure", func(tx *gorm.DB) {
					if tx.Statement.Table == "notifications" {
						tx.AddError(fmt.Errorf("read unavailable"))
					}
				}); err != nil {
					t.Fatal(err)
				}
			}
			w := httptest.NewRecorder()
			c, _ := gin.CreateTestContext(w)
			c.Set("user_id", uid)
			c.Params = gin.Params{{Key: "id", Value: fmt.Sprint(ticket.ID)}}
			c.Request = httptest.NewRequest(http.MethodGet, "/feedback/tickets/1", nil)
			h.GetTicketDetail(c)
			if w.Code != wantStatus {
				t.Fatalf("status=%d body=%s", w.Code, w.Body.String())
			}
			var stored models.FeedbackTicket
			db.First(&stored, ticket.ID)
			var storedNotification models.Notification
			db.First(&storedNotification, notification.ID)
			if stored.UserUnreadCount != 2 || storedNotification.IsRead {
				t.Fatal("失败请求改变了未读状态")
			}
		})
	}
}

func TestFeedbackStatusDiscardsStaleSubmissionNote(t *testing.T) {
	db, handler := setupTestFeedbackDB(t)
	ticket := models.FeedbackTicket{UserID: 10, TicketNo: "TEST2601000001", Status: models.FeedbackStatusPending, StatusNote: "工单已提交，等待管理员查看受理"}
	if err := db.Create(&ticket).Error; err != nil {
		t.Fatal(err)
	}
	recorder := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(recorder)
	c.Set("user_id", uint(99))
	c.Params = gin.Params{{Key: "id", Value: fmt.Sprint(ticket.ID)}}
	c.Request = httptest.NewRequest("PATCH", "/admin/tickets/1/status", strings.NewReader(`{"status":"accepted","status_note":"工单已提交，等待管理员查看受理","expected_status":"pending"}`))
	c.Request.Header.Set("Content-Type", "application/json")
	handler.AdminUpdateStatus(c)
	if recorder.Code != 200 {
		t.Fatalf("status=%d body=%s", recorder.Code, recorder.Body.String())
	}
	var updated models.FeedbackTicket
	if err := db.First(&updated, ticket.ID).Error; err != nil {
		t.Fatal(err)
	}
	if updated.Status != models.FeedbackStatusAccepted || updated.StatusNote != "" {
		t.Fatalf("status=%s note=%s", updated.Status, updated.StatusNote)
	}
}

func TestFeedbackTicket_ConcurrencyReopenVsConfirmResolved(t *testing.T) {
	db, handler := setupTestFeedbackDB(t)

	ticket := models.FeedbackTicket{
		TicketNo:    "SY2609142001",
		UserID:      10,
		Type:        models.FeedbackTypeBug,
		Title:       "并发状态测试工单",
		Description: "测试重新打开与确认解决的并发互斥",
		Status:      models.FeedbackStatusResolved,
	}
	if err := db.Create(&ticket).Error; err != nil {
		t.Fatal(err)
	}

	userRouter := gin.New()
	userRouter.POST("/tickets/:id/reopen", func(c *gin.Context) {
		c.Set("user_id", uint(10))
		handler.ReopenTicket(c)
	})
	userRouter.POST("/tickets/:id/confirm-resolved", func(c *gin.Context) {
		c.Set("user_id", uint(10))
		handler.ConfirmResolved(c)
	})

	// 请求 B 先执行 ReopenTicket
	wReopen := httptest.NewRecorder()
	reopenBody, _ := json.Marshal(map[string]string{"reason": "问题依然在复现"})
	reqReopen := httptest.NewRequest(http.MethodPost, fmt.Sprintf("/tickets/%d/reopen", ticket.ID), bytes.NewReader(reopenBody))
	userRouter.ServeHTTP(wReopen, reqReopen)
	if wReopen.Code != http.StatusOK {
		t.Fatalf("reopen want 200, got %d, body=%s", wReopen.Code, wReopen.Body.String())
	}

	// 此时工单状态已变成 investigating
	// 请求 A 稍后执行 ConfirmResolved，必须返回 409 Conflict，禁止覆盖状态为 closed
	wConfirm := httptest.NewRecorder()
	reqConfirm := httptest.NewRequest(http.MethodPost, fmt.Sprintf("/tickets/%d/confirm-resolved", ticket.ID), nil)
	userRouter.ServeHTTP(wConfirm, reqConfirm)
	if wConfirm.Code != http.StatusConflict {
		t.Fatalf("confirm-resolved on investigating ticket want 409 Conflict, got %d, body=%s", wConfirm.Code, wConfirm.Body.String())
	}

	var finalTicket models.FeedbackTicket
	if err := db.First(&finalTicket, ticket.ID).Error; err != nil {
		t.Fatal(err)
	}
	if finalTicket.Status != models.FeedbackStatusInvestigating {
		t.Fatalf("ticket status should remain investigating, got %s", finalTicket.Status)
	}
}

func TestFeedbackTicket_CreateAndDetailFlow(t *testing.T) {
	db, handler := setupTestFeedbackDB(t)

	// 1. 用户创建工单
	router := gin.New()
	router.POST("/tickets", func(c *gin.Context) {
		c.Set("user_id", uint(10))
		handler.CreateTicket(c)
	})

	body, _ := json.Marshal(map[string]interface{}{
		"type":               "bug",
		"title":              "课表刷新后无变化",
		"description":        "重新同步后周三的课还是旧的",
		"steps_to_reproduce": "1. 登录教务\n2. 点击刷新课表",
		"actual_result":      "课表没有变动",
		"expected_result":    "显示最新课表",
		"app_version":        "2.8.2",
		"diagnostics_json":   `{"route":"/schedule","jwt":"secret_jwt_token"}`,
	})

	req := httptest.NewRequest(http.MethodPost, "/tickets", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	if w.Code != http.StatusCreated {
		t.Fatalf("want 201, got %d, body=%s", w.Code, w.Body.String())
	}

	var createResp struct {
		Ticket models.FeedbackTicket `json:"ticket"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &createResp)
	ticketID := createResp.Ticket.ID
	if ticketID == 0 {
		t.Fatal("ticket_id should not be 0")
	}
	if !strings.HasPrefix(createResp.Ticket.TicketNo, "SY") {
		t.Fatalf("ticket_no %s should start with SY", createResp.Ticket.TicketNo)
	}
	// 验证敏感信息已被过滤
	if strings.Contains(createResp.Ticket.DiagnosticsJSON, "secret_jwt_token") {
		t.Fatalf("jwt token must be sanitized, got: %s", createResp.Ticket.DiagnosticsJSON)
	}

	// 2. 普通用户获取详情
	userRouter := gin.New()
	userRouter.GET("/tickets/:id", func(c *gin.Context) {
		c.Set("user_id", uint(10))
		handler.GetTicketDetail(c)
	})

	w2 := httptest.NewRecorder()
	req2 := httptest.NewRequest(http.MethodGet, "/tickets/1", nil)
	userRouter.ServeHTTP(w2, req2)
	if w2.Code != http.StatusOK {
		t.Fatalf("want 200, got %d", w2.Code)
	}

	// 3. 管理员发送内部备注与公开回复
	adminRouter := gin.New()
	adminRouter.POST("/admin/tickets/:id/messages", func(c *gin.Context) {
		c.Set("user_id", uint(99))
		handler.AdminAddMessage(c)
	})

	// 3.1 内部备注 (visible_to_user = false)
	noteBody, _ := json.Marshal(map[string]interface{}{
		"content":         "疑似 ScheduleOverrideRepository.merge() 冲突",
		"visible_to_user": false,
	})
	wNote := httptest.NewRecorder()
	reqNote := httptest.NewRequest(http.MethodPost, "/admin/tickets/1/messages", bytes.NewReader(noteBody))
	reqNote.Header.Set("Content-Type", "application/json")
	adminRouter.ServeHTTP(wNote, reqNote)
	if wNote.Code != http.StatusOK {
		t.Fatalf("want 200, got %d", wNote.Code)
	}

	// 3.2 公开回复 (visible_to_user = true)
	replyBody, _ := json.Marshal(map[string]interface{}{
		"content":         "您好，我们正在排查此问题，请问使用的是安卓还是 iOS？",
		"visible_to_user": true,
	})
	wReply := httptest.NewRecorder()
	reqReply := httptest.NewRequest(http.MethodPost, "/admin/tickets/1/messages", bytes.NewReader(replyBody))
	reqReply.Header.Set("Content-Type", "application/json")
	adminRouter.ServeHTTP(wReply, reqReply)
	if wReply.Code != http.StatusOK {
		t.Fatalf("want 200, got %d", wReply.Code)
	}

	// 4. 验证用户查询详情时严格不可见内部备注！
	wCheckUser := httptest.NewRecorder()
	reqCheckUser := httptest.NewRequest(http.MethodGet, "/tickets/1", nil)
	userRouter.ServeHTTP(wCheckUser, reqCheckUser)

	var userDetailResp struct {
		Ticket   models.FeedbackTicket    `json:"ticket"`
		Messages []models.FeedbackMessage `json:"messages"`
	}
	_ = json.Unmarshal(wCheckUser.Body.Bytes(), &userDetailResp)

	for _, m := range userDetailResp.Messages {
		if strings.Contains(m.Content, "ScheduleOverrideRepository") {
			t.Fatalf("FATAL: internal_note leaked to user endpoint! Content=%s", m.Content)
		}
		if !m.VisibleToUser {
			t.Fatalf("FATAL: invisible message returned to user: %+v", m)
		}
	}

	// 5. 管理员端查询详情能够看到内部备注
	adminDetailRouter := gin.New()
	adminDetailRouter.GET("/admin/tickets/:id", func(c *gin.Context) {
		c.Set("user_id", uint(99))
		handler.AdminGetTicketDetail(c)
	})
	wAdminDetail := httptest.NewRecorder()
	reqAdminDetail := httptest.NewRequest(http.MethodGet, "/admin/tickets/1", nil)
	adminDetailRouter.ServeHTTP(wAdminDetail, reqAdminDetail)

	var adminDetailResp struct {
		Ticket            models.FeedbackTicket    `json:"ticket"`
		InitialSubmission map[string]interface{}   `json:"initial_submission"`
		Messages          []models.FeedbackMessage `json:"messages"`
	}
	_ = json.Unmarshal(wAdminDetail.Body.Bytes(), &adminDetailResp)
	if adminDetailResp.InitialSubmission == nil {
		t.Fatal("详情应返回独立的 initial_submission")
	}

	hasInternalNote := false
	for _, m := range adminDetailResp.Messages {
		if strings.Contains(m.Content, "ScheduleOverrideRepository") {
			hasInternalNote = true
		}
	}
	if !hasInternalNote {
		t.Fatal("Admin must be able to see internal notes")
	}

	// 6. 管理员标记更新状态并请求补充信息
	adminStatusRouter := gin.New()
	adminStatusRouter.POST("/admin/tickets/:id/request-info", func(c *gin.Context) {
		c.Set("user_id", uint(99))
		handler.AdminRequestInfo(c)
	})

	reqInfoBody, _ := json.Marshal(map[string]interface{}{
		"requested_items": []string{"screenshot", "steps"},
		"comment":         "请补充具体的课程名称和修改前后的上课时间",
	})
	wReqInfo := httptest.NewRecorder()
	reqReqInfo := httptest.NewRequest(http.MethodPost, "/admin/tickets/1/request-info", bytes.NewReader(reqInfoBody))
	reqReqInfo.Header.Set("Content-Type", "application/json")
	adminStatusRouter.ServeHTTP(wReqInfo, reqReqInfo)
	if wReqInfo.Code != http.StatusOK {
		t.Fatalf("want 200, got %d, body=%s", wReqInfo.Code, wReqInfo.Body.String())
	}

	// 检查数据库中工单状态为 waiting_user
	var updatedTicket models.FeedbackTicket
	if err := db.First(&updatedTicket, ticketID).Error; err != nil {
		t.Fatal(err)
	}
	if updatedTicket.Status != models.FeedbackStatusWaitingUser {
		t.Fatalf("status should be waiting_user, got %s", updatedTicket.Status)
	}

	// 7. 用户回复后状态自动流转为 accepted
	userReplyRouter := gin.New()
	userReplyRouter.POST("/tickets/:id/messages", func(c *gin.Context) {
		c.Set("user_id", uint(10))
		handler.AddMessage(c)
	})
	uReplyBody, _ := json.Marshal(map[string]interface{}{
		"content": "课程是高等数学，周三下午第一节改到上午第三节了",
	})
	wUReply := httptest.NewRecorder()
	reqUReply := httptest.NewRequest(http.MethodPost, "/tickets/1/messages", bytes.NewReader(uReplyBody))
	reqUReply.Header.Set("Content-Type", "application/json")
	userReplyRouter.ServeHTTP(wUReply, reqUReply)
	if wUReply.Code != http.StatusOK {
		t.Fatalf("want 200, got %d", wUReply.Code)
	}

	_ = db.First(&updatedTicket, ticketID)
	if updatedTicket.Status != models.FeedbackStatusAccepted {
		t.Fatalf("after user added info, status should be accepted, got %s", updatedTicket.Status)
	}

	// 8. 管理员解决工单
	adminUpdateStatusRouter := gin.New()
	adminUpdateStatusRouter.PATCH("/admin/tickets/:id/status", func(c *gin.Context) {
		c.Set("user_id", uint(99))
		handler.AdminUpdateStatus(c)
	})
	resolveBody, _ := json.Marshal(map[string]interface{}{
		"status":      "resolved",
		"status_note": "已在 v2.8.3 中修复",
	})
	wResolve := httptest.NewRecorder()
	reqResolve := httptest.NewRequest(http.MethodPatch, "/admin/tickets/1/status", bytes.NewReader(resolveBody))
	reqResolve.Header.Set("Content-Type", "application/json")
	adminUpdateStatusRouter.ServeHTTP(wResolve, reqResolve)
	if wResolve.Code != http.StatusOK {
		t.Fatalf("want 200, got %d", wResolve.Code)
	}

	_ = db.First(&updatedTicket, ticketID)
	if updatedTicket.Status != models.FeedbackStatusResolved {
		t.Fatalf("status should be resolved, got %s", updatedTicket.Status)
	}

	// 9. 用户点击「仍有问题」，重新打开工单
	userReopenRouter := gin.New()
	userReopenRouter.POST("/tickets/:id/reopen", func(c *gin.Context) {
		c.Set("user_id", uint(10))
		handler.ReopenTicket(c)
	})
	reopenBody, _ := json.Marshal(map[string]interface{}{
		"reason": "更新到最新内测版后周五的实验课还是没有显示",
	})
	wReopen := httptest.NewRecorder()
	reqReopen := httptest.NewRequest(http.MethodPost, "/tickets/1/reopen", bytes.NewReader(reopenBody))
	reqReopen.Header.Set("Content-Type", "application/json")
	userReopenRouter.ServeHTTP(wReopen, reqReopen)
	if wReopen.Code != http.StatusOK {
		t.Fatalf("want 200, got %d, body=%s", wReopen.Code, wReopen.Body.String())
	}

	_ = db.First(&updatedTicket, ticketID)
	if updatedTicket.Status != models.FeedbackStatusInvestigating {
		t.Fatalf("status after reopen should be investigating, got %s", updatedTicket.Status)
	}
}

func TestFeedbackTicket_AdminStatusUsesExpectedStateAndNoOp(t *testing.T) {
	db, handler := setupTestFeedbackDB(t)
	ticket := models.FeedbackTicket{
		TicketNo:    "SY2609143001",
		UserID:      10,
		Type:        models.FeedbackTypeBug,
		Title:       "状态并发测试",
		Description: "验证状态条件更新",
		Status:      models.FeedbackStatusPending,
		StatusNote:  "等待管理员查看",
	}
	if err := db.Create(&ticket).Error; err != nil {
		t.Fatal(err)
	}

	router := gin.New()
	router.PATCH("/tickets/:id/status", func(c *gin.Context) {
		c.Set("user_id", uint(99))
		handler.AdminUpdateStatus(c)
	})

	request := func(body map[string]string) *httptest.ResponseRecorder {
		payload, _ := json.Marshal(body)
		response := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodPatch, fmt.Sprintf("/tickets/%d/status", ticket.ID), bytes.NewReader(payload))
		req.Header.Set("Content-Type", "application/json")
		router.ServeHTTP(response, req)
		return response
	}

	if response := request(map[string]string{
		"status": "accepted", "expected_status": "pending",
	}); response.Code != http.StatusOK {
		t.Fatalf("首次受理 want 200, got %d, body=%s", response.Code, response.Body.String())
	}

	var historyCount, messageCount, notificationCount int64
	db.Model(&models.FeedbackStatusHistory{}).Where("ticket_id = ?", ticket.ID).Count(&historyCount)
	db.Model(&models.FeedbackMessage{}).Where("ticket_id = ?", ticket.ID).Count(&messageCount)
	db.Model(&models.Notification{}).Where("related_id = ? AND user_id = ?", ticket.ID, 10).Count(&notificationCount)

	if response := request(map[string]string{
		"status": "accepted", "expected_status": "pending",
	}); response.Code != http.StatusConflict {
		t.Fatalf("过期 expected_status want 409, got %d, body=%s", response.Code, response.Body.String())
	}

	if response := request(map[string]string{
		"status": "accepted", "expected_status": "accepted",
	}); response.Code != http.StatusOK || !strings.Contains(response.Body.String(), `"no_change":true`) {
		t.Fatalf("重复状态更新应 no-op，got %d, body=%s", response.Code, response.Body.String())
	}

	var nextHistoryCount, nextMessageCount, nextNotificationCount int64
	db.Model(&models.FeedbackStatusHistory{}).Where("ticket_id = ?", ticket.ID).Count(&nextHistoryCount)
	db.Model(&models.FeedbackMessage{}).Where("ticket_id = ?", ticket.ID).Count(&nextMessageCount)
	db.Model(&models.Notification{}).Where("related_id = ? AND user_id = ?", ticket.ID, 10).Count(&nextNotificationCount)
	if nextHistoryCount != historyCount || nextMessageCount != messageCount || nextNotificationCount != notificationCount {
		t.Fatalf("重复状态更新不应新增历史、消息或通知: history %d->%d, message %d->%d, notification %d->%d", historyCount, nextHistoryCount, messageCount, nextMessageCount, notificationCount, nextNotificationCount)
	}

	if response := request(map[string]string{
		"status": "closed", "expected_status": "accepted",
	}); response.Code != http.StatusConflict {
		t.Fatalf("非法跳转 want 409, got %d, body=%s", response.Code, response.Body.String())
	}
}

func TestFeedbackAttachment_AuthorizesMatchingReference(t *testing.T) {
	db, handler := setupTestFeedbackDB(t)
	otherUser := models.User{ID: 11, StudentID: "20220002", Nickname: "另一位同学", Role: models.RoleUser}
	if err := db.Create(&otherUser).Error; err != nil {
		t.Fatal(err)
	}

	ticketA := models.FeedbackTicket{
		TicketNo: "SY2609141001", UserID: 10, Type: models.FeedbackTypeBug,
		Title: "工单 A", Description: "内部后公开", Status: models.FeedbackStatusPending,
	}
	ticketB := models.FeedbackTicket{
		TicketNo: "SY2609141002", UserID: 11, Type: models.FeedbackTypeBug,
		Title: "工单 B", Description: "复用相同图片", Status: models.FeedbackStatusPending,
	}
	if err := db.Create(&ticketA).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&ticketB).Error; err != nil {
		t.Fatal(err)
	}

	sharedPath := filepath.Join(handler.uploadDir, "shared.png")
	if err := os.WriteFile(sharedPath, []byte("shared-image"), 0o600); err != nil {
		t.Fatal(err)
	}
	privatePath := filepath.Join(handler.uploadDir, "private.png")
	if err := os.WriteFile(privatePath, []byte("private-image"), 0o600); err != nil {
		t.Fatal(err)
	}
	sharedFile := models.File{Hash: strings.Repeat("a", 64), Path: "/uploads/shared.png", Size: 12, MimeType: "image/png", UploaderID: 99}
	privateFile := models.File{Hash: strings.Repeat("b", 64), Path: "/uploads/private.png", Size: 13, MimeType: "image/png", UploaderID: 99}
	if err := db.Create(&sharedFile).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&privateFile).Error; err != nil {
		t.Fatal(err)
	}

	internal := models.FeedbackMessage{TicketID: ticketA.ID, SenderType: "admin", SenderID: 99, MessageType: models.FeedbackMsgInternalNote, Content: "内部图", VisibleToUser: false}
	publicA := models.FeedbackMessage{TicketID: ticketA.ID, SenderType: "admin", SenderID: 99, MessageType: models.FeedbackMsgImage, Content: "公开图", VisibleToUser: true}
	publicB := models.FeedbackMessage{TicketID: ticketB.ID, SenderType: "admin", SenderID: 99, MessageType: models.FeedbackMsgImage, Content: "公开图", VisibleToUser: true}
	for _, message := range []*models.FeedbackMessage{&internal, &publicA, &publicB} {
		if err := db.Create(message).Error; err != nil {
			t.Fatal(err)
		}
	}
	references := []models.FeedbackAttachment{
		{TicketID: ticketA.ID, MessageID: &internal.ID, FileID: sharedFile.ID, UploaderID: 99},
		{TicketID: ticketA.ID, MessageID: &publicA.ID, FileID: sharedFile.ID, UploaderID: 99},
		{TicketID: ticketB.ID, MessageID: &publicB.ID, FileID: sharedFile.ID, UploaderID: 99},
		{TicketID: ticketA.ID, MessageID: &internal.ID, FileID: privateFile.ID, UploaderID: 99},
	}
	if err := db.Create(&references).Error; err != nil {
		t.Fatal(err)
	}

	requestAs := func(userID, fileID uint) *httptest.ResponseRecorder {
		router := gin.New()
		router.GET("/attachments/:file_id", func(c *gin.Context) {
			c.Set("user_id", userID)
			handler.ServeAttachment(c)
		})
		response := httptest.NewRecorder()
		router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/attachments/"+fmt.Sprint(fileID), nil))
		return response
	}

	if got := requestAs(10, sharedFile.ID).Code; got != http.StatusOK {
		t.Fatalf("同工单后续公开引用应允许访问，got %d", got)
	}
	if got := requestAs(11, sharedFile.ID).Code; got != http.StatusOK {
		t.Fatalf("相同文件在另一工单的合法引用应允许访问，got %d", got)
	}
	if got := requestAs(10, privateFile.ID).Code; got != http.StatusNotFound {
		t.Fatalf("仅内部备注引用必须拒绝普通用户，got %d", got)
	}
	if got := requestAs(99, privateFile.ID).Code; got != http.StatusOK {
		t.Fatalf("管理员应能访问内部附件，got %d", got)
	}
}

func TestSanitizeDiagnosticsJSON(t *testing.T) {
	jwt := "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJl"
	tests := []struct {
		name      string
		raw       string
		wantKeep  []string
		wantDrop  []string
		wantError bool
	}{
		{
			name:     "合法键完整保留",
			raw:      `{"runtime_status":{"private_channel_blocked":true,"push_alias_state":"active","account_logged_in":true},"error_message":"x"}`,
			wantKeep: []string{"private_channel_blocked", "push_alias_state", "account_logged_in", "error_message"},
		},
		{
			name:     "敏感键剔除含驼峰与连词",
			raw:      `{"token":"a","jwt":"a","accessToken":"a","cookie":"a","password":"a","student_id":"2022","registrationId":"r","api_key":"k","ok":"1"}`,
			wantKeep: []string{`"ok"`},
			wantDrop: []string{"token", "jwt", "accessToken", "cookie", "password", "student_id", "registrationId", "api_key"},
		},
		{
			name:     "字符串值内凭据脱敏",
			raw:      `{"recent_logs":[{"summary":"Authorization: Bearer abc.def","detail":"jwt ` + jwt + ` cookie=sid123 password=hunter2"}]}`,
			wantKeep: []string{"[REDACTED]"},
			wantDrop: []string{"abc.def", jwt, "sid123", "hunter2"},
		},
		{
			name:      "超过 64KB 拒绝",
			raw:       `{"blob":"` + strings.Repeat("a", maxFeedbackDiagnosticsBytes) + `"}`,
			wantError: true,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := sanitizeDiagnosticsJSON(tt.raw)
			if (err != nil) != tt.wantError {
				t.Fatalf("err=%v wantError=%v", err, tt.wantError)
			}
			for _, s := range tt.wantKeep {
				if !strings.Contains(got, s) {
					t.Errorf("应保留 %q，实际 %s", s, got)
				}
			}
			for _, s := range tt.wantDrop {
				if strings.Contains(got, s) {
					t.Errorf("应剔除 %q，实际 %s", s, got)
				}
			}
		})
	}
}

func TestFeedbackTicket_DiagnosticsOnCreateAndAddMessage(t *testing.T) {
	db, handler := setupTestFeedbackDB(t)
	router := gin.New()
	router.POST("/tickets", func(c *gin.Context) { c.Set("user_id", uint(10)); handler.CreateTicket(c) })
	router.POST("/tickets/:id/messages", func(c *gin.Context) { c.Set("user_id", uint(10)); handler.AddMessage(c) })

	post := func(path string, payload map[string]interface{}) *httptest.ResponseRecorder {
		body, _ := json.Marshal(payload)
		req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w
	}
	oversize := `{"blob":"` + strings.Repeat("a", maxFeedbackDiagnosticsBytes) + `"}`

	if w := post("/tickets", map[string]interface{}{
		"type": "bug", "title": "超限", "description": "d", "diagnostics_json": oversize,
	}); w.Code != http.StatusBadRequest {
		t.Fatalf("创建超限快照应 400，got %d %s", w.Code, w.Body.String())
	}
	var count int64
	db.Model(&models.FeedbackTicket{}).Count(&count)
	if count != 0 {
		t.Fatalf("超限请求不应落库，tickets=%d", count)
	}

	if w := post("/tickets", map[string]interface{}{"type": "bug", "title": "ok", "description": "d"}); w.Code != http.StatusCreated {
		t.Fatalf("创建工单失败 %d %s", w.Code, w.Body.String())
	}

	if w := post("/tickets/1/messages", map[string]interface{}{"content": "补充", "diagnostics_json": oversize}); w.Code != http.StatusBadRequest {
		t.Fatalf("追加超限快照应 400，got %d", w.Code)
	}

	diag := `{"schema_version":2,"runtime_status":{"private_channel_blocked":true},"token":"leak"}`
	if w := post("/tickets/1/messages", map[string]interface{}{"content": "补充最新状态", "diagnostics_json": diag}); w.Code != http.StatusOK {
		t.Fatalf("追加消息失败 %d %s", w.Code, w.Body.String())
	}
	var msg models.FeedbackMessage
	if err := db.Where("sender_type = ? AND message_type = ?", "user", models.FeedbackMsgText).First(&msg).Error; err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(msg.MetadataJSON, `{"diagnostics":`) ||
		!strings.Contains(msg.MetadataJSON, "private_channel_blocked") ||
		strings.Contains(msg.MetadataJSON, "leak") {
		t.Fatalf("metadata_json 不符合预期: %s", msg.MetadataJSON)
	}
}
