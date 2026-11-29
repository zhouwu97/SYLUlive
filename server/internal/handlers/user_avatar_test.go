package handlers

import (
	"bytes"
	"encoding/json"
	"image"
	"image/color"
	"image/gif"
	"image/png"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"

	"github.com/gin-gonic/gin"
	"github.com/glebarez/sqlite"
	"gorm.io/gorm"
)

func avatarTestRouter(t *testing.T) (*gorm.DB, *gin.Engine, string) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	t.Setenv("UPLOAD_USE_ACCEL_REDIRECT", "false")
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	if err != nil {
		t.Fatal(err)
	}
	if err := db.AutoMigrate(&models.WaterTeamRecruitment{}, &models.WaterTeamApplication{},
		&models.User{}, &models.CheckIn{}, &models.UserLegalConsent{},
		&models.File{}, &models.FileUploadGrant{}, &models.ImageVariant{}); err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	users := NewUserHandler(db)
	users.SetUploadDir(dir)
	uploads := NewUploadHandler(dir, 10*1024*1024, db)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		if id, err := strconv.ParseUint(c.GetHeader("X-Test-User"), 10, 32); err == nil {
			c.Set("user_id", uint(id))
		}
	})
	r.POST("/api/upload", uploads.Upload)
	r.PUT("/api/user/avatar", users.UpdateAvatar)
	r.GET("/api/user/profile", users.GetProfile)
	r.GET("/api/user/:id", users.GetUserInfo)
	r.GET("/uploads/*filepath", uploads.ServePublic)
	return db, r, dir
}

func newAvatarTestUser(t *testing.T, db *gorm.DB, name string, exp int) models.User {
	t.Helper()
	user := models.User{StudentID: name, PasswordHash: "hash", Nickname: name, Exp: exp}
	if err := db.Create(&user).Error; err != nil {
		t.Fatal(err)
	}
	return user
}

func avatarRequest(r *gin.Engine, userID uint, method, path, contentType string, payload []byte) *httptest.ResponseRecorder {
	request := httptest.NewRequest(method, path, bytes.NewReader(payload))
	request.Header.Set("Content-Type", contentType)
	if userID > 0 {
		request.Header.Set("X-Test-User", strconv.FormatUint(uint64(userID), 10))
	}
	response := httptest.NewRecorder()
	r.ServeHTTP(response, request)
	return response
}

func avatarUpload(t *testing.T, r *gin.Engine, userID uint, name string, data []byte) string {
	t.Helper()
	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	part, err := writer.CreateFormFile("file", name)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = part.Write(data)
	_ = writer.Close()
	result := avatarRequest(r, userID, http.MethodPost, "/api/upload", writer.FormDataContentType(), body.Bytes())
	var uploaded struct{ URL string }
	if result.Code != http.StatusOK || json.Unmarshal(result.Body.Bytes(), &uploaded) != nil || uploaded.URL == "" {
		t.Fatalf("上传状态 %d，响应 %s", result.Code, result.Body)
	}
	return uploaded.URL
}

func saveAvatar(t *testing.T, r *gin.Engine, userID uint, avatar, code string, status int) services.AvatarURLs {
	t.Helper()
	body, _ := json.Marshal(gin.H{"avatar": avatar})
	result := avatarRequest(r, userID, http.MethodPut, "/api/user/avatar", "application/json", body)
	if result.Code != status || code != "" && !strings.Contains(result.Body.String(), code) {
		t.Fatalf("保存状态 %d，响应 %s，预期 %d %s", result.Code, result.Body, status, code)
	}
	var urls services.AvatarURLs
	if status == http.StatusOK {
		var payload map[string]json.RawMessage
		if err := json.Unmarshal(result.Body.Bytes(), &payload); err != nil ||
			json.Unmarshal(payload["avatar"], &urls.Avatar) != nil || urls.Avatar == "" ||
			json.Unmarshal(payload["avatar_animation_url"], &urls.Animation) != nil {
			t.Fatalf("保存响应缺少已提交的头像字段 %s", result.Body)
		}
	}
	return urls
}

