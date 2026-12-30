package handlers

import (
	"bytes"
	"encoding/json"
	"image"
	"image/png"
	"mime/multipart"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"shenliyuan/internal/middleware"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
	"shenliyuan/internal/tasks"
)

type giftHTTP struct {
	db     *gorm.DB
	router *gin.Engine
	tokens map[models.Role]string
	userID uint
}

func newGiftHTTP(t *testing.T) giftHTTP {
	t.Helper()
	privacy, db, user := newPrivacyTestHandler(t)
	require.NoError(t, db.AutoMigrate(&models.GiftCampaign{}, &models.GiftPrize{}, &models.GiftSkin{},
		&models.GiftEntry{}, &models.UserExperienceLedger{},
		&models.AcademicIdentityBinding{}, &models.AcademicAccountConfig{}, &models.LotteryEvent{}, &models.LotteryParticipant{}))
	admins := []models.User{{Role: models.RoleAdmin}, {Role: models.RoleSuperAdmin}}
	require.NoError(t, db.Create(&admins).Error)
	api := giftHTTP{db: db, router: gin.New(), tokens: map[models.Role]string{}, userID: user.ID}
	for _, account := range append(admins, user) {
		acceptBaseLegalConsents(t, db, account.ID)
		token, err := middleware.GenerateToken(account.ID, string(account.Role), account.TokenVersion, "secret")
		require.NoError(t, err)
		api.tokens[account.Role] = token
	}
	now := time.Now()
	require.NoError(t, db.Create(&models.GiftSkin{ID: 1, Name: "元旦", Files: map[string]string{"closed.webp": "/uploads/gifts/skins/1/closed.webp"}}).Error)
	require.NoError(t, db.Create(&models.GiftCampaign{ID: 1, Status: "published", GiftConfig: models.GiftConfig{
		Title: "新年快乐", Mode: "instant", StartsAt: now.Add(-time.Hour), EndsAt: now.Add(time.Hour), ReplyEnabled: true, SkinID: 1,
	}}).Error)
	h := NewGiftHandler(db)
	api.router.Use(middleware.RequestTraceMiddleware(), middleware.AuthMiddleware(db, "secret"))
	api.router.GET("/api/gift", h.Current)
	api.router.POST("/api/gift/:id/open", h.Open)
	api.router.POST("/api/gift/:id/draw", h.Draw)
	api.router.POST("/api/gift/:id/reply", h.Reply)
	api.router.POST("/api/lottery/:id/join", NewLotteryHandler(db).Join)
	api.router.GET("/api/user/privacy/export", privacy.ExportMyData)
	api.router.DELETE("/api/user/account", privacy.CancelAccount)
	super := api.router.Group("/api/super", middleware.SuperAdminMiddleware())
	super.GET("/gifts", h.List)
	super.GET("/gifts/:id", h.Detail)
	super.GET("/gifts/:id/replies", h.Replies)
	super.POST("/gifts/:id/status", h.Status)
	super.POST("/gift-media", middleware.IdempotencyForUpload(db, "secret", services.GiftAnimationMaxBytes+64<<10), h.UploadMedia)
	super.DELETE("/users/:id", NewSuperAdminHandler(db).DeleteUser)
	return api
}

func (api giftHTTP) call(t *testing.T, actor models.Role, method, path, body string, status int) map[string]any {
	t.Helper()
	w := doPollContractRequest(t, api.router, api.tokens[actor], method, path, body)
	require.Equal(t, status, w.Code, "%s %s %s", method, path, w.Body.String())
	var out map[string]any
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &out))
	if status >= 400 {
		require.NotEmpty(t, out["code"])
		require.NotEmpty(t, out["error"])
	}
	return out
}

