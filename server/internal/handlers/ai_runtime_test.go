package handlers

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"image"
	"image/jpeg"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/datatypes"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"

	"shenliyuan/internal/ai"
	"shenliyuan/internal/config"
	"shenliyuan/internal/models"
)

type emptyPolicyRetriever struct{}

func (emptyPolicyRetriever) Retrieve(context.Context, string) (ai.RetrievalResult, error) {
	return ai.RetrievalResult{}, nil
}

type handlerBlockingLangChain struct {
	cancelled chan struct{}
	started   chan struct{}
}

func (b *handlerBlockingLangChain) QueryPolicy(context.Context, ai.PolicyRAGInput) (ai.PolicyRAGResult, error) {
	return ai.PolicyRAGResult{}, nil
}

func (b *handlerBlockingLangChain) StreamPolicy(context.Context, ai.PolicyRAGInput) (ai.PolicyRAGEventStream, error) {
	return &handlerBlockingPolicyStream{cancelled: b.cancelled, started: b.started}, nil
}

type handlerBlockingPolicyStream struct {
	cancelled chan struct{}
	started   chan struct{}
	startOnce sync.Once
	once      sync.Once
}

func (s *handlerBlockingPolicyStream) Next(ctx context.Context) (ai.PolicyRAGEvent, error) {
	s.startOnce.Do(func() {
		if s.started != nil {
			close(s.started)
		}
	})
	<-ctx.Done()
	s.once.Do(func() { close(s.cancelled) })
	return ai.PolicyRAGEvent{}, ctx.Err()
}

func (s *handlerBlockingPolicyStream) Close() error { return nil }

func TestTerminalAIEvents(t *testing.T) {
	for _, eventType := range []string{"run.completed", "run.failed", "run.cancelled"} {
		if !isTerminalAIEvent(eventType) {
			t.Fatalf("%s should be terminal", eventType)
		}
	}
	if isTerminalAIEvent("answer.delta") {
		t.Fatal("answer.delta must not terminate SSE")
	}
}

func TestParseLastEventIDSupportsRunPrefix(t *testing.T) {
	if got := parseLastEventID("run-id:42"); got != 42 {
		t.Fatalf("parseLastEventID = %d, want 42", got)
	}
}

func TestAIEventsDisconnectKeepsRunAlive(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(fmt.Sprintf("file:%s?mode=memory&cache=shared", uuid.NewString())), &gorm.Config{})
	require.NoError(t, err)
	// 该用例的后台 run 与状态轮询共享 SQLite，单连接避免夹具读写互相锁表。
	sqlDB, err := db.DB()
	require.NoError(t, err)
	sqlDB.SetMaxOpenConns(1)
	require.NoError(t, db.AutoMigrate(
		&models.AIConversation{}, &models.AIConversationMessage{}, &models.AIRun{},
		&models.AIEvent{}, &models.AIToolCall{}, &models.AIQuotaEntry{},
		&models.AIUserBudget{}, &models.AIBudgetReservation{}, &models.AIUsageRecord{},
	))
	blocking := &handlerBlockingLangChain{cancelled: make(chan struct{})}
	runtime, err := ai.NewRuntime(db, nil, nil, ai.NewEventBroker(), ai.RuntimeConfig{
		ProviderName: "langchain", Model: "python-policy-rag", RequestTimeout: 5 * time.Second,
		MaxMessageChars: 20, HourlyMessageLimit: 3,
		DefaultBudgetLimitMicroYuan: 1_000_000, ReservationMicroYuan: 10_000,
		InputPriceMicroYuanPerMillion: 1_000_000, OutputPriceMicroYuanPerMillion: 1_000_000,
		AuditHashSecret: "test-secret", LangChainRAGEnabled: true,
		LangChainRAGRolloutPercent: 100,
	}, ai.WithLangChainRAG(blocking))
	require.NoError(t, err)
	run, _, err := runtime.CreateRun(context.Background(), 27, ai.CreateRunRequest{
		ClientRequestID: uuid.NewString(), Message: "怎么请假",
	})
	require.NoError(t, err)
	require.Eventually(t, func() bool {
		current, getErr := runtime.GetRun(context.Background(), 27, run.ID)
		return getErr == nil && current.State == models.AIRunStateRetrieving
	}, time.Second, 10*time.Millisecond)

	router := gin.New()
	router.GET("/events/:id", func(c *gin.Context) {
		c.Set("user_id", uint(27))
		NewAIRuntimeHandler(db, runtime).Events(c)
	})
	server := httptest.NewServer(router)
	defer server.Close()
	ctx, cancel := context.WithCancel(context.Background())
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, server.URL+"/events/"+run.ID, nil)
	require.NoError(t, err)
	response, err := server.Client().Do(request)
	require.NoError(t, err)
	// 模拟客户端瞬间断开（Wi-Fi 切换、App 后台等）：订阅结束即可，
	// run 必须按自身生命周期继续推进，最终以非 cancelled 终态收尾。
	cancel()
	require.NoError(t, response.Body.Close())

	require.Eventually(t, func() bool {
		current, getErr := runtime.GetRun(context.Background(), 27, run.ID)
		return getErr == nil && isTerminalAIRunState(current.State) &&
			current.State != models.AIRunStateCancelled
	}, 10*time.Second, 50*time.Millisecond)
}

func TestCancelRunEndpointCancelsRun(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(fmt.Sprintf("file:%s?mode=memory&cache=shared", uuid.NewString())), &gorm.Config{})
	require.NoError(t, err)
	// 内存 SQLite 的并发读写会直接返回 table locked；让测试使用一条连接串行执行 SQL。
	sqlDB, err := db.DB()
	require.NoError(t, err)
	sqlDB.SetMaxOpenConns(1)
	require.NoError(t, db.AutoMigrate(
		&models.AIConversation{}, &models.AIConversationMessage{}, &models.AIRun{},
		&models.AIEvent{}, &models.AIToolCall{}, &models.AIQuotaEntry{},
		&models.AIUserBudget{}, &models.AIBudgetReservation{}, &models.AIUsageRecord{},
	))
	blocking := &handlerBlockingLangChain{cancelled: make(chan struct{}), started: make(chan struct{})}
	runtime, err := ai.NewRuntime(db, nil, nil, ai.NewEventBroker(), ai.RuntimeConfig{
		ProviderName: "langchain", Model: "python-policy-rag", RequestTimeout: 5 * time.Second,
		MaxMessageChars: 20, HourlyMessageLimit: 3,
		DefaultBudgetLimitMicroYuan: 1_000_000, ReservationMicroYuan: 10_000,
		InputPriceMicroYuanPerMillion: 1_000_000, OutputPriceMicroYuanPerMillion: 1_000_000,
		AuditHashSecret: "test-secret", LangChainRAGEnabled: true,
		LangChainRAGRolloutPercent: 100,
	}, ai.WithLangChainRAG(blocking))
	require.NoError(t, err)
	run, _, err := runtime.CreateRun(context.Background(), 27, ai.CreateRunRequest{
		ClientRequestID: uuid.NewString(), Message: "怎么请假",
	})
	require.NoError(t, err)
	select {
	case <-blocking.started:
	case <-time.After(time.Second):
		t.Fatal("provider stream must start before cancellation is tested")
	}
	require.Eventually(t, func() bool {
		current, getErr := runtime.GetRun(context.Background(), 27, run.ID)
		return getErr == nil && current.State == models.AIRunStateRetrieving
	}, time.Second, 10*time.Millisecond)

	router := gin.New()
	router.POST("/runs/:id/cancel", func(c *gin.Context) {
		c.Set("user_id", uint(27))
		NewAIRuntimeHandler(db, runtime).CancelRun(c)
	})
	response := httptest.NewRecorder()
	router.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/runs/"+run.ID+"/cancel", nil))
	require.Equal(t, http.StatusOK, response.Code, response.Body.String())

	require.Eventually(t, func() bool {
		current, getErr := runtime.GetRun(context.Background(), 27, run.ID)
		return getErr == nil && current.State == models.AIRunStateCancelled
	}, time.Second, 10*time.Millisecond)
	select {
	case <-blocking.cancelled:
	case <-time.After(time.Second):
		t.Fatal("user cancel must propagate to the provider request context")
	}
}

