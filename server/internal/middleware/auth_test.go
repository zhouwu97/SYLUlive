package middleware

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/glebarez/sqlite"
	"github.com/golang-jwt/jwt/v5"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

func TestGenerateTokenUsesConfiguredAccessTTL(t *testing.T) {
	original := os.Getenv("ACCESS_TOKEN_TTL")
	t.Cleanup(func() { _ = os.Setenv("ACCESS_TOKEN_TTL", original) })
	if err := os.Setenv("ACCESS_TOKEN_TTL", "2h"); err != nil {
		t.Fatal(err)
	}
	token, err := GenerateToken(1, string(models.RoleUser), 0, "secret")
	if err != nil {
		t.Fatal(err)
	}
	claims := &Claims{}
	parsed, err := jwt.ParseWithClaims(token, claims, func(*jwt.Token) (interface{}, error) { return []byte("secret"), nil })
	if err != nil || !parsed.Valid {
		t.Fatalf("parse token: %v", err)
	}
	if d := time.Until(claims.ExpiresAt.Time); d < 119*time.Minute || d > 121*time.Minute {
		t.Fatalf("expiry=%v", d)
	}
}

func TestTokenFromRequestPrefersAuthorizationHeader(t *testing.T) {
	gin.SetMode(gin.TestMode)

	req := httptest.NewRequest(http.MethodGet, "/", nil)
	req.Header.Set("Authorization", "Bearer header-token")
	req.AddCookie(&http.Cookie{Name: "jwt", Value: "cookie-token"})

	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	c.Request = req

	if got := tokenFromRequest(c); got != "header-token" {
		t.Fatalf("tokenFromRequest() = %q, want header-token", got)
	}
}

func TestTokenFromRequestFallsBackToCookie(t *testing.T) {
	gin.SetMode(gin.TestMode)

	req := httptest.NewRequest(http.MethodGet, "/", nil)
	req.AddCookie(&http.Cookie{Name: "jwt", Value: "cookie-token"})

	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	c.Request = req

	if got := tokenFromRequest(c); got != "cookie-token" {
		t.Fatalf("tokenFromRequest() = %q, want cookie-token", got)
	}
}

func TestAuthMiddlewareErrorIncludesMachineCode(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	router := gin.New()
	router.GET("/private", AuthMiddleware(db, "secret"), func(c *gin.Context) {
		c.Status(http.StatusOK)
	})

	response := httptest.NewRecorder()
	router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/private", nil))

	if response.Code != http.StatusUnauthorized {
		t.Fatalf("status=%d, want %d", response.Code, http.StatusUnauthorized)
	}
	var body map[string]string
	if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if body["message"] == "" || body["code"] != "authentication_required" ||
		body["request_id"] == "" {
		t.Fatalf("unexpected auth error body: %#v", body)
	}
}

func TestAdminMiddlewareErrorIncludesMachineCode(t *testing.T) {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.GET("/admin", func(c *gin.Context) {
		c.Set("role", string(models.RoleUser))
	}, AdminMiddleware(), func(c *gin.Context) {
		c.Status(http.StatusOK)
	})

	response := httptest.NewRecorder()
	router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/admin", nil))

	if response.Code != http.StatusForbidden {
		t.Fatalf("status=%d, want %d", response.Code, http.StatusForbidden)
	}
	var body map[string]string
	if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if body["message"] == "" || body["code"] != "admin_required" ||
		body["request_id"] == "" {
		t.Fatalf("unexpected admin error body: %#v", body)
	}
}

func TestLegacyTokenUsesCurrentVersionWithoutLocalInvalidation(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}))
	user := models.User{StudentID: "version-user", PasswordHash: "hash", TokenVersion: 1}
	require.NoError(t, db.Create(&user).Error)
	router := gin.New()
	router.GET("/private", AuthMiddleware(db, "secret"), func(c *gin.Context) { c.Status(http.StatusNoContent) })
	request := func(version int) *httptest.ResponseRecorder {
		token, err := GenerateToken(user.ID, string(user.Role), version, "secret")
		require.NoError(t, err)
		req := httptest.NewRequest(http.MethodGet, "/private", nil)
		req.AddCookie(&http.Cookie{Name: "jwt", Value: token})
		res := httptest.NewRecorder()
		router.ServeHTTP(res, req)
		return res
	}
	require.Equal(t, 204, request(1).Code)
	require.NoError(t, db.Model(&user).Update("token_version", 2).Error)
	res := request(1)
	require.Equal(t, 401, res.Code)
	require.Contains(t, res.Body.String(), "token_version_expired")
	require.Equal(t, 204, request(2).Code)
	require.NoError(t, db.Migrator().RenameTable("users", "offline_users"))
	unavailable := request(2)
	require.Equal(t, http.StatusServiceUnavailable, unavailable.Code)
	require.Contains(t, unavailable.Body.String(), "auth_service_unavailable")
	require.NoError(t, db.Migrator().RenameTable("offline_users", "users"))
	require.Equal(t, http.StatusNoContent, request(2).Code)
}

