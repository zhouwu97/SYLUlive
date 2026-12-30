package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"io"
	"mime/multipart"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"

	"github.com/gin-gonic/gin"
	"github.com/glebarez/sqlite"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

type themeRouteFixture struct {
	db     *gorm.DB
	router *gin.Engine
	dir    string
	tokens map[uint]string
	zipV1  []byte
}

func makeRouteTestZip(t *testing.T, themeName string, motion bool) []byte {
	t.Helper()
	img := image.NewNRGBA(image.Rect(0, 0, 1080, 2340))
	row := make([]byte, 1080*4)
	for x := 0; x < 1080; x++ {
		row[x*4+0] = 40
		row[x*4+1] = 110
		row[x*4+2] = 190
		row[x*4+3] = 255
	}
	for y := 0; y < 2340; y++ {
		copy(img.Pix[y*img.Stride:y*img.Stride+1080*4], row)
	}
	var pBuf bytes.Buffer
	enc := png.Encoder{CompressionLevel: png.BestSpeed}
	require.NoError(t, enc.Encode(&pBuf, img))
	previewPNG := pBuf.Bytes()

	lightTokens := map[string]string{
		"primary": "#147C72", "onPrimary": "#FFFFFF", "primaryContainer": "#EAF6F3", "onPrimaryContainer": "#0F635B",
		"background": "#FFFAF4", "surface": "#FFFFFF", "surfaceElevated": "#FFFFFF", "surfaceMuted": "#F2F3F1",
		"card": "#FFFFFF", "cardBorder": "#E2EFEA", "textPrimary": "#1F2328", "textSecondary": "#6E757C",
		"textTertiary": "#9AA1A1", "textDisabled": "#B8BDBA", "divider": "#E8EEE9", "outline": "#E2EFEA",
		"inputFill": "#F2F3F1", "inputFillFocused": "#EFF4F1", "searchFill": "#F1F2F0", "tagBackground": "#EEF2F0",
		"tagText": "#0F635B", "navBackground": "#9EEDF0F5", "navSelected": "#1765DA", "navUnselected": "#4B525E",
		"appBarBackground": "#F4FBF8", "appBarForeground": "#161D1C", "bubbleIncoming": "#F0F1EF", "bubbleIncomingText": "#1F2328",
		"bubbleOutgoing": "#76C4FF", "bubbleOutgoingText": "#1F2328", "feedSectionSurface": "#E8F5F1",
		"feedFeaturedSurface": "#FFF3E0", "feedFeaturedText": "#D97706", "courseCardText": "#1F2328",
		"timetableGrid": "#0D000000", "timetableToday": "#00000000",
	}
	darkTokens := map[string]string{
		"primary": "#7ED6C5", "onPrimary": "#0F2622", "primaryContainer": "#162B28", "onPrimaryContainer": "#7ED6C5",
		"background": "#111315", "surface": "#1A1D1F", "surfaceElevated": "#232729", "surfaceMuted": "#24282A",
		"card": "#1A1D1F", "cardBorder": "#303638", "textPrimary": "#F2F4F3", "textSecondary": "#A7AFAB",
		"textTertiary": "#8E9894", "textDisabled": "#5A615D", "divider": "#252A2C", "outline": "#303638",
		"inputFill": "#24282A", "inputFillFocused": "#2B3033", "searchFill": "#24282A", "tagBackground": "#282D30",
		"tagText": "#90D5C7", "navBackground": "#B8252A32", "navSelected": "#84BAFF", "navUnselected": "#D1D5DB",
		"appBarBackground": "#0E1513", "appBarForeground": "#DDE4E1", "bubbleIncoming": "#262A2C", "bubbleIncomingText": "#F2F4F3",
		"bubbleOutgoing": "#80C4FC", "bubbleOutgoingText": "#111315", "feedSectionSurface": "#162B28",
		"feedFeaturedSurface": "#3A2A18", "feedFeaturedText": "#F2B15A", "courseCardText": "#FFFFFF",
		"timetableGrid": "#33FFFFFF", "timetableToday": "#00000000",
	}
	manifest := map[string]any{
		"formatVersion": 1,
		"minAppVersion": "1.0.0",
		"id":            uuid.NewString(),
		"version":       1,
		"name":          themeName,
		"description":   "路由联调测试主题",
		"author":        "作者",
		"tags":          []string{"清新", "简约"},
		"license":       "CC-BY-4.0",
		"preview":       map[string]string{"light": "preview/light.png", "dark": "preview/dark.png"},
		"light": map[string]any{
			"seedColor":     "#147C72",
			"schemeVariant": "tonalSpot",
			"tokens":        lightTokens,
			"coursePalette": []string{"#5B9BFF", "#38D178", "#C46CE0", "#FF7A7A", "#FFB042"},
		},
		"dark": map[string]any{
			"seedColor":     "#7ED6C5",
			"schemeVariant": "tonalSpot",
			"tokens":        darkTokens,
			"coursePalette": []string{"#2E62A6", "#1F7A4C", "#6E3A88", "#A43A3A", "#995C14"},
		},
	}

	var zBuf bytes.Buffer
	zw := zip.NewWriter(&zBuf)
	if motion {
		manifest["motionPreview"] = map[string]string{"light": "preview/demo.jpg"}
		manifest["light"].(map[string]any)["ambient"] = map[string]any{
			"type": "leaves", "count": 12, "periodMs": 6000, "pages": []string{"home"},
		}
		fp, err := zw.Create("preview/demo.jpg")
		require.NoError(t, err)
		require.NoError(t, jpeg.Encode(fp, image.NewRGBA(image.Rect(0, 0, 960, 720)), nil))
	}
	mRaw, err := json.Marshal(manifest)
	require.NoError(t, err)
	mw, err := zw.Create("manifest.json")
	require.NoError(t, err)
	_, err = mw.Write(mRaw)
	require.NoError(t, err)
	for _, p := range []string{"preview/light.png", "preview/dark.png"} {
		pw, err := zw.Create(p)
		require.NoError(t, err)
		_, err = pw.Write(previewPNG)
		require.NoError(t, err)
	}
	// 加一张未引用壁纸以扩大包体积，验证 Range 分片续传
	extraImg := image.NewNRGBA(image.Rect(0, 0, 64, 64))
	extraImg.SetNRGBA(0, 0, color.NRGBA{R: 12, G: 34, B: 56, A: 255})
	require.NoError(t, zw.Close())
	return zBuf.Bytes()
}

