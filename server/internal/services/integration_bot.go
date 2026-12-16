package services

import (
	"context"
	"encoding/json"
	"errors"
	"net/url"
	"regexp"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"shenliyuan/internal/community"
	"shenliyuan/internal/models"
)

type ManagedBotUpdate struct {
	Name    *string                  `json:"name"`
	Enabled bool                     `json:"enabled"`
	Avatar  *string                  `json:"avatar"`
	Policy  *models.ManagedBotPolicy `json:"policy"`
}

const ManagedBotMaxDailyReplies = 100
const ManagedBotMinReplyIntervalMinutes = 1
const ManagedBotDefaultHourlyReplies = 15

type ManagedBotReplyTarget struct {
	PostID        uint   `json:"post_id"`
	PostType      string `json:"post_type"`
	ReplyID       uint   `json:"reply_id"`
	SourceVersion string `json:"source_version"`
}

// BotReplyTargets only discovers current public sources. Publication still takes the
// runtime lease and repeats the version, author, scope and quota checks in its transaction.
func (s *IntegrationActionService) BotReplyTargets(ctx context.Context, binding models.IntegrationBinding, bot models.ManagedBot) ([]ManagedBotReplyTarget, string, error) {
	targets := []ManagedBotReplyTarget{}
	policy := ManagedBotPolicy(bot)
	if bot.OwnerID != binding.OwnerID || !bot.Enabled || !policy.PublicReadEnabled || !policy.ReplyEnabled ||
		!IntegrationHasScope(binding, IntegrationReadScope) || !IntegrationHasScope(binding, IntegrationAutoReplyScope) || len(policy.AllowedPostTypes) == 0 {
		return targets, "", nil
	}
	db := s.Auth.DB.WithContext(ctx)
	now := s.Auth.Now()
	if err := managedBotReplyQuota(db, bot.UserID, now, policy, 0); err != nil {
		var problem *IntegrationError
		if errors.As(err, &problem) && problem.Status == 429 {
			return targets, "", nil
		}
		return nil, "", err
	}
	var actor models.User
	if err := db.Select("id", "nickname", "account_status").First(&actor, bot.UserID).Error; err != nil {
		return nil, "", err
	}
	if actor.AccountStatus != "bot" {
		return targets, "", nil
	}
	nickname := strings.ToLower(strings.TrimSpace(strings.TrimPrefix(actor.Nickname, "[AI] ")))
	if nickname != "" {
		var names int64
		if err := db.Model(&models.User{}).Where("LOWER(nickname) IN ?", []string{nickname, "[ai] " + nickname}).Count(&names).Error; err != nil {
			return nil, "", err
		}
		if names != 1 {
			nickname = ""
		}
	}
	var sections []models.WaterSection
	if err := db.Where("slug IN ?", policy.AllowedPostTypes).Find(&sections).Error; err != nil {
		return nil, "", err
	}
	allowed := []string{}
	for _, section := range sections {
		if ManagedBotSectionAllowed(section) {
			allowed = append(allowed, section.Slug)
		}
	}
	posts := community.VisiblePosts(db).Select("id").Where("post_type IN ?", allowed)
	ownPosts := community.VisiblePosts(db).Select("id").Where("author_id = ?", actor.ID)
	addressed := db.Where("replies.reply_to_user_id = ? OR (replies.parent_reply_id IS NULL AND replies.post_id IN (?))", actor.ID, ownPosts)
	var mention *regexp.Regexp
	order := clause.Expr{SQL: "replies.id DESC"}
	if nickname != "" {
		mention = regexp.MustCompile(`(?:^|[^\pL\pN_@])@(?:\[ai\] )?` + regexp.QuoteMeta(nickname) + `(?:$|[^\pL\pN_])`)
		escape := strings.NewReplacer("!", "!!", "%", "!%", "_", "!_")
		const mentionsName = "LOWER(replies.content) LIKE ? ESCAPE '!' OR LOWER(replies.content) LIKE ? ESCAPE '!'"
		patterns := []any{"%@" + escape.Replace(nickname) + "%", "%@[ai] " + escape.Replace(nickname) + "%"}
		addressed = addressed.Or(mentionsName, patterns...)
		// 先查点名，避免机器人帖下较新的普通跟帖占满整页候选。
		order = clause.Expr{SQL: "CASE WHEN " + mentionsName + " THEN 0 ELSE 1 END, replies.id DESC", Vars: patterns}
	}
	var replies []struct {
		models.Reply
		PostAuthor uint
		PostType   string
	}
	err := db.Model(&models.Reply{}).Select("replies.*, posts.author_id AS post_author, posts.post_type").
		Joins("JOIN posts ON posts.id = replies.post_id").
		Joins("JOIN users ON users.id = replies.author_id AND users.account_status <> ?", "bot").
		Where("replies.post_id IN (?) AND replies.status = ? AND replies.created_at > ?", posts, models.ReplyStatusNormal, now.Add(-24*time.Hour)).
		Where("NOT EXISTS (SELECT 1 FROM managed_bots WHERE managed_bots.user_id = replies.author_id)").
		Where("NOT EXISTS (SELECT 1 FROM replies AS answered WHERE answered.author_id = ? AND answered.reply_to_reply_id = replies.id)", actor.ID).
		Where(addressed).Clauses(clause.OrderBy{Expression: order}).Limit(40).Find(&replies).Error
	if err != nil {
		return nil, "", err
	}
	for _, candidate := range replies {
		reply := candidate.Reply
		direct := reply.ReplyToUserID != nil && *reply.ReplyToUserID == actor.ID || reply.ParentReplyID == nil && candidate.PostAuthor == actor.ID
		if direct || mention != nil && mention.MatchString(strings.ToLower(reply.Content)) {
			targets = append(targets, ManagedBotReplyTarget{PostID: reply.PostID, PostType: candidate.PostType, ReplyID: reply.ID, SourceVersion: community.ReplyDTO(reply).SourceVersion})
			if len(targets) == 8 {
				break
			}
		}
	}
	return targets, nickname, nil
}