func TestAuthMiddlewareHardModeBlocksRevokedConsentButKeepsPrivacyAccess(t *testing.T) {
	previousMode := legalConsentEnforcement
	SetLegalConsentEnforcement(LegalConsentEnforcementHard)
	defer SetLegalConsentEnforcement(previousMode)
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	if err := db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}); err != nil {
		t.Fatalf("migrate user: %v", err)
	}
	now := time.Now()
	user := models.User{StudentID: "withdrawn-user", PasswordHash: "hash", LegalConsentRevokedAt: &now}
	if err := db.Create(&user).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}
	token, err := GenerateToken(user.ID, string(models.RoleUser), user.TokenVersion, "secret")
	if err != nil {
		t.Fatalf("generate token: %v", err)
	}
	router := gin.New()
	router.GET("/api/private", AuthMiddleware(db, "secret"), func(c *gin.Context) { c.Status(http.StatusOK) })
	router.GET("/api/user/privacy/data", AuthMiddleware(db, "secret"), func(c *gin.Context) { c.Status(http.StatusOK) })

	privateRequest := httptest.NewRequest(http.MethodGet, "/api/private", nil)
	privateRequest.Header.Set("Authorization", "Bearer "+token)
	privateResponse := httptest.NewRecorder()
	router.ServeHTTP(privateResponse, privateRequest)
	if privateResponse.Code != http.StatusForbidden || !strings.Contains(privateResponse.Body.String(), "legal_consent_withdrawn") {
		t.Fatalf("private status=%d body=%s", privateResponse.Code, privateResponse.Body.String())
	}
	privacyRequest := httptest.NewRequest(http.MethodGet, "/api/user/privacy/data", nil)
	privacyRequest.Header.Set("Authorization", "Bearer "+token)
	privacyResponse := httptest.NewRecorder()
	router.ServeHTTP(privacyResponse, privacyRequest)
	if privacyResponse.Code != http.StatusOK {
		t.Fatalf("privacy status=%d body=%s", privacyResponse.Code, privacyResponse.Body.String())
	}
}

func TestAuthMiddlewareSoftModeAllowsLegacyUser(t *testing.T) {
	previousMode := legalConsentEnforcement
	SetLegalConsentEnforcement(LegalConsentEnforcementSoft)
	defer SetLegalConsentEnforcement(previousMode)
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	if err := db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}); err != nil {
		t.Fatalf("migrate user: %v", err)
	}
	user := models.User{StudentID: "legacy-user", PasswordHash: "hash"}
	if err := db.Create(&user).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}
	token, err := GenerateToken(user.ID, string(models.RoleUser), user.TokenVersion, "secret")
	if err != nil {
		t.Fatalf("generate token: %v", err)
	}
	router := gin.New()
	router.GET("/api/private", AuthMiddleware(db, "secret"), func(c *gin.Context) { c.Status(http.StatusNoContent) })
	request := httptest.NewRequest(http.MethodGet, "/api/private", nil)
	request.Header.Set("Authorization", "Bearer "+token)
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)
	if response.Code != http.StatusNoContent {
		t.Fatalf("soft mode status=%d body=%s", response.Code, response.Body.String())
	}
}

