package middleware

import (
	"bytes"
	"fmt"
	"io"
	"log"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/glebarez/sqlite"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
	"shenliyuan/internal/models"
)

func TestIdempotencyMultipartCommentReplayAndPayloadConflict(t *testing.T) {
	db := openIdempotencyTestDB(t)
	var calls int
	router := newIdempotencyTestRouter(t, db, func(c *gin.Context) {
		calls++
		if c.PostForm("content") != "评论 boundary-a" || c.PostForm("file_ids") != "12" {
			t.Fatalf("表单未完整传递到业务层")
		}
		c.JSON(http.StatusCreated, gin.H{"id": calls})
	})
	request := func(boundary, content string) *httptest.ResponseRecorder {
		var body bytes.Buffer
		writer := multipart.NewWriter(&body)
		if err := writer.SetBoundary(boundary); err != nil {
			t.Fatal(err)
		}
		if err := writer.WriteField("content", content); err != nil {
			t.Fatal(err)
		}
		if err := writer.WriteField("file_ids", "12"); err != nil {
			t.Fatal(err)
		}
		if err := writer.Close(); err != nil {
			t.Fatal(err)
		}
		req := requestWithKey(http.MethodPost, "/write", "comment-retry", body.String())
		req.Header.Set("Content-Type", writer.FormDataContentType())
		response := httptest.NewRecorder()
		router.ServeHTTP(response, req)
		return response
	}
	first := request("boundary-a", "评论 boundary-a")
	retry := request("boundary-b", "评论 boundary-a")
	changed := request("boundary-b", "评论 boundary-b")
	if first.Code != 201 || retry.Code != 201 || first.Body.String() != retry.Body.String() || changed.Code != 409 || calls != 1 {
		t.Fatalf("statuses=%d/%d/%d calls=%d", first.Code, retry.Code, changed.Code, calls)
	}
}

func TestIdempotencyMultipartStillEnforcesBodyLimit(t *testing.T) {
	for _, unknownLength := range []bool{false, true} {
		db := openIdempotencyTestDB(t)
		router := newIdempotencyTestRouter(t, db, func(c *gin.Context) { t.Fatal("超大请求进入业务层") })
		req := requestWithKey(http.MethodPost, "/write", "large", strings.Repeat("x", idempotencyMaxBodySize+1))
		req.Header.Set("Content-Type", "multipart/form-data; boundary=test")
		if unknownLength {
			req.ContentLength = -1
		}
		response := httptest.NewRecorder()
		router.ServeHTTP(response, req)
		if response.Code != 413 {
			t.Fatalf("status=%d", response.Code)
		}
	}
}

func newIdempotencyTestRouter(t *testing.T, db *gorm.DB, handler gin.HandlerFunc) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(IdempotencyMiddleware(db))
	router.POST("/write", handler)
	router.GET("/read", handler)
	return router
}

func openIdempotencyTestDB(t *testing.T) *gorm.DB {
	t.Helper()
	db, err := gorm.Open(sqlite.Open(filepath.Join(t.TempDir(), "idempotency.db")), &gorm.Config{})
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	sqlDB, err := db.DB()
	if err != nil {
		t.Fatalf("get sqlite db: %v", err)
	}
	sqlDB.SetMaxOpenConns(8)
	t.Cleanup(func() { _ = sqlDB.Close() })
	if err := models.EnsureIdempotencySchema(db); err != nil {
		t.Fatalf("migrate idempotency schema: %v", err)
	}
	return db
}

func requestWithKey(method, path, key, body string) *http.Request {
	req := httptest.NewRequest(method, path, bytes.NewBufferString(body))
	req.Header.Set("Authorization", "Bearer test-token")
	if key != "" {
		req.Header.Set("Idempotency-Key", key)
	}
	req.Header.Set("Content-Type", "application/json")
	return req
}

func TestIdempotencyMiddlewareReplaysCompletedResponse(t *testing.T) {
	db := openIdempotencyTestDB(t)
	var calls atomic.Int32
	router := newIdempotencyTestRouter(t, db, func(c *gin.Context) {
		calls.Add(1)
		c.JSON(http.StatusCreated, gin.H{"id": 7, "status": "created"})
	})

	first := httptest.NewRecorder()
	router.ServeHTTP(first, requestWithKey(http.MethodPost, "/write", "create-1", `{"title":"x"}`))
	second := httptest.NewRecorder()
	router.ServeHTTP(second, requestWithKey(http.MethodPost, "/write", "create-1", `{"title":"x"}`))

	if first.Code != http.StatusCreated || second.Code != http.StatusCreated {
		t.Fatalf("statuses=%d,%d, want 201,201", first.Code, second.Code)
	}
	if first.Body.String() != second.Body.String() {
		t.Fatalf("replayed body=%q, first=%q", second.Body.String(), first.Body.String())
	}
	if calls.Load() != 1 {
		t.Fatalf("handler calls=%d, want 1", calls.Load())
	}
}

