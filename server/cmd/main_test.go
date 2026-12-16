package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strconv"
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
	"shenliyuan/internal/handlers"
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
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.AcademicIdentityBinding{}, &models.AccountLoginAlias{}, &models.RefreshToken{}))
	require.NoError(t, ensureSystemSuperAdmin(db, &config.Config{SuperAdminID: "seed", SuperAdminPass: "first"}))
	require.NoError(t, ensureSystemSuperAdmin(db, &config.Config{SuperAdminID: "seed", SuperAdminPass: "next"}))
	var user models.User
	require.NoError(t, db.First(&user, "student_id = ?", "seed").Error)
	require.NoError(t, bcrypt.CompareHashAndPassword([]byte(user.PasswordHash), []byte("first")))
	var aliases []models.AccountLoginAlias
	require.NoError(t, db.Where("value = ?", "seed").Find(&aliases).Error)
	require.Len(t, aliases, 1)
	require.Equal(t, user.ID, aliases[0].UserID)
	require.Nil(t, user.StudentVerifiedAt, "应用种子不能在下次启动时转成学校认证")
	require.NoError(t, db.Delete(&aliases[0]).Error)
	require.Error(t, ensureSystemSuperAdmin(db, &config.Config{SuperAdminID: "seed", SuperAdminPass: "unrelated"}))
	var fixed int64
	require.NoError(t, db.Model(&models.AccountLoginAlias{}).Where("user_id = ?", user.ID).Count(&fixed).Error)
	require.Zero(t, fixed)
	require.NoError(t, ensureSystemSuperAdmin(db, &config.Config{SuperAdminID: "seed", SuperAdminPass: "first"}))
	require.NoError(t, db.Model(&models.AccountLoginAlias{}).Where("user_id = ?", user.ID).Count(&fixed).Error)
	require.EqualValues(t, 1, fixed)
	require.NoError(t, db.Create(&models.AccountLoginAlias{UserID: user.ID, Value: "taken", Source: "legacy_binding_snapshot"}).Error)
	require.Error(t, ensureSystemSuperAdmin(db, &config.Config{SuperAdminID: "taken", SuperAdminPass: "unused"}))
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

func TestSeedRefusesConflictingIdentityWithoutChangingAccount(t *testing.T) {
	now := time.Now()
	hash, err := bcrypt.GenerateFromPassword([]byte("configured"), bcrypt.MinCost)
	require.NoError(t, err)
	for _, tc := range []struct {
		name   string
		change func(*models.User)
		source string
	}{
		{"ordinary", func(u *models.User) { u.Role = models.RoleUser }, ""},
		{"admin", func(u *models.User) { u.Role = models.RoleAdmin }, ""},
		{"cancelled", func(u *models.User) { u.AccountStatus = "cancelled"; u.CancelledAt = &now }, "system_seed"},
		{"banned", func(u *models.User) { u.BannedPermanently = true }, "system_seed"},
		{"personal alias", func(u *models.User) {}, "legacy_binding_snapshot"},
		{"academic", func(u *models.User) { u.StudentVerifiedAt = &now }, ""},
		{"email", func(u *models.User) { u.EmailVerifiedAt = &now }, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
			require.NoError(t, err)
			require.NoError(t, db.AutoMigrate(&models.User{}, &models.AcademicIdentityBinding{}, &models.AccountLoginAlias{}, &models.RefreshToken{}))
			user := models.User{Role: models.RoleSuperAdmin, StudentID: "seed", PasswordHash: string(hash), Nickname: "existing", TokenVersion: 8, CreditScore: 65}
			tc.change(&user)
			require.NoError(t, db.Create(&user).Error)
			if tc.source != "" {
				require.NoError(t, db.Create(&models.AccountLoginAlias{UserID: user.ID, Value: "seed", Source: tc.source}).Error)
			}
			var before, after models.User
			require.NoError(t, db.First(&before, user.ID).Error)
			require.Error(t, ensureSystemSuperAdmin(db, &config.Config{SuperAdminID: user.StudentID, SuperAdminPass: "configured"}))
			require.NoError(t, db.First(&after, user.ID).Error)
			require.Equal(t, before, after)
			var aliases []models.AccountLoginAlias
			require.NoError(t, db.Find(&aliases).Error)
			if tc.source == "" {
				require.Empty(t, aliases)
			} else {
				require.Len(t, aliases, 1)
				require.Equal(t, tc.source, aliases[0].Source)
			}
		})
	}
}

