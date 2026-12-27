package main

import (
	"log"
	"net/http"

	"github.com/gin-gonic/gin"

	"shenliyuan/internal/ai"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

func (api routes) registerInternalMCP(runtime aiServices, competitionHandler *handlers.CompetitionHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	internalMCP := r.Group("/internal/mcp")
	internalMCP.Use(handlers.InternalMCPGrantOrScopedGrantMiddleware(cfg.SyluliveMCPGrant, runtime.grants))
	{
		internalMCP.POST("/competition/search", competitionHandler.InternalMCPCompetitionSearch)
		internalMCP.POST("/competition/details", competitionHandler.InternalMCPCompetitionDetails)
		internalMCP.POST("/competition/compare", competitionHandler.InternalMCPCompetitionCompare)
		internalMCP.POST("/competition/candidate-context", competitionHandler.InternalMCPCompetitionCandidateContext)
		internalMCP.POST("/competition/verify-records", competitionHandler.InternalMCPCompetitionVerifyRecords)
		internalMCPV5 := handlers.NewInternalMCPV5Handler(db)
		internalMCP.POST("/system/status", internalMCPV5.SystemStatus)
		internalMCP.POST("/policy/search", internalMCPV5.PolicySearch)
		internalMCP.POST("/policy/sources", internalMCPV5.PolicySources)
		internalMCP.POST("/academic/summary", internalMCPV5.AcademicSummary)
		internalMCP.POST("/schedule/free-windows", internalMCPV5.ScheduleFreeWindows)
		internalMCP.POST("/schedule/validate-plan", internalMCPV5.ScheduleValidatePlan)
	}
}

func (api routes) registerAI(runtime aiServices, school schoolServices, integrationHandler *handlers.IntegrationHandler, competitionHandler *handlers.CompetitionHandler, aiUserPermissionHandler *handlers.AIUserPermissionHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	adminAIHandler := handlers.NewAdminAIHandler(db)
	knowledgeHandler := handlers.NewAIKnowledgeHandler(db, runtime.rag)
	var scheduleImporter *ai.ScheduleImporter
	if cfg.AIScheduleImportEnabled {
		importer, err := ai.NewScheduleImporter(cfg.AIScheduleImportBaseURL, cfg.AIScheduleImportAPIKey, cfg.AIScheduleImportModel, &http.Client{
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		})
		if err != nil {
			log.Println("课表 AI 导入配置无效，请核对模型地址、密钥和模型名称")
		} else {
			scheduleImporter = importer
		}
	}
	aiCapabilitiesHandler := handlers.NewAICapabilitiesHandler(
		cfg.AIEnabled,
		handlers.AICapabilitiesOptions{
			CompetitionExplanationConfigured: cfg.CompetitionCandidateEngineV2Enabled && cfg.CompetitionAIExplanationEnabled,
			IntegrationsEnabled:              integrationHandler != nil,
			ScheduleImportReady:              scheduleImporter != nil,
			DeviceAgentEnabled:               cfg.AIAgentDeviceEnabled,
			Runtime:                          runtime.runtime,
			PolicyRAGEnabled:                 cfg.AIPolicyRAGEnabled && runtime.runtime != nil,
			HourlyLimit:                      cfg.AIHourlyMessageLimit,
			MaxMessageChars:                  cfg.AIMaxMessageChars,
			QuotaExemptUserIDs:               cfg.AIQuotaExemptUserIDs,
			ExternalMCPConfigured:            cfg.AIExternalMCPEnabled,
			ExternalMCPHealth:                runtime.external,
			ToolRegistry:                     runtime.tools,
			CapabilityRegistry:               runtime.capabilities,
		},
	)
	var aiRuntimeHandler *handlers.AIRuntimeHandler
	if runtime.runtime != nil {
		aiRuntimeHandler = handlers.NewAIRuntimeHandler(db, runtime.runtime)
	}

	knowledgeAdmin := r.Group("/api/admin/ai/knowledge")
	knowledgeAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		knowledgeAdmin.POST("/import", knowledgeHandler.Import)
		knowledgeAdmin.POST("/release", knowledgeHandler.ReleaseBatch)
		knowledgeAdmin.POST("/rollback", knowledgeHandler.RollbackBatch)
		knowledgeAdmin.GET("", knowledgeHandler.List)
		knowledgeAdmin.GET("/:id", knowledgeHandler.Read)
		knowledgeAdmin.POST("/:id/inspect", knowledgeHandler.Inspect)
		knowledgeAdmin.POST("/:id/reindex", knowledgeHandler.Reindex)
		// 高权限动作在 Handler 内再次校验 super_admin，不能只依赖路由组。
		knowledgeAdmin.POST("/:id/publish", knowledgeHandler.Publish)
		knowledgeAdmin.POST("/:id/revoke", knowledgeHandler.Revoke)
		knowledgeAdmin.POST("/:id/supersede", knowledgeHandler.Supersede)
	}

	adminAI := r.Group("/api/admin/ai")
	adminAI.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	adminAI.GET("/metrics", adminAIHandler.GetMetrics)
	adminAI.GET("/gray-dashboard", adminAIHandler.GetGrayDashboard)
	adminAI.GET("/regression-candidates", adminAIHandler.ListRegressionCandidates)
	adminAI.POST("/regression-candidates/:run_id/review", func(c *gin.Context) {
		if runtime.runtime == nil {
			c.JSON(http.StatusServiceUnavailable, gin.H{"code": "ai_runtime_unavailable"})
			return
		}
		c.Set("ai_runtime", runtime.runtime)
		adminAIHandler.ReviewRegressionCandidate(c)
	})

	// 能力探测保持可达，客户端据此读取统一的服务状态与账号配额。

	aiRoutes := r.Group("/api/ai", middleware.AuthMiddleware(db, cfg.JWTSecret))
	device := handlers.NewDeviceAgentHandler(db, cfg, scheduleImporter != nil)
	aiRoutes.GET("/agent/config", device.Config)
	aiRoutes.GET("/agent/policies", device.Policies)
	aiRoutes.POST("/agent/completions", device.Completions)
	aiCapabilities := aiRoutes.Group("", api.idempotency())
	{
		aiCapabilities.GET("/capabilities", aiCapabilitiesHandler.Get)
		aiCapabilities.GET("/permissions/overview", aiUserPermissionHandler.Overview(aiCapabilitiesHandler, competitionHandler))
		aiCapabilities.POST("/schedule-import", middleware.ScheduleImportRateLimit(), handlers.NewScheduleImportHandler(scheduleImporter))
		aiCapabilities.POST("/exam-import", middleware.ExamImportRateLimit(), handlers.NewExamImportHandler(scheduleImporter))
		aiCapabilities.GET("/tools/competition-capability-profile", competitionHandler.GetAICompetitionCapabilityProfile)
		aiRoutes.POST("/action-drafts/competition-plan", competitionHandler.CreateCompetitionPlanActionDraft)
		aiRoutes.POST("/action-drafts/calendar-event", school.calendar.CreateCalendarEventDraft)
		aiRoutes.POST("/action-drafts/calendar-reminder", school.calendar.CreateCalendarReminderDraft)
	}
	if aiRuntimeHandler != nil {
		aiProtected := r.Group("/api/ai")
		aiProtected.Use(
			middleware.AuthMiddleware(db, cfg.JWTSecret),
			middleware.AIAccessMiddleware(cfg.AIEnabled),
			api.idempotency(),
		)
		{
			aiProtected.DELETE("/observability", aiRuntimeHandler.DeleteUserObservability)
			aiProtected.POST("/runs", aiRuntimeHandler.CreateRun)
			aiProtected.POST("/local-analysis", aiRuntimeHandler.LocalAnalysis)
			aiProtected.GET("/local-analysis/settings", aiRuntimeHandler.LocalAnalysisSettings)
			aiProtected.GET("/runs/:id", aiRuntimeHandler.GetRun)
			aiProtected.GET("/runs/:id/metrics", aiRuntimeHandler.GetRunMetrics)
			aiProtected.DELETE("/runs/:id/observability", aiRuntimeHandler.DeleteRunObservability)
			aiProtected.GET("/runs/:id/sources", aiRuntimeHandler.GetRunSources)
			aiProtected.GET("/runs/:id/events", aiRuntimeHandler.Events)
			aiProtected.GET("/sources/chunks/:chunk_id", aiRuntimeHandler.GetSourceChunk)
			aiProtected.POST("/runs/:id/consent", aiRuntimeHandler.SubmitRunConsent)
			aiProtected.POST("/runs/:id/feedback", aiRuntimeHandler.SubmitRunFeedback)
			aiProtected.POST("/runs/:id/cancel", aiRuntimeHandler.CancelRun)
			aiProtected.GET("/conversations", aiRuntimeHandler.ListConversations)
			aiProtected.POST("/conversations", aiRuntimeHandler.CreateConversation)
			aiProtected.GET("/conversations/:id", aiRuntimeHandler.GetConversation)
			aiProtected.DELETE("/conversations/:id", aiRuntimeHandler.DeleteConversation)
		}
	}
}
