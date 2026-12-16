package services

import (
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"shenliyuan/internal/models"
)

const BotRuntimeLease = 2 * time.Minute

// These optional worker settings are diagnostic only and cannot grant publication.
type BotPublicationControls struct {
	Comment bool `json:"comment"`
	Post    bool `json:"post"`
}

type BotPublicationCondition struct {
	Action  string `json:"action"`
	Reason  string `json:"reason"`
	Message string `json:"message"`
}

type BotRuntimeHeartbeat struct {
	PublicationControls *BotPublicationControls `json:"publication_controls,omitempty"`
	SessionID           string                  `json:"session_id"`
	Sequence            uint64                  `json:"sequence"`
	Revision            uint64                  `json:"revision"`
	State               string                  `json:"state"`
	ErrorCode           string                  `json:"error_code"`
	RoundID             string                  `json:"round_id"`
	ReadCount           int                     `json:"read_count"`
	NextRunInSeconds    int                     `json:"next_run_in_seconds"`
}

// Only operational metadata is retained; credentials and model/community text never enter this record.
type botRuntimeRecord struct {
	PublicationControls *BotPublicationControls `json:"publication_controls,omitempty"`
	BindingID           string                  `json:"binding_id"`
	BindingEpoch        uint                    `json:"binding_epoch"`
	SessionID           string                  `json:"session_id"`
	Sequence            uint64                  `json:"sequence"`
	Revision            uint64                  `json:"revision"`
	State               string                  `json:"state"`
	ErrorCode           string                  `json:"error_code,omitempty"`
	RoundID             string                  `json:"round_id,omitempty"`
	LastSeenAt          time.Time               `json:"last_seen_at"`
	LastReadAt          *time.Time              `json:"last_read_at,omitempty"`
	NextRunAt           *time.Time              `json:"next_run_at,omitempty"`
}

type BotRuntimeStatus struct {
	Publication []BotPublicationCondition `json:"publication,omitempty"`
	State       string                    `json:"state"`
	ErrorCode   string                    `json:"error_code,omitempty"`
	LastSeenAt  *time.Time                `json:"last_seen_at,omitempty"`
	LastReadAt  *time.Time                `json:"last_read_at,omitempty"`
	NextRunAt   *time.Time                `json:"next_run_at,omitempty"`
	LastAction  *BotRuntimeAction         `json:"last_action,omitempty"`
}

type BotRuntimeAction struct {
	Kind        string     `json:"kind"`
	PostID      *uint      `json:"post_id,omitempty"`
	ReplyID     *uint      `json:"reply_id,omitempty"`
	CompletedAt *time.Time `json:"completed_at"`
}

func parseBotRuntime(bot models.ManagedBot) botRuntimeRecord {
	var record botRuntimeRecord
	_ = json.Unmarshal([]byte(bot.RuntimeJSON), &record)
	return record
}

