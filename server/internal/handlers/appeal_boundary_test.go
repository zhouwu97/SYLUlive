package handlers

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"shenliyuan/internal/models"

	"github.com/gin-gonic/gin"
)

func TestRetiredCourtReturnsGone(t *testing.T) {
	gin.SetMode(gin.TestMode)
	recorder := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(recorder)
	RetiredCourt(c)
	if recorder.Code != http.StatusGone || !strings.Contains(recorder.Body.String(), "public_court_retired") {
		t.Fatalf("旧客户端应收到明确下线状态，得到 %d: %s", recorder.Code, recorder.Body.String())
	}
}

func TestAdminResolveArchivedAppeal(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := newAppealAccessTestDB(t)
	if err := db.AutoMigrate(&models.Notification{}, &models.AdminActionLog{}); err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Appeal{ID: 5, TargetType: "reply", PostID: 1, AppellantID: 1, AdminID: 2, Status: models.AppealStatusPending}).Error; err != nil {
		t.Fatal(err)
	}

	handler := NewAppealHandler(db)
	for _, tc := range []struct {
		name  string
		actor uint
		want  int
	}{
		{"申诉人不能自审", 1, http.StatusForbidden},
		{"原处理人不能自审", 2, http.StatusForbidden},
		{"独立管理员能收尾", 3, http.StatusOK},
		{"已收尾案件不能重复复核", 3, http.StatusBadRequest},
	} {
		t.Run(tc.name, func(t *testing.T) {
			recorder := httptest.NewRecorder()
			c, _ := gin.CreateTestContext(recorder)
			c.Request = httptest.NewRequest(http.MethodPost, "/api/admin/appeals/5/review", strings.NewReader(`{"decision":"reject","reason":"复核维持原处理"}`))
			c.Params = gin.Params{{Key: "id", Value: "5"}}
			c.Set("user_id", tc.actor)
			handler.AdminResolveReview(c)
			if recorder.Code != tc.want {
				t.Fatalf("状态码 = %d, 预期 %d: %s", recorder.Code, tc.want, recorder.Body.String())
			}
		})
	}
	var appeal models.Appeal
	if err := db.First(&appeal, 5).Error; err != nil || appeal.Status != models.AppealStatusReject {
		t.Fatalf("历史案件应完成人工复核，status=%s err=%v", appeal.Status, err)
	}
	var notice models.Notification
	if err := db.Where("user_id = ? AND type = ?", 1, models.NotificationTypeAppealResult).First(&notice).Error; err != nil || !strings.Contains(notice.Content, "维持原处理") {
		t.Fatalf("申诉人应收到无需跳转的处理结果，content=%q err=%v", notice.Content, err)
	}
}
