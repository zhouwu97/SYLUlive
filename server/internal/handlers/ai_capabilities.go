package handlers

import (
	"net/http"

	"github.com/gin-gonic/gin"

	"shenliyuan/internal/ai"
)

const (
	aiHourlyLimit     = 3
	aiWindowSeconds   = 60 * 60
	aiMaxMessageChars = 500

	AIToolHy3CompetitionExplain = "hy3_competition_explain"
	AIToolHy3CompetitionCompare = "hy3_competition_compare"
	AIToolHy3AcademicAnalysis   = "hy3_academic_analysis"
	AIToolHy3WeekPlan           = "hy3_week_plan"
	AIToolAcademicAnalysis      = "academic_analysis"
)

// AICapabilitiesHandler 返回当前账号可见的 AI 能力。
// 服务配置、账号资料授权与执行端实时状态分别读取。
type AICapabilitiesHandler struct {
	competitionExplanationConfigured bool
	integrationsEnabled              bool
	scheduleImportReady              bool
	deviceAgentEnabled               bool
	enabled                          bool
	runtime                          *ai.Runtime
	policyRAGEnabled                 bool
	hourlyLimit                      int
	maxMessageChars                  int
	quotaExemptUserIDs               map[uint]struct{}
	externalMCPConfigured            bool
	externalMCPHealth                externalMCPHealthReader
	toolRegistry                     *ai.ToolRegistry
	capabilityRegistry               *ai.AgentCapabilityRegistry
}

type externalMCPHealthReader interface {
	Healthy() bool
}

type AICapabilitiesOptions struct {
	CompetitionExplanationConfigured bool
	IntegrationsEnabled              bool
	ScheduleImportReady              bool
	DeviceAgentEnabled               bool
	Runtime                          *ai.Runtime
	PolicyRAGEnabled                 bool
	HourlyLimit                      int
	MaxMessageChars                  int
	QuotaExemptUserIDs               []uint
	ExternalMCPConfigured            bool
	ExternalMCPHealth                externalMCPHealthReader
	ToolRegistry                     *ai.ToolRegistry
	CapabilityRegistry               *ai.AgentCapabilityRegistry
}

func NewAICapabilitiesHandler(enabled bool, options ...AICapabilitiesOptions) *AICapabilitiesHandler {
	handler := &AICapabilitiesHandler{
		enabled:         enabled,
		hourlyLimit:     aiHourlyLimit,
		maxMessageChars: aiMaxMessageChars,
	}
	if len(options) > 0 {
		handler.competitionExplanationConfigured = options[0].CompetitionExplanationConfigured
		handler.integrationsEnabled = options[0].IntegrationsEnabled
		handler.scheduleImportReady = options[0].ScheduleImportReady
		handler.deviceAgentEnabled = options[0].DeviceAgentEnabled
		handler.runtime = options[0].Runtime
		handler.policyRAGEnabled = options[0].PolicyRAGEnabled
		if options[0].HourlyLimit > 0 {
			handler.hourlyLimit = options[0].HourlyLimit
		}
		if options[0].MaxMessageChars > 0 {
			handler.maxMessageChars = options[0].MaxMessageChars
		}
		handler.quotaExemptUserIDs = make(map[uint]struct{}, len(options[0].QuotaExemptUserIDs))
		for _, userID := range options[0].QuotaExemptUserIDs {
			if userID != 0 {
				handler.quotaExemptUserIDs[userID] = struct{}{}
			}
		}
		handler.externalMCPConfigured = options[0].ExternalMCPConfigured
		handler.externalMCPHealth = options[0].ExternalMCPHealth
		handler.toolRegistry = options[0].ToolRegistry
		handler.capabilityRegistry = options[0].CapabilityRegistry
	}
	return handler
}