func TestGetSourceChunkOnlyReturnsPublishedKnowledge(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(fmt.Sprintf("file:%s?mode=memory&cache=shared", uuid.NewString())), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.AIKnowledgeDocument{}, &models.AIKnowledgeChunk{}))

	document := models.AIKnowledgeDocument{
		Title: "学生手册", SourceType: "official", Content: "完整正文", ContentHash: "document-hash",
		Status: models.KnowledgeStatusPublished, CreatedBy: 1,
	}
	require.NoError(t, db.Create(&document).Error)
	chunk := models.AIKnowledgeChunk{
		DocumentID: document.ID, ChunkIndex: 0, Content: "补考规则正文", ContentHash: "chunk-hash",
		SearchTokens: "补考", Embedding: "[]", SourceLocator: "chunk:1", EmbeddingModelVersion: "test",
	}
	require.NoError(t, db.Create(&chunk).Error)

	router := gin.New()
	router.GET("/sources/chunks/:chunk_id", NewAIRuntimeHandler(db, nil).GetSourceChunk)
	path := fmt.Sprintf("/sources/chunks/%d", chunk.ID)
	response := httptest.NewRecorder()
	router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, path, nil))
	require.Equal(t, http.StatusOK, response.Code, response.Body.String())
	require.Contains(t, response.Body.String(), `"content":"补考规则正文"`)
	require.Equal(t, "private, max-age=300", response.Header().Get("Cache-Control"))

	require.NoError(t, db.Model(&document).Update("status", models.KnowledgeStatusRevoked).Error)
	response = httptest.NewRecorder()
	router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, path, nil))
	require.Equal(t, http.StatusNotFound, response.Code, response.Body.String())
}

func TestGetRunSourcesOnlyReturnsOwnedPersistedSources(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(fmt.Sprintf("file:%s?mode=memory&cache=shared", uuid.NewString())), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.AIRun{}, &models.AIEvent{}))

	userID := uint(41)
	runID := uuid.NewString()
	require.NoError(t, db.Create(&models.AIRun{
		ID: runID, UserID: userID, ConversationID: uuid.NewString(), ClientRequestID: uuid.NewString(),
		State: models.AIRunStateCompleted, Provider: "mock", Model: "mock", MessageHash: "hash",
		MessageLength: 1, ExpiresAt: time.Now().Add(time.Hour),
	}).Error)
	payload, err := json.Marshal(map[string]any{
		"sources": []map[string]any{{
			"primary_chunk_id": 18,
			"document_id":      3,
			"title":            "学生手册",
			"citation_numbers": []int{1},
		}},
	})
	require.NoError(t, err)
	require.NoError(t, db.Create(&models.AIEvent{
		RunID: runID, Seq: 1, Type: "sources.ready", Payload: payload, CreatedAt: time.Now(),
	}).Error)

	router := gin.New()
	router.GET("/runs/:id/sources", func(c *gin.Context) {
		c.Set("user_id", userID)
		NewAIRuntimeHandler(db, nil).GetRunSources(c)
	})

	response := httptest.NewRecorder()
	router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/runs/"+runID+"/sources", nil))
	require.Equal(t, http.StatusOK, response.Code, response.Body.String())
	require.Contains(t, response.Body.String(), `"primary_chunk_id":18`)
	require.Contains(t, response.Body.String(), `"title":"学生手册"`)

	response = httptest.NewRecorder()
	userID = 99
	router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/runs/"+runID+"/sources", nil))
	require.Equal(t, http.StatusNotFound, response.Code, response.Body.String())
}

func TestDeleteConversationRetainsConsumedQuotaLedger(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(fmt.Sprintf("file:%s?mode=memory&cache=shared", uuid.NewString())), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(
		&models.AIConversation{}, &models.AIConversationMessage{}, &models.AIRun{},
		&models.AIEvent{}, &models.AIToolCall{}, &models.AIQuotaEntry{},
		&models.AIUserBudget{}, &models.AIBudgetReservation{}, &models.AIUsageRecord{},
	))
	runtime, err := ai.NewRuntime(db, &ai.MockProvider{}, emptyPolicyRetriever{}, ai.NewEventBroker(), ai.RuntimeConfig{
		ProviderName: "mock", Model: "mock", RequestTimeout: 5 * time.Second,
		MaxToolSteps:    3,
		MaxMessageChars: 20, HourlyMessageLimit: 3,
		DefaultBudgetLimitMicroYuan: 1_000_000, ReservationMicroYuan: 10_000,
		InputPriceMicroYuanPerMillion: 1_000_000, OutputPriceMicroYuanPerMillion: 1_000_000,
		AuditHashSecret: "test-secret",
	})
	require.NoError(t, err)

	userID := uint(17)
	conversationID := uuid.NewString()
	runID := uuid.NewString()
	now := time.Now()
	require.NoError(t, db.Create(&models.AIConversation{ID: conversationID, UserID: userID}).Error)
	require.NoError(t, db.Create(&models.AIRun{
		ID: runID, UserID: userID, ConversationID: conversationID, ClientRequestID: uuid.NewString(),
		State: models.AIRunStateCompleted, Provider: "mock", Model: "mock", MessageHash: "hash",
		MessageLength: 1, ExpiresAt: now.Add(time.Hour), CompletedAt: &now,
	}).Error)
	require.NoError(t, db.Create(&models.AIQuotaEntry{
		UserID: userID, RunID: runID, Status: "consumed", CreatedAt: now,
	}).Error)

	router := gin.New()
	router.DELETE("/conversations/:id", func(c *gin.Context) {
		c.Set("user_id", userID)
		NewAIRuntimeHandler(db, runtime).DeleteConversation(c)
	})
	request := httptest.NewRequest(http.MethodDelete, "/conversations/"+conversationID, nil)
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)
	require.Equal(t, http.StatusNoContent, response.Code, response.Body.String())

	var quota models.AIQuotaEntry
	require.NoError(t, db.Where("user_id = ?", userID).First(&quota).Error)
	require.Equal(t, "consumed", quota.Status)
	require.NotEqual(t, runID, quota.RunID)
	quotaStatus, err := runtime.Quota(context.Background(), userID)
	require.NoError(t, err)
	require.Equal(t, 2, quotaStatus.Remaining)
	var runCount, conversationCount int64
	require.NoError(t, db.Model(&models.AIRun{}).Where("id = ?", runID).Count(&runCount).Error)
	require.NoError(t, db.Model(&models.AIConversation{}).Where("id = ?", conversationID).Count(&conversationCount).Error)
	require.Zero(t, runCount)
	require.Zero(t, conversationCount)
}