// Legacy rows have no policy. Keep them read-only until the owner explicitly grants participation.
func DefaultManagedBotPolicy() models.ManagedBotPolicy {
	return models.ManagedBotPolicy{PublicReadEnabled: true, AllowedPostTypes: []string{"campus_life", "course_study"}, BlockedTerms: []string{}, BlockLinks: true, DailyReplyLimit: 3, MinReplyIntervalMinutes: 30}
}

// 新建默认单独返回，读取既有机器人时继续保留其已保存规则。
func NewManagedBotPolicy() models.ManagedBotPolicy {
	policy := DefaultManagedBotPolicy()
	hourly := ManagedBotDefaultHourlyReplies
	policy.HourlyReplyLimit = &hourly
	policy.DailyReplyLimit = ManagedBotMaxDailyReplies
	policy.MinReplyIntervalMinutes = ManagedBotMinReplyIntervalMinutes
	return policy
}

func ManagedBotPolicy(bot models.ManagedBot) models.ManagedBotPolicy {
	policy := DefaultManagedBotPolicy()
	if bot.PolicyJSON != "" {
		if json.Unmarshal([]byte(bot.PolicyJSON), &policy) != nil {
			policy = DefaultManagedBotPolicy()
			policy.PublicReadEnabled = false
			policy.AllowedPostTypes = []string{}
		}
	}
	if policy.AllowedPostTypes == nil {
		policy.AllowedPostTypes = []string{}
	}
	if policy.BlockedTerms == nil {
		policy.BlockedTerms = []string{}
	}
	return policy
}

func ManagedBotSectionAllowed(section models.WaterSection) bool {
	return section.Status == "active" && section.Slug != "complaint" && section.Slug != "freshman_help" && (section.SensitiveLevel == "" || section.SensitiveLevel == "normal")
}