func TestLegacySeedNeedsOwnershipBeforeAcademicBackfill(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.AcademicIdentityBinding{}, &models.AccountLoginAlias{}))
	hash, err := bcrypt.GenerateFromPassword([]byte("configured"), bcrypt.MinCost)
	require.NoError(t, err)
	now := time.Now()
	user := models.User{StudentID: "old", Role: models.RoleSuperAdmin, StudentVerifiedAt: &now, PasswordHash: string(hash), TokenVersion: 7}
	require.NoError(t, db.Create(&user).Error)
	cfg := &config.Config{SuperAdminID: "old", SuperAdminPass: "configured"}
	require.Error(t, ensureSystemSuperAdmin(db, cfg))
	cfg.SuperAdminLegacyUserID = "999"
	require.Error(t, ensureSystemSuperAdmin(db, cfg))
	cfg.SuperAdminLegacyUserID = strconv.Itoa(int(user.ID))
	cfg.SuperAdminPass = "unrelated"
	require.Error(t, ensureSystemSuperAdmin(db, cfg))
	cfg.SuperAdminPass = "configured"
	require.NoError(t, ensureSystemSuperAdmin(db, cfg))
	require.NoError(t, db.Model(&user).UpdateColumn("student_verified_at", now).Error)
	cfg.SuperAdminLegacyUserID = ""
	cfg.SuperAdminPass = "rotated"
	require.NoError(t, ensureSystemSuperAdmin(db, cfg))
	var restored models.User
	require.NoError(t, db.First(&restored, user.ID).Error)
	require.Nil(t, restored.StudentVerifiedAt)
	require.Equal(t, string(hash), restored.PasswordHash)
	require.Equal(t, user.TokenVersion, restored.TokenVersion)
	var aliases []models.AccountLoginAlias
	require.NoError(t, db.Find(&aliases).Error)
	require.Len(t, aliases, 1)
	require.Equal(t, "system_seed", aliases[0].Source)
}

func TestSeedRefusesAcademicBindingAndKeepsUnrelatedAdmin(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.AcademicIdentityBinding{}, &models.AccountLoginAlias{}, &models.RefreshToken{}))
	binding := models.AcademicIdentityBinding{StudentID: "reserved", UserID: 41, ProviderID: models.AcademicProviderUndergraduate, VerificationMethod: models.AcademicVerificationMethodSchoolProfile}
	require.NoError(t, db.Create(&binding).Error)
	require.Error(t, ensureSystemSuperAdmin(db, &config.Config{SuperAdminID: "reserved", SuperAdminPass: "secret"}))
	var users int64
	require.NoError(t, db.Model(&models.User{}).Count(&users).Error)
	require.Zero(t, users)

	old := models.User{StudentID: "admin", Role: models.RoleAdmin, Nickname: "existing", TokenVersion: 9}
	require.NoError(t, db.Create(&old).Error)
	require.Error(t, ensureSystemSuperAdmin(db, &config.Config{SuperAdminID: "new-seed", SuperAdminPass: "new-password"}))
	var loaded models.User
	require.NoError(t, db.First(&loaded, old.ID).Error)
	require.Equal(t, models.RoleAdmin, loaded.Role)
	require.Equal(t, old.TokenVersion, loaded.TokenVersion)
}