func TestIdempotencyMiddlewareConcurrentSameKeyRunsOnce(t *testing.T) {
	db := openIdempotencyTestDB(t)
	started := make(chan struct{})
	release := make(chan struct{})
	var once sync.Once
	var calls atomic.Int32
	router := newIdempotencyTestRouter(t, db, func(c *gin.Context) {
		calls.Add(1)
		once.Do(func() { close(started) })
		<-release
		c.JSON(http.StatusOK, gin.H{"ok": true})
	})

	first := httptest.NewRecorder()
	firstDone := make(chan struct{})
	go func() {
		router.ServeHTTP(first, requestWithKey(http.MethodPost, "/write", "same-1", `{"value":1}`))
		close(firstDone)
	}()
	select {
	case <-started:
	case <-time.After(time.Second):
		t.Fatal("first request did not reach handler")
	}

	second := httptest.NewRecorder()
	secondDone := make(chan struct{})
	go func() {
		router.ServeHTTP(second, requestWithKey(http.MethodPost, "/write", "same-1", `{"value":1}`))
		close(secondDone)
	}()

	time.Sleep(50 * time.Millisecond)
	close(release)
	<-firstDone
	<-secondDone

	if first.Code != http.StatusOK || second.Code != http.StatusOK {
		t.Fatalf("statuses=%d,%d, want 200,200", first.Code, second.Code)
	}
	if first.Body.String() != second.Body.String() || calls.Load() != 1 {
		t.Fatalf("concurrent replay body/calls mismatch: first=%q second=%q calls=%d", first.Body.String(), second.Body.String(), calls.Load())
	}
}

func TestConcurrentIdempotentWritesKeepAuthRejection(t *testing.T) {
	db := openIdempotencyTestDB(t)
	started := make(chan struct{})
	observed := make(chan struct{})
	var enter, observe sync.Once
	// 让第一个请求在同键请求已读到 processing 后才进入认证，固定释放和重读的顺序。
	require.NoError(t, db.Callback().Query().After("gorm:query").Register("test:observe_pending", func(tx *gorm.DB) {
		if row, ok := tx.Statement.Dest.(*models.IdempotencyRecord); ok && row.State == models.IdempotencyStateProcessing {
			observe.Do(func() { close(observed) })
		}
	}))
	r := gin.New()
	r.Use(IdempotencyMiddleware(db))
	r.POST("/write", func(c *gin.Context) {
		enter.Do(func() {
			close(started)
			select {
			case <-observed:
			case <-time.After(3 * time.Second):
				t.Error("second request never observed the pending write")
			}
		})
	}, AuthMiddleware(db, "secret"), func(c *gin.Context) {
		t.Error("invalid token reached the handler")
	})

	results := make(chan *httptest.ResponseRecorder, 2)
	send := func() {
		res := httptest.NewRecorder()
		r.ServeHTTP(res, requestWithKey(http.MethodPost, "/write", "same-denial", "{}"))
		results <- res
	}
	go send()
	select {
	case <-started:
	case <-time.After(3 * time.Second):
		t.Fatal("first request did not reach authentication")
	}
	send()
	for range 2 {
		res := <-results
		require.Equal(t, http.StatusUnauthorized, res.Code, res.Body.String())
		require.Contains(t, res.Body.String(), "invalid_token")
		require.Empty(t, res.Header().Get("Idempotency-Replay"))
	}
}

func TestIdempotencyStorageFailureDoesNotRunWrite(t *testing.T) {
	db := openIdempotencyTestDB(t)
	require.NoError(t, db.Exec("CREATE TRIGGER reject_write BEFORE INSERT ON idempotency_records BEGIN SELECT RAISE(ABORT, 'store failure'); END").Error)
	r := newIdempotencyTestRouter(t, db, func(c *gin.Context) {
		t.Error("write ran without a reservation")
	})
	res := httptest.NewRecorder()
	r.ServeHTTP(res, requestWithKey(http.MethodPost, "/write", "unavailable", "{}"))
	require.Equal(t, http.StatusInternalServerError, res.Code)
	require.Contains(t, res.Body.String(), "idempotency_store_unavailable")
}