func normalizeBotSpeech(value string) string {
	return strings.ToLower(strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) || unicode.IsSpace(r) {
			return -1
		}
		if r >= '\uff01' && r <= '\uff5e' {
			return r - 0xfee0
		}
		return r
	}, value))
}

func validateManagedBotPolicy(tx *gorm.DB, policy *models.ManagedBotPolicy) error {
	if limit := policy.HourlyReplyLimit; limit != nil && (*limit < 0 || *limit > 60) {
		return integrationError("invalid_bot_policy", 422)
	}
	if len(policy.AllowedPostTypes) > 100 || len(policy.BlockedTerms) > 20 || policy.DailyReplyLimit < 1 || policy.DailyReplyLimit > ManagedBotMaxDailyReplies || policy.MinReplyIntervalMinutes < ManagedBotMinReplyIntervalMinutes || policy.MinReplyIntervalMinutes > 1440 {
		return integrationError("invalid_bot_policy", 422)
	}
	seen := map[string]bool{}
	for _, slug := range policy.AllowedPostTypes {
		if seen[slug] || strings.TrimSpace(slug) != slug || len(slug) == 0 || len(slug) > 64 {
			return integrationError("invalid_bot_policy", 422)
		}
		seen[slug] = true
		var section models.WaterSection
		if err := tx.Where("slug = ?", slug).Take(&section).Error; err != nil || !ManagedBotSectionAllowed(section) {
			return integrationError("invalid_bot_section", 422)
		}
	}
	for i, term := range policy.BlockedTerms {
		term = strings.TrimSpace(term)
		if term == "" || utf8.RuneCountInString(term) > 24 || normalizeBotSpeech(term) == "" {
			return integrationError("invalid_bot_policy", 422)
		}
		policy.BlockedTerms[i] = term
	}
	if policy.AllowedPostTypes == nil {
		policy.AllowedPostTypes = []string{}
	}
	if policy.BlockedTerms == nil {
		policy.BlockedTerms = []string{}
	}
	return nil
}

// Only uploaded image resources belonging to this owner can become the bot's public avatar.
func claimManagedBotAvatar(tx *gorm.DB, owner uint, avatar string) (string, error) {
	if avatar == "" {
		return "", nil
	}
	parsed, err := url.Parse(avatar)
	if err != nil || parsed.IsAbs() || parsed.Host != "" || parsed.User != nil || parsed.RawQuery != "" || parsed.Fragment != "" || strings.Contains(avatar, "\\") || strings.Contains(avatar, "..") {
		return "", integrationError("invalid_bot_avatar", 422)
	}
	path, ok := normalizeUploadReference(avatar)
	if !ok {
		return "", integrationError("invalid_bot_avatar", 422)
	}
	var file models.File
	if err := tx.Where("path IN ?", []string{path, strings.TrimPrefix(path, "/")}).Take(&file).Error; err != nil {
		return "", integrationError("invalid_bot_avatar", 422)
	}
	if file.UploaderID != owner {
		var count int64
		if err := tx.Model(&models.FileUploadGrant{}).Where("file_id = ? AND user_id = ?", file.ID, owner).Count(&count).Error; err != nil {
			return "", err
		}
		if count == 0 {
			return "", integrationError("invalid_bot_avatar", 422)
		}
	}
	if _, err := ValidateImageFileIDs(tx, []uint{file.ID}, 1, owner); err != nil {
		return "", integrationError("invalid_bot_avatar", 422)
	}
	if err := ClaimPublicImageFiles(tx, []uint{file.ID}); err != nil {
		return "", err
	}
	return path, nil
}

// ManageBot keeps the original API available to internal callers; new clients use UpdateManagedBot.
func (s *IntegrationActionService) ManageBot(ctx context.Context, owner uint, name string, enabled bool) (models.ManagedBot, error) {
	var input ManagedBotUpdate
	input.Enabled = enabled
	if name != "" {
		input.Name = &name
	}
	if !enabled {
		input.Name = nil
	}
	return s.UpdateManagedBot(ctx, owner, input)
}