func TestShutdownBudgetIncludesWorkersAndFinalizers(t *testing.T) {
	for _, phase := range []string{"worker", "close"} {
		t.Run(phase, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				ctx, cancel := context.WithCancel(t.Context())
				started := time.Now()
				cleaned := make(chan struct{})
				err := runWithShutdownBudget(ctx, 2*time.Second, func() error {
					bg := &backgroundTasks{ctx: ctx}
					slow := func() { time.Sleep(2 * time.Second); close(cleaned) }
					if phase == "worker" {
						bg.waitFor = append(bg.waitFor, slow)
					} else {
						defer slow()
					}
					time.Sleep(time.Hour)
					cancel()
					time.Sleep(1500 * time.Millisecond) // HTTP 排空已使用部分预算
					bg.wait()
					return nil
				})
				require.ErrorIs(t, err, context.DeadlineExceeded)
				require.Equal(t, time.Hour+2*time.Second, time.Since(started))
				<-cleaned
			})
		})
	}
}

func TestOptionalFeedbackAndSectionReplay(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{DisableForeignKeyConstraintWhenMigrating: true})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}, &models.IdempotencyRecord{}, &models.WaterSection{}, &models.WaterSectionTag{}, &models.WaterSectionModerator{}, &models.WaterModerationLog{}))
	user := models.User{StudentID: "moderator", Role: models.RoleUser, PasswordHash: "hash"}
	require.NoError(t, db.Create(&user).Error)
	section := models.WaterSection{Slug: "test", Title: "before", Status: "active"}
	require.NoError(t, db.Create(&section).Error)
	mod := models.WaterSectionModerator{SectionID: section.ID, UserID: user.ID, CanEditSection: true, Status: models.ModeratorStatusActive}
	require.NoError(t, db.Create(&mod).Error)
	cfg := &config.Config{JWTSecret: strings.Repeat("unit-test-key-", 4)}
	token, err := middleware.GenerateToken(user.ID, string(user.Role), user.TokenVersion, cfg.JWTSecret)
	require.NoError(t, err)
	r := gin.New()
	api := routes{engine: r, db: db, cfg: cfg}
	api.registerWaterSections()
	api.registerFeedback()
	send := func(method, path, auth, key string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(method, path, strings.NewReader(`{"title":"after"}`))
		req.Header.Set("Content-Type", "application/json")
		if auth != "" {
			req.Header.Set("Authorization", "Bearer "+auth)
		}
		req.Header.Set("Idempotency-Key", key)
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		return w
	}
	t.Run("anonymous and authenticated feedback keep the key boundary", func(t *testing.T) {
		for _, auth := range []string{"", token} {
			w := send(http.MethodPost, "/api/feedback", auth, strings.Repeat("k", 201))
			require.Equal(t, http.StatusBadRequest, w.Code)
			require.Contains(t, w.Body.String(), "invalid_idempotency_key")
		}
	})
	t.Run("moderator loses section access", func(t *testing.T) {
		patch := func() *httptest.ResponseRecorder {
			return send(http.MethodPatch, "/api/water/sections/test", token, "edit-section")
		}
		first := patch()
		require.Equal(t, http.StatusOK, first.Code, first.Body.String())
		again := patch()
		require.Equal(t, "true", again.Header().Get("Idempotency-Replay"), again.Body.String())
		require.JSONEq(t, first.Body.String(), again.Body.String())
		require.NoError(t, db.Model(&mod).Update("can_edit_section", false).Error)
		denied := patch()
		require.Equal(t, http.StatusForbidden, denied.Code)
		require.NotContains(t, denied.Body.String(), "after")
		var count int64
		require.NoError(t, db.Model(&models.WaterModerationLog{}).Count(&count).Error)
		require.EqualValues(t, 1, count)
	})
}