func TestIdempotencyMiddlewareRejectsChangedPayloadAndKeepsDifferentKeysIndependent(t *testing.T) {
	db := openIdempotencyTestDB(t)
	var calls atomic.Int32
	router := newIdempotencyTestRouter(t, db, func(c *gin.Context) {
		calls.Add(1)
		c.JSON(http.StatusOK, gin.H{"calls": calls.Load()})
	})

	first := httptest.NewRecorder()
	router.ServeHTTP(first, requestWithKey(http.MethodPost, "/write", "key-a", `{"value":1}`))
	changed := httptest.NewRecorder()
	router.ServeHTTP(changed, requestWithKey(http.MethodPost, "/write", "key-a", `{"value":2}`))
	different := httptest.NewRecorder()
	router.ServeHTTP(different, requestWithKey(http.MethodPost, "/write", "key-b", `{"value":2}`))

	if changed.Code != http.StatusConflict {
		t.Fatalf("changed payload status=%d, want 409 body=%s", changed.Code, changed.Body.String())
	}
	if different.Code != http.StatusOK || calls.Load() != 2 {
		t.Fatalf("different key status/calls=%d/%d, want 200/2", different.Code, calls.Load())
	}
}

func TestIdempotencyMiddlewareCanonicalizesJSONObjectKeyOrder(t *testing.T) {
	db := openIdempotencyTestDB(t)
	var calls atomic.Int32
	router := newIdempotencyTestRouter(t, db, func(c *gin.Context) {
		calls.Add(1)
		c.JSON(http.StatusCreated, gin.H{"id": 42})
	})

	first := httptest.NewRecorder()
	router.ServeHTTP(first, requestWithKey(http.MethodPost, "/write", "canonical-json", `{"b":2,"a":1}`))
	second := httptest.NewRecorder()
	router.ServeHTTP(second, requestWithKey(http.MethodPost, "/write", "canonical-json", "{\n  \"a\": 1, \"b\": 2\n}"))

	if first.Code != http.StatusCreated || second.Code != http.StatusCreated {
		t.Fatalf("statuses=%d,%d, want 201,201; second body=%s", first.Code, second.Code, second.Body.String())
	}
	if first.Body.String() != second.Body.String() || calls.Load() != 1 {
		t.Fatalf("canonical replay mismatch: first=%q second=%q calls=%d", first.Body.String(), second.Body.String(), calls.Load())
	}
}

func TestIdempotencyMiddlewareScopesSameKeyByUser(t *testing.T) {
	db := openIdempotencyTestDB(t)
	var calls atomic.Int32
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Set("user_id", c.GetHeader("X-Test-User"))
		c.Next()
	})
	router.Use(IdempotencyMiddleware(db))
	router.POST("/write", func(c *gin.Context) {
		id := calls.Add(1)
		c.JSON(http.StatusCreated, gin.H{"call": id})
	})

	request := func(user string) *httptest.ResponseRecorder {
		recorder := httptest.NewRecorder()
		req := requestWithKey(http.MethodPost, "/write", "same-key-different-user", `{"value":1}`)
		req.Header.Set("X-Test-User", user)
		router.ServeHTTP(recorder, req)
		return recorder
	}

	first := request("user-a")
	second := request("user-b")
	if first.Code != http.StatusCreated || second.Code != http.StatusCreated {
		t.Fatalf("statuses=%d,%d, want 201,201", first.Code, second.Code)
	}
	if calls.Load() != 2 {
		t.Fatalf("same key crossed user scope: handler calls=%d, want 2", calls.Load())
	}
}

func TestIdempotencyMiddlewareWithJWTKeepsUserScopeAcrossTokenRotation(t *testing.T) {
	db := openIdempotencyTestDB(t)
	if err := db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}, &models.RefreshToken{}); err != nil {
		t.Fatalf("migrate auth state: %v", err)
	}
	user := models.User{StudentID: "idempotency-user", PasswordHash: "hash", Role: models.RoleUser}
	if err := db.Create(&user).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}
	for _, family := range []string{"one", "two"} {
		require.NoError(t, db.Create(&models.RefreshToken{UserID: user.ID, TokenFamily: family, TokenHash: family, ExpiresAt: time.Now().Add(time.Hour)}).Error)
	}
	tokenOne, err := GenerateToken(user.ID, string(user.Role), user.TokenVersion, "idempotency-secret", "one")
	if err != nil {
		t.Fatalf("generate first token: %v", err)
	}
	tokenTwo, err := GenerateToken(user.ID, string(user.Role), user.TokenVersion, "idempotency-secret", "two")
	if err != nil {
		t.Fatalf("generate rotated token: %v", err)
	}

	require.NotEqual(t, tokenOne, tokenTwo)
	var calls atomic.Int32
	router := gin.New()
	router.Use(AuthMiddleware(db, "idempotency-secret"), IdempotencyWithReplayCheck(db, "idempotency-secret", "", func(c *gin.Context, id uint) (bool, error) {
		return id == 73 && c.GetUint("user_id") == user.ID, nil
	}))
	router.POST("/write", func(c *gin.Context) {
		calls.Add(1)
		c.JSON(http.StatusCreated, gin.H{"created": true, "id": 73})
	})
	requestWithToken := func(token string) *httptest.ResponseRecorder {
		recorder := httptest.NewRecorder()
		request := requestWithKey(http.MethodPost, "/write", "jwt-same-key", `{"value":1}`)
		request.Header.Set("Authorization", "Bearer "+token)
		router.ServeHTTP(recorder, request)
		return recorder
	}

	first := requestWithToken(tokenOne)
	retry := requestWithToken(tokenTwo)
	if first.Code != http.StatusCreated || retry.Code != http.StatusCreated {
		t.Fatalf("statuses=%d,%d, want 201,201", first.Code, retry.Code)
	}
	require.JSONEq(t, first.Body.String(), retry.Body.String())
	require.NoError(t, db.Model(&user).Update("role", models.RoleAdmin).Error)
	promoted, err := GenerateToken(user.ID, string(models.RoleAdmin), user.TokenVersion, "idempotency-secret", "two")
	require.NoError(t, err)
	afterRoleChange := requestWithToken(promoted)
	require.Equal(t, 201, afterRoleChange.Code, afterRoleChange.Body.String())
	require.JSONEq(t, first.Body.String(), afterRoleChange.Body.String())
	if calls.Load() != 1 {
		t.Fatalf("token rotation changed user scope and duplicated action: calls=%d", calls.Load())
	}
}

