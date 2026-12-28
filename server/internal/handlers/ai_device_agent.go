package handlers

import (
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"slices"
	"strings"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"

	"shenliyuan/internal/ai"
	"shenliyuan/internal/config"
	"shenliyuan/internal/models"
)

type DeviceAgentHandler struct {
	db    *gorm.DB
	cfg   *config.Config
	agent *ai.DeviceAgent
}

func NewDeviceAgentHandler(db *gorm.DB, cfg *config.Config, examImportReady bool) *DeviceAgentHandler {
	return &DeviceAgentHandler{db, cfg, ai.NewDeviceAgent(db, cfg, examImportReady)}
}

func (h *DeviceAgentHandler) admit(c *gin.Context) bool {
	id := c.GetUint("user_id")
	switch {
	case id == 0:
		c.JSON(http.StatusUnauthorized, gin.H{"code": "login_required"})
	case !h.cfg.AIAgentDeviceEnabled:
		c.JSON(http.StatusForbidden, gin.H{"code": "agent_disabled"})
	case len(h.cfg.AIAgentDeviceUserIDs) > 0 && !slices.Contains(h.cfg.AIAgentDeviceUserIDs, id):
		c.JSON(http.StatusForbidden, gin.H{"code": "agent_not_allowed"})
	default:
		bound, err := models.HasAcademicConfig(h.db.WithContext(c.Request.Context()), id)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": "agent_user_unavailable"})
		} else if !bound {
			c.JSON(http.StatusForbidden, gin.H{"code": "agent_edu_required"})
		} else {
			return true
		}
	}
	return false
}

func (h *DeviceAgentHandler) Config(c *gin.Context) {
	if !h.admit(c) {
		return
	}
	var tools []string
	for _, names := range c.QueryArray("tools") {
		tools = append(tools, strings.Split(names, ",")...)
	}
	result, err := h.agent.Config(c.Request.Context(), c.GetUint("user_id"), c.Query("client_version"), tools)
	switch {
	case err == ai.ErrDeviceVersion:
		c.JSON(http.StatusForbidden, gin.H{"code": err.Error()})
	case err != nil:
		c.JSON(http.StatusInternalServerError, gin.H{"code": "agent_quota_unavailable"})
	default:
		c.Header("Cache-Control", "private, no-store")
		c.JSON(http.StatusOK, result)
	}
}

func (h *DeviceAgentHandler) Policies(c *gin.Context) {
	if !h.admit(c) {
		return
	}
	query := strings.TrimSpace(c.Query("query"))
	if query == "" || utf8.RuneCountInString(query) > 500 {
		c.JSON(http.StatusBadRequest, gin.H{"code": "agent_invalid_request"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"items": ai.SearchPolicies(query)})
}

func (h *DeviceAgentHandler) Completions(c *gin.Context) {
	if !h.admit(c) {
		return
	}
	body, err := io.ReadAll(http.MaxBytesReader(c.Writer, c.Request.Body, 8<<20))
	var limit *http.MaxBytesError
	if errors.As(err, &limit) {
		c.JSON(http.StatusRequestEntityTooLarge, gin.H{"code": "agent_body_too_large"})
		return
	}
	var fields map[string]json.RawMessage
	var model string
	var stream bool
	if err != nil || json.Unmarshal(body, &fields) != nil || fields == nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": "agent_invalid_request"})
		return
	}
	if json.Unmarshal(fields["model"], &model) != nil || model != h.cfg.AIChatModel {
		c.JSON(http.StatusBadRequest, gin.H{"code": "agent_model_not_allowed"})
		return
	}
	if value, ok := fields["stream"]; (ok && json.Unmarshal(value, &stream) != nil) || !h.agent.ValidRequest(fields) {
		c.JSON(http.StatusBadRequest, gin.H{"code": "agent_invalid_request"})
		return
	}
	// 仅转发端侧协议字段。中转站会展开供应商参数，不能靠删除已知的思考字段限制强度。
	upstream := map[string]any{"model": model, "stream": stream}
	for _, key := range []string{"messages", "tools", "tool_choice", "temperature", "max_tokens", "max_completion_tokens"} {
		if value, ok := fields[key]; ok {
			upstream[key] = value
		}
	}
	var effort string
	if json.Unmarshal(fields["reasoning_effort"], &effort) != nil || effort != "low" {
		effort = ai.MaxDeviceReasoningEffort
	}
	upstream["reasoning_effort"] = effort
	if stream {
		options := make(map[string]json.RawMessage)
		if raw, ok := fields["stream_options"]; ok && string(raw) != "null" && json.Unmarshal(raw, &options) != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": "agent_invalid_request"})
			return
		}
		flags := map[string]bool{"include_usage": true}
		for _, key := range []string{"include_obfuscation", "other"} {
			if v := string(options[key]); v == "true" || v == "false" {
				flags[key] = v == "true"
			}
		}
		upstream["stream_options"] = flags
	}
	body, _ = json.Marshal(upstream)
	task, err := uuid.Parse(c.GetHeader("X-Agent-Task-Id"))
	if err != nil || task == uuid.Nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": "agent_invalid_task_id"})
		return
	}
	ctx := c.Request.Context()
	usage, err := h.agent.Reserve(ctx, c.GetUint("user_id"), task.String())
	if err == ai.ErrDeviceDaily || err == ai.ErrDeviceCalls {
		c.JSON(http.StatusTooManyRequests, gin.H{"code": err.Error()})
		return
	}
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": "agent_quota_unavailable"})
		return
	}
	output := h.agent.Forward(ctx, c.Writer, body, stream, &usage)
	if err = h.agent.Finish(&usage, output); err != nil {
		log.Printf("device_agent settlement failed run_id=%s", usage.RunID)
	}
	if !c.Writer.Written() && ctx.Err() == nil {
		c.JSON(http.StatusBadGateway, gin.H{"code": "agent_upstream_failed"})
	}
}