func (s *IntegrationActionService) UpdateManagedBot(ctx context.Context, owner uint, input ManagedBotUpdate) (models.ManagedBot, error) {
	var bot models.ManagedBot
	pauseOnly := !input.Enabled && input.Name == nil && input.Avatar == nil && input.Policy == nil
	name := ""
	if input.Name != nil {
		name = strings.TrimSpace(*input.Name)
		if name == "" || utf8.RuneCountInString(name) > 24 || strings.IndexFunc(name, func(r rune) bool { return unicode.IsControl(r) || unicode.Is(unicode.Cf, r) }) >= 0 {
			return bot, integrationError("invalid_bot_name", 422)
		}
	}
	err := s.Auth.ownerTx(ctx, owner, func(tx *gorm.DB, user models.User) error {
		err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&bot, "owner_id = ?", owner).Error
		if pauseOnly {
			if err != nil {
				return err
			}
			bot.Enabled = false
			bot.Revision++
			return tx.Save(&bot).Error
		}
		creating := errors.Is(err, gorm.ErrRecordNotFound)
		// 只限制新建；事务内读取当前角色，保留本人对已有机器人的管理权限。
		if creating && !user.IsAdmin() {
			return integrationError("admin_required", 403)
		}
		if err := s.Auth.eligible(tx, user); err != nil {
			return err
		}
		if _, err := s.eligibleCommunityRules(tx, user); err != nil {
			return err
		}
		policy := DefaultManagedBotPolicy()
		if err == nil {
			policy = ManagedBotPolicy(bot)
		}
		if input.Policy != nil {
			requested := *input.Policy
			if requested.HourlyReplyLimit == nil &&
				requested.DailyReplyLimit == policy.DailyReplyLimit &&
				requested.MinReplyIntervalMinutes == policy.MinReplyIntervalMinutes {
				requested.HourlyReplyLimit = policy.HourlyReplyLimit
			}
			policy = requested
			if err := validateManagedBotPolicy(tx, &policy); err != nil {
				return err
			}
		}
		avatar := ""
		if creating {
			if policy.HourlyReplyLimit == nil && policy.DailyReplyLimit == 3 && policy.MinReplyIntervalMinutes == 30 {
				defaults := NewManagedBotPolicy()
				policy.HourlyReplyLimit = defaults.HourlyReplyLimit
				// Released clients submit the previous preset when creating a bot.
				policy.DailyReplyLimit = defaults.DailyReplyLimit
				policy.MinReplyIntervalMinutes = defaults.MinReplyIntervalMinutes
			}
			if input.Name == nil {
				return integrationError("invalid_bot_name", 422)
			}
			if input.Avatar != nil {
				avatar, err = claimManagedBotAvatar(tx, owner, strings.TrimSpace(*input.Avatar))
				if err != nil {
					return err
				}
			}
			actor := models.User{Nickname: "[AI] " + name, Avatar: avatar, Role: models.RoleUser, AccountStatus: "bot", PasswordHash: "!managed-bot:" + uuid.NewString()}
			if err := createManagedBotActor(tx, &actor); err != nil {
				return err
			}
			bot = models.ManagedBot{OwnerID: owner, UserID: actor.ID, Enabled: input.Enabled, CreatedAt: s.Auth.Now()}
		} else if err != nil {
			return err
		} else {
			var actor models.User
			if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&actor, bot.UserID).Error; err != nil {
				return err
			}
			if actor.AccountStatus != "bot" || actor.Role != models.RoleUser {
				return integrationError("bot_unavailable", 403)
			}
			updates := map[string]interface{}{}
			if input.Name != nil {
				updates["nickname"] = "[AI] " + name
			}
			if input.Avatar != nil && strings.TrimSpace(*input.Avatar) != actor.Avatar {
				avatar, err = claimManagedBotAvatar(tx, owner, strings.TrimSpace(*input.Avatar))
				if err != nil {
					return err
				}
				updates["avatar"] = avatar
			}
			if len(updates) > 0 {
				if err := tx.Model(&actor).Updates(updates).Error; err != nil {
					return err
				}
			}
		}
		bot.Enabled = input.Enabled
		raw, err := json.Marshal(policy)
		if err != nil {
			return err
		}
		bot.PolicyJSON = string(raw)
		bot.Revision++
		return tx.Save(&bot).Error
	})
	return bot, err
}