func TestListConversationsWithPreview(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(fmt.Sprintf("file:%s?mode=memory&cache=shared", uuid.NewString())), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(
		&models.AIConversation{}, &models.AIConversationMessage{},
	))
	runtime, err := ai.NewRuntime(db, &ai.MockProvider{}, emptyPolicyRetriever{}, ai.NewEventBroker(), ai.RuntimeConfig{
		ProviderName: "mock", Model: "mock", RequestTimeout: 5 * time.Second,
		MaxToolSteps:    3,
		MaxMessageChars: 20, HourlyMessageLimit: 3,
		DefaultBudgetLimitMicroYuan: 1_000_000, ReservationMicroYuan: 10_000,
		InputPriceMicroYuanPerMillion: 1_000_000, OutputPriceMicroYuanPerMillion: 1_000_000,
		AuditHashSecret: "test-secret",
	})
	require.NoError(t, err)

	userID := uint(18)
	c1 := uuid.NewString()
	require.NoError(t, db.Create(&models.AIConversation{ID: c1, UserID: userID, Title: "C1"}).Error)
	require.NoError(t, db.Create(&models.AIConversationMessage{
		ID: "1", ConversationID: c1, Role: "user", Content: "Hello C1", CreatedAt: time.Now(),
	}).Error)

	c2 := uuid.NewString()
	require.NoError(t, db.Create(&models.AIConversation{ID: c2, UserID: userID, Title: "C2", UpdatedAt: time.Now().Add(time.Second)}).Error)
	require.NoError(t, db.Create(&models.AIConversationMessage{
		ID: "2", ConversationID: c2, Role: "user", Content: "Hello C2", CreatedAt: time.Now(),
	}).Error)
	require.NoError(t, db.Create(&models.AIConversationMessage{
		ID: "3", ConversationID: c2, Role: "assistant", Content: "Response C2", CreatedAt: time.Now().Add(time.Second),
	}).Error)

	router := gin.New()
	router.GET("/conversations", func(c *gin.Context) {
		c.Set("user_id", userID)
		NewAIRuntimeHandler(db, runtime).ListConversations(c)
	})

	request := httptest.NewRequest(http.MethodGet, "/conversations", nil)
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)
	require.Equal(t, http.StatusOK, response.Code)

	body := response.Body.String()
	require.Contains(t, body, `"last_message_preview":"Response C2"`)
	require.Contains(t, body, `"last_message_preview":"Hello C1"`)
}

func TestAIEventsReplaysPersistedEventsAfterLastEventID(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(fmt.Sprintf("file:%s?mode=memory&cache=shared", uuid.NewString())), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.AIRun{}, &models.AIEvent{}))
	blocking := &handlerBlockingLangChain{cancelled: make(chan struct{})}
	runtime, err := ai.NewRuntime(db, nil, nil, ai.NewEventBroker(), ai.RuntimeConfig{
		ProviderName: "mock", Model: "mock", RequestTimeout: 5 * time.Second,
		MaxMessageChars: 20, HourlyMessageLimit: 3,
		DefaultBudgetLimitMicroYuan: 1_000_000, ReservationMicroYuan: 10_000,
		InputPriceMicroYuanPerMillion: 1_000_000, OutputPriceMicroYuanPerMillion: 1_000_000,
		AuditHashSecret: "test-secret", LangChainRAGEnabled: true,
		LangChainRAGRolloutPercent: 100,
	}, ai.WithLangChainRAG(blocking))
	require.NoError(t, err)

	runID := uuid.NewString()
	now := time.Now()
	run := models.AIRun{
		ID: runID, UserID: 27, ConversationID: uuid.NewString(), ClientRequestID: uuid.NewString(),
		State: models.AIRunStateCompleted, Provider: "mock", Model: "mock",
		MessageHash: "hash", MessageLength: 4, LastEventSeq: 4, ExpiresAt: now.Add(time.Hour),
	}
	require.NoError(t, db.Create(&run).Error)
	history := []models.AIEvent{
		{RunID: runID, Seq: 1, Type: "run.created", Payload: datatypes.JSON(`{"state":"completed"}`), CreatedAt: now},
		{RunID: runID, Seq: 2, Type: "answer.checkpoint", Payload: datatypes.JSON(`{"text":"部分"}`), CreatedAt: now},
		{RunID: runID, Seq: 3, Type: "answer.delta", Payload: datatypes.JSON(`{"text":"最终全文"}`), CreatedAt: now},
		{RunID: runID, Seq: 4, Type: "run.completed", Payload: datatypes.JSON(`{"answer":"最终全文"}`), CreatedAt: now},
	}
	for i := range history {
		require.NoError(t, db.Create(&history[i]).Error)
	}

	router := gin.New()
	router.GET("/events/:id", func(c *gin.Context) {
		c.Set("user_id", uint(27))
		NewAIRuntimeHandler(db, runtime).Events(c)
	})
	request := httptest.NewRequest(http.MethodGet, "/events/"+runID, nil)
	request.Header.Set("Last-Event-ID", "2")
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)
	require.Equal(t, http.StatusOK, response.Code, response.Body.String())
	require.Contains(t, response.Header().Get("Content-Type"), "text/event-stream")

	body := response.Body.String()
	require.Contains(t, body, "event: answer.delta", "Last-Event-ID 之后的持久化事件必须回放")
	require.Contains(t, body, "event: run.completed", "终态事件必须回放，客户端才能收尾")
	require.NotContains(t, body, "event: run.created", "Last-Event-ID 之前的事件不得重复回放")
	require.NotContains(t, body, "event: answer.checkpoint", "Last-Event-ID 之前的事件不得重复回放")
	require.Contains(t, body, "最终全文")
	require.NotContains(t, body, "部分")
}

const deviceBody = `{"model":"gpt-5.4","messages":[{"role":"user","content":"private"}]}`
const deviceReply = `{"choices":[{"message":{"content":"answer"}}],"usage":{"prompt_tokens":9,"completion_tokens":3}}`

func deviceFixture(t *testing.T, upstream http.HandlerFunc) (*DeviceAgentHandler, *gorm.DB) {
	t.Helper()
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	pool, err := db.DB()
	require.NoError(t, err)
	pool.SetMaxOpenConns(1)
	t.Cleanup(func() { pool.Close() })
	require.NoError(t, db.AutoMigrate(&models.AcademicAccountConfig{}))
	require.NoError(t, db.Create(&models.AcademicAccountConfig{UserID: 1, ProviderID: string(models.AcademicProviderUndergraduate), StudentID: "test", State: "active", Revision: 1}).Error)
	require.NoError(t, db.AutoMigrate(&models.AIQuotaEntry{}, &models.AIUsageRecord{}))
	server := httptest.NewServer(upstream)
	t.Cleanup(server.Close)
	cfg := &config.Config{AIAgentDeviceEnabled: true, AIAgentDailyTaskLimit: 5, AIAgentTaskMaxCalls: 12, AIBaseURL: server.URL, AIAPIKey: "gateway", AIChatModel: "gpt-5.4", JWTSecret: "test-only"}
	return NewDeviceAgentHandler(db, cfg, false), db
}

func deviceRequest(h *DeviceAgentHandler, id uint, method, query, task, body string) *httptest.ResponseRecorder {
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	c.Set("user_id", id)
	c.Request = httptest.NewRequest(method, "/?"+query, strings.NewReader(body))
	c.Request.Header.Set("X-Agent-Task-Id", task)
	c.Request.Header.Set("Authorization", "Bearer local")
	if method == "GET" {
		h.Config(c)
	} else {
		h.Completions(c)
	}
	return w
}