func avatarProfile(t *testing.T, r *gin.Engine, userID uint, path string) models.PublicUserResponse {
	t.Helper()
	result := avatarRequest(r, userID, http.MethodGet, path, "", nil)
	var user models.PublicUserResponse
	if result.Code != http.StatusOK || json.Unmarshal(result.Body.Bytes(), &user) != nil {
		t.Fatalf("资料状态 %d，响应 %s", result.Code, result.Body)
	}
	return user
}

func avatarTestGIF(t *testing.T, edge, frames int) []byte {
	t.Helper()
	var buf bytes.Buffer
	colors := color.Palette{color.Transparent, color.RGBA{R: 200, A: 255}}
	rect := image.Rect(0, 0, edge, edge)
	animation := &gif.GIF{Config: image.Config{ColorModel: colors, Width: edge, Height: edge}}
	for i := 0; i < frames; i++ {
		frame := image.NewPaletted(rect, colors)
		if i > 0 {
			for y := edge / 4; y < edge*3/4; y++ {
				for x := edge / 4; x < edge*3/4; x++ {
					frame.SetColorIndex(x, y, 1)
				}
			}
		}
		animation.Image = append(animation.Image, frame)
		animation.Delay = append(animation.Delay, 15)
	}
	if err := gif.EncodeAll(&buf, animation); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func avatarTestPNG(t *testing.T) []byte {
	t.Helper()
	var buf bytes.Buffer
	if err := png.Encode(&buf, image.NewRGBA(image.Rect(0, 0, 4, 4))); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func TestUpdateAvatarVersionsSameUploadURL(t *testing.T) {
	db, r, _ := avatarTestRouter(t)
	user := newAvatarTestUser(t, db, "avatar-user", 0)
	raw := avatarUpload(t, r, user.ID, "avatar.png", avatarTestPNG(t))
	first := saveAvatar(t, r, user.ID, raw, "", http.StatusOK).Avatar
	second := saveAvatar(t, r, user.ID, raw, "", http.StatusOK).Avatar
	if !strings.HasPrefix(first, raw+"?v=") || !strings.HasPrefix(second, raw+"?v=") || first == second {
		t.Fatalf("两次头像地址未正确更新版本 %q、%q", first, second)
	}
}

func TestUpdateAvatarGIFLevelAndCover(t *testing.T) {
	db, r, dir := avatarTestRouter(t)
	user := newAvatarTestUser(t, db, "avatar-author", 2499)
	other := newAvatarTestUser(t, db, "avatar-other", 2500)
	raw := avatarUpload(t, r, user.ID, "masquerading.jpg", avatarTestGIF(t, 16, 2))
	saveAvatar(t, r, user.ID, raw, "avatar_level_required", http.StatusForbidden)
	saveAvatar(t, r, other.ID, raw, "invalid_avatar_file", http.StatusUnprocessableEntity)
	if result := avatarRequest(r, 0, http.MethodGet, raw, "", nil); result.Code != http.StatusNotFound {
		t.Fatalf("被拒绝的上传给出了公开地址，状态 %d", result.Code)
	}
	setExp := func(exp int) {
		t.Helper()
		if err := db.Model(&user).Update("exp", exp).Error; err != nil {
			t.Fatal(err)
		}
	}
	path := "/api/user/" + strconv.Itoa(int(user.ID))
	setExp(2500)
	saved := saveAvatar(t, r, user.ID, raw, "", http.StatusOK)
	public := avatarProfile(t, r, 0, path)
	self := avatarProfile(t, r, user.ID, "/api/user/profile")
	if !strings.Contains(public.Avatar, "_v2_thumb.png?v=") ||
		!strings.HasPrefix(public.AvatarAnimationURL, raw+"?v=") ||
		public.Avatar != self.Avatar || public.AvatarAnimationURL != self.AvatarAnimationURL ||
		public.Avatar != saved.Avatar || public.AvatarAnimationURL != saved.Animation {
		t.Fatalf("本人及公开资料没有提供匹配的封面和动图，public=%+v self=%+v", public, self)
	}
	cover := avatarRequest(r, 0, http.MethodGet, public.Avatar, "", nil)
	static, err := png.Decode(cover.Body)
	if cover.Code != http.StatusOK || err != nil {
		t.Fatalf("无 worker 时封面未就绪，状态 %d，解码 %v", cover.Code, err)
	}
	if _, _, _, a := static.At(0, 0).RGBA(); a != 0 {
		t.Fatalf("封面丢失透明度")
	}
	if red, _, _, a := static.At(8, 8).RGBA(); red == 0 || a == 0 {
		t.Fatalf("封面没有选用非空帧")
	}
	origin := avatarRequest(r, 0, http.MethodGet, public.AvatarAnimationURL, "", nil)
	animation, err := gif.DecodeAll(origin.Body)
	if origin.Code != http.StatusOK || err != nil || len(animation.Image) != 2 {
		t.Fatalf("无法读取动图，状态 %d，解码 %v", origin.Code, err)
	}
	saveAvatar(t, r, other.ID, raw, "invalid_avatar_file", http.StatusUnprocessableEntity)
	saveAvatar(t, r, user.ID, "https://example.invalid/avatar.gif", "invalid_avatar_file", http.StatusUnprocessableEntity)

	setExp(2499)
	lower := avatarProfile(t, r, 0, path)
	if lower.Avatar != public.Avatar || lower.AvatarAnimationURL != "" {
		t.Fatalf("降级后的资料没有降为原封面，%+v", lower)
	}
	setExp(2500)
	if restored := avatarProfile(t, r, 0, path); restored.AvatarAnimationURL != public.AvatarAnimationURL {
		t.Fatalf("重新升级后动图未恢复")
	}

	staticSaved := saveAvatar(t, r, user.ID, avatarUpload(t, r, user.ID, "static.png", avatarTestPNG(t)), "", http.StatusOK)
	if staticSaved.Animation != "" {
		t.Fatal("换成静图时保存响应必须清空动图地址")
	}
	if restored := avatarProfile(t, r, 0, path); restored.AvatarAnimationURL != "" || restored.Avatar == public.Avatar {
		t.Fatalf("换成静态后旧动图仍绑定，%+v", restored)
	}
	if obsolete := avatarRequest(r, 0, http.MethodGet, public.AvatarAnimationURL, "", nil); obsolete.Code != http.StatusNotFound {
		t.Fatalf("已替换且无公开引用的动图仍可读取，状态 %d，目录 %s", obsolete.Code, dir)
	}
}

func TestUpdateAvatarRejectsInvalidGIFWithoutReplacing(t *testing.T) {
	db, r, _ := avatarTestRouter(t)
	user := newAvatarTestUser(t, db, "avatar-limits", 2500)
	raw := avatarUpload(t, r, user.ID, "static.png", avatarTestPNG(t))
	saveAvatar(t, r, user.ID, raw, "", http.StatusOK)
	previous := avatarProfile(t, r, user.ID, "/api/user/profile").Avatar
	valid := avatarTestGIF(t, 16, 2)
	for _, tc := range []struct {
		name string
		data []byte
	}{
		{"too-wide", avatarTestGIF(t, 513, 2)},
		{"too-many-frames", avatarTestGIF(t, 16, 61)},
		{"missing-trailer", valid[:len(valid)-1]},
		{"too-large", append(append([]byte(nil), valid...), make([]byte, 3*1024*1024)...)},
	} {
		t.Run(tc.name, func(t *testing.T) {
			raw := avatarUpload(t, r, user.ID, tc.name+".gif", tc.data)
			saveAvatar(t, r, user.ID, raw, "invalid_avatar_image", http.StatusUnprocessableEntity)
			if current := avatarProfile(t, r, user.ID, "/api/user/profile"); current.Avatar != previous || current.AvatarAnimationURL != "" {
				t.Fatalf("拒绝无效 GIF 后头像发生改变 %+v", current)
			}
		})
	}
}

func TestMigrateLegacyAvatarGIF(t *testing.T) {
	db, r, dir := avatarTestRouter(t)
	cases := []struct {
		name     string
		exp      int
		edge     int
		siteURL  bool
		existing string
	}{
		{name: "active-gif", exp: 2500, edge: 16, siteURL: true},
		{name: "oversized", exp: 2500, edge: 513},
		{name: "missing", exp: 2500, existing: "/uploads/missing.gif?v=42"},
		{name: "external", exp: 2500, existing: "https://example.invalid/avatar.gif?old=1"},
	}
	for _, tc := range cases {
		user := newAvatarTestUser(t, db, tc.name, tc.exp)
		raw, old := "", tc.existing
		if tc.edge > 0 {
			raw = avatarUpload(t, r, user.ID, "legacy.gif", avatarTestGIF(t, tc.edge, 2))
			old = raw + "?v=legacy"
			if tc.siteURL {
				old = "https://sylulive.online" + old
			}
		}
		err := db.Transaction(func(tx *gorm.DB) error {
			if err := tx.Model(&user).Update("avatar", old).Error; err != nil {
				return err
			}
			return services.ClaimPublicImagePathsForUser(tx, user.ID, raw)
		})
		if err != nil {
			t.Fatal(err)
		}
	}
	stats, err := services.MigrateLegacyGIFAvatars(db, dir)
	if err != nil || stats.AnimationReady != 1 || stats.CoverOnly != 1 || stats.DefaultAvatar != 2 {
		t.Fatalf("迁移计数错误 %+v %v", stats, err)
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var user models.User
			if err := db.Where("student_id = ?", tc.name).First(&user).Error; err != nil {
				t.Fatal(err)
			}
			if tc.edge == 0 {
				if user.Avatar != "" || user.AvatarLegacyURL != tc.existing || user.AvatarAnimationURL != "" {
					t.Fatalf("缺失或外链应回退并精确保留旧地址，头像 %q 原地址 %q", user.Avatar, user.AvatarLegacyURL)
				}
				return
			}
			if !strings.HasSuffix(user.AvatarLegacyURL, ".gif?v=legacy") ||
				!strings.Contains(user.Avatar, "_v2_thumb.png?v=") ||
				(tc.siteURL && (!strings.HasPrefix(user.AvatarLegacyURL, "https://sylulive.online/") || user.AvatarAnimationURL == "")) {
				t.Fatalf("历史头像绑定异常，封面 %q 动图 %q 旧地址 %q", user.Avatar, user.AvatarAnimationURL, user.AvatarLegacyURL)
			}
			if !tc.siteURL && user.AvatarAnimationURL != "" {
				t.Fatal("超限 GIF 被公开为动态头像")
			}
			ids, err := services.FileIDsByPublicPaths(db, services.AvatarGIFReference(user))
			if err != nil || len(ids) != 1 {
				t.Fatalf("查找头像来源失败 %v %v", ids, err)
			}
			if err := db.Transaction(func(tx *gorm.DB) error {
				return services.ReconcileFilePublicAccess(tx, ids...)
			}); err != nil {
				t.Fatal(err)
			}
			response := avatarRequest(r, 0, http.MethodGet, user.Avatar, "", nil)
			if _, err := png.Decode(response.Body); response.Code != http.StatusOK || err != nil {
				t.Fatalf("迁移后 PNG 不可读，状态 %d，错误 %v", response.Code, err)
			}
			if !tc.siteURL {
				saveAvatar(t, r, user.ID, avatarUpload(t, r, user.ID, "static.png", avatarTestPNG(t)), "", http.StatusOK)
				again := models.User{}
				if err := db.First(&again, user.ID).Error; err != nil || again.AvatarLegacyURL != "" {
					t.Fatalf("更换头像后没有清除旧地址 %q %v", again.AvatarLegacyURL, err)
				}
				if oldCover := avatarRequest(r, 0, http.MethodGet, user.Avatar, "", nil); oldCover.Code != http.StatusNotFound {
					t.Fatalf("最后一个引用已清除，旧静态封面仍公开，状态 %d", oldCover.Code)
				}
			}
		})
	}
	if again, err := services.MigrateLegacyGIFAvatars(db, dir); err != nil || again != (services.LegacyGIFAvatarMigration{}) {
		t.Fatalf("重复启动重新修改了历史头像 %+v %v", again, err)
	}
}