func (s *IntegrationActionService) AutoReply(ctx context.Context, b models.IntegrationBinding, p IntegrationProposal) (models.IntegrationAction, error) {
	if !IntegrationHasScope(b, IntegrationAutoReplyScope) {
		return models.IntegrationAction{}, integrationError("insufficient_scope", 403)
	}
	if p.Kind != "reply" || utf8.RuneCountInString(p.Content) > 300 {
		return models.IntegrationAction{}, integrationError("invalid_bot_reply", 422)
	}
	a, err := s.propose(ctx, b, p, true)
	if err != nil {
		return a, err
	}
	return s.decide(ctx, b.OwnerID, a.ID, IntegrationActionDecision{Allow: true, Version: a.Version, PayloadHash: a.PayloadHash}, &b)
}

var managedBotLink = regexp.MustCompile(`(?i)([a-z][a-z0-9+.-]*://|mailto:|data:|javascript:|tel:|www\.|(?:[a-z0-9][a-z0-9-]*\.)+[a-z]{2,63}(?:[/?:#]|$)|(?:[0-9]{1,3}\.){3}[0-9]{1,3}(?:[:/?#]|$))`)

func (s *IntegrationActionService) botActor(tx *gorm.DB, owner uint, now time.Time, post models.Post, p IntegrationProposal) (uint, error) {
	var bot models.ManagedBot
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("owner_id = ? AND enabled = ?", owner, true).Take(&bot).Error; err != nil {
		return 0, integrationError("bot_disabled", 403)
	}
	policy := ManagedBotPolicy(bot)
	if !policy.PublicReadEnabled || (p.Content != "" && !policy.ReplyEnabled) || (p.StickerID != "" && !policy.StickerEnabled) {
		return 0, integrationError("bot_permission_denied", 403)
	}
	allowed := false
	for _, slug := range policy.AllowedPostTypes {
		allowed = allowed || slug == post.PostType
	}
	var section models.WaterSection
	if err := tx.Where("slug = ?", post.PostType).Take(&section).Error; err != nil || !allowed || !ManagedBotSectionAllowed(section) {
		return 0, integrationError("bot_section_denied", 403)
	}
	content := normalizeBotSpeech(p.Content)
	for _, term := range policy.BlockedTerms {
		if needle := normalizeBotSpeech(term); needle != "" && strings.Contains(content, needle) {
			return 0, integrationError("bot_speech_blocked", 422)
		}
	}
	if policy.BlockLinks && managedBotLink.MatchString(content) {
		return 0, integrationError("bot_links_blocked", 422)
	}
	var actor models.User
	if err := tx.Clauses(clause.Locking{Strength: "NO KEY UPDATE"}).First(&actor, bot.UserID).Error; err != nil {
		return 0, err
	}
	if actor.AccountStatus != "bot" || actor.Role != models.RoleUser || actor.CreditScore <= 0 {
		return 0, integrationError("bot_unavailable", 403)
	}
	currentSection, err := s.section(tx, actor.ID, post.PostType)
	if err != nil {
		return 0, err
	}
	if !ManagedBotSectionAllowed(currentSection) {
		return 0, integrationError("bot_section_denied", 403)
	}
	var count int64
	if p.ReplyToReplyID == 0 {
		var postAuthor models.User
		if err := tx.Select("id, account_status").First(&postAuthor, post.AuthorID).Error; err != nil {
			return 0, integrationError("source_unavailable", 409)
		}
		if err := tx.Model(&models.ManagedBot{}).Where("user_id = ?", post.AuthorID).Count(&count).Error; err != nil {
			return 0, err
		}
		if post.AuthorID == actor.ID || postAuthor.AccountStatus == "bot" || count != 0 {
			return 0, integrationError("bot_reply_target_not_human", 422)
		}
	}
	if p.ReplyToReplyID != 0 {
		// checkSource has locked and version-checked this same-post target before the bot lock.
		// Only a real non-bot participant may start another turn; bot-to-bot replies loop forever.
		var target models.Reply
		if err := tx.Where("id = ? AND post_id = ? AND status = ?", p.ReplyToReplyID, post.ID, models.ReplyStatusNormal).Take(&target).Error; err != nil {
			return 0, integrationError("source_unavailable", 409)
		}
		var targetAuthor models.User
		if err := tx.Select("id, account_status").First(&targetAuthor, target.AuthorID).Error; err != nil {
			return 0, integrationError("source_unavailable", 409)
		}
		if err := tx.Model(&models.ManagedBot{}).Where("user_id = ?", target.AuthorID).Count(&count).Error; err != nil {
			return 0, err
		}
		if target.AuthorID == actor.ID || targetAuthor.AccountStatus == "bot" || count != 0 {
			return 0, integrationError("bot_reply_target_not_human", 422)
		}
		// Include deleted prior bot replies: deleting public content must not reset participation.
		if err := tx.Model(&models.Reply{}).Where("author_id = ? AND reply_to_reply_id = ?", actor.ID, target.ID).Count(&count).Error; err != nil {
			return 0, err
		}
		if count != 0 {
			return 0, integrationError("bot_reply_already_answered", 409)
		}
	}
	var topLevelPostID uint
	if p.ReplyToReplyID == 0 {
		topLevelPostID = post.ID
	}
	if err := managedBotReplyQuota(tx, actor.ID, now, policy, topLevelPostID); err != nil {
		return 0, err
	}
	return actor.ID, nil
}