func TestIdempotencyUpgradeKeepsOldReservationWithoutEncouragingNewKeys(t *testing.T) {
	db := openIdempotencyTestDB(t)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}))
	user := models.User{Role: models.RoleUser, StudentID: "upgrading", AccountStatus: "active"}
	require.NoError(t, db.Create(&user).Error)
	token, err := GenerateToken(user.ID, string(user.Role), user.TokenVersion, "secret")
	require.NoError(t, err)
	r := gin.New()
	called := 0
	create := func(c *gin.Context) { called++; c.String(201, "new") }
	auth, write := AuthMiddleware(db, "secret"), IdempotencyMiddlewareWithJWT(db, "secret")
	r.POST("/write", auth, write, create)
	r.POST("/misordered", write, auth, create)
	request := func(path, key, body string) *httptest.ResponseRecorder {
		req := requestWithKey("POST", path, key, body)
		req.Header.Set("Authorization", "Bearer "+token)
		res := httptest.NewRecorder()
		r.ServeHTTP(res, req)
		return res
	}
	for _, state := range []string{models.IdempotencyStateProcessing, models.IdempotencyStateCompleted, models.IdempotencyStateFailed} {
		record := models.IdempotencyRecord{Scope: fmt.Sprintf("user:%d", user.ID), Key: state, Method: "POST", Path: "/write",
			RequestHash: sha256Hex([]byte("POST\n/write\n{}")), State: state, ResponseBody: []byte("private"), ExpiresAt: time.Now().Add(time.Hour)}
		require.NoError(t, db.Create(&record).Error)
		res := request("/write", state, "{}")
		require.Equal(t, 409, res.Code)
		require.Contains(t, res.Body.String(), "idempotency_legacy_conflict")
		require.NotContains(t, res.Body.String(), "private")
	}
	require.Equal(t, 401, request("/misordered", "guard", "{}").Code)
	require.Zero(t, called)
	require.Equal(t, 201, request("/write", "current", "{}").Code)
	require.Contains(t, request("/write", "current", "[]").Body.String(), "idempotency_key_reused")
	require.Equal(t, 1, called)
}