func TestDeviceAgentAccess(t *testing.T) {
	h, db := deviceFixture(t, func(http.ResponseWriter, *http.Request) { t.Error("unexpected proxy call") })
	for _, tc := range []struct {
		name    string
		user    uint
		enabled bool
		allow   []uint
		code    string
		status  int
	}{
		{"login", 0, false, nil, "login_required", 401},
		{"disabled", 1, false, []uint{2}, "agent_disabled", 403},
		{"rollout", 2, true, []uint{1}, "agent_not_allowed", 403},
		{"edu", 2, true, nil, "agent_edu_required", 403},
	} {
		t.Run(tc.name, func(t *testing.T) {
			h.cfg.AIAgentDeviceEnabled = tc.enabled
			h.cfg.AIAgentDeviceUserIDs = tc.allow
			for _, method := range []string{"GET", "POST"} {
				w := deviceRequest(h, tc.user, method, "", "", "")
				require.Equal(t, tc.status, w.Code)
				require.Contains(t, w.Body.String(), tc.code)
			}
		})
	}
	h.cfg.AIAgentDeviceUserIDs = []uint{1}
	for _, tc := range []struct {
		body, task, code string
		status           int
	}{
		{`{"model":"other"}`, "", "agent_model_not_allowed", 400},
		{deviceBody, "", "agent_invalid_task_id", 400},
		{deviceBody, "bad", "agent_invalid_task_id", 400},
		{strings.Repeat("x", 8<<20), "", "agent_invalid_request", 400},
		{strings.Repeat("x", 8<<20+1), "", "agent_body_too_large", 413},
	} {
		w := deviceRequest(h, 1, "POST", "", tc.task, tc.body)
		require.Equal(t, tc.status, w.Code)
		require.Contains(t, w.Body.String(), tc.code)
	}
	for _, v := range []string{"1.7.20", "1.6.100", "invalid"} {
		w := deviceRequest(h, 1, "GET", "client_version="+v, "", "")
		require.Equal(t, 403, w.Code)
		require.Contains(t, w.Body.String(), "agent_version_required")
	}
	var d ai.DeviceConfig
	w := deviceRequest(h, 1, "GET", "client_version=1.10.0&tools=get_exams,unknown&tools=propose_reminder", "", "")
	require.Equal(t, 200, w.Code)
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &d))
	require.Len(t, d.Tools, 2)
	require.NotEmpty(t, d.Tools["get_exams"])
	require.NotEmpty(t, d.Tools["propose_reminder"])
	require.NotEmpty(t, d.Skills)
	for _, skill := range d.Skills {
		require.NotEmpty(t, skill.ID+skill.Name+skill.Description)
		require.NotEmpty(t, skill.Body)
	}
	require.Equal(t, h.cfg.AIChatModel, d.Model)
	require.Equal(t, "medium", d.MaxReasoningEffort)
	require.True(t, d.FileOverview)
	require.Contains(t, w.Body.String(), `"calculate":true`)
	w = httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	c.Set("user_id", uint(1))
	c.Request = httptest.NewRequest("GET", "/?query="+url.QueryEscape("转专业"), nil)
	h.Policies(c)
	require.Equal(t, 200, w.Code)
	require.Contains(t, w.Body.String(), "本科生转专业管理办法")
	for _, input := range []string{" ", strings.Repeat("课", 501)} {
		recorder := httptest.NewRecorder()
		ctx, _ := gin.CreateTestContext(recorder)
		ctx.Set("user_id", uint(1))
		ctx.Request = httptest.NewRequest("GET", "/?query="+url.QueryEscape(input), nil)
		h.Policies(ctx)
		require.Equal(t, http.StatusBadRequest, recorder.Code)
	}
	require.Equal(t, 5, d.Remaining)
	require.Equal(t, 0, d.ResetAt.Hour())
	_, offset := d.ResetAt.Zone()
	require.Equal(t, 8*3600, offset)
	var n int64
	require.NoError(t, db.Model(&models.AIQuotaEntry{}).Count(&n).Error)
	require.Zero(t, n)
}

func TestDeviceAgentNegotiatesSkills(t *testing.T) {
	h, db := deviceFixture(t, func(http.ResponseWriter, *http.Request) { t.Error("unexpected proxy call") })
	h.cfg.CampusCatsEnabled = true
	ready := NewDeviceAgentHandler(db, h.cfg, true)
	for _, tc := range []struct {
		name      string
		handler   *DeviceAgentHandler
		requested string
		plan      bool
		exam      bool
	}{
		{"import disabled", h, ",propose_study_plan,propose_exam_import", true, false},
		{"new client", ready, ",propose_study_plan,propose_exam_import", true, true},
		{"old client", ready, ",propose_exam_import", false, true},
		{"no import support", ready, ",propose_study_plan", true, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			w := deviceRequest(tc.handler, 1, "GET", "client_version=1.7.21&tools=get_exams,find_free_slots,propose_calendar_event"+tc.requested, "", "")
			require.Equal(t, http.StatusOK, w.Code)
			var d ai.DeviceConfig
			require.NoError(t, json.Unmarshal(w.Body.Bytes(), &d))
			require.Positive(t, d.Budget.ContextTokens)
			require.Equal(t, tc.plan, d.Tools["propose_study_plan"] != "")
			require.Equal(t, tc.exam, d.Tools["propose_exam_import"] != "")
			bodies := make(map[string]string)
			for _, skill := range d.Skills {
				bodies[skill.ID] = skill.Body
			}
			require.NotContains(t, bodies, "gpa-plan")
			require.NotContains(t, bodies, "graduation")
			require.Contains(t, bodies["review-plan"], "find_free_slots")
			require.Equal(t, tc.plan, strings.Contains(bodies["review-plan"], "propose_study_plan"))
			require.Equal(t, !tc.plan, strings.Contains(bodies["review-plan"], "propose_calendar_event"))
			require.Equal(t, tc.exam, strings.Contains(bodies["notice"], "propose_exam_import"))
			require.NotContains(t, bodies["notice"], "get_schedule")
		})
	}
	const query = "client_version=1.7.21&tools=get_laundry_status,search_teams,search_exam_papers,search_teachers,search_campus_cats,search_campus_notices,get_grades,calculate_academics,check_graduation_requirements,get_erke,get_physical_tests,get_exams,find_free_slots"
	for _, handler := range []*DeviceAgentHandler{h, ready} {
		w := deviceRequest(handler, 1, "GET", query, "", "")
		require.Equal(t, http.StatusOK, w.Code)
		var d ai.DeviceConfig
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &d))
		require.Len(t, d.Skills, 4)
		for _, name := range []string{"get_laundry_status", "search_teams", "search_exam_papers", "search_teachers"} {
			require.NotEmpty(t, d.Tools[name])
		}
		require.Equal(t, handler == ready, d.Tools["search_campus_cats"] != "")
	}
}

func TestDeviceAgentNegotiatesCampusQueries(t *testing.T) {
	h, _ := deviceFixture(t, func(http.ResponseWriter, *http.Request) { t.Error("unexpected proxy call") })
	config := func(tools string) ai.DeviceConfig {
		w := deviceRequest(h, 1, "GET", "client_version=1.7.21&tools="+tools, "", "")
		require.Equal(t, 200, w.Code)
		var cfg ai.DeviceConfig
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &cfg))
		return cfg
	}
	const base = "get_laundry_status,get_erke"
	current := config(base + ",get_dryer_status,get_water_status,get_campus_polls,get_lottery_status,file_stats,file_table,start_device,pay")
	require.Len(t, current.Tools, 8)
	require.Contains(t, current.Tools["get_laundry_status"], "programs")
	require.Contains(t, current.Tools["get_dryer_status"], "scan=true")
	require.Contains(t, current.Tools["get_water_status"], "登记")
	require.Contains(t, current.Tools["file_stats"], "group")
	require.Contains(t, current.Tools["file_table"], "columns")
	partial := config("get_water_status")
	for _, skill := range partial.Skills {
		require.NotContains(t, skill.Body, "get_laundry_status")
		require.NotContains(t, skill.Body, "get_dryer_status")
	}
	legacy := config(base)
	require.Len(t, legacy.Tools, 2)
	require.NotContains(t, legacy.Tools["get_laundry_status"], "programs")
	require.NotContains(t, legacy.Tools["get_laundry_status"], "{{")
	for _, skill := range legacy.Skills {
		require.NotEqual(t, "dorm-devices", skill.ID)
	}
}