func TestAuthMiddlewareRequiresEduDataConsentForAuthorizedUser(t *testing.T) {
	previousMode := legalConsentEnforcement
	SetLegalConsentEnforcement(LegalConsentEnforcementHard)
	defer SetLegalConsentEnforcement(previousMode)
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	if err := db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}); err != nil {
		t.Fatalf("migrate database: %v", err)
	}
	user := models.User{StudentID: "edu-consent-user", PasswordHash: "hash", EduAuthorized: true, EduBound: true}
	if err := db.Create(&user).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}
	for _, document := range models.RequiredLegalDocuments(false) {
		if err := db.Create(&models.UserLegalConsent{
			UserID: user.ID, Document: document, Version: models.LegalDocumentVersion,
			AcceptedAt: time.Now(), Scene: "registration",
		}).Error; err != nil {
			t.Fatalf("create base consent %s: %v", document, err)
		}
	}
	// 不同场景的重复签署和旧版本都不能补足当前必签文档。
	for _, record := range []models.UserLegalConsent{
		{UserID: user.ID, Document: models.LegalDocumentUserAgreement, Version: models.LegalDocumentVersion, AcceptedAt: time.Now(), Scene: "login"},
		{UserID: user.ID, Document: models.LegalDocumentEduDataConsent, Version: "previous", AcceptedAt: time.Now(), Scene: "edu_binding"},
	} {
		if err := db.Create(&record).Error; err != nil {
			t.Fatal(err)
		}
	}
	token, err := GenerateToken(user.ID, string(models.RoleUser), user.TokenVersion, "secret")
	if err != nil {
		t.Fatalf("generate token: %v", err)
	}
	router := gin.New()
	router.GET("/api/private", AuthMiddleware(db, "secret"), func(c *gin.Context) { c.Status(http.StatusNoContent) })
	request := httptest.NewRequest(http.MethodGet, "/api/private", nil)
	request.Header.Set("Authorization", "Bearer "+token)
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)
	if response.Code != http.StatusForbidden || !strings.Contains(response.Body.String(), "legal_consent_required") {
		t.Fatalf("missing edu consent should be blocked: status=%d body=%s", response.Code, response.Body.String())
	}

	if err := db.Create(&models.UserLegalConsent{
		UserID: user.ID, Document: models.LegalDocumentEduDataConsent, Version: models.LegalDocumentVersion,
		AcceptedAt: time.Now(), Scope: "education", Scene: "edu_binding",
	}).Error; err != nil {
		t.Fatalf("create edu consent: %v", err)
	}
	response = httptest.NewRecorder()
	router.ServeHTTP(response, request)
	if response.Code != http.StatusNoContent {
		t.Fatalf("valid edu consent should pass: status=%d body=%s", response.Code, response.Body.String())
	}
	// 同一请求必须从同一个数据库快照读取账号状态与必需授权，切换教务状态不应混用两种文档集合。
	if err := db.Model(&models.User{}).Where("id = ?", user.ID).Update("edu_authorized", false).Error; err != nil {
		t.Fatal(err)
	}
	queries := 0
	if err := db.Callback().Query().After("gorm:query").Register("test:auth-reads", func(tx *gorm.DB) {
		if !tx.DryRun {
			queries++
		}
	}); err != nil {
		t.Fatal(err)
	}
	response = httptest.NewRecorder()
	router.ServeHTTP(response, request)
	if response.Code != http.StatusNoContent || queries != 1 {
		t.Fatalf("base consent: status=%d reads=%d", response.Code, queries)
	}
	if err := db.Model(&models.UserLegalConsent{}).Where("user_id = ? AND document = ?", user.ID, models.LegalDocumentPrivacyPolicy).Update("revoked_at", time.Now()).Error; err != nil {
		t.Fatal(err)
	}
	response = httptest.NewRecorder()
	router.ServeHTTP(response, request)
	if response.Code != http.StatusForbidden || !strings.Contains(response.Body.String(), "legal_consent_required") {
		t.Fatalf("extra edu consent cannot replace privacy consent: %d", response.Code)
	}
}

func TestOptionalAuthMiddlewareOffModePreservesIdentity(t *testing.T) {
	assertOptionalAuthIdentity(t, LegalConsentEnforcementOff, models.LegalConsentStateRequired, true)
}

func TestOptionalAuthMiddlewareSoftModePreservesLegacyIdentity(t *testing.T) {
	assertOptionalAuthIdentity(t, LegalConsentEnforcementSoft, models.LegalConsentStateRequired, true)
}

func TestOptionalAuthMiddlewareHardModeTreatsRevokedUserAsAnonymous(t *testing.T) {
	assertOptionalAuthIdentity(t, LegalConsentEnforcementHard, models.LegalConsentStateRevoked, false)
}

func TestOptionalAuthMiddlewareHardModeKeepsActiveUserIdentity(t *testing.T) {
	assertOptionalAuthIdentity(t, LegalConsentEnforcementHard, models.LegalConsentStateActive, true)
}