func (s *IntegrationActionService) RecordBotRuntime(ctx context.Context, expected models.IntegrationBinding, report BotRuntimeHeartbeat) error {
	states := map[string]bool{"idle": true, "waiting": true, "loading": true, "completed": true, "empty": true, "error": true, "paused": true, "disabled": true, "scope_required": true, "cooldown": true, "stopped": true}
	errorsAllowed := map[string]bool{"": true, "public_browse_failed": true, "network_unavailable": true, "service_unavailable": true, "provider_required": true, "authorization_required": true}
	if _, err := uuid.Parse(report.SessionID); err != nil || report.Sequence == 0 || report.Revision == 0 || !states[report.State] || !errorsAllowed[report.ErrorCode] || report.ReadCount < 0 || report.ReadCount > 5 || report.NextRunInSeconds < 0 || report.NextRunInSeconds > 86400 {
		return integrationError("invalid_bot_runtime", 422)
	}
	if report.RoundID != "" {
		if _, err := uuid.Parse(report.RoundID); err != nil {
			return integrationError("invalid_bot_runtime", 422)
		}
	}
	return s.Auth.ownerTx(ctx, expected.OwnerID, func(tx *gorm.DB, user models.User) error {
		var binding models.IntegrationBinding
		if err := tx.Clauses(clause.Locking{Strength: "NO KEY UPDATE"}).Where("id = ? AND owner_id = ?", expected.ID, user.ID).Take(&binding).Error; err != nil {
			return err
		}
		if binding.Epoch != expected.Epoch {
			return integrationError("authorization_changed", 403)
		}
		if err := s.Auth.bindingValid(tx, binding, user); err != nil {
			return err
		}
		if !IntegrationHasScope(binding, IntegrationReadScope) {
			return integrationError("insufficient_scope", 403)
		}
		var bot models.ManagedBot
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&bot, "owner_id = ?", binding.OwnerID).Error; err != nil {
			return err
		}
		if bot.Revision != report.Revision {
			return integrationError("bot_policy_changed", 409)
		}
		now := s.Auth.Now()
		previous := parseBotRuntime(bot)
		sameBinding := previous.BindingID == binding.ID && previous.BindingEpoch == binding.Epoch
		if sameBinding && previous.SessionID != "" && previous.SessionID != report.SessionID && previous.LastSeenAt.Add(BotRuntimeLease).After(now) {
			return integrationError("bot_runtime_busy", 409)
		}
		if sameBinding && previous.SessionID == report.SessionID && previous.Sequence >= report.Sequence {
			return integrationError("stale_bot_runtime", 409)
		}
		lastRead := previous.LastReadAt
		if report.RoundID != "" && report.RoundID != previous.RoundID && report.State == "completed" && report.ReadCount > 0 {
			lastRead = &now
		}
		next := now.Add(time.Duration(report.NextRunInSeconds) * time.Second)
		record := botRuntimeRecord{PublicationControls: report.PublicationControls, BindingID: binding.ID, BindingEpoch: binding.Epoch, SessionID: report.SessionID, Sequence: report.Sequence, Revision: report.Revision, State: report.State, ErrorCode: report.ErrorCode, RoundID: report.RoundID, LastSeenAt: now, LastReadAt: lastRead, NextRunAt: &next}
		if report.State == "stopped" {
			record.SessionID, record.NextRunAt = "", nil
		}
		raw, err := json.Marshal(record)
		if err != nil {
			return err
		}
		return tx.Model(&bot).Update("runtime_json", string(raw)).Error
	})
}

// This runs in the existing publication transaction, after owner/binding/source locks and before bot writes.
func (s *IntegrationActionService) checkBotRuntime(tx *gorm.DB, binding models.IntegrationBinding, p IntegrationProposal, now time.Time) error {
	var bot models.ManagedBot
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&bot, "owner_id = ?", binding.OwnerID).Error; err != nil {
		return err
	}
	// Legacy installations remain compatible until this bot has joined the runtime protocol.
	if bot.RuntimeJSON == "" && p.RuntimeSessionID == "" {
		return nil
	}
	current := parseBotRuntime(bot)
	if p.RuntimeSessionID == "" || p.RuntimeSessionID != current.SessionID || binding.ID != current.BindingID || binding.Epoch != current.BindingEpoch || !current.LastSeenAt.Add(BotRuntimeLease).After(now) || current.State != "loading" {
		return integrationError("bot_runtime_required", 409)
	}
	if p.BotRevision != bot.Revision || current.Revision != bot.Revision {
		return integrationError("bot_policy_changed", 409)
	}
	return nil
}

