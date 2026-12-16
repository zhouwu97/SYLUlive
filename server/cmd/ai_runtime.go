package main

import (
	"context"
	"log"
	"net/http"
	"strings"
	"time"

	"gorm.io/gorm"

	"shenliyuan/internal/ai"
	"shenliyuan/internal/ai/mcpclient"
	"shenliyuan/internal/config"
	"shenliyuan/internal/dto"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
)

type aiServices struct {
	runtime      *ai.Runtime
	rag          *ai.RAGClient
	external     *mcpclient.Client
	tools        *ai.ToolRegistry
	capabilities *ai.AgentCapabilityRegistry
	grants       *ai.ScopedGrantManager
}

func newAIServices(appCtx context.Context, db *gorm.DB, cfg *config.Config, school schoolServices, competitionHandler *handlers.CompetitionHandler) aiServices {
	var ragClient *ai.RAGClient
	var aiRuntime *ai.Runtime
	var externalMCPClient *mcpclient.Client
	var toolRegistry *ai.ToolRegistry
	var capabilityRegistry *ai.AgentCapabilityRegistry
	var unifiedMCPGateway *ai.MCPV5Gateway
	// Run Scoped Grant 由 Go Control Plane 创建，MCP 只通过 Authorization 接收 opaque token。
	scopedGrantManager := ai.NewScopedGrantManager(time.Now,
		ai.WithScopedGrantDB(db),
		ai.WithScopedGrantPermissionVersionReader(school.permissions),
	)
	if cfg.AIEnabled && cfg.AIPolicyRAGEnabled {
		if schemaErr := models.ValidateAIRuntimeSchema(db); schemaErr != nil {
			log.Fatalf("AI Runtime Schema 未就绪，请依次执行 AI SQL 迁移（含 20260727_ai_langchain_ingestion.sql 与 20260727_ai_langchain_retrieval.sql）: %v", schemaErr)
		}
		ragHTTPClient := &http.Client{Timeout: time.Duration(cfg.AIRequestTimeoutSeconds) * time.Second}
		var ragErr error
		ragClient, ragErr = ai.NewRAGClient(cfg.RAGServiceURL, cfg.RAGServiceToken, ragHTTPClient)
		if ragErr != nil {
			log.Fatalf("AI RAG 配置无效: %v", ragErr)
		}
		var provider ai.AIProvider
		var retriever ai.PolicyRetriever
		runtimeOptions := make([]ai.RuntimeOption, 0, 1)
		runtimeOptions = append(runtimeOptions, ai.WithScopedGrantManager(scopedGrantManager))
		providerName, modelName := cfg.AIProvider, cfg.AIChatModel
		if cfg.AILangChainRAGEnabled {
			providerName, modelName = "rag-rollout", "policy-rag"
			runtimeOptions = append(runtimeOptions, ai.WithLangChainRAG(ragClient))
		}
		if cfg.AILegacyRAGEnabled || cfg.AILangChainRAGEnabled {
			// 统一 Agent 路径也需要模型 Provider；Retriever 仅在确有政策召回依赖时启用。
			retriever = ai.NewHybridRetriever(db, ragClient, cfg.RAGEmbeddingModelVersion)
			if cfg.AIProvider == "mock" {
				provider = &ai.MockProvider{Response: ai.ChatResponse{Content: "当前是 Mock Provider 回答。", InputTokens: 1, OutputTokens: 1}}
			} else {
				providerHTTPClient := &http.Client{Timeout: time.Duration(cfg.AIRequestTimeoutSeconds) * time.Second}
				provider, ragErr = ai.NewOpenAICompatibleProvider(cfg.AIBaseURL, cfg.AIAPIKey, cfg.AIChatModel, cfg.AIReasoningEffort, providerHTTPClient,
					ai.WithOpenAICompatibleFallbackModel(cfg.AIFallbackChatModel))
				if ragErr != nil {
					log.Fatalf("AI Provider 初始化失败: %v", ragErr)
				}
			}
		}
		policyRetriever := ai.NewHybridRetriever(db, ragClient, cfg.RAGEmbeddingModelVersion)
		campusOptions := []ai.CampusMCPOption{
			ai.WithCampusPolicyRetriever(policyRetriever),
			ai.WithCampusPersonalDataPermissionReader(school.permissions),
		}
		if cfg.AICommunityReadEnabled {
			stickers := make([]ai.CommunitySticker, 0)
			for _, item := range handlers.ListBuiltinStickers() {
				stickers = append(stickers, ai.CommunitySticker{ID: item.ID, Label: item.Label})
			}
			campusOptions = append(campusOptions, ai.WithCampusCommunityReadTools(stickers))
		}
		tools := ai.NewCampusMCPTools(
			db, school.academic, school.personal,
			campusOptions...,
		)
		// Campus Agent 只允许创建待确认草稿，确认/执行仍走用户 Action Draft API。
		tools = append(tools, handlers.NewCampusCalendarActionProposalTool(school.calendar))
		if strings.TrimSpace(cfg.AIUnifiedMCPURL) != "" {
			var gatewayErr error
			unifiedMCPGateway, gatewayErr = ai.NewMCPV5Gateway(cfg.AIUnifiedMCPURL, &http.Client{Timeout: time.Duration(cfg.AIRequestTimeoutSeconds) * time.Second})
			if gatewayErr != nil {
				log.Printf("[AI_UNIFIED_MCP_CONFIGURATION_INVALID] %v", gatewayErr)
			} else {
				tools = append(tools, ai.NewMCPV5Tools(
					unifiedMCPGateway,
					scopedGrantManager,
					ai.WithMCPV5PersonalDataPermissionReader(school.permissions),
					ai.WithMCPV5PermissionDB(db),
				)...)
				log.Printf("Agent Contract v5 MCP Gateway 已配置 endpoint=%s", cfg.AIUnifiedMCPURL)
			}
		}
		if cfg.AIExternalMCPEnabled {
			var externalMCPErr error
			externalMCPClient, externalMCPErr = mcpclient.New(mcpclient.Config{
				Enabled:           true,
				Transport:         cfg.AIExternalMCPTransport,
				Command:           cfg.AIExternalMCPCommand,
				ToolTimeout:       time.Duration(cfg.AIExternalMCPToolTimeoutSeconds) * time.Second,
				MaxCallsPerRun:    cfg.AIExternalMCPMaxCallsPerRun,
				SSHHost:           cfg.AIExternalMCPSshHost,
				SSHPort:           cfg.AIExternalMCPSshPort,
				SSHUser:           cfg.AIExternalMCPSshUser,
				SSHKeyPath:        cfg.AIExternalMCPSshKeyPath,
				SSHKnownHostsPath: cfg.AIExternalMCPKnownHostsPath,
			}, nil)
			if externalMCPErr != nil {
				log.Printf("[AI_EXTERNAL_MCP_CONFIGURATION_INVALID] %v", externalMCPErr)
			} else {
				connectCtx, cancelConnect := context.WithTimeout(appCtx, time.Duration(cfg.AIExternalMCPToolTimeoutSeconds)*time.Second)
				externalMCPErr = externalMCPClient.Connect(connectCtx)
				cancelConnect()
				if externalMCPErr != nil {
					log.Printf("[AI_EXTERNAL_MCP_CONNECT_FAILED] code=%s", mcpclient.ErrorCode(externalMCPErr))
				} else {
					log.Printf("独立 Hy3 MCP 已完成 stdio 健康检查 transport=%s", cfg.AIExternalMCPTransport)
					listCtx, cancelList := context.WithTimeout(appCtx, time.Duration(cfg.AIExternalMCPToolTimeoutSeconds)*time.Second)
					definitions, listErr := externalMCPClient.ListTools(listCtx)
					cancelList()
					if listErr != nil {
						log.Printf("[AI_EXTERNAL_MCP_TOOL_LIST_FAILED] code=%s", mcpclient.ErrorCode(listErr))
					} else {
						hy3Tools := ai.NewValidatedHy3DecisionTools(
							db, school.academic, school.personal, externalMCPClient, definitions,
							ai.WithHy3DecisionPersonalDataPermissionReader(school.permissions),
							ai.WithHy3CompetitionExplanationEnabled(cfg.CompetitionAIExplanationEnabled),
							ai.WithHy3CompetitionCandidateBuilder(func(
								ctx context.Context,
								userID uint,
								eventIDs []uint,
							) ([]dto.CompetitionCandidateDTO, error) {
								result, err := services.NewCompetitionCandidateEngine(db).BuildCandidates(
									ctx,
									userID,
									services.CandidateFilter{
										Page: 1, PageSize: len(eventIDs), EventIDs: eventIDs,
									},
								)
								if err != nil {
									return nil, err
								}
								items := make([]dto.CompetitionCandidateDTO, 0, result.Total)
								for _, group := range result.Groups {
									items = append(items, group.Items...)
								}
								return items, nil
							}),
						)
						if len(hy3Tools) == 0 {
							log.Printf("[AI_EXTERNAL_MCP_NO_COMPATIBLE_TOOLS]")
						} else {
							tools = append(tools, hy3Tools...)
							for _, tool := range hy3Tools {
								if tool.Name() == "hy3_decision.explain_competition_candidates" {
									competitionHandler.SetCompetitionCandidateExplanationTool(tool)
								}
							}
						}
					}
				}
			}
		}
		var registryErr error
		toolRegistry, registryErr = ai.NewToolRegistry(db, tools...)
		if registryErr != nil {
			log.Fatalf("校园 MCP 工具注册失败: %v", registryErr)
		}
		capabilityRegistry = ai.NewAgentCapabilityRegistry(toolRegistry)
		runtimeOptions = append(runtimeOptions, ai.WithToolRegistry(toolRegistry))
		aiRuntime, ragErr = ai.NewRuntime(
			db, provider, retriever, ai.NewEventBroker(),
			ai.RuntimeConfig{
				ProviderName: providerName, Model: modelName,
				RequestTimeout:  time.Duration(cfg.AIRequestTimeoutSeconds) * time.Second,
				MaxOutputTokens: cfg.AILegacyMaxOutputTokens,
				MaxToolSteps:    cfg.AIMaxToolSteps,
				MaxMessageChars: cfg.AIMaxMessageChars, HourlyMessageLimit: cfg.AIHourlyMessageLimit,
				UnlimitedStudentIDs:            cfg.AIUnlimitedStudentIDs,
				QuotaExemptUserIDs:             cfg.AIQuotaExemptUserIDs,
				DefaultBudgetLimitMicroYuan:    cfg.AIUserBudgetLimitMicroYuan,
				ReservationMicroYuan:           cfg.AIReserveMicroYuan,
				InputPriceMicroYuanPerMillion:  cfg.AIInputPriceMicroYuanPerMillionTokens,
				OutputPriceMicroYuanPerMillion: cfg.AIOutputPriceMicroYuanPerMillionTokens,
				AuditHashSecret:                cfg.JWTSecret,
				LangChainRAGEnabled:            cfg.AILangChainRAGEnabled,
				LangChainRAGRolloutPercent:     cfg.AILangChainRAGRolloutPercent,
				LegacyRAGEnabled:               cfg.AILegacyRAGEnabled,
				UnifiedAgentEnabled:            cfg.AIAgentEnabled,
				FeatureFlagsConfigured:         true,
				ShadowTraceRetention:           time.Duration(cfg.AIShadowTraceRetentionDays) * 24 * time.Hour,
				FailureTraceRetention:          time.Duration(cfg.AIFailureTraceRetentionDays) * 24 * time.Hour,
				FeatureFlags: ai.AgentFeatureFlags{
					Enabled:             cfg.AIAgentEnabled,
					RolloutPercent:      cfg.AIAgentRolloutPercent,
					RolloutUserIDs:      cfg.AIAgentRolloutUserIDs,
					AppVersionAllowlist: cfg.AIAgentAppVersionAllowlist,
					CapabilityAllowlist: cfg.AIAgentCapabilityAllowlist,
					ModeAllowlist:       cfg.AIAgentModeAllowlist,
					ShadowEnabled:       cfg.AIAgentShadowEnabled,
					ShadowPercent:       cfg.AIAgentShadowPercent,
					ActionsEnabled:      cfg.AIAgentActionsEnabled,
					PersonalDataEnabled: cfg.AIAgentPersonalDataEnabled,
					DeepModeEnabled:     cfg.AIAgentDeepModeEnabled,
				},
			},
			runtimeOptions...,
		)
		if ragErr != nil {
			log.Fatalf("AI Runtime 初始化失败: %v", ragErr)
		}
		if !cfg.SchoolDeviceCapabilityCut {
			school.devices.SetRunResumer(aiRuntime)
		}
		school.edu.SetUserConsentRunResumer(aiRuntime)
	}

	return aiServices{
		runtime: aiRuntime, rag: ragClient, external: externalMCPClient, tools: toolRegistry,
		capabilities: capabilityRegistry, grants: scopedGrantManager,
	}
}

func (s aiServices) close() {
	if s.external != nil {
		if err := s.external.Close(); err != nil {
			log.Printf("[AI_EXTERNAL_MCP_CLOSE_FAILED] %v", err)
		}
	}
}