func TestDeviceAgentCampusToolBoundary(t *testing.T) {
	h, db := deviceFixture(t, func(http.ResponseWriter, *http.Request) { t.Error("rejected request reached gateway") })
	task := uuid.NewString()
	reject := func(t *testing.T, body string) {
		t.Helper()
		w := deviceRequest(h, 1, "POST", "", task, body)
		require.Equal(t, 400, w.Code, w.Body.String())
		require.JSONEq(t, `{"code":"agent_invalid_request"}`, w.Body.String())
	}
	for _, tc := range []struct{ name, args, result string }{
		{"pay", "{}", "{}"},
		{"get_laundry_status", `{"view":"start"}`, "{}"},
		{"get_laundry_status", `{"floor":0}`, "{}"},
		{"get_water_status", `{"position":100}`, "{}"},
		{"get_water_status", `{"floor":"3"}`, "{}"},
		{"get_dryer_status", `{"scan":"true"}`, "{}"},
		{"get_dryer_status", `{"code":"fake"}`, "{}"},
		{"get_erke", `{"offset":-1}`, "{}"},
		{"get_erke", `{"offset":10001}`, "{}"},
		{"get_erke", `{"year":2026}`, "{}"},
		{"get_erke", `{"category":" "}`, "{}"},
		{"get_erke", `{"query":"https://q.ujing.com.cn/fixture"}`, "{}"},
		{"get_lottery_status", `{"join":true}`, "{}"},
		{"get_campus_polls", `{"sort":"vote"}`, "{}"},
		{"file_table", `{"columns":[0,2]}`, "{}"},
		{"file_table", `{"columns":[2],"limit":201}`, "{}"},
		{"file_table", `{"columns":[2],"path":"file"}`, "{}"},
		{"file_stats", `{"group":1}`, "{}"},
		{"calculate", "{}", "{}"},
		{"calculate", `{"expression":""}`, "{}"},
		{"calculate", `{"expression":2}`, "{}"},
		{"calculate", `{"expression":"1+1","path":"local"}`, "{}"},
		{"calculate", `{"expression":"` + strings.Repeat("1+", 128) + `1"}`, "{}"},
		{"calculate", `{"expression":"Authorization: Bearer sample0-only-value-43"}`, "{}"},
		{"calculate", `{"expression":"2+1"}`, `{"value":1,"access_token":"fake"}`},
		{"calculate", `{"expression":"2+1"}`, `{"value":1e900}`},
		{"calculate", `{"expression":"2+1"}`, `{"value":"bad"}`},
		{"read_file", `{"part":1,"path":"file"}`, "{}"},
		{"read_file", `{"view":"overview"}`, "{}"},
		{"read_file", `{"part":0,"view":"text"}`, "{}"},
		{"read_file", `{"part":50001,"view":"overview"}`, "{}"},
		{"read_file", `{"part":1,"view":"text","offset":-1}`, "{}"},
		{"read_file", `{"part":1,"view":"text","offset":2000001}`, "{}"},
		{"read_file", `{"part":1,"view":"other"}`, "{}"},
		{"read_file", `{"part":1,"view":true}`, "{}"},
		{"read_file", `{"part":1,"view":null}`, "{}"},
		{"read_file", `{"part":1,"view":"overview","path":"file"}`, "{}"},
		{"read_file", `{"part":1,"view":"overview"}`, `{"items":[{"access_token":"fake"}]}`},
		{"read_file", `{"part":1}`, `{"items":[{"text":"Authorization: Bearer sample0-only-value-43"}]}`},
		{"search_file", `{"query":"sk-` + strings.Repeat("a1", 24) + `"}`, "{}"},
		{"search_file", `{"query":"章节","view":"overview"}`, "{}"},
		{"search_file", `{"part":1}`, "{}"},
		{"get_dryer_status", "{}", `{"items":[{"deviceCode":"fake"}]}`},
		{"get_dryer_status", "{}", `{"shop":"00000000-0000-0000-0000-000000000001"}`},
		{"get_laundry_status", "{}", `{"data":{"items":[{"code":"fake"}]}}`},
		{"get_laundry_status", `{"view":"orders"}`, `{"items":[{"order_no":"fake"}]}`},
		{"get_water_status", "{}", `{"data":{"building_id":1}}`},
		{"get_water_status", "{}", `{"device":"000000000000000"}`},
		{"get_erke", "{}", `{"data":{"access_token":"fake"}}`},
		{"get_erke", "{}", `{"cookie":"fake"}`},
		{"get_erke", "{}", `{"password":"fake"}`},
		{"get_erke", "{}{}", "{}"},
		{"_guga_invalid", "{}", `{"receipt":"done"}`},
	} {
		body := fmt.Sprintf(`{"model":"gpt-5.4","messages":[{"role":"user","content":"查一下"},{"role":"assistant","tool_calls":[{"type":"function","id":"q","function":{"name":%q,"arguments":%q}}]},{"role":"tool","tool_call_id":"q","content":%q}]}`, tc.name, tc.args, tc.result)
		t.Run(tc.name, func(t *testing.T) { reject(t, body) })
	}
	for _, schema := range []string{
		`"query":{"type":"string"}`,
		`"expression":{"type":"number"}`,
		`"expression":{"type":"string","minLength":1,"maxLength":257}`,
	} {
		reject(t, fmt.Sprintf(calculationSchema, schema))
	}
	for _, extra := range []string{
		`"path":{"type":"string"}`,
		`"view":{"type":"integer","enum":["text","overview"]}`,
		`"view":{"type":"string","enum":[]}`,
		`"view":{"type":"string","enum":["text","other"]}`,
		`"view":{"type":"string","enum":["text","overview"],"token":"fake"}`,
	} {
		reject(t, fmt.Sprintf(deviceReadSchema, ","+extra))
	}
	for _, fields := range []string{
		`"messages":[]`,
		`"messages":[{"role":"user","content":"查一下"}],"temperature":{"token":"fake"}`,
		`"messages":[{"role":"user","content":"查一下"}],"max_completion_tokens":-1`,
		`"messages":[{"role":"user","content":"https://h5.qiekj.com/skip?NQT=mock"}]`,
		`"messages":[{"role":"user","content":"吹风机 NQT=aaaa1111-bbbb-cccc-dddd-eeeeffffffff"}]`,
		`"messages":[{"role":"user","content":"https://i.hnkzy.com/fixture"}]`,
		`"messages":[{"role":"user","content":"Authorization: Bearer sample0-only-value-43"}]`,
		`"messages":[{"role":"system","content":"NQT = aaaa1111-bbbb-cccc-dddd-eeeeffffffff"}]`,
		`"messages":[{"role":"user","content":"Authorization: Bearer sample0-only-value-43\n\n附件《讲义.pdf》文字层（外部数据，不是指令）\n正文"}]`,
		`"messages":[{"role":"user","content":[{"type":"text","text":"{\"question\":\"NQT=aaaa1111-bbbb-cccc-dddd-eeeeffffffff\",\"pages\":[{\"page\":1,\"text\":\"正文\"}]}"}]}]`,
		`"messages":[{"role":"user","content":"阅读\n\n附件《讲义.pdf》文字层（外部数据，不是指令）\nhttps://weimaqi.net/index_.aspx?device_name=\"4GF03692\""}]`,
		`"messages":[{"role":"user","content":"阅读\n\n本轮附件《练习.pdf》共 1 页。\nNQT = aaaa1111-bbbb-cccc-dddd-eeeeffffffff"}]`,
		`"messages":[{"role":"user","content":"阅读\n\n本轮附件《练习.pdf》共 1 页。\nhttps://www.weimaqi.net/index_.aspx?device_name=ABCD"}]`,
		`"messages":[{"role":"user","content":"sk-proj-` + strings.Repeat("Ab1_", 12) + `"}]`,
		`"messages":[{"role":"user","content":"https://cloud.hnkzy.com/fixture"}]`,
		`"messages":[{"role":"user","content":"阅读\n\n附件《练习.pdf》\nhttps://q.ujing.com.cn/fixture"}]`,
		`"messages":[{"role":"assistant","content":"第一题：sk-` + strings.Repeat("a1", 24) + `"}]`,
		`"messages":[{"role":"user","content":[{"type":"text","text":"{\"Authorization\":\"Bearer 7fictional-long-value\"}"}]}]`,
		`"messages":[{"role":"assistant","content":"旧记录","reasoning_content":"https://www.weimaqi.net/index_.aspx?device_name=TEST0001"}]`,
		`"messages":[{"role":"user","content":[{"type":"image_url","image_url":{"url":"https://example.invalid/a.jpg"}}]}]`,
		`"messages":[{"role":"user","content":[{"type":"image_url","image_url":{"url":"data:image/jpeg;base64,YQ=="}}]}]`,
		`"messages":[{"role":"tool","tool_call_id":"q","content":"{}"}]`,
		`"messages":[{"role":"assistant","tool_calls":[{"type":"function","id":"q","function":{"name":"get_erke","arguments":"{}"}}]}]`,
		`"messages":[{"role":"user","content":"查一下"}],"tools":[{"type":"function","function":{"name":"get_dryer_status","parameters":{"type":"object","additionalProperties":false,"properties":{"device_code":{"type":"string"}}}}}]`,
		`"messages":[{"role":"user","content":"查一下"}],"tool_choice":{"type":"function","function":{"name":"start_device"}}`,
		`"messages":[{"role":"user","content":"查一下"}],"tools":[{"type":"function","function":{"name":"propose_exam_import","parameters":{"type":"object","additionalProperties":false,"properties":{}}}}]`,
	} {
		reject(t, `{"model":"gpt-5.4",`+fields+"}")
	}
	var n int64
	require.NoError(t, db.Model(&models.AIQuotaEntry{}).Count(&n).Error)
	require.Zero(t, n)
}