func TestGiftHTTPPermissionsAndReply(t *testing.T) {
	api := newGiftHTTP(t)
	for _, tc := range []struct {
		role         models.Role
		method, path string
		status       int
		code         string
	}{
		{"", "GET", "/api/gift", 401, "authentication_required"},
		{"user", "GET", "/api/super/gifts", 403, "super_admin_required"},
		{"admin", "GET", "/api/super/gifts/1/replies", 403, "super_admin_required"},
		{"admin", "POST", "/api/super/gifts/1/status", 403, "super_admin_required"},
		{"user", "POST", "/api/super/gift-media", 403, "super_admin_required"},
		{"user", "POST", "/api/gift/9/open", 404, "gift_not_found"},
	} {
		t.Run(tc.method+tc.path, func(t *testing.T) {
			require.Equal(t, tc.code, api.call(t, tc.role, tc.method, tc.path, "{}", tc.status)["code"])
		})
	}
	current := api.call(t, "user", "GET", "/api/gift", "", 200)
	require.Equal(t, false, current["verified"])
	require.Nil(t, current["entry"])
	first := api.call(t, "user", "POST", "/api/gift/1/open", "{}", 200)
	require.NotEmpty(t, first["entry"].(map[string]any)["ticket_no"])
	require.Equal(t, first, api.call(t, "user", "POST", "/api/gift/1/open", "{}", 200))
	require.Equal(t, "academic_required", api.call(t, "user", "POST", "/api/gift/1/draw", "{}", 403)["code"])
	for _, body := range []string{
		`{"score":null,"topics":["食堂"],"text":" "}`, `{"score":6}`, `{"score":0}`,
		`{"score":4,"topics":["未知"]}`, `{"text":"` + strings.Repeat("好", 301) + `"}`,
	} {
		api.call(t, "user", "POST", "/api/gift/1/reply", body, 400)
	}
	reply := api.call(t, "user", "POST", "/api/gift/1/reply", `{"score":4,"topics":["课表","食堂"],"text":"新年好"}`, 200)
	require.Equal(t, reply, api.call(t, "user", "POST", "/api/gift/1/reply", `{"score":1}`, 200))
	entry := reply["entry"].(map[string]any)
	require.Nil(t, entry["drawn_at"])
	require.NotEmpty(t, entry["replied_at"])
	items := api.call(t, "super_admin", "GET", "/api/super/gifts/1/replies?page=1", "", 200)["items"]
	require.Equal(t, []any{map[string]any{
		"score": float64(4), "topics": []any{"课表", "食堂"}, "text": "新年好", "replied_at": entry["replied_at"],
	}}, items)
	stats := api.call(t, "super_admin", "GET", "/api/super/gifts/1", "", 200)["stats"].(map[string]any)
	require.EqualValues(t, 1, stats["opened"])
	require.EqualValues(t, 1, stats["replied"])
	require.EqualValues(t, 4, stats["average_score"])
	require.EqualValues(t, 1, stats["topics"].(map[string]any)["课表"])
	require.NoError(t, api.db.Model(&models.GiftCampaign{ID: 1}).Update("reply_enabled", false).Error)
	api.call(t, "admin", "POST", "/api/gift/1/open", "{}", 200)
	api.call(t, "admin", "POST", "/api/gift/1/reply", `{"score":5}`, 409)
}

func TestGiftHTTPVisibilityAndResultOwnership(t *testing.T) {
	api := newGiftHTTP(t)
	now := time.Now()
	before, after := now.Add(-10*24*time.Hour), now.Add(time.Hour)
	drawn := before.Add(time.Hour)
	require.NoError(t, api.db.Create(&models.GiftEntry{
		CampaignID: 1, UserID: &api.userID, OpenedAt: before, DrawnAt: &drawn, Kind: "bili",
		Result: &models.GiftResult{GiftReward: models.GiftReward{Kind: "bili", Name: "only-owner"}},
	}).Error)
	for _, tc := range []struct {
		name, status string
		role         models.Role
		start, end   time.Time
		visible      bool
	}{
		{"草稿", "draft", "super_admin", before, after, false},
		{"手动关闭", "closed", "user", before, after, false},
		{"测试用户", "admin_only", "admin", before, after, false},
		{"测试超管", "admin_only", "super_admin", before, after, true},
		{"未开始", "published", "admin", after, after.Add(time.Hour), false},
		{"其他用户", "published", "admin", before, after, true},
		{"结束后未开奖", "published", "admin", before, now.Add(-time.Hour), false},
		{"七天内回看", "published", "user", before, now.Add(-167 * time.Hour), true},
		{"七天外隐藏", "published", "user", before, now.Add(-169 * time.Hour), false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			require.NoError(t, api.db.Model(&models.GiftCampaign{ID: 1}).Updates(map[string]any{
				"status": tc.status, "starts_at": tc.start, "ends_at": tc.end,
			}).Error)
			got := api.call(t, tc.role, "GET", "/api/gift", "", 200)
			if !tc.visible {
				require.Equal(t, map[string]any{"campaign": nil}, got)
				require.Equal(t, "gift_not_found", api.call(t, tc.role, "POST", "/api/gift/1/open", "{}", 404)["code"])
				return
			}
			campaign := got["campaign"].(map[string]any)
			require.Equal(t, tc.status == "admin_only", campaign["test"])
			require.NotContains(t, campaign, "prizes")
			if tc.role == "user" {
				result := got["entry"].(map[string]any)["result"].(map[string]any)
				require.Equal(t, "only-owner", result["name"])
				require.NotContains(t, result, "exp")
			} else {
				require.Nil(t, got["entry"])
			}
		})
	}
}

