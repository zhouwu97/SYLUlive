package main

import (
	"context"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"

	"shenliyuan/internal/ai"
	"shenliyuan/internal/ai/mcpclient"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/models"
)

type externalMCPHealthReader interface {
	Healthy() bool
	HealthStatus() mcpclient.ExternalMCPHealthStatus
}

type externalMCPHealthResponse struct {
	Configured      bool   `json:"configured"`
	Healthy         bool   `json:"healthy"`
	ContractVersion string `json:"contract_version,omitempty"`
	Mode            string `json:"mode,omitempty"`
	AvailableTools  int    `json:"available_tools"`
}

func externalMCPHealthPayload(configured bool, client externalMCPHealthReader, registry *ai.ToolRegistry) externalMCPHealthResponse {
	result := externalMCPHealthResponse{Configured: configured}
	if !configured || client == nil || !client.Healthy() {
		return result
	}
	status := client.HealthStatus()
	if !status.Healthy {
		return result
	}
	result.Healthy = true
	result.ContractVersion = status.ContractVersion
	result.Mode = status.Mode
	for _, name := range []string{
		"hy3_decision.explain_competition_candidates",
		"hy3_decision.compare_competitions",
		"hy3_decision.analyze_academic",
		"hy3_decision.plan_student_week",
	} {
		if registry.HasTool(name) {
			result.AvailableTools++
		}
	}
	return result
}

const examPaperStorageJobAttemptTimeout = 15 * time.Second

func (api routes) registerHealth(runtime aiServices) {
	r, db, cfg := api.engine, api.db, api.cfg

	// 健康检查接口
	r.GET("/health", func(c *gin.Context) {
		sqlDB, err := db.DB()
		if err != nil {
			c.JSON(http.StatusServiceUnavailable, gin.H{
				"status": "error",
			})
			return
		}

		ctx, cancel := context.WithTimeout(
			c.Request.Context(),
			2*time.Second,
		)
		defer cancel()

		if err := sqlDB.PingContext(ctx); err != nil {
			c.JSON(http.StatusServiceUnavailable, gin.H{
				"status": "error",
			})
			return
		}

		ragHealth := "disabled"
		if cfg.AIPolicyRAGEnabled {
			ragHealth = "unavailable"
			if runtime.rag != nil {
				ragCtx, ragCancel := context.WithTimeout(c.Request.Context(), 800*time.Millisecond)
				if err := runtime.rag.Health(ragCtx); err == nil {
					ragHealth = "ok"
				}
				ragCancel()
			}
		}
		securityEventSchemaReady := db.Migrator().HasTable(&models.SecurityEvent{})
		securityBlockSchemaReady := db.Migrator().HasTable(&models.SecurityBlock{})
		// 安全摘要只走 handlers.SecurityPublicHealthPayload：与安全中心总览共用同一份层状态判定，
		// 不再在这里就地拼「表在不在」——那正是 A11 里看板降级、探针仍然绿色的原因。
		// 部署配置（反代网段、归因生效时间）属于受保护的管理接口，不在公共探针上输出。
		healthStatus, healthHTTPStatus, securityHealth := handlers.
			SecurityPublicHealthPayload(api.security.events, cfg.SecurityBlockEnabled, securityEventSchemaReady, securityBlockSchemaReady)
		c.JSON(healthHTTPStatus, gin.H{
			"status":      healthStatus,
			"git_sha":     GitSHA,
			"build_time":  BuildTime,
			"api_version": APIVersion,
			"capabilities": gin.H{
				"teacher_governance_v1":  true,
				"device_bridge_v1":       !cfg.SchoolDeviceCapabilityCut,
				"managed_bot_v1":         cfg.IntegrationsEnabled,
				"managed_bot_runtime_v1": cfg.IntegrationsEnabled,
			},
			"security": gin.H(securityHealth),
			"ai": gin.H{
				"enabled":         cfg.AIEnabled,
				"runtime_enabled": runtime.runtime != nil,
				"external_mcp":    externalMCPHealthPayload(cfg.AIExternalMCPEnabled, runtime.external, runtime.tools),
				"policy_rag": gin.H{
					"enabled": cfg.AIPolicyRAGEnabled, "langchain_enabled": cfg.AILangChainRAGEnabled,
					"langchain_rollout_percent": cfg.AILangChainRAGRolloutPercent,
					"legacy_go_enabled":         cfg.AILegacyRAGEnabled,
					"status":                    ragHealth,
				},
			},
		})
	})

	// 公开版本与能力接口（无需登录），供 App 启动与治理入口预检
	versionHandler := func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{
			"status":      "ok",
			"git_sha":     GitSHA,
			"build_time":  BuildTime,
			"api_version": APIVersion,
			"capabilities": gin.H{
				"teacher_governance_v1":  true,
				"device_bridge_v1":       !cfg.SchoolDeviceCapabilityCut,
				"managed_bot_v1":         cfg.IntegrationsEnabled,
				"managed_bot_runtime_v1": cfg.IntegrationsEnabled,
			},
		})
	}
	r.GET("/version", versionHandler)
}