func TestUserReplayRequiresCurrentAuthorization(t *testing.T) {
	previous := legalConsentEnforcement
	SetLegalConsentEnforcement(LegalConsentEnforcementHard)
	t.Cleanup(func() { SetLegalConsentEnforcement(previous) })
	for _, tc := range []struct {
		name, statement, code string
		status                int
	}{
		{"session", "UPDATE refresh_tokens SET revoked_at = CURRENT_TIMESTAMP", "session_revoked", 401},
		{"role", "UPDATE users SET role = 'user'", "role_changed", 401},
		{"version", "UPDATE users SET token_version = token_version + 1", "token_version_expired", 401},
		{"account", "UPDATE users SET account_status = 'cancelled'", "account_unavailable", 401},
		{"ban", "UPDATE users SET banned_permanently = true", "account_banned", 403},
		{"consent", "UPDATE users SET legal_consent_revoked_at = CURRENT_TIMESTAMP", "legal_consent_withdrawn", 403},
		{"document", "UPDATE user_legal_consents SET revoked_at = CURRENT_TIMESTAMP", "legal_consent_required", 403},
	} {
		t.Run(tc.name, func(t *testing.T) {
			db := openIdempotencyTestDB(t)
			require.NoError(t, db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}, &models.RefreshToken{}))
			user := models.User{StudentID: "test-admin", Role: models.RoleAdmin, AccountStatus: "active", PasswordHash: "hash"}
			require.NoError(t, db.Create(&user).Error)
			for _, document := range models.RequiredLegalDocuments(false) {
				require.NoError(t, db.Create(&models.UserLegalConsent{UserID: user.ID, Document: document, Version: models.LegalDocumentVersion, AcceptedAt: time.Now()}).Error)
			}
			require.NoError(t, db.Create(&models.RefreshToken{UserID: user.ID, TokenFamily: "family", TokenHash: "fixture", ExpiresAt: time.Now().Add(time.Hour)}).Error)
			token, err := GenerateToken(user.ID, string(user.Role), user.TokenVersion, "secret", "family")
			require.NoError(t, err)
			r := gin.New()
			calls := 0
			r.POST("/write", AuthMiddleware(db, "secret"), AdminMiddleware(), IdempotencyMiddlewareWithJWT(db, "secret"), func(c *gin.Context) {
				calls++
				c.String(201, "admin result")
			})
			r.GET("/public", OptionalAuthMiddleware(db, "secret"), func(c *gin.Context) {
				c.JSON(200, c.GetUint("user_id"))
			})
			request := func(method, path, key string) *httptest.ResponseRecorder {
				req := requestWithKey(method, path, key, "{}")
				req.Header.Set("Authorization", "Bearer "+token)
				res := httptest.NewRecorder()
				r.ServeHTTP(res, req)
				return res
			}
			require.Equal(t, 201, request("POST", "/write", "original").Code)
			receipt := request("POST", "/write", "original")
			require.Equal(t, http.StatusConflict, receipt.Code)
			require.Contains(t, receipt.Body.String(), "idempotency_result_unavailable")
			require.NotContains(t, receipt.Body.String(), "admin result")
			var stored models.IdempotencyRecord
			require.NoError(t, db.First(&stored).Error)
			require.True(t, stored.ResponseBodyOmitted)
			require.Empty(t, stored.ResponseBody)
			require.Equal(t, fmt.Sprint(user.ID), request("GET", "/public", "").Body.String())

			// 模拟另一进程已提交变更，本进程不会收到失效通知。
			require.NoError(t, db.Exec(tc.statement).Error)
			for _, key := range []string{"original", "new", ""} {
				res := request("POST", "/write", key)
				require.Equal(t, tc.status, res.Code, res.Body.String())
				require.Contains(t, res.Body.String(), tc.code)
				require.Empty(t, res.Header().Get("Idempotency-Replay"))
			}
			require.Equal(t, "0", request("GET", "/public", "").Body.String())
			if tc.name == "role" {
				token, err = GenerateToken(user.ID, string(models.RoleUser), user.TokenVersion, "secret", "family")
				require.NoError(t, err)
				retry := request("POST", "/write", "original")
				require.Equal(t, http.StatusForbidden, retry.Code, "新角色的路由权限检查优先于旧键冲突")
				require.NotContains(t, retry.Body.String(), "admin result")
				require.Empty(t, retry.Header().Get("Idempotency-Replay"))
				require.Equal(t, http.StatusForbidden, request("POST", "/write", "other").Code)
			}
			require.Equal(t, 1, calls)
		})
	}
}

func TestIdempotencyMiddlewareDoesNotRecordReads(t *testing.T) {
	db := openIdempotencyTestDB(t)
	router := newIdempotencyTestRouter(t, db, func(c *gin.Context) { c.Status(http.StatusNoContent) })
	response := httptest.NewRecorder()
	router.ServeHTTP(response, requestWithKey(http.MethodGet, "/read", "read-key", ""))

	if response.Code != http.StatusNoContent {
		t.Fatalf("read status=%d, want 204", response.Code)
	}
	var count int64
	if err := db.Model(&models.IdempotencyRecord{}).Count(&count).Error; err != nil {
		t.Fatalf("count records: %v", err)
	}
	if count != 0 {
		t.Fatalf("read created %d idempotency records", count)
	}
	if _, err := io.Copy(io.Discard, response.Body); err != nil {
		t.Fatalf("read response: %v", err)
	}
}