// Get 处理 GET /api/ai/capabilities。
// 所有通过认证的账号共享相同访问能力，配额与预算仍按账号独立计算。
func (h *AICapabilitiesHandler) Get(c *gin.Context) {
	numericUserID := c.GetUint("user_id")
	accessAllowed := h.enabled
	remaining := h.hourlyLimit
	unlimited := false
	var resetAt interface{}
	if h.runtime != nil && accessAllowed {
		if quota, err := h.runtime.Quota(c.Request.Context(), numericUserID); err == nil {
			remaining = quota.Remaining
			resetAt = quota.ResetAt
			unlimited = quota.Unlimited
		}
	}
	chatEnabled := accessAllowed && h.runtime != nil && h.policyRAGEnabled
	phase := "p0"
	if h.runtime != nil {
		phase = "p1"
	}
	if h.policyRAGEnabled {
		phase = "p2"
	}
	externalMCPAvailable := accessAllowed && h.externalMCPConfigured &&
		h.externalMCPHealth != nil && h.externalMCPHealth.Healthy()
	hasExternalTool := func(name string) bool {
		return externalMCPAvailable && h.toolRegistry != nil && h.toolRegistry.HasTool(name)
	}
	academicAnalysisAvailable := accessAllowed && h.toolRegistry != nil && h.toolRegistry.HasTool("academic.get_risk_analysis")

	capabilities := []ai.AgentCapability{}
	if h.capabilityRegistry != nil {
		capabilities = h.capabilityRegistry.Public()
		if !accessAllowed {
			for index := range capabilities {
				capabilities[index].Available = false
			}
		}
	}
	c.JSON(http.StatusOK, gin.H{
		"enabled":             h.enabled,
		"permission_overview": "/api/ai/permissions/overview",
		"services":            h.serviceStates(),
		"access_allowed":      accessAllowed,
		"internal_test_only":  false, // 保留旧客户端协议字段，访问限制已永久停用。
		"phase":               phase,
		"chat_enabled":        chatEnabled,
		"features": gin.H{
			"policy_rag":                accessAllowed && h.policyRAGEnabled,
			"schedule_windows":          false,
			AIToolHy3CompetitionExplain: hasExternalTool("hy3_decision.explain_competition_candidates"),
			AIToolHy3CompetitionCompare: hasExternalTool("hy3_decision.compare_competitions"),
			// 学业分析已统一走内置 academic.get_risk_analysis，不再向客户端宣称 Hy3 能力。
			AIToolHy3AcademicAnalysis: false,
			AIToolHy3WeekPlan:         hasExternalTool("hy3_decision.plan_student_week"),
			AIToolAcademicAnalysis:    academicAnalysisAvailable,
		},
		"quota": gin.H{
			"limit":          h.hourlyLimit,
			"remaining":      remaining,
			"window_seconds": aiWindowSeconds,
			"reset_at":       resetAt,
			"unlimited":      unlimited,
		},
		"max_message_chars": h.maxMessageChars,
		"capabilities":      capabilities,
	})
}

func (h *AICapabilitiesHandler) serviceStates() []gin.H {
	return []gin.H{
		{"id": "astrbot", "title": "QQ 本人查询与社区机器人", "enabled": h.integrationsEnabled, "detail": "本人签到、已同步成绩和二课按连接授权。暂停只停止机器人的后台任务。断开连接会撤销该连接的全部权限。食堂等匿名公开查询另由 QQ 执行端控制。"},
		{"id": "schedule_import", "title": "课表通知识别", "enabled": h.scheduleImportReady, "detail": "在 App 课表中主动提交所选图片或文字；确认预览后写入课表。"},
		{"id": "exam_import", "title": "考试安排识别", "enabled": h.scheduleImportReady, "detail": "在 App 考试日程中主动提交考试图片或文字；核对科目、日期、起止时间和地点后保存到本机。"},
		{"id": "competition_explanation", "title": "AI 竞赛匹配解释", "enabled": h.competitionExplanationConfigured && h.toolRegistry != nil && h.toolRegistry.HasTool("hy3_decision.explain_competition_candidates"), "detail": "外部模型解释与本人竞赛画像授权分别控制。当前 App 内测版本保留规则匹配。"},
		{"id": "device_agent", "title": "校园助手（App）", "enabled": h.deviceAgentEnabled, "detail": "校园页入口按账号开放，需绑定教务并使用支持的 App 版本。个人资料在助手内授权，日历等写入需本人确认。"},
		{"id": "campus_agent", "title": "校园 Agent（旧版）", "enabled": h.enabled && h.runtime != nil && h.policyRAGEnabled, "detail": "App 和 Web 已撤下旧版问答入口。下方偏好控制服务器对个人资料的使用。"},
	}
}
