package ai

import (
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"text/template"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"shenliyuan/internal/config"
	"shenliyuan/internal/models"
)

//go:embed agentconfig/default.json
var deviceConfigJSON []byte

const MaxDeviceReasoningEffort = "medium"

// DeviceSkill 是模型按需加载的做法说明，只作指引，不改变工具权限。
type DeviceSkill struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Description string `json:"description"`
	Body        string `json:"body"`
}

type DeviceConfig struct {
	MinVersion         string            `json:"min_client_version"`
	SystemPrompt       string            `json:"system_prompt"`
	Model              string            `json:"model"`
	MaxReasoningEffort string            `json:"max_reasoning_effort"`
	FileOverview       bool              `json:"file_overview,omitempty"`
	Calculate          bool              `json:"calculate,omitempty"`
	Tools              map[string]string `json:"tools"`
	Skills             []DeviceSkill     `json:"skills"`
	Budget             struct {
		TimeoutSeconds   int `json:"timeout_seconds"`
		MaxRounds        int `json:"max_rounds"`
		MaxToolsPerRound int `json:"max_tools_per_round"`
		MaxCalls         int `json:"max_calls"`
		ContextTokens    int `json:"context_tokens,omitempty"`
	} `json:"budget"`
	Remaining int       `json:"remaining"`
	Unlimited bool      `json:"unlimited"`
	ResetAt   time.Time `json:"reset_at"`
}

type DeviceAgent struct {
	db       *gorm.DB
	cfg      *config.Config
	defaults DeviceConfig
	prompts  *template.Template
	client   *http.Client
}