func TestIdempotencyMiddlewareCapsActiveKeysPerScope(t *testing.T) {
	db := openIdempotencyTestDB(t)
	router := newIdempotencyTestRouter(t, db, func(c *gin.Context) {
		// 用业务处理器一次性造满额度，验证后续新的唯一键会被挡住。
		if c.GetHeader("Idempotency-Key") == "seed" {
			scope := idempotencyPrincipal(c)
			rows := make([]models.IdempotencyRecord, 0, idempotencyMaxActiveRecordsPerScope)
			for i := 0; i < idempotencyMaxActiveRecordsPerScope; i++ {
				rows = append(rows, models.IdempotencyRecord{
					Scope: scope, Key: fmt.Sprintf("seed-%d", i), Method: http.MethodPost,
					Path: "/write", RequestHash: fmt.Sprintf("hash-%d", i),
					State:     models.IdempotencyStateCompleted,
					ExpiresAt: time.Now().UTC().Add(time.Hour),
				})
			}
			if err := db.Create(&rows).Error; err != nil {
				c.Error(err)
				return
			}
		}
		c.Status(http.StatusCreated)
	})

	seed := httptest.NewRecorder()
	seedRequest := requestWithKey(http.MethodPost, "/write", "seed", "{}")
	seedRequest.RemoteAddr = "192.0.2.10:1234"
	router.ServeHTTP(seed, seedRequest)
	require.Equal(t, http.StatusCreated, seed.Code)

	blocked := httptest.NewRecorder()
	blockedRequest := requestWithKey(http.MethodPost, "/write", "new-key", "{}")
	blockedRequest.RemoteAddr = "192.0.2.10:1234"
	router.ServeHTTP(blocked, blockedRequest)
	require.Equal(t, http.StatusTooManyRequests, blocked.Code)
	require.Equal(t, "3600", blocked.Header().Get("Retry-After"))
	require.Contains(t, blocked.Body.String(), "idempotency_scope_limit")
}

// TestIdempotencyMiddlewareReleasesFailedResponseForSameKeyRetry 锁住可安全重试的失败响应。
func TestIdempotencyMiddlewareReleasesFailedResponseForSameKeyRetry(t *testing.T) {
	for _, tc := range []struct {
		name       string
		failStatus int
	}{
		{name: "业务限流", failStatus: http.StatusTooManyRequests},
		{name: "明确无副作用的临时故障", failStatus: http.StatusServiceUnavailable},
		{name: "业务拒绝", failStatus: http.StatusForbidden},
	} {
		t.Run(tc.name, func(t *testing.T) {
			db := openIdempotencyTestDB(t)
			var calls atomic.Int32
			router := newIdempotencyTestRouter(t, db, func(c *gin.Context) {
				n := calls.Add(1)
				if n == 1 {
					if tc.failStatus >= 500 {
						MarkIdempotentSafeToRetry(c)
					}
					c.JSON(tc.failStatus, gin.H{"code": "try_again"})
					return
				}
				c.JSON(http.StatusCreated, gin.H{"id": n})
			})

			body := `{"title":"同一份请求"}`
			key := "retry-after-failure"
			first := httptest.NewRecorder()
			router.ServeHTTP(first, requestWithKey(http.MethodPost, "/write", key, body))
			if first.Code != tc.failStatus {
				t.Fatalf("首次状态 = %d, 期望 %d", first.Code, tc.failStatus)
			}

			// 故障恢复后必须能用同一把键原样重试，而不是被上一次的失败响应钉死。
			retry := httptest.NewRecorder()
			router.ServeHTTP(retry, requestWithKey(http.MethodPost, "/write", key, body))
			if retry.Code != http.StatusCreated {
				t.Fatalf("同键重试状态 = %d, 期望 201；body=%q", retry.Code, retry.Body.String())
			}
			if calls.Load() != 2 {
				t.Fatalf("失败记录未释放，业务层被跳过: calls=%d", calls.Load())
			}

			// 成功之后仍然只算一次：重放的是成功响应，不再进业务层。
			replay := httptest.NewRecorder()
			router.ServeHTTP(replay, requestWithKey(http.MethodPost, "/write", key, body))
			if replay.Code != http.StatusCreated || replay.Body.String() != retry.Body.String() {
				t.Fatalf("成功后未重放: %d %q vs %d %q",
					replay.Code, replay.Body.String(), retry.Code, retry.Body.String())
			}
			if calls.Load() != 2 {
				t.Fatalf("成功响应未被缓存: calls=%d", calls.Load())
			}
		})
	}
}

// TestIdempotencyMiddlewareFailedResponseDoesNotPoisonOtherPayload 再锁一层：
// 失败记录释放后，同一把键换成另一份请求体不会被判成 payload 冲突。
// 这正是"改了内容再提交"的用户路径——旧记录若还在，用户会卡在 idempotency_key_reused。
func TestIdempotencyMiddlewareFailedResponseDoesNotPoisonOtherPayload(t *testing.T) {
	db := openIdempotencyTestDB(t)
	var calls atomic.Int32
	router := newIdempotencyTestRouter(t, db, func(c *gin.Context) {
		n := calls.Add(1)
		if n == 1 {
			MarkIdempotentSafeToRetry(c)
			c.JSON(http.StatusServiceUnavailable, gin.H{"code": "unavailable"})
			return
		}
		c.JSON(http.StatusCreated, gin.H{"id": n})
	})
	key := "edit-then-resubmit"
	first := httptest.NewRecorder()
	router.ServeHTTP(first, requestWithKey(http.MethodPost, "/write", key, `{"title":"旧内容"}`))
	if first.Code != http.StatusServiceUnavailable {
		t.Fatalf("首次状态 = %d", first.Code)
	}
	second := httptest.NewRecorder()
	router.ServeHTTP(second, requestWithKey(http.MethodPost, "/write", key, `{"title":"新内容"}`))
	if second.Code != http.StatusCreated {
		t.Fatalf("修改内容后同键提交被拒: %d %q", second.Code, second.Body.String())
	}
	if calls.Load() != 2 {
		t.Fatalf("calls=%d", calls.Load())
	}
}