func newThemeRouteFixture(t *testing.T) *themeRouteFixture {
	return newThemeRouteFixtureOpt(t, true)
}

func newThemeRouteFixtureOpt(t *testing.T, buildZip bool) *themeRouteFixture {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	sqlDB, err := db.DB()
	require.NoError(t, err)
	sqlDB.SetMaxOpenConns(1)
	t.Cleanup(func() { _ = sqlDB.Close() })

	for i := 0; i < 2; i++ {
		require.NoError(t, db.AutoMigrate(
			&models.User{},
			&models.UserLegalConsent{},
			&models.AdminLog{},
			&models.AdminActionLog{},
			&models.Notification{},
			&models.Report{},
			&models.SystemConfig{},
			&models.ThemePack{}, &models.ThemePurchase{}, &models.AppSchemaMigration{}, &models.AcademicIdentityBinding{},
			&models.UserCheckInStat{}, &models.CheckInMakeupCardGrant{},
		))
	}
	require.NoError(t, db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_pending_report_target ON reports (reporter_id, target_type, target_id, target_key) WHERE status = 'pending'`).Error)

	middleware.SetLegalConsentEnforcement(middleware.LegalConsentEnforcementOff)
	t.Cleanup(func() {
		middleware.SetLegalConsentEnforcement(middleware.LegalConsentEnforcementSoft)
	})

	secret := "theme-routes-test-secret"
	var zipBytes []byte
	if buildZip {
		zipBytes = makeRouteTestZip(t, "海盐蓝测试", false)
	}
	f := &themeRouteFixture{
		db:     db,
		router: gin.New(),
		dir:    t.TempDir(),
		tokens: map[uint]string{},
		zipV1:  zipBytes,
	}
	f.router.Use(middleware.RequestBodyLimitMiddleware(
		1<<20,
		middleware.BodyLimitRule{Prefix: "/api/themes/submissions", Limit: services.ThemePackMaxRequestBodyBytes},
	))
	f.router.Use(middleware.IdempotencyMiddlewareWithJWT(db, secret))

	for id, role := range map[uint]models.Role{
		1: models.RoleUser,
		2: models.RoleUser,
		3: models.RoleAdmin,
		4: models.RoleAdmin,
	} {
		require.NoError(t, db.Create(&models.User{
			ID:            id,
			PasswordHash:  "fixture",
			Role:          role,
			AccountStatus: "active",
			Nickname:      fmt.Sprintf("用户-%d", id),
		}).Error)
		tok, err := middleware.GenerateToken(id, string(role), 0, secret)
		require.NoError(t, err)
		f.tokens[id] = tok
	}

	registerThemePackRoutes(f.router, db, f.dir, secret)
	reportHandler := handlers.NewReportHandler(db)
	reports := f.router.Group("/api/reports", middleware.AuthMiddleware(db, secret))
	reports.POST("", reportHandler.Create)
	reports.PUT("/:id/handle", middleware.AdminMiddleware(), reportHandler.Handle)

	return f
}

func (f *themeRouteFixture) req(method, path string, user uint, body io.Reader, headers map[string]string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, path, body)
	if user != 0 {
		r.Header.Set("Authorization", "Bearer "+f.tokens[user])
	}
	for k, v := range headers {
		r.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	f.router.ServeHTTP(w, r)
	return w
}

func (f *themeRouteFixture) submitPack(t *testing.T, user uint, idemKey, familyID string, zipBytes []byte) *httptest.ResponseRecorder {
	t.Helper()
	var body bytes.Buffer
	mw := multipart.NewWriter(&body)
	require.NoError(t, mw.WriteField("idempotencyKey", idemKey))
	if familyID != "" {
		require.NoError(t, mw.WriteField("familyId", familyID))
	}
	part, err := mw.CreateFormFile("package", "theme.sltheme")
	require.NoError(t, err)
	_, err = part.Write(zipBytes)
	require.NoError(t, err)
	require.NoError(t, mw.Close())

	return f.req(http.MethodPost, "/api/themes/submissions", user, &body, map[string]string{
		"Content-Type": mw.FormDataContentType(),
	})
}

func TestThemePackRoutesPermissionsCatalogVersionedDownloadAndRemoval(t *testing.T) {
	f := newThemeRouteFixture(t)

	// 1. 未登录投稿返回 401
	unauth := f.submitPack(t, 0, "idem-unauth-0001", "", f.zipV1)
	require.Equal(t, http.StatusUnauthorized, unauth.Code)

	// 2. 用户 1 投稿 v1：待审版本不出现在公开目录或个人作品页，他人读取私有包返回 404
	subV1 := f.submitPack(t, 1, "idem-user1-v1-0001", "", f.zipV1)
	require.Equal(t, http.StatusOK, subV1.Code)
	var v1Body map[string]any
	require.NoError(t, json.Unmarshal(subV1.Body.Bytes(), &v1Body))
	subV1ID := v1Body["id"].(string)
	familyID := v1Body["familyId"].(string)

	otherPriv := f.req(http.MethodGet, fmt.Sprintf("/api/themes/submissions/%s/package", subV1ID), 2, nil, nil)
	require.Equal(t, http.StatusNotFound, otherPriv.Code)
	otherPrev := f.req(http.MethodGet, fmt.Sprintf("/api/themes/submissions/%s/preview/light", subV1ID), 2, nil, nil)
	require.Equal(t, http.StatusNotFound, otherPrev.Code)

	ownerPriv := f.req(http.MethodGet, fmt.Sprintf("/api/themes/submissions/%s/package", subV1ID), 1, nil, nil)
	require.Equal(t, http.StatusOK, ownerPriv.Code)
	require.Contains(t, ownerPriv.Header().Get("Cache-Control"), "private")
	adminPriv := f.req(http.MethodGet, fmt.Sprintf("/api/themes/submissions/%s/package", subV1ID), 3, nil, nil)
	require.Equal(t, http.StatusOK, adminPriv.Code)

	catPending := f.req(http.MethodGet, "/api/themes", 0, nil, nil)
	require.Equal(t, http.StatusOK, catPending.Code)
	var catPendingBody struct {
		Items []map[string]any `json:"items"`
	}
	require.NoError(t, json.Unmarshal(catPending.Body.Bytes(), &catPendingBody))
	require.Empty(t, catPendingBody.Items)

	// 3. 管理员 3 审核通过 v1：目录出现 v1，验证 ETag 304 与 SHA-256 完整性
	revV1 := f.req(http.MethodPost, fmt.Sprintf("/api/admin/themes/%s/review", subV1ID), 3,
		bytes.NewBufferString(`{"approve":true}`),
		map[string]string{"Content-Type": "application/json"},
	)
	require.Equal(t, http.StatusOK, revV1.Code)

	catV1 := f.req(http.MethodGet, "/api/themes", 0, nil, nil)
	require.Equal(t, http.StatusOK, catV1.Code)
	catETag := catV1.Header().Get("ETag")
	require.NotEmpty(t, catETag)

	cat304 := f.req(http.MethodGet, "/api/themes", 0, nil, map[string]string{"If-None-Match": catETag})
	require.Equal(t, http.StatusNotModified, cat304.Code)

	var catV1Body struct {
		Items []map[string]any `json:"items"`
	}
	require.NoError(t, json.Unmarshal(catV1.Body.Bytes(), &catV1Body))
	require.Len(t, catV1Body.Items, 1)
	v1Entry := catV1Body.Items[0]
	v1PackageURL := v1Entry["packageUrl"].(string)
	v1SHA256 := v1Entry["packageSha256"].(string)

	require.Equal(t, http.StatusUnauthorized, f.req("GET", "/api/themes/library", 0, nil, nil).Code)
	require.JSONEq(t, `{"items":[]}`, f.req("GET", "/api/themes/library", 2, nil, nil).Body.String())
	purchaseURL := "/api/themes/" + familyID + "/purchase"
	require.Equal(t, http.StatusUnauthorized, f.req(http.MethodGet, v1PackageURL, 0, nil, nil).Code)
	require.Equal(t, http.StatusForbidden, f.req(http.MethodHead, v1PackageURL, 2, nil, nil).Code)
	require.Equal(t, http.StatusForbidden, f.req(http.MethodGet, v1PackageURL, 2, nil, map[string]string{"Range": "bytes=0-99"}).Code)
	require.Equal(t, http.StatusOK, f.req(http.MethodHead, v1PackageURL, 1, nil, nil).Code)
	require.Equal(t, http.StatusOK, f.req(http.MethodPost, purchaseURL, 1, nil, nil).Code)
	require.Equal(t, http.StatusConflict, f.req(http.MethodPost, purchaseURL, 2, nil, nil).Code)
	now := time.Now().In(time.FixedZone("CST", 8*3600))
	require.NoError(t, f.db.Create(&models.AcademicIdentityBinding{UserID: 1, StudentID: "author", ProviderID: models.AcademicProviderUndergraduate, VerificationMethod: models.AcademicVerificationMethodSchoolProfile, VerifiedAt: now}).Error)
	require.NoError(t, models.GrantCheckInMakeupCards(f.db, 2, now, 2))
	require.Equal(t, http.StatusConflict, f.req(http.MethodPost, purchaseURL, 2, nil, nil).Code)
	require.NoError(t, models.GrantCheckInMakeupCards(f.db, 2, now, 1))
	stale := f.req(http.MethodPost, purchaseURL+"?version=2", 2, nil, nil)
	require.Equal(t, http.StatusConflict, stale.Code)
	require.Contains(t, stale.Body.String(), "theme_conflict")
	for range 2 {
		resp := f.req(http.MethodPost, purchaseURL, 2, nil, nil)
		require.Equal(t, http.StatusOK, resp.Code, resp.Body.String())
		require.JSONEq(t, `{"owned":true,"price":3,"makeup_cards":0}`, resp.Body.String())
	}
	require.Equal(t, http.StatusForbidden, f.req(http.MethodGet, v1PackageURL, 4, nil, nil).Code)
	dlV1Full := f.req(http.MethodGet, v1PackageURL, 2, nil, nil)
	require.Equal(t, http.StatusOK, dlV1Full.Code)
	require.Equal(t, "private, no-store", dlV1Full.Header().Get("Cache-Control"))
	require.Equal(t, "bytes", dlV1Full.Header().Get("Accept-Ranges"))
	sumV1 := sha256.Sum256(dlV1Full.Body.Bytes())
	require.Equal(t, v1SHA256, hex.EncodeToString(sumV1[:]))

	pkgETag := dlV1Full.Header().Get("ETag")
	require.NotEmpty(t, pkgETag)
	dl304 := f.req(http.MethodGet, v1PackageURL, 2, nil, map[string]string{"If-None-Match": pkgETag})
	require.Equal(t, http.StatusNotModified, dl304.Code)
	require.Equal(t, "private, no-store", dl304.Header().Get("Cache-Control"))

	v1PreviewLightURL := fmt.Sprintf("/api/themes/%s/versions/1/preview/light", familyID)
	prevV1 := f.req(http.MethodGet, v1PreviewLightURL, 0, nil, nil)
	require.Equal(t, http.StatusOK, prevV1.Code)
	require.Equal(t, "public, no-cache", prevV1.Header().Get("Cache-Control"))
	require.Equal(t, "bytes", prevV1.Header().Get("Accept-Ranges"))
	prevETag := prevV1.Header().Get("ETag")
	require.NotEmpty(t, prevETag)
	prev304 := f.req(http.MethodGet, v1PreviewLightURL, 0, nil, map[string]string{"If-None-Match": prevETag})
	require.Equal(t, http.StatusNotModified, prev304.Code)

	// 4. 用户 1 发布 v2 并由管理员审核通过：此时通过旧的 v1 packageUrl 仍能下载 v1，且 Range 分片续传与完整包逐字节一致
	zipV2 := makeRouteTestZip(t, "海盐蓝二版", true)
	subV2 := f.submitPack(t, 1, "idem-user1-v2-0002", familyID, zipV2)
	require.Equal(t, http.StatusOK, subV2.Code)
	var v2SubBody map[string]any
	require.NoError(t, json.Unmarshal(subV2.Body.Bytes(), &v2SubBody))
	subV2ID := v2SubBody["id"].(string)
	privateMotion := "/api/themes/submissions/" + subV2ID + "/preview/light?variant=motion"
	publicMotion := "/api/themes/" + familyID + "/versions/2/preview/light?variant=motion"
	require.JSONEq(t, `{"motionVersion":1}`, f.req("GET", "/api/themes/capabilities", 0, nil, nil).Body.String())
	require.Equal(t, http.StatusNotFound, f.req("GET", publicMotion, 0, nil, nil).Code)
	require.Equal(t, http.StatusNotFound, f.req("GET", privateMotion, 2, nil, nil).Code)
	review := f.req("GET", privateMotion, 3, nil, nil)
	require.Equal(t, http.StatusOK, review.Code)
	require.Equal(t, "private, no-store", review.Header().Get("Cache-Control"))
	require.JSONEq(t, `{"items":[]}`, f.req("GET", "/api/themes?motion=1", 0, nil, nil).Body.String())

	// 管理员队列带出同家族已上架 v1 摘要
	adminQueue := f.req(http.MethodGet, "/api/admin/themes?status=pending", 3, nil, nil)
	require.Equal(t, http.StatusOK, adminQueue.Code)
	var queueBody struct {
		Items []map[string]any `json:"items"`
	}
	require.NoError(t, json.Unmarshal(adminQueue.Body.Bytes(), &queueBody))
	require.Len(t, queueBody.Items, 1)
	require.NotNil(t, queueBody.Items[0]["currentApproved"])

	revV2 := f.req(http.MethodPost, fmt.Sprintf("/api/admin/themes/%s/review", subV2ID), 3,
		bytes.NewBufferString(`{"approve":true}`),
		map[string]string{"Content-Type": "application/json"},
	)
	require.Equal(t, http.StatusOK, revV2.Code)
	demo := f.req("GET", publicMotion, 0, nil, nil)
	require.Equal(t, http.StatusOK, demo.Code)
	require.Equal(t, review.Body.Bytes(), demo.Body.Bytes())
	require.Equal(t, http.StatusNotFound, f.req("GET", strings.Replace(publicMotion, "light", "dark", 1), 0, nil, nil).Code)
	require.NotEqual(t, demo.Header().Get("ETag"), f.req("GET", strings.Split(publicMotion, "?")[0], 0, nil, nil).Header().Get("ETag"))
	motionList := f.req("GET", "/api/themes?motion=1", 0, nil, nil)
	require.NoError(t, json.Unmarshal(motionList.Body.Bytes(), &catV1Body))
	require.Len(t, catV1Body.Items, 1)
	require.Equal(t, map[string]any{"effects": []any{"ambient"}, "modes": []any{"light"}}, catV1Body.Items[0]["motion"])
	require.Equal(t, "1.7.23", catV1Body.Items[0]["minAppVersion"])

	fullBytes := dlV1Full.Body.Bytes()
	splitAt := len(fullBytes) / 2
	part1 := f.req(http.MethodGet, v1PackageURL, 2, nil, map[string]string{
		"Range": fmt.Sprintf("bytes=0-%d", splitAt-1),
	})
	require.Equal(t, http.StatusPartialContent, part1.Code)
	part2 := f.req(http.MethodGet, v1PackageURL, 2, nil, map[string]string{
		"Range": fmt.Sprintf("bytes=%d-%d", splitAt, len(fullBytes)-1),
	})
	require.Equal(t, http.StatusPartialContent, part2.Code)
	combined := append(append([]byte(nil), part1.Body.Bytes()...), part2.Body.Bytes()...)
	require.Equal(t, fullBytes, combined)

	// 5. ids 批量查询返回当前最新已上架版本 v2，并检查累计下载计数（完整下载 1 次 + Range bytes=0- 1 次 = 2，续传第 2 片不重复计数）
	batchResp := f.req(http.MethodGet, "/api/themes?ids="+familyID, 0, nil, nil)
	require.Equal(t, http.StatusOK, batchResp.Code)
	var batchBody struct {
		Items []map[string]any `json:"items"`
	}
	require.NoError(t, json.Unmarshal(batchResp.Body.Bytes(), &batchBody))
	require.Len(t, batchBody.Items, 1)
	require.Equal(t, float64(2), batchBody.Items[0]["version"])
	require.Equal(t, float64(2), batchBody.Items[0]["downloads"])
	lib := f.req("GET", "/api/themes/library", 2, nil, nil)
	require.Equal(t, "private, no-store", lib.Header().Get("Cache-Control"))
	require.JSONEq(t, batchResp.Body.String(), lib.Body.String())
	require.JSONEq(t, `{"items":[]}`, f.req("GET", "/api/themes/library", 4, nil, nil).Body.String())
	v2PackageURL := batchBody.Items[0]["packageUrl"].(string)

	require.Equal(t, http.StatusOK, f.req(http.MethodGet, v2PackageURL, 2, nil, nil).Code)
	require.JSONEq(t, `{"owned":true,"price":3,"makeup_cards":0}`, f.req(http.MethodGet, purchaseURL, 2, nil, nil).Body.String())
	balance, err := services.MakeupCardBalance(f.db, 1, now)
	require.NoError(t, err)
	require.Equal(t, 1, balance)
	var purchases int64
	require.NoError(t, f.db.Model(&models.ThemePurchase{}).Count(&purchases).Error)
	require.EqualValues(t, 1, purchases)

	// 旧版安装只能领取已在升级前上架的版本；不扣卡，也不触发作者奖励。
	var old models.ThemePack
	require.NoError(t, f.db.First(&old, "id = ?", subV1ID).Error)
	require.NoError(t, f.db.Create(&models.AppSchemaMigration{Version: models.CheckInWeeklyCardMigrationVersion, AppliedAt: *old.ReviewedAt}).Error)
	claim := func(body string) *httptest.ResponseRecorder {
		return f.req(http.MethodPost, "/api/themes/"+familyID+"/claim-installed", 4, strings.NewReader(body), map[string]string{"Content-Type": "application/json"})
	}
	require.Equal(t, 400, claim(`{"version":0}`).Code)
	require.JSONEq(t, `{"owned":false,"price":3,"makeup_cards":0}`, claim(`{"version":2}`).Body.String())
	require.JSONEq(t, `{"owned":false,"price":3,"makeup_cards":0}`, claim(`{"version":1,"installedAt":"2099-01-01T00:00:00Z"}`).Body.String())
	for range 2 {
		require.JSONEq(t, `{"owned":true,"price":3,"makeup_cards":0}`, claim(`{"version":1}`).Body.String())
	}
	require.Equal(t, http.StatusOK, f.req(http.MethodGet, v2PackageURL, 4, nil, nil).Code)
	balance, err = services.MakeupCardBalance(f.db, 1, now)
	require.NoError(t, err)
	require.Equal(t, 1, balance)

	// 6. 举报接口支持 target_type=theme（familyId）
	repResp := f.req(http.MethodPost, "/api/reports", 2,
		bytes.NewBufferString(fmt.Sprintf(`{"target_type":"theme","target_id":"%s","reason":"壁纸角落疑似带水印"}`, familyID)),
		map[string]string{"Content-Type": "application/json"},
	)
	require.Equal(t, http.StatusCreated, repResp.Code)

	// 7. 管理员下架后：目录、详情、v1/v2 包与预览图全部返回 404
	rmResp := f.req(http.MethodPost, fmt.Sprintf("/api/admin/themes/%s/remove", familyID), 3,
		bytes.NewBufferString(`{"reasonCode":"wallpaper_text","note":"核实含水印"}`),
		map[string]string{"Content-Type": "application/json"},
	)
	require.Equal(t, http.StatusOK, rmResp.Code)
	require.Equal(t, http.StatusNotFound, f.req("GET", publicMotion, 0, nil, nil).Code)

	catAfterRm := f.req(http.MethodGet, "/api/themes", 0, nil, nil)
	require.NoError(t, json.Unmarshal(catAfterRm.Body.Bytes(), &catPendingBody))
	require.Empty(t, catPendingBody.Items)
	require.Equal(t, http.StatusNotFound, f.req(http.MethodGet, "/api/themes/"+familyID, 0, nil, nil).Code)
	require.Equal(t, http.StatusNotFound, f.req(http.MethodGet, v1PackageURL, 2, nil, nil).Code)
	require.Equal(t, http.StatusNotFound, f.req(http.MethodGet, v1PackageURL, 2, nil, map[string]string{"If-None-Match": pkgETag}).Code)
	require.Equal(t, http.StatusNotFound, f.req(http.MethodGet, v2PackageURL, 2, nil, nil).Code)
	require.Equal(t, http.StatusNotFound, f.req(http.MethodGet, v1PreviewLightURL, 0, nil, nil).Code)
	require.Equal(t, http.StatusNotFound, f.req(http.MethodGet, v1PreviewLightURL, 0, nil, map[string]string{"If-None-Match": prevETag}).Code)
	require.Equal(t, http.StatusNotFound, f.req(http.MethodGet, fmt.Sprintf("/api/themes/%s/versions/2/preview/dark", familyID), 0, nil, nil).Code)

	// 8. 作者撤回已上架作品后，整个版本族不可下载
	subW1 := f.submitPack(t, 2, "idem-user2-w1-0001", "", f.zipV1)
	require.Equal(t, http.StatusOK, subW1.Code)
	var w1Body map[string]any
	require.NoError(t, json.Unmarshal(subW1.Body.Bytes(), &w1Body))
	w1ID := w1Body["id"].(string)
	wFam := w1Body["familyId"].(string)

	require.Equal(t, http.StatusOK, f.req(http.MethodPost, fmt.Sprintf("/api/admin/themes/%s/review", w1ID), 3,
		bytes.NewBufferString(`{"approve":true}`),
		map[string]string{"Content-Type": "application/json"},
	).Code)

	subW2 := f.submitPack(t, 2, "idem-user2-w2-0002", wFam, f.zipV1)
	require.Equal(t, http.StatusOK, subW2.Code)
	var w2Body map[string]any
	require.NoError(t, json.Unmarshal(subW2.Body.Bytes(), &w2Body))
	w2ID := w2Body["id"].(string)
	require.Equal(t, http.StatusOK, f.req(http.MethodPost, fmt.Sprintf("/api/admin/themes/%s/review", w2ID), 3,
		bytes.NewBufferString(`{"approve":true}`),
		map[string]string{"Content-Type": "application/json"},
	).Code)

	withdrawResp := f.req(http.MethodPost, fmt.Sprintf("/api/themes/submissions/%s/withdraw", w2ID), 2, nil, nil)
	require.Equal(t, http.StatusOK, withdrawResp.Code)
	require.Equal(t, http.StatusNotFound, f.req(http.MethodGet, fmt.Sprintf("/api/themes/%s/versions/1/package", wFam), 2, nil, nil).Code)
	require.Equal(t, http.StatusNotFound, f.req(http.MethodGet, fmt.Sprintf("/api/themes/%s/versions/2/package", wFam), 2, nil, nil).Code)
	require.Equal(t, http.StatusNotFound, f.req(http.MethodGet, "/api/themes/"+wFam, 0, nil, nil).Code)

	redir := f.req(http.MethodGet, "/theme/"+wFam, 0, nil, nil)
	require.Equal(t, http.StatusFound, redir.Code)
	require.Equal(t, "/web/theme/"+wFam, redir.Header().Get("Location"))
	require.Equal(t, http.StatusNotFound, f.req(http.MethodGet, "/theme/not-a-uuid", 0, nil, nil).Code)
}

func TestThemePackRoutesSubmissionAndReviewNotifications(t *testing.T) {
	f := newThemeRouteFixture(t)
	require.NoError(t, f.db.Model(&models.User{}).Where("id = ?", 1).UpdateColumn("exp", 25).Error)
	checkAuthorExp := func(want int) {
		t.Helper()
		var author models.User
		require.NoError(t, f.db.First(&author, 1).Error)
		require.Equal(t, want, author.Exp)
	}
	notifications := handlers.NewNotificationHandler(f.db)
	group := f.router.Group("/api/notifications", middleware.AuthMiddleware(f.db, "theme-routes-test-secret"))
	group.GET("", notifications.GetNotifications)
	group.GET("/unread-count", notifications.GetUnreadCount)
	group.POST("/read", notifications.MarkAllRead)
	require.NoError(t, f.db.Create(&models.User{ID: 5, Nickname: "已停用管理员", Role: models.RoleAdmin, AccountStatus: "deactivated", PasswordHash: "fixture"}).Error)
	require.NoError(t, f.db.Create(&models.User{ID: 6, Nickname: "超级管理员", Role: models.RoleSuperAdmin, AccountStatus: "active", PasswordHash: "fixture"}).Error)

	list := func(user uint) []models.Notification {
		res := f.req(http.MethodGet, "/api/notifications", user, nil, nil)
		require.Equal(t, http.StatusOK, res.Code, res.Body.String())
		var items []models.Notification
		require.NoError(t, json.Unmarshal(res.Body.Bytes(), &items))
		return items
	}
	unread := func(user uint) int {
		res := f.req(http.MethodGet, "/api/notifications/unread-count", user, nil, nil)
		require.Equal(t, http.StatusOK, res.Code)
		var body struct{ Count int }
		require.NoError(t, json.Unmarshal(res.Body.Bytes(), &body))
		return body.Count
	}
	submit := func(user uint, key, family string) models.ThemePack {
		res := f.submitPack(t, user, key, family, f.zipV1)
		require.Equal(t, http.StatusOK, res.Code, res.Body.String())
		var body struct{ ID string }
		require.NoError(t, json.Unmarshal(res.Body.Bytes(), &body))
		var pack models.ThemePack
		require.NoError(t, f.db.First(&pack, "id = ?", body.ID).Error)
		return pack
	}

	first := submit(1, "notify-theme-first-001", "")
	for _, adminID := range []uint{3, 4, 6} {
		var items []models.Notification
		require.NoError(t, f.db.Where("user_id = ?", adminID).Find(&items).Error)
		require.Len(t, items, 1)
		require.Equal(t, "theme_pending", items[0].Type)
		require.Equal(t, uint(1), items[0].FromUID)
		require.Contains(t, items[0].Content, first.Name)
		require.False(t, items[0].IsRead)
	}
	require.Equal(t, 1, unread(3))
	require.Empty(t, list(1))
	require.Empty(t, list(2))
	var inactiveCount int64
	require.NoError(t, f.db.Model(&models.Notification{}).Where("user_id = ?", 5).Count(&inactiveCount).Error)
	require.Zero(t, inactiveCount)

	// 重发同一申请不重复通知，越权审核不产生结果通知。
	require.Equal(t, first.ID, submit(1, "notify-theme-first-001", "").ID)
	require.Len(t, list(3), 1)
	path := "/api/admin/themes/" + first.ID + "/review"
	rejectedBody := `{"approve":false,"reasonCode":"quality","note":"页头文字被背景遮挡，请修改"}`
	require.Equal(t, http.StatusForbidden, f.req(http.MethodPost, path, 2, strings.NewReader(rejectedBody), map[string]string{"Content-Type": "application/json"}).Code)
	require.Empty(t, list(1))
	require.Equal(t, http.StatusOK, f.req(http.MethodPost, path, 3, strings.NewReader(rejectedBody), map[string]string{"Content-Type": "application/json"}).Code)
	items := list(1)
	require.Len(t, items, 1)
	require.Equal(t, "theme_review", items[0].Type)
	require.Contains(t, items[0].Content, services.ThemeReviewReasonMessages["quality"])
	require.Contains(t, items[0].Content, "页头文字被背景遮挡，请修改")
	require.Equal(t, 1, unread(1))
	require.Equal(t, http.StatusConflict, f.req(http.MethodPost, path, 4, strings.NewReader(rejectedBody), map[string]string{"Content-Type": "application/json"}).Code)
	require.Len(t, list(1), 1)
	checkAuthorExp(25)

	second := submit(1, "notify-theme-update-002", first.FamilyID)
	require.Equal(t, http.StatusOK, f.req(http.MethodPost, "/api/admin/themes/"+second.ID+"/review", 4, strings.NewReader(`{"approve":true}`), map[string]string{"Content-Type": "application/json"}).Code)
	items = list(1)
	require.Len(t, items, 2)
	require.Contains(t, items[0].Content, "v2 已审核通过并上架")
	require.Contains(t, items[0].Content, "获得 50 经验")
	checkAuthorExp(75)
	require.Equal(t, 2, unread(1))
	require.Equal(t, http.StatusOK, f.req(http.MethodPost, "/api/notifications/read", 1, nil, nil).Code)
	require.Zero(t, unread(1))
	require.Len(t, list(1), 2)
	require.Equal(t, 2, unread(3))

	// 管理员自己的投稿交由其他管理员处理，不给自己发待审通知。
	submit(3, "notify-theme-admin-003", "")
	require.Len(t, list(3), 2)
	require.Len(t, list(4), 3)
}

func TestThemePackRoutesNotificationFailureRollsBackSubmissionAndReview(t *testing.T) {
	f := newThemeRouteFixture(t)
	failNotification := true
	const callback = "test:fail_theme_notification"
	require.NoError(t, f.db.Callback().Create().Before("gorm:create").Register(callback, func(tx *gorm.DB) {
		if failNotification && tx.Statement.Schema != nil && tx.Statement.Schema.Table == "notifications" {
			tx.AddError(fmt.Errorf("notification write unavailable"))
		}
	}))
	t.Cleanup(func() { _ = f.db.Callback().Create().Remove(callback) })

	res := f.submitPack(t, 1, "notify-theme-retry-001", "", f.zipV1)
	require.Equal(t, http.StatusInternalServerError, res.Code)
	var count int64
	require.NoError(t, f.db.Model(&models.ThemePack{}).Count(&count).Error)
	require.Zero(t, count)
	require.NoError(t, f.db.Model(&models.Notification{}).Count(&count).Error)
	require.Zero(t, count)
	entries, err := os.ReadDir(f.dir + "/.theme-packs")
	require.NoError(t, err)
	require.Empty(t, entries)

	failNotification = false
	res = f.submitPack(t, 1, "notify-theme-retry-001", "", f.zipV1)
	require.Equal(t, http.StatusOK, res.Code, res.Body.String())
	require.NoError(t, f.db.Model(&models.ThemePack{}).Count(&count).Error)
	require.EqualValues(t, 1, count)
	require.NoError(t, f.db.Model(&models.Notification{}).Count(&count).Error)
	require.EqualValues(t, 2, count)

	var pack models.ThemePack
	require.NoError(t, f.db.First(&pack).Error)
	review := func() int {
		return f.req(http.MethodPost, "/api/admin/themes/"+pack.ID+"/review", 3,
			strings.NewReader(`{"approve":true}`), map[string]string{"Content-Type": "application/json"}).Code
	}
	failNotification = true
	require.Equal(t, http.StatusInternalServerError, review())
	require.NoError(t, f.db.First(&pack).Error)
	require.Equal(t, models.ThemeStatusPending, pack.Status)
	var author models.User
	require.NoError(t, f.db.First(&author, 1).Error)
	require.Zero(t, author.Exp)
	failNotification = false
	require.Equal(t, http.StatusOK, review())
	require.NoError(t, f.db.First(&author, 1).Error)
	require.Equal(t, 50, author.Exp)
}

func TestThemeLoopbackHarness(t *testing.T) {
	if os.Getenv("SYLU_THEME_LOOPBACK_HARNESS") != "1" {
		return
	}
	f := newThemeRouteFixtureOpt(t, false)
	require.NoError(t, models.GrantCheckInMakeupCards(f.db, 2, time.Now().Add(-24*time.Hour), 3))
	done := make(chan struct{})
	var stopOnce sync.Once
	f.router.POST("/__harness/stop", func(c *gin.Context) {
		c.Status(http.StatusOK)
		stopOnce.Do(func() { close(done) })
	})

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	require.NoError(t, err)
	srv := &http.Server{Handler: f.router}
	go func() { _ = srv.Serve(ln) }()
	defer func() { _ = srv.Close() }()

	readyPayload, err := json.Marshal(map[string]any{
		"baseUrl": fmt.Sprintf("http://%s/api", ln.Addr().String()),
		"tokens": map[string]string{
			"user1":  f.tokens[1],
			"user2":  f.tokens[2],
			"admin1": f.tokens[3],
			"admin2": f.tokens[4],
		},
	})
	require.NoError(t, err)
	fmt.Printf("HARNESS_READY %s\n", string(readyPayload))

	select {
	case <-done:
	case <-time.After(3 * time.Minute):
	}
}
