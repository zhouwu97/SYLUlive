package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/synctest"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/glebarez/sqlite"
	"github.com/stretchr/testify/require"
	"golang.org/x/crypto/bcrypt"
	"gorm.io/gorm"

	"shenliyuan/internal/ai"
	"shenliyuan/internal/ai/mcpclient"
	"shenliyuan/internal/config"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/models"
)

func TestCampusCatVisionWithoutMainAI(t *testing.T) {
	cfg := &config.Config{AIVisionModel: "gpt-6.2-sol", AIVisionBaseURL: "https://vision.test/v1", AIVisionAPIKey: "vision-fixture"}
	if p, err := newCampusCatVisionProvider(cfg); p == nil || err != nil {
		t.Fatalf("主站关闭时应可初始化独立识图: %v", err)
	}
	cfg.AIVisionAPIKey, cfg.AIAPIKey, cfg.AIEnabled = "", "chat-fixture", true
	if p, err := newCampusCatVisionProvider(cfg); p != nil || err == nil {
		t.Fatal("缺少识图密钥时不得借用主站密钥")
	}
	cfg.AIVisionModel = ""
	if p, err := newCampusCatVisionProvider(cfg); p != nil || err != nil {
		t.Fatal("清空模型应正常停用识图")
	}
}

type healthTool struct{ name string }

func (tool healthTool) Name() string    { return tool.name }
func (tool healthTool) Version() string { return "test" }
func (tool healthTool) Definition() ai.ToolDefinition {
	return ai.ToolDefinition{Name: tool.name, Parameters: map[string]interface{}{"type": "object"}}
}
func (tool healthTool) Execute(context.Context, uint, json.RawMessage) (interface{}, error) {
	return map[string]interface{}{}, nil
}

type externalMCPHealthStub struct {
	status mcpclient.ExternalMCPHealthStatus
}

func (stub externalMCPHealthStub) Healthy() bool { return stub.status.Healthy }
func (stub externalMCPHealthStub) HealthStatus() mcpclient.ExternalMCPHealthStatus {
	return stub.status
}

func TestExternalMCPHealthPayloadUsesVerifiedSessionAndRegisteredTools(t *testing.T) {
	registry, err := ai.NewToolRegistry(nil,
		healthTool{name: "hy3_decision.compare_competitions"},
		healthTool{name: "hy3_decision.analyze_academic"},
		healthTool{name: "hy3_decision.plan_student_week"},
	)
	if err != nil {
		t.Fatalf("create registry: %v", err)
	}
	client := externalMCPHealthStub{status: mcpclient.ExternalMCPHealthStatus{
		Healthy: true, Mode: "live", ContractVersion: "sylulive-hy3/1", AvailableTools: 3,
	}}

	payload := externalMCPHealthPayload(true, client, registry)
	if !payload.Configured || !payload.Healthy || payload.Mode != "live" ||
		payload.ContractVersion != "sylulive-hy3/1" || payload.AvailableTools != 3 {
		t.Fatalf("unexpected external MCP health payload: %#v", payload)
	}
}

type examPaperStorageJobAttemptProcessorStub struct {
	jobID uint
	err   error
}

func (s *examPaperStorageJobAttemptProcessorStub) ProcessJob(_ context.Context, jobID uint) error {
	s.jobID = jobID
	return s.err
}

func TestNewExamPaperStorageJobAttemptCallsConfiguredProcessor(t *testing.T) {
	wantErr := errors.New("远端暂不可用")
	processor := &examPaperStorageJobAttemptProcessorStub{err: wantErr}
	attempt := newExamPaperStorageJobAttempt(processor)

	err := attempt(42)
	if !errors.Is(err, wantErr) {
		t.Fatalf("应返回处理器错误: %v", err)
	}
	if processor.jobID != 42 {
		t.Fatalf("应处理任务 42，实际为 %d", processor.jobID)
	}
}

type gracefulHTTPServerStub struct {
	started     chan struct{}
	stop        chan struct{}
	shutdownCtx context.Context
}

func (s *gracefulHTTPServerStub) ListenAndServe() error {
	close(s.started)
	<-s.stop
	return http.ErrServerClosed
}

func (s *gracefulHTTPServerStub) Shutdown(ctx context.Context) error {
	s.shutdownCtx = ctx
	close(s.stop)
	return nil
}

func TestServeUntilShutdownUsesDeadlineAndWaitsForServer(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	server := &gracefulHTTPServerStub{started: make(chan struct{}), stop: make(chan struct{})}
	done := make(chan error, 1)
	go func() { done <- serveUntilShutdown(ctx, server, 2*time.Second) }()
	<-server.started
	cancel()

	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("优雅关闭失败: %v", err)
		}
	case <-time.After(time.Second):
		t.Fatal("HTTP 服务未在取消后退出")
	}
	if server.shutdownCtx == nil {
		t.Fatal("未调用 HTTP Shutdown")
	}
	deadline, ok := server.shutdownCtx.Deadline()
	if !ok || time.Until(deadline) <= 0 || time.Until(deadline) > 2*time.Second {
		t.Fatalf("Shutdown 应使用两秒内的期限: %v", deadline)
	}
}