// 写入已发生但响应失败时，同键重试不得再次进入业务层。
func TestIdempotencyMiddlewareKeepsUncertainServerFailure(t *testing.T) {
	db := openIdempotencyTestDB(t)
	var writes atomic.Int32
	router := newIdempotencyTestRouter(t, db, func(c *gin.Context) {
		writes.Add(1)
		c.JSON(http.StatusInternalServerError, gin.H{"code": "notification_failed"})
	})
	request := func() *httptest.ResponseRecorder {
		response := httptest.NewRecorder()
		router.ServeHTTP(response, requestWithKey(http.MethodPost, "/write", "uncertain-write", `{"title":"内容"}`))
		return response
	}
	if first := request(); first.Code != http.StatusInternalServerError {
		t.Fatalf("首次状态 = %d", first.Code)
	}
	if retry := request(); retry.Code != http.StatusConflict || !strings.Contains(retry.Body.String(), "idempotency_request_failed") {
		t.Fatalf("未决写入被重新执行: %d %q", retry.Code, retry.Body.String())
	}
	if writes.Load() != 1 {
		t.Fatalf("业务写入次数 = %d", writes.Load())
	}
}

func TestIdempotencyNeverCapturesSessionEndpoints(t *testing.T) {
	db := openIdempotencyTestDB(t)
	r := gin.New()
	r.Use(IdempotencyMiddlewareWithJWT(db, "secret"))
	for _, path := range []string{"/api/login", "/api/login_edu", "/api/auth/refresh", "/api/refresh", "/api/register", "/api/register/email", "/api/register_with_edu", "/api/auth/reauthenticate", "/api/change_password", "/api/user/email", "/api/user/invitations/2/accept", "/api/password/email/reset", "/api/student-identity/verify-session"} {
		calls := 0
		r.POST(path, func(c *gin.Context) { calls++; c.JSON(200, gin.H{"refresh_token": "transient-session"}) })
		for i := 0; i < 2; i++ {
			w := httptest.NewRecorder()
			r.ServeHTTP(w, requestWithKey("POST", path+"?version=1", "session", "{}"))
			require.Equal(t, 200, w.Code)
			require.Empty(t, w.Header().Get("Idempotency-Replay"), path)
		}
		require.Equal(t, 2, calls)
	}
	var rows int64
	require.NoError(t, db.Model(&models.IdempotencyRecord{}).Count(&rows).Error)
	require.Zero(t, rows)
}

func TestIdempotencyWaitRechecksPermissionBeforeClaimOrReplay(t *testing.T) {
	for _, tc := range []struct {
		name, change string
		committed    bool
	}{
		{"role after release", "UPDATE users SET role = 'user'", false},
		{"logout before replay", "UPDATE refresh_tokens SET revoked_at=CURRENT_TIMESTAMP", true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			db := openIdempotencyTestDB(t)
			require.NoError(t, db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}, &models.RefreshToken{}))
			user := models.User{Role: models.RoleAdmin, StudentID: "owner", AccountStatus: "active"}
			require.NoError(t, db.Create(&user).Error)
			require.NoError(t, db.Create(&models.RefreshToken{UserID: user.ID, TokenFamily: "family", TokenHash: "test", ExpiresAt: time.Now().Add(time.Hour)}).Error)
			token, err := GenerateToken(user.ID, string(user.Role), user.TokenVersion, "secret", "family")
			require.NoError(t, err)
			seen := make(chan struct{})
			var once sync.Once
			require.NoError(t, db.Callback().Query().After("gorm:query").Register("test:waiter", func(q *gorm.DB) {
				if row, ok := q.Statement.Dest.(*models.IdempotencyRecord); ok && row.State == models.IdempotencyStateProcessing {
					once.Do(func() { close(seen) })
				}
			}))
			started, release := make(chan struct{}), make(chan struct{})
			var calls atomic.Int32
			r := gin.New()
			r.POST("/write", AuthMiddleware(db, "secret"), AdminMiddleware(), IdempotencyMiddlewareWithJWT(db, "secret"), func(c *gin.Context) {
				if calls.Add(1) == 1 {
					close(started)
					<-release
					if !tc.committed {
						c.Status(422)
						return
					}
				}
				c.String(201, "private")
			})
			send := func(done chan *httptest.ResponseRecorder) {
				w := httptest.NewRecorder()
				req := requestWithKey("POST", "/write", "same", "{}")
				req.Header.Set("Authorization", "Bearer "+token)
				r.ServeHTTP(w, req)
				done <- w
			}
			first, second := make(chan *httptest.ResponseRecorder, 1), make(chan *httptest.ResponseRecorder, 1)
			go send(first)
			select {
			case <-started:
			case <-time.After(5 * time.Second):
				t.Fatal("first write did not start")
			}
			go send(second)
			select {
			case <-seen:
			case <-time.After(5 * time.Second):
				close(release)
				t.Fatal("no pending write observed")
			}
			err = db.Exec(tc.change).Error
			close(release)
			require.NoError(t, err)
			<-first
			response := <-second
			require.Equal(t, http.StatusUnauthorized, response.Code, response.Body.String())
			require.Empty(t, response.Header().Get("Idempotency-Replay"))
			require.EqualValues(t, 1, calls.Load())
			var pending int64
			require.NoError(t, db.Model(&models.IdempotencyRecord{}).Where("state = ?", models.IdempotencyStateProcessing).Count(&pending).Error)
			require.Zero(t, pending)
		})
	}
}