func NewDeviceAgent(db *gorm.DB, cfg *config.Config, examImportReady bool) *DeviceAgent {
	var embedded struct {
		DeviceConfig
		Enabled []string `json:"enabled_tools"`
	}
	if err := json.Unmarshal(deviceConfigJSON, &embedded); err != nil {
		panic(err)
	}
	d := embedded.DeviceConfig
	d.Tools = make(map[string]string)
	for _, name := range embedded.Enabled {
		d.Tools[name] = embedded.Tools[name]
	}
	if !examImportReady {
		delete(d.Tools, "propose_exam_import")
	}
	if !cfg.CampusCatsEnabled {
		delete(d.Tools, "search_campus_cats")
	}
	prompts := template.New("prompts")
	for name, description := range d.Tools {
		if strings.Contains(description, "{{") {
			template.Must(prompts.New(name).Parse(description))
		}
	}
	for _, skill := range d.Skills {
		template.Must(prompts.New(skill.ID).Parse(skill.Body))
	}
	d.Model = cfg.AIChatModel
	d.MaxReasoningEffort = MaxDeviceReasoningEffort
	d.FileOverview = true
	d.Calculate = true
	d.Budget.MaxCalls = cfg.AIAgentTaskMaxCalls
	d.Budget.MaxRounds = min(d.Budget.MaxRounds, d.Budget.MaxCalls)
	return &DeviceAgent{db: db, cfg: cfg, defaults: d, prompts: prompts, client: &http.Client{
		Transport:     &http.Transport{DialContext: (&net.Dialer{Timeout: 15 * time.Second}).DialContext, TLSHandshakeTimeout: 15 * time.Second},
		Timeout:       180 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}
}

var (
	ErrDeviceVersion = errors.New("agent_version_required")
	ErrDeviceDaily   = errors.New("agent_daily_limit")
	ErrDeviceCalls   = errors.New("agent_task_limit")
)

func supportsDeviceVersion(version, minimum string) bool {
	version, _, _ = strings.Cut(version, "+")
	parts := strings.Split(version, ".")
	if len(parts) != 3 {
		return false
	}
	var actual, required [3]int
	for i, v := range strings.Split(minimum, ".") {
		n, err := strconv.Atoi(parts[i])
		if err != nil || n < 0 {
			return false
		}
		actual[i] = n
		required[i], _ = strconv.Atoi(v)
	}
	return slices.Compare(actual[:], required[:]) >= 0
}

// 每次调用一行以关联计量。独立状态让旧版本的滚动窗口也忽略端侧调用。
const deviceReserved = "device_reserved"
const deviceConsumed = "device_consumed"

type deviceQuota struct {
	QuotaStatus
	Calls  int
	Active int
}

func (a *DeviceAgent) quota(db *gorm.DB, userID uint, task string, now time.Time) (deviceQuota, error) {
	local := now.In(time.FixedZone("Asia/Shanghai", 8*3600))
	start := time.Date(local.Year(), local.Month(), local.Day(), 0, 0, 0, 0, local.Location())
	reset := start.Add(24 * time.Hour)
	var counts struct{ Used, Calls, Active int }
	// 已释放的调用计入单任务上限，同一任务仍有在途或成功调用时保留日额度。
	err := db.Model(&models.AIQuotaEntry{}).Where("user_id = ? AND created_at >= ? AND created_at < ? AND device_task_id IS NOT NULL", userID, start.UTC(), reset.UTC()).
		Select(`COUNT(DISTINCT CASE WHEN status <> 'released' THEN device_task_id END) AS used,
 COUNT(CASE WHEN device_task_id = ? THEN 1 END) AS calls,
 COUNT(CASE WHEN device_task_id = ? AND status <> 'released' THEN 1 END) AS active`, task, task).Scan(&counts).Error
	limit := a.cfg.AIAgentDailyTaskLimit
	q := QuotaStatus{Limit: limit, Remaining: max(0, limit-counts.Used), ResetAt: &reset, Unlimited: slices.Contains(a.cfg.AIQuotaExemptUserIDs, userID)}
	if q.Unlimited {
		q.Remaining = -1
	}
	return deviceQuota{q, counts.Calls, counts.Active}, err
}

func (a *DeviceAgent) Config(ctx context.Context, userID uint, version string, tools []string) (DeviceConfig, error) {
	d := a.defaults
	if !supportsDeviceVersion(version, d.MinVersion) {
		return DeviceConfig{}, ErrDeviceVersion
	}
	d.Tools = make(map[string]string)
	for _, name := range tools {
		if description, ok := a.defaults.Tools[name]; ok {
			d.Tools[name] = description
		}
	}
	// 旧版工具名相同但不支持参数，说明与技能只引用本次协商的能力。
	for name := range d.Tools {
		if prompt := a.prompts.Lookup(name); prompt != nil {
			var text strings.Builder
			if err := prompt.Execute(&text, d.Tools); err != nil {
				return DeviceConfig{}, err
			}
			d.Tools[name] = text.String()
		}
	}
	d.Skills = make([]DeviceSkill, 0, len(a.defaults.Skills))
	for _, skill := range a.defaults.Skills {
		var body strings.Builder
		if err := a.prompts.ExecuteTemplate(&body, skill.ID, d.Tools); err != nil {
			return DeviceConfig{}, err
		}
		if body.Len() > 0 {
			skill.Body = body.String()
			d.Skills = append(d.Skills, skill)
		}
	}
	q, err := a.quota(a.db.WithContext(ctx), userID, "", time.Now())
	d.Remaining, d.ResetAt, d.Unlimited = q.Remaining, *q.ResetAt, q.Unlimited
	return d, err
}

func (a *DeviceAgent) Reserve(ctx context.Context, userID uint, task string) (models.AIUsageRecord, error) {
	usage := models.AIUsageRecord{RunID: uuid.NewString(), UserHash: hashUserID(a.cfg.JWTSecret, userID), Model: a.cfg.AIChatModel, Provider: "openai-compatible", Purpose: "device_agent"}
	err := a.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		if err := lockQuotaUser(tx, userID); err != nil {
			return err
		}
		now := time.Now().UTC()
		q, err := a.quota(tx, userID, task, now)
		if err != nil {
			return err
		}
		if q.Calls >= a.cfg.AIAgentTaskMaxCalls {
			return ErrDeviceCalls
		}
		if q.Active == 0 && q.Remaining == 0 {
			return ErrDeviceDaily
		}
		return tx.Create(&models.AIQuotaEntry{DeviceTaskID: &task, UserID: userID, RunID: usage.RunID, Status: deviceReserved, CreatedAt: now}).Error
	})
	return usage, err
}

// 客户端断开也须记录已发出的调用，并结算占位。
func (a *DeviceAgent) Finish(usage *models.AIUsageRecord, output bool) error {
	return a.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Create(usage).Error; err != nil {
			return err
		}
		if output {
			return settleQuota(tx, usage.RunID, deviceReserved, deviceConsumed, nil)
		}
		now := time.Now()
		return settleQuota(tx, usage.RunID, deviceReserved, "released", &now)
	})
}