func TestGiftHTTPTimedLottery(t *testing.T) {
	api := newGiftHTTP(t)
	uid := api.userID
	require.NoError(t, api.db.Create(&models.AcademicAccountConfig{
		UserID: uid, ProviderID: models.AcademicProviderUndergraduate, StudentID: "gift", State: "active", Revision: 1,
	}).Error)
	require.NoError(t, api.db.Create(&models.AcademicIdentityBinding{
		UserID: uid, ProviderID: models.AcademicProviderUndergraduate, StudentID: "gift",
		VerifiedAt: time.Now(), VerificationMethod: models.AcademicVerificationMethodSchoolProfile,
	}).Error)
	api.call(t, "user", "POST", "/api/gift/1/open", "{}", 200)
	api.call(t, "user", "POST", "/api/gift/1/draw", `{"prize":"bili"}`, 400)
	event := models.LotteryEvent{ID: 7, DrawTime: time.Now().Add(time.Hour)}
	require.NoError(t, api.db.Create(&event).Error)
	require.NoError(t, api.db.Model(&models.GiftCampaign{ID: 1}).Updates(map[string]any{"mode": "timed", "lottery_id": event.ID}).Error)
	require.Equal(t, "gift_mode_invalid", api.call(t, "user", "POST", "/api/gift/1/draw", "{}", 409)["code"])
	check := func(joined bool, status int) {
		t.Helper()
		body := api.call(t, "user", "GET", "/api/gift", "", 200)
		require.Equal(t, true, body["verified"])
		lottery := body["campaign"].(map[string]any)["lottery"].(map[string]any)
		require.EqualValues(t, event.ID, lottery["id"])
		require.Equal(t, joined, lottery["joined"])
		require.EqualValues(t, status, lottery["status"])
	}
	check(false, models.LotteryStatusOngoing)
	api.call(t, "user", "POST", "/api/lottery/7/join", "{}", 200)
	check(true, models.LotteryStatusOngoing)
	require.NoError(t, api.db.Model(&event).Update("status", models.LotteryStatusCancelled).Error)
	check(true, models.LotteryStatusCancelled)

	// 重新关联下一场，验证真正的定时开奖和中奖通知仍在同一事务中落库。
	require.NoError(t, api.db.AutoMigrate(&models.LotteryWinner{}, &models.Announcement{}, &models.Notification{}))
	event = models.LotteryEvent{ID: 8, DrawTime: time.Now().Add(time.Hour), Title: "迎新", PrizeName: "纪念品"}
	require.NoError(t, api.db.Create(&event).Error)
	require.NoError(t, api.db.Model(&models.GiftCampaign{ID: 1}).Update("lottery_id", event.ID).Error)
	require.NoError(t, api.db.Create(&[]models.GiftPrize{
		{CampaignID: 1, GiftReward: models.GiftReward{Kind: "bili", Name: "大会员"}, Rate: 10000},
		{CampaignID: 1, GiftReward: models.GiftReward{Kind: "exp", Name: "经验", Amount: 100}},
	}).Error)
	api.call(t, "user", "POST", "/api/lottery/8/join", "{}", 200)
	require.NoError(t, api.db.Model(&event).Update("draw_time", time.Now()).Error)
	require.NoError(t, tasks.ExecuteDraw(api.db, event.ID))
	check(true, models.LotteryStatusDrawn)
	result := api.call(t, "user", "GET", "/api/gift", "", 200)["entry"].(map[string]any)["result"].(map[string]any)
	require.Equal(t, "exp", result["kind"])
	require.EqualValues(t, 100, result["amount"])
	var n int64
	require.NoError(t, api.db.Model(&models.Notification{}).Where("user_id = ? AND related_id = ?", uid, event.ID).Count(&n).Error)
	require.EqualValues(t, 1, n)
}