func TestIdempotencyAnonymousSharedBudget(t *testing.T) {
	db := openIdempotencyTestDB(t)
	r := gin.New()
	var writes int
	r.POST("/feedback", IdempotencyForOptionalAuth(db, "secret"), func(c *gin.Context) {
		writes++
		c.Status(http.StatusNoContent)
	})
	request := func(ip, agent, key string) *httptest.ResponseRecorder {
		req := requestWithKey("POST", "/feedback", key, "{}")
		req.RemoteAddr = ip + ":1234"
		req.Header.Set("User-Agent", agent)
		req.Header.Set("Authorization", "Bearer ignored-"+agent)
		res := httptest.NewRecorder()
		r.ServeHTTP(res, req)
		return res
	}
	require.Equal(t, 204, request("192.0.2.10", "first", "one").Code)
	require.Equal(t, 204, request("192.0.2.10", "second", "one").Code)
	require.Equal(t, 1, writes)
	var alerts bytes.Buffer
	previous := log.Writer()
	log.SetOutput(&alerts)
	t.Cleanup(func() { log.SetOutput(previous) })
	var first models.IdempotencyRecord
	require.NoError(t, db.First(&first).Error)
	fill := func(count int, scope func(int) string) {
		records := make([]models.IdempotencyRecord, count)
		for i := range records {
			records[i] = models.IdempotencyRecord{Scope: scope(i), Key: fmt.Sprintf("fill-%d", i), Method: "POST", Path: "/feedback", RequestHash: "legacy", State: models.IdempotencyStateFailed, ExpiresAt: time.Now().Add(time.Hour)}
		}
		require.NoError(t, db.CreateInBatches(records, 100).Error)
	}
	fill(anonymousSourceLimit-1, func(int) string { return first.Scope })
	denied := request("192.0.2.10", "changed", "second")
	require.Equal(t, 429, denied.Code)
	require.Contains(t, denied.Body.String(), "idempotency_scope_limit")
	require.Contains(t, alerts.String(), "bucket=anonymous_source")
	require.Equal(t, 204, request("192.0.2.11", "next", "another").Code)
	fill(idempotencyMaxActiveRecordsPerScope-anonymousSourceLimit-1, func(i int) string { return fmt.Sprintf("credential:other-%d", i) })
	require.Equal(t, 429, request("192.0.2.12", "last", "new").Code)
	require.Contains(t, alerts.String(), "bucket=anonymous_global")
	require.NotContains(t, alerts.String(), "192.0.2.")
	require.NotContains(t, alerts.String(), first.Scope)
	require.Equal(t, 204, request("192.0.2.10", "third", "one").Code)
	require.Equal(t, 2, writes)
}

func TestIdempotencyNoticeRecognitionDoesNotPersistMaterials(t *testing.T) {
	for _, path := range []string{"/api/ai/schedule-import", "/api/ai/exam-import"} {
		t.Run(path, func(t *testing.T) {
			db := openIdempotencyTestDB(t)
			router := gin.New()
			router.Use(func(c *gin.Context) { c.Set("user_id", uint(42)) }, IdempotencyMiddleware(db))
			calls := 0
			router.POST(path, func(c *gin.Context) { calls++; c.JSON(200, gin.H{"exams": []any{}, "classes": []string{}}) })
			for i := 0; i < 2; i++ {
				r := requestWithKey(http.MethodPost, path, "same-key", `{"text":"synthetic exam notice"}`)
				w := httptest.NewRecorder()
				router.ServeHTTP(w, r)
				require.Equal(t, 200, w.Code)
			}
			require.Equal(t, 2, calls)
			var count int64
			require.NoError(t, db.Model(&models.IdempotencyRecord{}).Count(&count).Error)
			require.Zero(t, count)
		})
	}
}