func (s *IntegrationActionService) BotRuntimeStatus(ctx context.Context, owner uint, features IntegrationFeatures) (BotRuntimeStatus, error) {
	status := BotRuntimeStatus{State: "not_created"}
	db := s.Auth.DB.WithContext(ctx)
	var bot models.ManagedBot
	if err := db.First(&bot, "owner_id = ?", owner).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return status, nil
		}
		return status, err
	}
	record := parseBotRuntime(bot)
	status.LastReadAt = record.LastReadAt
	var latest BotRuntimeAction
	posts := db.Unscoped().Model(&models.Post{}).Select("id").Where("author_id = ?", bot.UserID)
	replies := db.Unscoped().Model(&models.Reply{}).Select("id").Where("author_id = ?", bot.UserID)
	result := db.Model(&models.IntegrationAction{}).Select("kind", "post_id", "reply_id", "completed_at").Where("owner_id = ? AND state = ?", owner, "published").Where("(kind = 'post' AND post_id IN (?)) OR (kind = 'reply' AND reply_id IN (?))", posts, replies).Order("completed_at DESC").Limit(1).Scan(&latest)
	if result.Error != nil {
		return status, result.Error
	}
	if latest.CompletedAt != nil {
		status.LastAction = &latest
	}
	policy := ManagedBotPolicy(bot)
	var binding models.IntegrationBinding
	var controls *BotPublicationControls
	switch {
	case !bot.Enabled:
		status.State = "paused"
	case !policy.PublicReadEnabled || len(policy.AllowedPostTypes) == 0:
		status.State = "read_disabled"
	default:
		err := db.Where("owner_id = ? AND state = ?", owner, "active").Take(&binding).Error
		if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
			return status, err
		}
		switch {
		case err != nil || !IntegrationHasScope(binding, IntegrationReadScope) || s.Auth.CheckBinding(ctx, binding) != nil:
			status.State = "scope_required"
		case record.BindingID != binding.ID || record.BindingEpoch != binding.Epoch:
			status.State = "offline"
		default:
			if !record.LastSeenAt.IsZero() {
				status.LastSeenAt = &record.LastSeenAt
			}
			switch {
			case record.SessionID == "" || !record.LastSeenAt.Add(BotRuntimeLease).After(s.Auth.Now()):
				status.State = "offline"
			case record.Revision != bot.Revision:
				status.State = "syncing"
			default:
				status.State, status.ErrorCode, status.NextRunAt = record.State, record.ErrorCode, record.NextRunAt
				controls = record.PublicationControls
			}
		}
	}
	for _, scope := range []string{IntegrationAutoReplyScope, IntegrationAutoPostScope} {
		ruleEnabled := policy.ReplyEnabled || policy.StickerEnabled
		workerEnabled := controls != nil && controls.Comment
		if scope == IntegrationAutoPostScope {
			ruleEnabled = policy.PostEnabled
			workerEnabled = controls != nil && controls.Post
		}
		reason, message := status.publicationReason(features, scope, binding, ruleEnabled, controls != nil, workerEnabled)
		status.Publication = append(status.Publication, BotPublicationCondition{Action: scope, Reason: reason, Message: message})
	}
	return status, nil
}

func (status BotRuntimeStatus) publicationReason(features IntegrationFeatures, scope string, binding models.IntegrationBinding, ruleEnabled, reported, workerEnabled bool) (string, string) {
	if !features[integrationPermissions.Scopes[scope].Feature] {
		return "site_disabled", "站点未开放这项自动发言服务"
	}
	switch status.State {
	case "paused":
		return "paused", "机器人已暂停"
	case "read_disabled":
		return "read_disabled", "请开启公开浏览并选择允许的板块"
	case "scope_required":
		return "scope_required", "请核对连接并授予公开浏览权限"
	}
	if !IntegrationHasScope(binding, scope) {
		return "grant_required", "请在当前连接中批准这项发言权限"
	}
	if !ruleEnabled {
		return "policy_disabled", "请在机器人社区权限中开启这项发言能力"
	}
	switch status.State {
	case "offline", "stopped":
		return "offline", "执行端离线或尚未连接"
	case "disabled":
		return "worker_disabled", "执行端未开启自动浏览"
	case "syncing":
		return "syncing", "执行端正在同步新规则"
	case "error":
		if status.ErrorCode == "provider_required" {
			return "provider_required", "执行端尚未配置浏览模型"
		}
		return "worker_error", "执行端本轮运行失败"
	}
	if !reported {
		return "worker_unknown", "站内条件已满足，执行端尚未报告这项开关"
	}
	if !workerEnabled {
		return "worker_disabled", "执行端关闭了这项自动发言功能"
	}
	return "configured", "已配置；发布时仍核验内容、来源和额度"
}