func TestGiftHTTPAccountPrivacy(t *testing.T) {
	for _, tc := range []struct {
		role       models.Role
		path, body string
	}{
		{"user", "/api/user/account", `{"confirmed":true,"password":"password123"}`},
		{"super_admin", "/api/super/users/1", ""},
	} {
		t.Run(tc.path, func(t *testing.T) {
			api := newGiftHTTP(t)
			now, other, score := time.Now(), uint(2), 5
			seeds := []models.GiftEntry{
				{CampaignID: 1, UserID: &api.userID, TicketNo: "000123", OpenedAt: now, RepliedAt: &now,
					Score: &score, Topics: []string{"食堂"}, Text: "本人回信", DrawnAt: &now, Kind: "bili",
					Result: &models.GiftResult{GiftReward: models.GiftReward{Kind: "bili"}}},
				{CampaignID: 1, UserID: &other, OpenedAt: now, RepliedAt: &now, Text: "他人回信"},
				{CampaignID: 2, UserID: &api.userID, OpenedAt: now, DrawnAt: &now, Kind: "exp"},
			}
			require.NoError(t, api.db.Create(&seeds).Error)
			require.NoError(t, api.db.Create(&[]models.UserExperienceLedger{
				{UserID: api.userID, SourceType: "gift", SourceID: seeds[2].ID, Delta: 100},
				{UserID: api.userID, SourceType: "checkin", SourceID: seeds[2].ID, Delta: 3},
			}).Error)
			export := api.call(t, "user", "GET", "/api/user/privacy/export", "", 200)
			items := export["gift_entries"].([]any)
			require.Len(t, items, 2)
			own := map[string]map[string]any{}
			for _, raw := range items {
				item := raw.(map[string]any)
				require.NotContains(t, item, "result")
				own[item["kind"].(string)] = item
			}
			require.Contains(t, own, "exp")
			require.Equal(t, "本人回信", own["bili"]["text"])
			require.Equal(t, []any{"食堂"}, own["bili"]["topics"])
			api.call(t, tc.role, "DELETE", tc.path, tc.body, 200)
			var entry models.GiftEntry
			require.NoError(t, api.db.First(&entry, seeds[0].ID).Error)
			require.Nil(t, entry.UserID)
			require.Empty(t, entry.TicketNo)
			require.Nil(t, entry.RepliedAt)
			require.Nil(t, entry.Score)
			require.Empty(t, entry.Topics)
			require.Empty(t, entry.Text)
			require.Nil(t, entry.Result)
			require.Equal(t, "bili", entry.Kind)
			var ledger []models.UserExperienceLedger
			require.NoError(t, api.db.Find(&ledger).Error)
			require.Len(t, ledger, 1)
			require.Equal(t, "checkin", ledger[0].SourceType)
			var untouched models.GiftEntry
			require.NoError(t, api.db.First(&untouched, seeds[1].ID).Error)
			require.Equal(t, "他人回信", untouched.Text)
		})
	}
}

func TestGiftHTTPMediaUploadReplayAndPublicDownload(t *testing.T) {
	api := newGiftHTTP(t)
	dir := t.TempDir()
	t.Setenv("UPLOAD_DIR", dir)
	t.Setenv("UPLOAD_USE_ACCEL_REDIRECT", "false")
	require.NoError(t, api.db.AutoMigrate(&models.File{}, &models.ImageVariant{}, &models.AdminLog{}))
	require.NoError(t, models.EnsureIdempotencySchema(api.db))
	api.router.GET("/uploads/*filepath", NewUploadHandler(dir, services.GiftAnimationMaxBytes, api.db).ServePublic)

	// 生成超过普通幂等请求 1 MiB 上限的有效素材。
	var content, form bytes.Buffer
	enc := png.Encoder{CompressionLevel: png.NoCompression}
	require.NoError(t, enc.Encode(&content, image.NewNRGBA(image.Rect(0, 0, 600, 600))))
	require.Greater(t, content.Len(), 1<<20)
	writer := multipart.NewWriter(&form)
	require.NoError(t, writer.WriteField("kind", "animation"))
	part, err := writer.CreateFormFile("file", "show.png")
	require.NoError(t, err)
	_, err = part.Write(content.Bytes())
	require.NoError(t, err)
	require.NoError(t, writer.Close())
	upload := func() *httptest.ResponseRecorder {
		t.Helper()
		req := httptest.NewRequest("POST", "/api/super/gift-media", bytes.NewReader(form.Bytes()))
		req.Header.Set("Content-Type", writer.FormDataContentType())
		req.Header.Set("Authorization", "Bearer "+api.tokens["super_admin"])
		req.Header.Set("Idempotency-Key", "gift-media-upload")
		w := httptest.NewRecorder()
		api.router.ServeHTTP(w, req)
		require.Equal(t, 200, w.Code, w.Body.String())
		return w
	}
	first, replay := upload(), upload()
	require.Equal(t, "true", replay.Header().Get("Idempotency-Replay"))
	require.JSONEq(t, first.Body.String(), replay.Body.String())
	var result struct {
		URL string `json:"url"`
	}
	require.NoError(t, json.Unmarshal(first.Body.Bytes(), &result))
	var file models.File
	require.NoError(t, api.db.Where("path = ?", result.URL).First(&file).Error)
	require.NoError(t, services.ReconcileFilePublicAccess(api.db, file.ID))
	got := doPollContractRequest(t, api.router, api.tokens["user"], "GET", result.URL, "")
	require.Equal(t, 200, got.Code)
	require.True(t, bytes.Equal(content.Bytes(), got.Body.Bytes()))
	var logs int64
	require.NoError(t, api.db.Model(&models.AdminLog{}).Where("action = ?", "gift_media_upload").Count(&logs).Error)
	require.EqualValues(t, 1, logs)
}