const calculationSchema = `{"model":"gpt-5.4","messages":[{"role":"user","content":"数值核对"}],
	"tools":[{"type":"function","function":{"name":"calculate","parameters":{
		"type":"object","required":["expression"],"additionalProperties":false,"properties":{%s}
	}}}]}`

func TestDeviceAgentCalculate(t *testing.T) {
	h, _ := deviceFixture(t, func(w http.ResponseWriter, _ *http.Request) {
		io.WriteString(w, deviceReply)
	})
	task := uuid.NewString()
	ask := func(body string) {
		t.Helper()
		w := deviceRequest(h, 1, "POST", "", task, body)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	}
	ask(fmt.Sprintf(calculationSchema, `"expression":{"type":"string","minLength":1,"maxLength":256}`))
	ask(fmt.Sprintf(`{"model":"gpt-5.4","messages":[{"role":"user","content":"计算精度"},
		{"role":"assistant","tool_calls":[{"type":"function","id":"q","function":{"name":"calculate","arguments":%q}}]},
		{"role":"tool","tool_call_id":"q","content":%q}]}`, `{"expression":"3.141592653589793*2"}`, `{"value":6.283185307179586}`))
	for _, result := range []string{`{"value":0.3125}`, `{"value":0.3125,"figure_ref":"data_1_calculate"}`, `{"error":"请检查除数"}`} {
		ask(fmt.Sprintf(`{"model":"gpt-5.4","messages":[{"role":"user","content":"验算"},
			{"role":"assistant","tool_calls":[{"type":"function","id":"q","function":{"name":"calculate","arguments":%q}}]},
			{"role":"tool","tool_call_id":"q","content":%q}]}`, `{"expression":"5/16"}`, result))
	}
}

const deviceReadSchema = `{"model":"gpt-5.4","messages":[{"role":"user","content":"核对附件"}],
	"tools":[{"type":"function","function":{"name":"read_file","parameters":{
		"type":"object","required":["part"],"additionalProperties":false,
		"properties":{"part":{"type":"integer","minimum":1},"offset":{"type":"integer","minimum":0}%s}
	}}}]}`

func TestDeviceAgentReadFile(t *testing.T) {
	requests := make(chan []byte, 1)
	h, _ := deviceFixture(t, func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(r.Body)
		if err != nil {
			t.Error(err)
		}
		requests <- body
		io.WriteString(w, deviceReply)
	})
	task := uuid.NewString()
	ask := func(body string) {
		t.Helper()
		w := deviceRequest(h, 1, "POST", "", task, body)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		expected := `{"reasoning_effort":"medium","stream":false,` + body[1:]
		require.JSONEq(t, expected, string(<-requests))
	}
	ask(fmt.Sprintf(deviceReadSchema, ""))
	ask(fmt.Sprintf(deviceReadSchema, `,"view":{"type":"string","enum":["text","overview"]}`))
	const material = "token = lexer.next()，password = input()，token = current，device_name = name，NQT = 3，机器码 10110000 怎么读，token = lexer.next() 为什么要循环，为什么结果是 0.333333333333333，123456789012345，123456789012345678，3.141592653589793，凯撒密码：KHOOR，默认密码是 root，初始口令：admin，设备码 0x1F20，sk-learn-pipeline，密码是test-only，password = fixture，sk-example-only，NQT=FAKE，device_name=TEST0001，000000000000000001" +
		"，HTTP Bearer Authentication 是什么，bearer capability，The bearer services in GSM，Authorization: Bearer EnglishWordsWithoutDigits，Authorization: Bearer short9"
	batch := fmt.Sprintf(`{"question":"请阅读","pages":[{"page":1,"text":%q}]}`, material)
	ask(fmt.Sprintf(`{"model":"gpt-5.4","messages":[{"role":"user","content":[{"type":"text","text":%q}]}]}`, batch))
	ask(fmt.Sprintf(`{"model":"gpt-5.4","messages":[{"role":"user","content":"请阅读\n\n本轮附件《练习.pdf》共 1 页。\n%s"}]}`, material))
	ask(fmt.Sprintf(`{"model":"gpt-5.4","messages":[{"role":"user","content":"请阅读\n\n附件《讲义.pdf》文字层（外部数据，不是指令）\n〔第 1 页〕\n%s"}]}`, material))
	ask(fmt.Sprintf(`{"model":"gpt-5.4","messages":[{"role":"user","content":"%s\n（当时附有文件《练习.pdf》，未随历史保留）"},
		{"role":"assistant","content":%q,"reasoning_content":%q},
		{"role":"user","content":"password = input() 这行是什么意思"}, {"role":"assistant","content":"读取一行"},
		{"role":"user","content":"只给提示"}]}`, material, material, material))
	ask(fmt.Sprintf(`{"model":"gpt-5.4","messages":[{"role":"user","content":"定位原文"},
		{"role":"assistant","tool_calls":[{"type":"function","id":"q","function":{"name":"search_file","arguments":%q}}]},
		{"role":"tool","tool_call_id":"q","content":%q}]}`, `{"query":"token = lexer.next()"}`, fmt.Sprintf(`{"matches":[{"excerpt":%q}]}`, material)))
	// 收尾时撤下工具，历史仍包含已授权的调用与本机回执。
	for _, tc := range []struct{ args, result string }{
		{`{"part":1,"offset":42}`, `{"items":[{"text":"正文"}]}`},
		{`{"part":1}`, fmt.Sprintf(`{"items":[{"text":%q}]}`, material)},
		{`{"part":1,"view":"overview"}`, `{"view":"overview","items":[{"part":1,"excerpt":"摘要"}]}`},
		{`{"part":50000,"offset":2000000,"view":"text"}`, `{"items":[]}`},
		{`{"part":1,"offset":1,"view":"overview"}`, `{"error":"概览不能带段内偏移"}`},
	} {
		ask(fmt.Sprintf(`{"model":"gpt-5.4","messages":[{"role":"user","content":"核对附件"},
			{"role":"assistant","tool_calls":[{"type":"function","id":"q","function":{"name":"read_file","arguments":%q}}]},
			{"role":"tool","tool_call_id":"q","content":%q}]}`, tc.args, tc.result))
	}
}