// 由旧请求留下的合法回执必须走当前路由的读取权限。模拟首个请求，复用真正的鉴权与幂等记录格式。
func TestResourceReplayUsesCurrentAccess(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{DisableForeignKeyConstraintWhenMigrating: true, IgnoreRelationshipsWhenMigrating: true})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.UserLegalConsent{}, &models.IdempotencyRecord{}))
	user := models.User{ID: 1, StudentID: "writer", Role: models.RoleUser, PasswordHash: "hash"}
	for _, row := range []any{
		&user, &models.Post{ID: 1, AuthorID: user.ID, Status: models.PostStatusNormal},
		&models.Post{ID: 2, AuthorID: 2, Status: models.PostStatusNormal},
		&models.Post{ID: 3, AuthorID: 2, ContentKind: models.PostContentKindPoll, Status: models.PostStatusNormal},
		&models.Poll{ID: 7, PostID: 3, Status: models.PollStatusActive},
		&models.Post{ID: 4, AuthorID: user.ID, Status: models.PostStatusDeleted},
		&models.Post{ID: 5, AuthorID: user.ID, ContentKind: models.PostContentKindPoll, Status: models.PostStatusDeleted},
		&models.Poll{ID: 8, PostID: 5, Status: models.PollStatusDeleted},
		&models.Reply{ID: 6, AuthorID: user.ID, PostID: 2, Status: models.ReplyStatusDeleted},
		&models.UserCalendarEvent{ID: 1, UserID: user.ID}, &models.UserCalendarReminder{ID: 1, UserID: user.ID, EventID: 1},
		&models.FeedbackTicket{ID: 1, UserID: user.ID},
		&models.FeedbackMessage{ID: 1, TicketID: 1, SenderID: user.ID, VisibleToUser: true},
		&models.CourseEvaluationSubmission{ID: 1, UserID: user.ID, DedupKey: "t03", Revision: 1},
		&models.UserCompetitionCalendar{ID: 1, UserID: user.ID},
		&models.UserCompetitionCalendarItem{ID: 1, CalendarID: 1, UserID: user.ID},
		&models.Report{ID: 1, ReporterID: user.ID},
		&models.LotteryParticipant{ID: 1, LotteryID: 1, UserID: user.ID, Weight: 2},
		&models.WaterTeamRecruitment{ID: 1, PostID: 1},
		&models.WaterTeamRecruitment{ID: 4, PostID: 4},
		&models.WaterTeamApplication{ID: 3, PostID: 1, OwnerID: user.ID, ApplicantID: 2, RecruitmentID: 1},
		&models.WaterTeamApplication{ID: 1, PostID: 2, ApplicantID: user.ID, RecruitmentID: 2},
		&models.CanteenReviewEvent{ID: 1, UserID: user.ID, Status: models.ReviewEventStatusActive},
		&models.CanteenDishReviewEvent{ID: 1, UserID: user.ID, Status: models.ReviewEventStatusActive},
		&models.Conversation{ID: 1, User1ID: user.ID, User2ID: 2}, &models.Message{ID: 1, ConversationID: 1, SenderID: user.ID},
	} {
		require.NoError(t, db.AutoMigrate(row))
		require.NoError(t, db.Create(row).Error)
	}
	cfg := &config.Config{JWTSecret: strings.Repeat("unit-test-key-", 4)}
	token, err := middleware.GenerateToken(user.ID, string(user.Role), user.TokenVersion, cfg.JWTSecret)
	require.NoError(t, err)
	api := routes{engine: gin.New(), db: db, cfg: cfg}
	community := communityHandlers{posts: handlers.NewPostHandler(db, "", ""), replies: handlers.NewReplyHandler(db, "", "")}
	canteen := handlers.NewCanteenHandler(db)
	api.registerPostWrites(community, func(c *gin.Context) { c.Next() })
	api.registerAccounts(schoolServices{calendar: handlers.NewUserCalendarHandler(db)}, accountHandlers{}, community, canteen, handlers.NewCompetitionHandler(db))
	api.registerCourseEvaluations()
	api.registerModeration(community)
	api.registerLottery()
	api.registerCanteens(canteen)
	api.registerFeedback()
	api.registerTeams(handlers.NewWaterTeamHandler(db))
	api.registerPolls()
	// 私信组还会启动后台任务，这里只挂发送链路。
	msg := handlers.NewMessageHandler(db)
	api.engine.POST("/api/messages/:user_id", middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db), api.resourceWrite("", msg.CanReplayMessage), msg.Send)
	api.engine.POST("/api/messages/conversations/:id/read", middleware.AuthMiddleware(db, cfg.JWTSecret), api.resourceWrite(":id", msg.CanReplayRead), msg.MarkRead)
	request := func(r *gin.Engine, method, path string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(method, path, nil)
		req.Header.Set("Authorization", "Bearer "+token)
		req.Header.Set("Idempotency-Key", "saved")
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		return w
	}
	t.Run("retired binding rejects an earlier receipt", func(t *testing.T) {
		const path = "/api/user/edu-binding"
		previous := gin.New()
		previous.DELETE(path, middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency(), func(c *gin.Context) { c.Status(http.StatusOK) })
		require.Equal(t, http.StatusOK, request(previous, http.MethodDelete, path).Code)
		retired := routes{engine: gin.New(), db: db, cfg: &config.Config{JWTSecret: cfg.JWTSecret, SchoolAuthorityRetired: true}}
		retired.registerAccounts(schoolServices{}, accountHandlers{}, community, canteen, nil)
		w := request(retired.engine, http.MethodDelete, path)
		require.Equal(t, http.StatusGone, w.Code)
		require.Empty(t, w.Header().Get("Idempotency-Replay"))
	})
	for _, path := range []string{"/api/user/competition-calendar/items/reorder", "/api/lottery/1/join", "/api/messages/conversations/1/read"} {
		t.Run("acknowledgement"+path, func(t *testing.T) {
			initial := gin.New()
			initial.POST(path, middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.IdempotencyMiddleware(db), func(c *gin.Context) {
				c.JSON(200, gin.H{"message": "ok", "weight": 2})
			})
			original := request(initial, "POST", path)
			replay := request(api.engine, "POST", path)
			require.Equal(t, 200, replay.Code, replay.Body.String())
			require.JSONEq(t, original.Body.String(), replay.Body.String())
		})
	}
	cases := []struct {
		method, path, field string
		id                  uint
	}{
		{"PATCH", "/api/posts/1/status", "", 1},
		{"PUT", "/api/polls/7/ballot", "", 3},
		{"POST", "/api/user/calendar/events", "", 1},
		{"POST", "/api/user/calendar/events/1/reminders", "", 1},
		{"POST", "/api/feedback/tickets", "ticket", 1},
		{"POST", "/api/feedback/tickets/1/messages", "message", 1},
		{"POST", "/api/feedback/tickets/1/reopen", "ticket", 1},
		{"POST", "/api/course-evaluations", "", 1},
		{"PATCH", "/api/user/course-evaluations/1", "", 1},
		{"POST", "/api/user/competition-calendar/init", "", 1},
		{"POST", "/api/user/competition-calendar/items", "", 1},
		{"POST", "/api/user/competition-calendar/items/copy-from-official/5", "item", 1},
		{"POST", "/api/reports", "", 1},
		{"POST", "/api/team/recruitments", "recruitment", 1},
		{"POST", "/api/team/recruitments/2/apply", "", 1},
		{"PATCH", "/api/team/recruitments/1", "", 1},
		{"PATCH", "/api/water/team/recruitments/1/status", "post", 1},
		{"POST", "/api/team/applications/3/accept", "", 3},
		{"POST", "/api/water/team/applications/1/leave", "", 1},
		{"DELETE", "/api/team/recruitments/4", "", 4},
		{"DELETE", "/api/posts/4", "", 4},
		{"DELETE", "/api/polls/8", "", 8},
		{"DELETE", "/api/replies/6", "", 6},
		{"POST", "/api/canteens/1/reviews", "review", 1},
		{"POST", "/api/canteens/dishes/2/reviews", "review", 1},
		{"POST", "/api/messages/2", "", 1},
	}
	for _, tc := range cases {
		initial := gin.New()
		initial.Handle(tc.method, tc.path, middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.IdempotencyMiddleware(db), func(c *gin.Context) {
			response := gin.H{"id": tc.id, "text": "private-content"}
			if tc.field != "" {
				response = gin.H{tc.field: response}
			}
			c.JSON(http.StatusOK, response)
		})
		first := request(initial, tc.method, tc.path)
		require.Equal(t, http.StatusOK, first.Code)
		t.Run(strings.TrimPrefix(tc.path, "/api/"), func(t *testing.T) {
			replay := request(api.engine, tc.method, tc.path)
			require.Equal(t, "true", replay.Header().Get("Idempotency-Replay"), replay.Body.String())
			require.JSONEq(t, first.Body.String(), replay.Body.String())
		})
	}
	require.NoError(t, db.Model(&models.Post{}).Where("id IN ?", []uint{1, 2}).Update("status", models.PostStatusModeratedHidden).Error)
	require.NoError(t, db.Model(&models.Poll{}).Where("id = ?", 7).Update("status", models.PollStatusDeleted).Error)
	require.NoError(t, db.Model(&models.Post{}).Where("id IN ?", []uint{4, 5}).Update("author_id", 2).Error)
	require.NoError(t, db.Model(&models.Reply{}).Where("id = ?", 6).Update("author_id", 2).Error)
	// 删除日历事件不会联动软删提醒，原提醒的读取也须失效。
	require.NoError(t, db.Delete(&models.UserCalendarEvent{}, 1).Error)
	require.NoError(t, db.Model(&models.FeedbackMessage{}).Where("id = ?", 1).Update("visible_to_user", false).Error)
	require.Equal(t, 403, request(api.engine, "POST", "/api/feedback/tickets/1/messages").Code)
	// 历史淘汰项没有存活投稿时，superseded_by_submission_id 为空，仍应停止重放。
	require.NoError(t, db.Model(&models.CourseEvaluationSubmission{}).Where("id = ?", 1).Update("status", models.CourseEvaluationStatusSuperseded).Error)
	require.Equal(t, http.StatusForbidden, request(api.engine, "POST", "/api/course-evaluations").Code)
	require.NoError(t, db.Model(&models.CourseEvaluationSubmission{}).Where("id = ?", 1).Update("status", models.CourseEvaluationStatusPending).Error)
	require.NoError(t, db.Model(&models.Report{}).Where("id = ?", 1).Update("reporter_id", 2).Error)
	for _, row := range []any{&models.FeedbackTicket{}, &models.CourseEvaluationSubmission{}, &models.UserCompetitionCalendar{}, &models.CanteenReviewEvent{}, &models.CanteenDishReviewEvent{}} {
		require.NoError(t, db.Model(row).Where("id = ?", 1).Update("user_id", 2).Error)
	}
	require.NoError(t, db.Model(&models.Conversation{}).Where("id = ?", 1).Update("user1_id", 3).Error)
	require.Equal(t, 403, request(api.engine, "POST", "/api/messages/conversations/1/read").Code)
	require.NoError(t, db.Delete(&models.LotteryParticipant{}, 1).Error)
	require.Equal(t, 403, request(api.engine, "POST", "/api/lottery/1/join").Code)
	for _, tc := range cases {
		t.Run(strings.TrimPrefix(tc.path, "/api/")+"/denied", func(t *testing.T) {
			denied := request(api.engine, tc.method, tc.path)
			require.Equal(t, http.StatusForbidden, denied.Code, denied.Body.String())
			require.NotContains(t, denied.Body.String(), "private-content")
		})
	}
}