func TestRevokedSessionIsRejectedByRequiredAndOptionalAuth(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	if err := db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}, &models.RefreshToken{}); err != nil {
		t.Fatalf("migrate auth tables: %v", err)
	}
	user := models.User{StudentID: "revoked-session-user", PasswordHash: "hash", AccountStatus: "active"}
	if err := db.Create(&user).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}
	for _, document := range models.RequiredLegalDocuments(false) {
		if err := db.Create(&models.UserLegalConsent{
			UserID: user.ID, Document: document, Version: models.LegalDocumentVersion, AcceptedAt: time.Now(),
		}).Error; err != nil {
			t.Fatalf("create consent %s: %v", document, err)
		}
	}
	token, err := GenerateToken(user.ID, string(models.RoleUser), user.TokenVersion, "secret", "revoked-family")
	if err != nil {
		t.Fatalf("generate token: %v", err)
	}

	required := gin.New()
	required.GET("/private", AuthMiddleware(db, "secret"), func(c *gin.Context) { c.Status(http.StatusNoContent) })
	request := httptest.NewRequest(http.MethodGet, "/private", nil)
	request.Header.Set("Authorization", "Bearer "+token)
	response := httptest.NewRecorder()
	now := time.Now()
	for _, session := range []models.RefreshToken{
		{UserID: user.ID + 1, TokenFamily: "revoked-family", TokenHash: "other-user", ExpiresAt: now.Add(time.Hour)},
		{UserID: user.ID, TokenFamily: "revoked-family", TokenHash: "expired", ExpiresAt: now.Add(-time.Hour)},
		{UserID: user.ID, TokenFamily: "revoked-family", TokenHash: "current", ExpiresAt: now.Add(time.Hour)},
	} {
		if err := db.Create(&session).Error; err != nil {
			t.Fatal(err)
		}
	}
	required.ServeHTTP(response, request)
	if response.Code != http.StatusNoContent {
		t.Fatalf("active session: status=%d body=%s", response.Code, response.Body.String())
	}
	if err := db.Model(&models.RefreshToken{}).Where("token_hash = ?", "current").Update("revoked_at", now).Error; err != nil {
		t.Fatal(err)
	}
	response = httptest.NewRecorder()
	required.ServeHTTP(response, request)
	if response.Code != http.StatusUnauthorized || !strings.Contains(response.Body.String(), "session_revoked") {
		t.Fatalf("required auth accepted revoked session: status=%d body=%s", response.Code, response.Body.String())
	}

	optional := gin.New()
	optional.GET("/public", OptionalAuthMiddleware(db, "secret"), func(c *gin.Context) {
		_, exists := c.Get("user_id")
		c.JSON(http.StatusOK, gin.H{"has_identity": exists})
	})
	request = httptest.NewRequest(http.MethodGet, "/public", nil)
	request.Header.Set("Authorization", "Bearer "+token)
	response = httptest.NewRecorder()
	optional.ServeHTTP(response, request)
	if response.Code != http.StatusOK || !strings.Contains(response.Body.String(), `"has_identity":false`) {
		t.Fatalf("optional auth exposed revoked identity: status=%d body=%s", response.Code, response.Body.String())
	}
}

func assertOptionalAuthIdentity(t *testing.T, enforcement string, consentState models.LegalConsentState, wantIdentity bool) {
	t.Helper()
	previousMode := legalConsentEnforcement
	SetLegalConsentEnforcement(enforcement)
	defer SetLegalConsentEnforcement(previousMode)

	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	if err := db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}); err != nil {
		t.Fatalf("migrate user: %v", err)
	}

	user := models.User{StudentID: "optional-auth-user", PasswordHash: "hash"}
	if consentState == models.LegalConsentStateRevoked {
		now := time.Now()
		user.LegalConsentRevokedAt = &now
	}
	if err := db.Create(&user).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}
	if consentState == models.LegalConsentStateActive {
		for _, document := range models.RequiredLegalDocuments(false) {
			consent := models.UserLegalConsent{
				UserID:     user.ID,
				Document:   document,
				Version:    models.LegalDocumentVersion,
				AcceptedAt: time.Now(),
			}
			if err := db.Create(&consent).Error; err != nil {
				t.Fatalf("create consent %s: %v", document, err)
			}
		}
	}

	token, err := GenerateToken(user.ID, string(models.RoleUser), user.TokenVersion, "secret")
	if err != nil {
		t.Fatalf("generate token: %v", err)
	}
	router := gin.New()
	router.GET("/public", OptionalAuthMiddleware(db, "secret"), func(c *gin.Context) {
		_, exists := c.Get("user_id")
		c.JSON(http.StatusOK, gin.H{"has_identity": exists})
	})
	request := httptest.NewRequest(http.MethodGet, "/public", nil)
	request.Header.Set("Authorization", "Bearer "+token)
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)
	if response.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", response.Code, response.Body.String())
	}

	var body struct {
		HasIdentity bool `json:"has_identity"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if body.HasIdentity != wantIdentity {
		t.Fatalf("mode=%s consent=%s has_identity=%t want=%t", enforcement, consentState, body.HasIdentity, wantIdentity)
	}
}