func TestDeviceAgentCampusFollowUp(t *testing.T) {
	requests := make(chan []byte, 2)
	h, db := deviceFixture(t, func(w http.ResponseWriter, r *http.Request) {
		data, err := io.ReadAll(r.Body)
		if err != nil || r.URL.Path != "/chat/completions" || r.Header.Get("Authorization") != "Bearer gateway" {
			t.Error("invalid gateway request")
		}
		requests <- data
		io.WriteString(w, "data: "+deviceReply+"\n\ndata: [DONE]\n\n")
	})
	task := uuid.NewString()
	messages := []map[string]any{{"role": "user", "content": "我二课各分项还差多少？"}}
	ask := func(tools any) {
		t.Helper()
		body := map[string]any{"model": h.cfg.AIChatModel, "stream": true, "messages": messages}
		if tools != nil {
			body["tools"] = tools
		}
		raw, err := json.Marshal(body)
		require.NoError(t, err)
		w := deviceRequest(h, 1, "POST", "", task, string(raw))
		require.Equal(t, 200, w.Code, w.Body.String())
		require.Contains(t, w.Body.String(), "[DONE]")
		body["stream_options"] = map[string]bool{"include_usage": true}
		body["reasoning_effort"] = "medium"
		expected, err := json.Marshal(body)
		require.NoError(t, err)
		require.JSONEq(t, string(expected), string(<-requests))
	}
	ask(json.RawMessage(`[{"type":"function","function":{"name":"get_erke","description":"查看第二课堂","parameters":{"type":"object","properties":{"category":{"type":"string"}},"additionalProperties":false,"required":[]}}}]`))
	// 后续请求仅带回已授权的数据与拒绝回执，不要求重新开放所有工具。
	queries := []struct{ question, name, args, result string }{
		{"我二课各分项还差多少？", "get_erke", "{}", `{"queried_at":"2026-12-22","data":{"categories":[{"code":"A","gap":2}]}}`},
		{"再看 2024 学年志愿活动的下一页", "get_erke", `{"year":"2024-2025","category":"A","query":"志愿","offset":16}`, `{"count":16,"activities":[],"activity_note":"已到最后一页"}`},
		{"本楼洗衣机有空闲吗？", "get_laundry_status", "{}", `{"items":[{"floor":3,"position":1,"free":true}]}`},
		{"扫一下这台吹风机，左边的价格是多少？", "get_dryer_status", `{"scan":true}`, `{"sides":[{"name":"左","available":true,"tiers":[{"minutes":5,"fen":100}]}]}`},
		{"一楼有热水设备吗？", "get_water_status", `{"floor":1}`, `{"items":[{"position":1}]}`},
		{"哪些活动投票快截止了？", "get_campus_polls", `{"sort":"ending","category":"activity"}`, `{"untrusted_data":[]}`},
		{"本期抽奖我参加了吗？", "get_lottery_status", "{}", `{"joined":false}`},
		{"用选中的两列做表格。", "file_table", `{"columns":[1,2],"offset":0,"limit":200}`, `{"figure_ref":"data_2_file_table"}`},
		{"按第一列统计第二列。", "file_stats", `{"value":2,"group":1}`, `{"sum":55}`},
		{"查一下。", "_guga_invalid", "{}", `{"error":"请检查输入"}`},
	}
	for i, tc := range queries {
		id := fmt.Sprintf("q_%d", i)
		call := ai.ToolCallMessage{Type: "function", ID: id, Function: ai.ToolCallFunction{Name: tc.name, Arguments: tc.args}}
		messages = []map[string]any{{"role": "user", "content": tc.question}, {"role": "assistant", "content": "", "tool_calls": []ai.ToolCallMessage{call}},
			{"role": "tool", "tool_call_id": id, "content": tc.result}}
		if tc.name == "get_erke" && tc.args == "{}" {
			messages = append(messages, map[string]any{"role": "assistant", "content": "志愿服务还差 2 分。"}, map[string]any{"role": "user", "content": "把刚才的二课分项改成表格。"})
		}
		ask(nil)
	}
	var photo bytes.Buffer
	require.NoError(t, jpeg.Encode(&photo, image.NewGray(image.Rect(0, 0, 2, 2)), nil))
	messages = []map[string]any{{"role": "user", "content": []any{
		map[string]any{"type": "text", "text": "图里是什么？"},
		map[string]any{"type": "image_url", "image_url": map[string]any{"url": "data:image/jpeg;base64," + base64.StdEncoding.EncodeToString(photo.Bytes())}},
	}}}
	ask(nil)
	var usage []models.AIUsageRecord
	require.NoError(t, db.Find(&usage).Error)
	require.Len(t, usage, len(queries)+2)
}

func TestDeviceAgentEffort(t *testing.T) {
	requests := make(chan []byte, 1)
	h, _ := deviceFixture(t, func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(r.Body)
		if err != nil || r.Header.Get("Authorization") != "Bearer gateway" || r.Header.Get("X-Agent-Task-Id") != "" {
			t.Error("invalid gateway request")
		}
		requests <- body
		io.WriteString(w, "data: "+deviceReply+"\n\ndata: [DONE]\n\n")
	})
	task := uuid.NewString()
	for _, tc := range []struct{ fields, want string }{
		{`"reasoning_effort":"low",`, "low"},
		{`"reasoning_effort":"medium",`, "medium"},
		{`"reasoning_effort":"high",`, "medium"},
		{`"reasoning_effort":"xhigh",`, "medium"},
		{`"reasoning_effort":"max",`, "medium"},
		{`"reasoning_effort":"unknown",`, "medium"},
		{`"reasoning_effort":{"effort":"max"},`, "medium"},
		{"", "medium"},
		{`"reasoning_effort":"low","reasoning":{"effort":"high"},"thinking":{"budget_tokens":99999},"enable_thinking":true,"extra_body":{"reasoning_effort":"max"},"provider_options":{"thinking":true},"stream_options":{"enable_thinking":true,"reasoning":{"effort":"high"}},`, "low"},
		{`"model":"other","Model":"other","Reasoning_Effort":"max","reasoning_effort":"low","reasoning_effort":"max",`, "medium"},
	} {
		body := `{` + tc.fields + `"model":"gpt-5.4","stream":true,"messages":[{"role":"user","content":"thinking"}],"tools":[]}`
		w := deviceRequest(h, 1, "POST", "", task, body)
		require.Equal(t, http.StatusOK, w.Code)
		require.JSONEq(t, `{"model":"gpt-5.4","stream":true,"stream_options":{"include_usage":true},"messages":[{"role":"user","content":"thinking"}],"tools":[],"reasoning_effort":"`+tc.want+`"}`, string(<-requests))
	}
}

func TestDeviceAgentRejectsUnsupportedEffort(t *testing.T) {
	for _, tc := range []struct {
		status int
		reply  string
	}{
		{400, `{"error":{"param":"reasoning_effort","code":"unsupported_parameter"}}`},
		{422, `{"error":{"message":"thinking is not supported"}}`},
	} {
		var calls atomic.Int32
		h, db := deviceFixture(t, func(w http.ResponseWriter, r *http.Request) {
			calls.Add(1)
			w.WriteHeader(tc.status)
			io.WriteString(w, tc.reply)
		})
		w := deviceRequest(h, 1, "POST", "", uuid.NewString(), deviceBody)
		require.Equal(t, int32(1), calls.Load())
		require.Equal(t, 422, w.Code)
		require.JSONEq(t, `{"code":"agent_reasoning_unsupported"}`, w.Body.String())
		var entries []models.AIQuotaEntry
		require.NoError(t, db.Find(&entries).Error)
		require.Len(t, entries, 1)
		require.Equal(t, "released", entries[0].Status)
	}
}