func managedBotReplyQuota(db *gorm.DB, actor uint, now time.Time, policy models.ManagedBotPolicy, topLevelPostID uint) error {
	limit := policy.DailyReplyLimit
	if limit < 1 || limit > ManagedBotMaxDailyReplies {
		limit = 3
	}
	interval := max(ManagedBotMinReplyIntervalMinutes, policy.MinReplyIntervalMinutes)
	var count int64
	if err := db.Model(&models.Reply{}).Where("author_id = ? AND created_at > ?", actor, now.Add(-24*time.Hour)).Count(&count).Error; err != nil {
		return err
	}
	if count >= int64(limit) {
		return integrationError("bot_daily_quota", 429)
	}
	if hourly := policy.HourlyReplyLimit; hourly != nil && *hourly > 0 {
		if err := db.Model(&models.Reply{}).Where("author_id = ? AND created_at > ?", actor, now.Add(-time.Hour)).Count(&count).Error; err != nil {
			return err
		}
		if count >= int64(*hourly) {
			return integrationError("bot_hourly_quota", 429)
		}
	}
	cutoff := now.Add(-time.Duration(interval) * time.Minute)
	query := db.Model(&models.Reply{}).Where("author_id = ?", actor)
	if topLevelPostID > 0 {
		// A top-level comment is still allowed only on a post this bot hasn't joined.
		query = query.Where("post_id = ? OR created_at > ?", topLevelPostID, cutoff)
	} else {
		query = query.Where("created_at > ?", cutoff)
	}
	if err := query.Count(&count).Error; err != nil {
		return err
	}
	if count > 0 {
		return integrationError("bot_reply_cooldown", 429)
	}
	return nil
}