func TestNewSeedHasOneFixedLoginAndKeepsItsPassword(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.AccountLoginAlias{}, &models.RefreshToken{}))
	require.NoError(t, ensureSystemSuperAdmin(db, "seed", "first"))
	require.NoError(t, ensureSystemSuperAdmin(db, "seed", "next"))
	var user models.User
	require.NoError(t, db.First(&user, "student_id = ?", "seed").Error)
	require.NoError(t, bcrypt.CompareHashAndPassword([]byte(user.PasswordHash), []byte("first")))
	var aliases []models.AccountLoginAlias
	require.NoError(t, db.Where("value = ?", "seed").Find(&aliases).Error)
	require.Len(t, aliases, 1)
	require.Equal(t, user.ID, aliases[0].UserID)
	require.Nil(t, user.StudentVerifiedAt, "应用种子不能在下次启动时转成学校认证")
	require.NoError(t, db.Delete(&aliases[0]).Error)
	require.NoError(t, ensureSystemSuperAdmin(db, "seed", "unrelated"))
	var fixed int64
	require.NoError(t, db.Model(&models.AccountLoginAlias{}).Where("user_id = ?", user.ID).Count(&fixed).Error)
	require.Zero(t, fixed)
	require.NoError(t, ensureSystemSuperAdmin(db, "seed", "first"))
	require.NoError(t, db.Model(&models.AccountLoginAlias{}).Where("user_id = ?", user.ID).Count(&fixed).Error)
	require.EqualValues(t, 1, fixed)
	require.NoError(t, db.Create(&models.AccountLoginAlias{UserID: user.ID, Value: "taken", Source: "legacy_binding_snapshot"}).Error)
	require.Error(t, ensureSystemSuperAdmin(db, "taken", "unused"))
	var count int64
	require.NoError(t, db.Model(&models.User{}).Where("student_id = ?", "taken").Count(&count).Error)
	require.Zero(t, count)
}

func TestTeacherGovernanceRoutesEnforceBothPrefixes(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}))
	user := models.User{StudentID: "ordinary", Role: models.RoleUser, PasswordHash: "hash"}
	require.NoError(t, db.Create(&user).Error)
	cfg := &config.Config{JWTSecret: strings.Repeat("unit-test-key-", 4)}
	token, err := middleware.GenerateToken(user.ID, string(user.Role), user.TokenVersion, cfg.JWTSecret)
	require.NoError(t, err)
	r := gin.New()
	api := routes{engine: r, db: db, cfg: cfg}
	api.registerTeacherGovernance()
	for _, prefix := range []string{"/api/admin/teacher-governance", "/api/api/admin/teacher-governance"} {
		for _, endpoint := range []string{
			"GET /teachers", "GET /merge-records", "GET /aliases", "GET /alias-targets", "GET /courses", "GET /duplicate-groups",
			"POST /aliases", "DELETE /aliases/1", "POST /merge-preview", "POST /merge", "POST /course-merge-preview", "POST /course-merge",
		} {
			method, path, _ := strings.Cut(endpoint, " ")
			for _, tc := range []struct {
				token  string
				status int
			}{{"", 401}, {token, 403}} {
				req := httptest.NewRequest(method, prefix+path, nil)
				if tc.token != "" {
					req.Header.Set("Authorization", "Bearer "+tc.token)
				}
				w := httptest.NewRecorder()
				r.ServeHTTP(w, req)
				require.Equal(t, tc.status, w.Code, "%s %s", method, prefix+path)
				if tc.token != "" {
					require.NotContains(t, w.Body.String(), "legal_consent")
				}
			}
		}
	}
	missing := httptest.NewRecorder()
	r.ServeHTTP(missing, httptest.NewRequest("GET", "/api/admin/teacher-governance/not-found", nil))
	require.Equal(t, http.StatusNotFound, missing.Code)
}

func TestBackgroundShutdownDrainsActiveRunAndStopsTimer(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ctx, cancel := context.WithCancel(t.Context())
		bg := &backgroundTasks{ctx: ctx}
		started, finish := make(chan struct{}), make(chan struct{})
		runs := 0
		bg.every(time.Hour, func(time.Time) {
			runs++
			close(started)
			<-finish
		})
		<-started
		cancel()
		stopped := false
		go func() { bg.wait(); stopped = true }()
		synctest.Wait()
		require.False(t, stopped)
		close(finish)
		synctest.Wait()
		require.True(t, stopped)
		time.Sleep(2 * time.Hour)
		require.Equal(t, 1, runs)
	})
}