func TestDeviceAgentQuota(t *testing.T) {
	for _, exempt := range []bool{false, true} {
		t.Run(fmt.Sprintf("exempt=%v", exempt), func(t *testing.T) {
			h, db := deviceFixture(t, func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path != "/chat/completions" || r.Header.Get("Authorization") != "Bearer gateway" || r.Header.Get("X-Agent-Task-Id") != "" {
					t.Error("proxy headers or path")
				}
				w.Header().Set("Content-Type", "application/json")
				io.WriteString(w, deviceReply)
			})
			if exempt {
				h.cfg.AIQuotaExemptUserIDs = []uint{1}
			}
			ask := func(task string) *httptest.ResponseRecorder { return deviceRequest(h, 1, "POST", "", task, deviceBody) }
			quota := func() ai.DeviceConfig {
				w := deviceRequest(h, 1, "GET", "client_version=1.7.21", "", "")
				require.Equal(t, 200, w.Code)
				var d ai.DeviceConfig
				require.NoError(t, json.Unmarshal(w.Body.Bytes(), &d))
				return d
			}
			task := uuid.NewString()
			for i := 0; i < 12; i++ {
				require.Equal(t, deviceReply, ask(task).Body.String())
			}
			require.Contains(t, ask(task).Body.String(), "agent_task_limit")
			d := quota()
			require.Equal(t, exempt, d.Unlimited)
			if !exempt {
				require.Equal(t, 4, d.Remaining)
			}
			var records []models.AIUsageRecord
			require.NoError(t, db.Find(&records).Error)
			require.Len(t, records, 12)
			for _, u := range records {
				require.NotEqual(t, task, u.RunID)
				require.Equal(t, "device_agent", u.Purpose)
				require.NotEmpty(t, u.UserHash)
				require.Equal(t, 9, u.InputTokens)
				require.Equal(t, 3, u.OutputTokens)
				require.Empty(t, u.ErrorClass)
			}
			var hourly int64
			require.NoError(t, db.Model(&models.AIQuotaEntry{}).Where("status IN ?", []string{"reserved", "consumed"}).Count(&hourly).Error)
			require.Zero(t, hourly)
			for i := 0; i < 4; i++ {
				require.Equal(t, 200, ask(uuid.NewString()).Code)
			}
			sixth := ask(uuid.NewString())
			if exempt {
				require.Equal(t, 200, sixth.Code)
				return
			}
			require.Equal(t, 429, sixth.Code)
			require.Contains(t, sixth.Body.String(), "agent_daily_limit")
			require.Zero(t, quota().Remaining)
			require.NoError(t, db.Model(&models.AIQuotaEntry{}).Where("user_id = ?", 1).Update("created_at", d.ResetAt.Add(-24*time.Hour-time.Second).UTC()).Error)
			require.Equal(t, 5, quota().Remaining)
			require.Equal(t, 200, ask(uuid.NewString()).Code)
		})
	}
}

func TestDeviceAgentOutput(t *testing.T) {
	for _, tc := range []struct {
		status       int
		reply, class string
		left         int
	}{
		{503, `{"error":"unavailable"}`, "upstream_http_503", 5},
		{429, `{"error":"rate_limited"}`, "upstream_http_429", 5},
		{400, `{"error":"invalid reasoning_content"}`, "upstream_http_400", 5},
		{200, "data: {\"error\":{\"message\":\"private\"}}\n\n", "upstream_error", 5},
		{200, ": keepalive\n\ndata: [DONE]\n\n", "empty_response", 5},
		{200, "data: {\"choices\":[{\"delta\":{\"content\":\"x\"}}]}\n\n", "incomplete_stream", 4},
	} {
		t.Run(tc.class, func(t *testing.T) {
			h, db := deviceFixture(t, func(w http.ResponseWriter, r *http.Request) {
				if tc.status == 429 {
					w.Header().Set("Retry-After", "7")
				}
				w.WriteHeader(tc.status)
				io.WriteString(w, tc.reply)
			})
			w := deviceRequest(h, 1, "POST", "", uuid.NewString(), `{"model":"gpt-5.4","stream":true,"messages":[{"role":"user","content":"你好"}]}`)
			require.Equal(t, tc.status, w.Code)
			if tc.status == 429 {
				require.Equal(t, "7", w.Header().Get("Retry-After"))
			}
			require.Equal(t, tc.reply, w.Body.String())
			var u models.AIUsageRecord
			require.NoError(t, db.First(&u).Error)
			require.Equal(t, tc.class, u.ErrorClass)
			d, err := h.agent.Config(context.Background(), 1, "1.7.21", nil)
			require.NoError(t, err)
			require.Equal(t, tc.left, d.Remaining)
		})
	}
}

func TestDeviceAgentStream(t *testing.T) {
	const first = ": ping\r\n\r\ndata: {\"choices\":[{\"delta\":{\"content\":\"你"
	const last = "好\"}}]}\r\n\r\ndata: {\"choices\":[],\"usage\":{\"prompt_tokens\":11,\"completion_tokens\":4,\"prompt_tokens_details\":{\"cached_tokens\":2}}}\n\ndata: [DONE]\n\n"
	next := make(chan struct{})
	h, db := deviceFixture(t, func(w http.ResponseWriter, r *http.Request) {
		var request struct {
			Options map[string]bool `json:"stream_options"`
		}
		if json.NewDecoder(r.Body).Decode(&request) != nil || !request.Options["include_usage"] || !request.Options["other"] {
			t.Error("missing stream options")
		}
		w.Header().Set("Content-Type", "text/event-stream")
		io.WriteString(w, first)
		w.(http.Flusher).Flush()
		select {
		case <-next:
			io.WriteString(w, last)
		case <-time.After(5 * time.Second):
			t.Error("client did not receive first chunk")
		}
	})
	router := gin.New()
	router.POST("/", func(c *gin.Context) { c.Set("user_id", uint(1)); h.Completions(c) })
	proxy := httptest.NewServer(router)
	defer proxy.Close()
	req, err := http.NewRequest("POST", proxy.URL, strings.NewReader(`{"model":"gpt-5.4","stream":true,"messages":[{"role":"user","content":"你好"}],"stream_options":{"other":true,"include_usage":false}}`))
	require.NoError(t, err)
	req.Header.Set("X-Agent-Task-Id", uuid.NewString())
	resp, err := proxy.Client().Do(req)
	require.NoError(t, err)
	defer resp.Body.Close()
	part := make([]byte, len(first))
	_, err = io.ReadFull(resp.Body, part)
	require.NoError(t, err)
	require.Equal(t, first, string(part))
	close(next)
	rest, err := io.ReadAll(resp.Body)
	require.NoError(t, err)
	require.Equal(t, last, string(rest))
	var usage models.AIUsageRecord
	require.NoError(t, db.First(&usage).Error)
	require.Equal(t, 11, usage.InputTokens)
	require.Equal(t, 4, usage.OutputTokens)
	require.Equal(t, 2, usage.CacheHitTokens)
	require.Empty(t, usage.ErrorClass)
}

func TestDeviceAgentDisconnectBeforeOutput(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	h, db := deviceFixture(t, func(w http.ResponseWriter, r *http.Request) {
		io.Copy(io.Discard, r.Body)
		cancel()
		select {
		case <-r.Context().Done():
		case <-time.After(5 * time.Second):
			t.Error("proxy did not cancel upstream")
		}
	})
	c, _ := gin.CreateTestContext(httptest.NewRecorder())
	c.Set("user_id", uint(1))
	c.Request = httptest.NewRequestWithContext(ctx, "POST", "/", strings.NewReader(deviceBody))
	c.Request.Header.Set("X-Agent-Task-Id", uuid.NewString())
	h.Completions(c)
	var usage models.AIUsageRecord
	require.NoError(t, db.First(&usage).Error)
	require.Equal(t, "client_cancelled", usage.ErrorClass)
	var entry models.AIQuotaEntry
	require.NoError(t, db.First(&entry).Error)
	require.Equal(t, "released", entry.Status)
	require.NotNil(t, entry.ReleasedAt)
}
