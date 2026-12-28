package services

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"shenliyuan/internal/models"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// ThemeSubmitOptions 承载主题包投稿的请求级参数。
type ThemeSubmitOptions struct {
	IdempotencyKey  string
	FamilyID        string
	RequestedSource string
	Overrides       ThemeMetadataOverrides
}

// ThemePackService 管理主题包投稿、规范化落盘、审核并发锁、目录及孤儿目录回收。
type ThemePackService struct {
	DB   *gorm.DB
	root string
}

func NewThemePackService(db *gorm.DB, uploadDir string) *ThemePackService {
	return &ThemePackService{
		DB:   db,
		root: filepath.Join(uploadDir, ".theme-packs"),
	}
}

func (s *ThemePackService) PackDir(id string) string {
	return filepath.Join(s.root, id)
}

// IsStoreEnabled 读取系统动态配置中的商城开关，未配置时默认开启。
func (s *ThemePackService) IsStoreEnabled(ctx context.Context) bool {
	if s == nil || s.DB == nil || !s.DB.Migrator().HasTable(&models.SystemConfig{}) {
		return true
	}
	var cfg models.SystemConfig
	if err := s.DB.WithContext(ctx).First(&cfg, "config_key = ?", "theme_store_enabled").Error; err != nil {
		return true
	}
	v := strings.ToLower(strings.TrimSpace(cfg.ConfigValue))
	return v != "false" && v != "0" && v != "off"
}

const (
	officialThemeReleasePrefix = "official-release-"
	themeFirstPublishRewardExp = 50
)

// Submit 分锁外校验重编码与锁内确定版本号打包两段执行，保证 DB 版本与规范包内 manifest 完全一致。
func (s *ThemePackService) Submit(ctx context.Context, userID uint, opts ThemeSubmitOptions, rawZip []byte) (*models.ThemePack, error) {
	return s.submit(ctx, userID, opts, rawZip, "", 0)
}

// PublishOfficialRelease 供发布 CLI 登记已经批准分发的内置主题。HTTP 投稿不调用此入口。
func (s *ThemePackService) PublishOfficialRelease(ctx context.Context, authorID uint, releaseCommit string, overrides ThemeMetadataOverrides, rawZip []byte) (*models.ThemePack, error) {
	if !validReleaseCommit(releaseCommit) {
		return nil, themeFieldError("releaseCommit")
	}
	return s.submit(ctx, authorID, ThemeSubmitOptions{
		IdempotencyKey:  officialThemeReleasePrefix + releaseCommit,
		RequestedSource: models.ThemeSourceOfficial,
		Overrides:       overrides,
	}, rawZip, releaseCommit, authorID)
}

func validReleaseCommit(commit string) bool {
	_, err := hex.DecodeString(commit)
	return err == nil && len(commit) == 40 && commit == strings.ToLower(commit)
}

// UpdateOfficialRelease 仅供运维命令更新已批准的官方作品。发布人负责审计，原作者保留署名和作品归属。
func (s *ThemePackService) UpdateOfficialRelease(ctx context.Context, operatorID uint, familyID, releaseCommit string, rawZip []byte) (*models.ThemePack, error) {
	if !themeUUIDPattern.MatchString(familyID) {
		return nil, themeFieldError("familyId")
	}
	if operatorID == 0 {
		return nil, newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "官方发布需要应用超级管理员")
	}
	if !validReleaseCommit(releaseCommit) {
		return nil, themeFieldError("releaseCommit")
	}
	var root models.ThemePack
	if err := s.DB.WithContext(ctx).Select("author_user_id").First(&root, "id = ? AND family_id = ? AND source = ?", familyID, familyID, models.ThemeSourceOfficial).Error; err != nil {
		return nil, err
	}
	return s.submit(ctx, root.AuthorUserID, ThemeSubmitOptions{
		FamilyID: familyID, RequestedSource: models.ThemeSourceOfficial,
	}, rawZip, releaseCommit, operatorID)
}

func (s *ThemePackService) submit(ctx context.Context, userID uint, opts ThemeSubmitOptions, rawZip []byte, releaseCommit string, operatorID uint) (*models.ThemePack, error) {
	opts.IdempotencyKey = strings.TrimSpace(opts.IdempotencyKey)
	opts.FamilyID = strings.ToLower(strings.TrimSpace(opts.FamilyID))
	opts.RequestedSource = strings.TrimSpace(opts.RequestedSource)

	if userID == 0 {
		return nil, newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "无权操作")
	}
	update := releaseCommit != "" && opts.FamilyID != ""
	if !update && (!themeIdemKeyPattern.MatchString(opts.IdempotencyKey) ||
		(releaseCommit == "" && strings.HasPrefix(opts.IdempotencyKey, officialThemeReleasePrefix))) {
		return nil, themeFieldError("idempotencyKey")
	}
	if opts.FamilyID != "" && !themeUUIDPattern.MatchString(opts.FamilyID) {
		return nil, themeFieldError("familyId")
	}
	if opts.RequestedSource != "" && opts.RequestedSource != models.ThemeSourceCommunity && opts.RequestedSource != models.ThemeSourceOfficial {
		return nil, themeFieldError("source")
	}

	var preUser models.User
	if err := s.DB.WithContext(ctx).Select("id", "account_status", "role", "nickname").First(&preUser, userID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "账号不可用")
		}
		return nil, err
	}
	if preUser.AccountStatus != "" && preUser.AccountStatus != "active" {
		return nil, newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "账号处于受限或注销状态，无法投稿")
	}

	if releaseCommit != "" && !update && preUser.Role != models.RoleSuperAdmin {
		return nil, newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "官方发布需要应用超级管理员署名")
	}

	// 锁外幂等快速路径：同一用户同一幂等键直接返回原记录，不比对请求摘要。
	var existing models.ThemePack
	if !update {
		if err := s.DB.WithContext(ctx).Where("author_user_id = ? AND idempotency_key = ?", userID, opts.IdempotencyKey).First(&existing).Error; err == nil {
			return &existing, nil
		} else if !errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, err
		}
	}

	validated, err := ValidateAndNormalizeThemePack(rawZip, opts.Overrides)
	if err != nil {
		return nil, err
	}
	if update {
		if validated.Manifest["id"] != opts.FamilyID {
			return nil, themeFieldError("familyId")
		}
		// 同一发布可包含同一作者的多款作品，重试只认当前作品的同一版本。
		opts.IdempotencyKey = officialThemeReleasePrefix + strings.ReplaceAll(opts.FamilyID, "-", "") + "-" + strconv.FormatInt(int64(validated.Manifest["version"].(int)), 36)
	}

	if err := os.MkdirAll(s.root, 0700); err != nil {
		return nil, err
	}
	stage, err := os.MkdirTemp(s.root, ".stage-")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(stage)

	if err := os.WriteFile(filepath.Join(stage, "preview_light.jpg"), validated.PreviewLightJPG, 0600); err != nil {
		return nil, err
	}
	if err := os.WriteFile(filepath.Join(stage, "preview_dark.jpg"), validated.PreviewDarkJPG, 0600); err != nil {
		return nil, err
	}
	if previews, ok := validated.Manifest["motionPreview"].(map[string]any); ok {
		for mode, ref := range previews {
			if err := os.WriteFile(filepath.Join(stage, "preview_"+mode+"_motion.jpg"),
				validated.NormalizedFiles[ref.(string)], 0600); err != nil {
				return nil, err
			}
		}
	}

	var created models.ThemePack
	var destination string
	committed := false
	defer func() {
		if !committed && destination != "" {
			_ = os.RemoveAll(destination)
		}
	}()

	err = s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		userIDs := []uint{userID}
		if update && operatorID != userID {
			userIDs = append(userIDs, operatorID)
		}
		var users []models.User
		if err := tx.Select("id", "role", "account_status", "nickname").Clauses(clause.Locking{Strength: "UPDATE"}).
			Where("id IN ?", userIDs).Order("id").Find(&users).Error; err != nil {
			return err
		}
		var user, operator models.User
		for _, u := range users {
			if u.AccountStatus != "" && u.AccountStatus != "active" {
				return newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "账号处于受限或注销状态，无法投稿")
			}
			if u.ID == userID {
				user = u
			}
			if u.ID == operatorID {
				operator = u
			}
		}
		if user.ID == 0 {
			return newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "账号不可用")
		}
		if releaseCommit != "" && operator.Role != models.RoleSuperAdmin {
			return newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "官方发布需要应用超级管理员署名")
		}

		// 锁内再次核对幂等键，防止并发重复请求生成两条记录。
		if err := tx.Where("author_user_id = ? AND idempotency_key = ?", userID, opts.IdempotencyKey).First(&existing).Error; err == nil {
			if update && (existing.Status != models.ThemeStatusApproved || existing.FamilyID != opts.FamilyID || existing.Source != models.ThemeSourceOfficial) {
				return newThemeError(http.StatusConflict, ThemeCodeConflict, "version", "该版本已不在架，不能重复发布")
			}
			return nil
		} else if !errors.Is(err, gorm.ErrRecordNotFound) {
			return err
		}

		finalSource := models.ThemeSourceCommunity
		if opts.RequestedSource == models.ThemeSourceOfficial && (user.Role == models.RoleAdmin || user.Role == models.RoleSuperAdmin) {
			finalSource = models.ThemeSourceOfficial
		}
		if finalSource == models.ThemeSourceCommunity {
			if strings.HasPrefix(validated.Name, "官方") || strings.HasPrefix(validated.Name, "沈理") || strings.HasPrefix(validated.Name, "沈阳理工") {
				return themeFieldError("name")
			}
		}

		var pendingCount int64
		if err := tx.Model(&models.ThemePack{}).
			Where("author_user_id = ? AND status = ?", userID, models.ThemeStatusPending).
			Count(&pendingCount).Error; err != nil {
			return err
		}
		if pendingCount >= 3 {
			return newThemeError(http.StatusTooManyRequests, ThemeCodeQuota, "", "待审核主题已达 3 个上限，请等待审核或撤回后再试")
		}

		var recentCount int64
		cutoff := time.Now().Add(-24 * time.Hour)
		if err := tx.Model(&models.ThemePack{}).
			Where("author_user_id = ? AND created_at >= ?", userID, cutoff).
			Count(&recentCount).Error; err != nil {
			return err
		}
		if recentCount >= 5 {
			return newThemeError(http.StatusTooManyRequests, ThemeCodeQuota, "", "24 小时内最多投稿 5 个主题，请稍后再试")
		}

		packID := uuid.NewString()
		familyID := packID
		version := 1
		status := models.ThemeStatusPending

		if releaseCommit != "" && !update {
			// 保留内置包的版本族身份，使已内置的主题能与商城详情对应。
			packID = validated.Manifest["id"].(string)
			familyID = packID
			version = validated.Manifest["version"].(int)
			status = models.ThemeStatusApproved
		} else if opts.FamilyID != "" {
			familyID = opts.FamilyID
			var root models.ThemePack
			if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&root, "id = ?", familyID).Error; err != nil {
				if errors.Is(err, gorm.ErrRecordNotFound) {
					return newThemeError(http.StatusNotFound, ThemeCodeNotFound, "familyId", "原主题作品不存在")
				}
				return err
			}
			if root.FamilyID != root.ID {
				return newThemeError(http.StatusNotFound, ThemeCodeNotFound, "familyId", "原主题作品不存在")
			}
			if root.AuthorUserID != userID {
				return newThemeError(http.StatusForbidden, ThemeCodeForbidden, "familyId", "只能为自己的作品发布新版本")
			}
			if root.Status == models.ThemeStatusRemoved || root.Status == models.ThemeStatusWithdrawn {
				return newThemeError(http.StatusConflict, ThemeCodeConflict, "familyId", "该主题已下架或撤回，不能再发布新版本")
			}
			var maxVer int
			if err := tx.Model(&models.ThemePack{}).
				Where("family_id = ?", familyID).
				Select("COALESCE(MAX(version), 0)").
				Scan(&maxVer).Error; err != nil {
				return err
			}
			version = maxVer + 1
			if update {
				if root.Source != models.ThemeSourceOfficial || finalSource != models.ThemeSourceOfficial {
					return newThemeError(http.StatusForbidden, ThemeCodeForbidden, "source", "仅允许更新已有官方作品")
				}
				if validated.Manifest["version"] != version {
					return newThemeError(http.StatusConflict, ThemeCodeConflict, "version", "仅可发布当前在架版本的下一版")
				}
				// 仅替换紧邻的在架版本，不覆盖历史包，也不跳过尚未完成的投稿审核。
				prev := tx.Model(&models.ThemePack{}).
					Where("family_id = ? AND version = ? AND author_user_id = ? AND status = ? AND source = ?",
						familyID, maxVer, userID, models.ThemeStatusApproved, models.ThemeSourceOfficial).
					Where("name = ? AND license = ?", validated.Name, validated.License).
					Update("status", models.ThemeStatusSuperseded)
				if prev.Error != nil {
					return prev.Error
				}
				if prev.RowsAffected != 1 {
					return newThemeError(http.StatusConflict, ThemeCodeConflict, "version", "最新版本尚未上架或作品名称、许可不一致")
				}
				status = models.ThemeStatusApproved
			}
		}

		authorName := strings.TrimSpace(user.Nickname)
		if authorName == "" {
			authorName = "匿名作者"
		}
		if utf8.RuneCountInString(authorName) > 20 {
			rs := []rune(authorName)
			authorName = string(rs[:20])
		}

		validated.Manifest["id"] = familyID
		validated.Manifest["version"] = version
		validated.Manifest["author"] = authorName
		validated.Manifest["source"] = finalSource

		manifestBytes, err := marshalCanonicalJSON(validated.Manifest)
		if err != nil {
			return err
		}
		if err := os.WriteFile(filepath.Join(stage, "manifest.json"), manifestBytes, 0600); err != nil {
			return err
		}
		pkgBytes, err := buildNormalizedPackageZip(manifestBytes, validated.NormalizedFiles)
		if err != nil {
			return err
		}
		pkgPath := filepath.Join(stage, "package.sltheme")
		if err := os.WriteFile(pkgPath, pkgBytes, 0600); err != nil {
			return err
		}

		// 服务端仅在生成规范包时计算一次 SHA-256。
		sum := sha256.Sum256(pkgBytes)
		pkgHash := hex.EncodeToString(sum[:])

		destination = filepath.Join(s.root, packID)
		if err := os.Rename(stage, destination); err != nil {
			destination = ""
			return err
		}

		created = models.ThemePack{
			ID:              packID,
			FamilyID:        familyID,
			Version:         version,
			AuthorUserID:    userID,
			Name:            validated.Name,
			Description:     validated.Description,
			Tags:            validated.Tags,
			Motion:          validated.Motion,
			License:         validated.License,
			Source:          finalSource,
			Status:          status,
			MinAppVersion:   validated.MinAppVersion,
			FontCopyright:   validated.FontCopyright,
			FontLicenseNote: validated.FontLicenseNote,
			PackageSHA256:   pkgHash,
			PackageSize:     int64(len(pkgBytes)),
			IdempotencyKey:  opts.IdempotencyKey,
		}
		insert := tx
		if update && created.Motion == nil {
			// 静态资源发布也适用于尚未增加动效列的商城。
			insert = tx.Omit("Motion")
		}
		if err := insert.Create(&created).Error; err != nil {
			return err
		}
		if releaseCommit == "" {
			var adminIDs []uint
			if err := tx.Model(&models.User{}).
				Where("role IN ? AND (account_status = ? OR account_status = ?) AND id <> ?",
					[]models.Role{models.RoleAdmin, models.RoleSuperAdmin}, "active", "", userID).
				Pluck("id", &adminIDs).Error; err != nil {
				return err
			}
			notifications := make([]models.Notification, 0, len(adminIDs))
			for _, adminID := range adminIDs {
				notifications = append(notifications, models.Notification{
					UserID:  adminID,
					Type:    "theme_pending",
					Content: fmt.Sprintf("有新的主题上线申请：《%s》v%d，请前往主题审核处理", created.Name, created.Version),
					FromUID: userID,
				})
			}
			if len(notifications) > 0 {
				return tx.CreateInBatches(&notifications, 200).Error
			}
			return nil
		}
		action := "发布内置官方主题"
		if update {
			action = "更新官方主题"
		}
		return tx.Create(&models.AdminLog{
			AdminID:   operatorID,
			AdminName: operator.Nickname,
			Action:    action,
			Target:    familyID,
			Detail:    fmt.Sprintf("%s v%d，App 发布提交 %s", created.Name, created.Version, releaseCommit),
		}).Error
	})
	if err != nil {
		return nil, err
	}
	if existing.ID != "" {
		return &existing, nil
	}
	committed = true
	return &created, nil
}

func marshalCanonicalJSON(v any) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); err != nil {
		return nil, err
	}
	return bytes.TrimSuffix(buf.Bytes(), []byte("\n")), nil
}

func buildNormalizedPackageZip(manifestBytes []byte, files map[string][]byte) ([]byte, error) {
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)

	writeEntry := func(name string, content []byte) error {
		hdr := &zip.FileHeader{
			Name:   name,
			Method: zip.Deflate,
		}
		w, err := zw.CreateHeader(hdr)
		if err != nil {
			return err
		}
		_, err = w.Write(content)
		return err
	}

	if err := writeEntry("manifest.json", manifestBytes); err != nil {
		return nil, err
	}
	paths := make([]string, 0, len(files))
	for p := range files {
		paths = append(paths, p)
	}
	sort.Strings(paths)
	for _, p := range paths {
		if err := writeEntry(p, files[p]); err != nil {
			return nil, err
		}
	}
	if err := zw.Close(); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

// Review 在根记录行锁保护下执行通过或拒绝，保证同一版本族最多一条 approved 且版本号单调前进。
func (s *ThemePackService) Review(ctx context.Context, id string, adminID uint, approve bool, reasonCode, note string) (*models.ThemePack, error) {
	id = strings.ToLower(strings.TrimSpace(id))
	reasonCode = strings.TrimSpace(reasonCode)
	note = strings.TrimSpace(note)

	if !themeUUIDPattern.MatchString(id) {
		return nil, newThemeError(http.StatusNotFound, ThemeCodeNotFound, "", "主题投稿不存在")
	}
	if !approve {
		if _, ok := ThemeReviewReasonMessages[reasonCode]; !ok {
			return nil, themeFieldError("reasonCode")
		}
	}
	if utf8.RuneCountInString(note) > 500 {
		return nil, themeFieldError("note")
	}

	var updated models.ThemePack
	err := s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var probe models.ThemePack
		probeErr := tx.Select("id", "family_id", "author_user_id").First(&probe, "id = ?", id).Error

		// 与投稿、注销一致，先锁用户再锁主题。同为管理员的作者和审核人按 ID 顺序加锁。
		userIDs := []uint{adminID}
		lockStrength := "SHARE"
		if approve && probeErr == nil {
			userIDs = append(userIDs, probe.AuthorUserID)
			lockStrength = "NO KEY UPDATE"
		}
		var users []models.User
		if err := tx.Select("id", "account_status", "role", "nickname").
			Clauses(clause.Locking{Strength: lockStrength}).Where("id IN ?", userIDs).Order("id").Find(&users).Error; err != nil {
			return err
		}
		var admin models.User
		for _, user := range users {
			if user.ID == adminID {
				admin = user
				break
			}
		}
		if (admin.AccountStatus != "" && admin.AccountStatus != "active") || (admin.Role != models.RoleAdmin && admin.Role != models.RoleSuperAdmin) {
			return newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "无管理员权限")
		}

		if probeErr != nil {
			if errors.Is(probeErr, gorm.ErrRecordNotFound) {
				return newThemeError(http.StatusNotFound, ThemeCodeNotFound, "", "主题投稿不存在")
			}
			return probeErr
		}
		if probe.AuthorUserID == adminID {
			return newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "管理员不能审核自己的投稿")
		}

		// 先锁版本族根记录，再锁目标记录，消除并发审核 v2/v3 死锁与双 approved 竞态。
		var root models.ThemePack
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&root, "id = ?", probe.FamilyID).Error; err != nil {
			return err
		}
		if (root.Status == models.ThemeStatusRemoved || root.Status == models.ThemeStatusWithdrawn) && root.ID != probe.ID {
			return newThemeError(http.StatusConflict, ThemeCodeConflict, "", "该主题作品已下架或撤回")
		}

		var target models.ThemePack
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&target, "id = ?", id).Error; err != nil {
			return err
		}
		if target.Status != models.ThemeStatusPending {
			return newThemeError(http.StatusConflict, ThemeCodeConflict, "", "该投稿已处理，请刷新后查看")
		}

		now := time.Now()
		if approve {
			var higherOrEqual int64
			if err := tx.Model(&models.ThemePack{}).
				Where("family_id = ? AND status = ? AND version >= ?", target.FamilyID, models.ThemeStatusApproved, target.Version).
				Count(&higherOrEqual).Error; err != nil {
				return err
			}
			if higherOrEqual > 0 {
				return newThemeError(http.StatusConflict, ThemeCodeConflict, "", "已有更高或相同版本上架，不能回退旧版本")
			}

			previous := tx.Model(&models.ThemePack{}).
				Where("family_id = ? AND status = ?", target.FamilyID, models.ThemeStatusApproved).
				Update("status", models.ThemeStatusSuperseded)
			if previous.Error != nil {
				return previous.Error
			}

			var lowerPending []models.ThemePack
			if err := tx.Where("family_id = ? AND status = ? AND version < ?", target.FamilyID, models.ThemeStatusPending, target.Version).
				Order("version ASC").
				Find(&lowerPending).Error; err != nil {
				return err
			}
			if len(lowerPending) > 0 {
				if err := tx.Model(&models.ThemePack{}).
					Where("family_id = ? AND status = ? AND version < ?", target.FamilyID, models.ThemeStatusPending, target.Version).
					Update("status", models.ThemeStatusSuperseded).Error; err != nil {
					return err
				}
				for _, lp := range lowerPending {
					notif := models.Notification{
						UserID:  lp.AuthorUserID,
						Type:    "theme_review",
						Content: fmt.Sprintf("你的主题《%s》v%d 已被 v%d 取代", lp.Name, lp.Version, target.Version),
						FromUID: adminID,
					}
					if err := tx.Create(&notif).Error; err != nil {
						return err
					}
				}
			}

			res := tx.Model(&models.ThemePack{}).
				Where("id = ? AND status = ?", target.ID, models.ThemeStatusPending).
				Updates(map[string]any{
					"status":             models.ThemeStatusApproved,
					"review_reason_code": "",
					"review_note":        note,
					"reviewed_by":        adminID,
					"reviewed_at":        now,
				})
			if res.Error != nil {
				return res.Error
			}
			if res.RowsAffected != 1 {
				return newThemeError(http.StatusConflict, ThemeCodeConflict, "", "状态已变化，请刷新后重试")
			}

			message := fmt.Sprintf("你的主题《%s》v%d 已审核通过并上架", target.Name, target.Version)
			// 根锁保护下，没有旧上架版本被取代才是作品首次上架。
			if previous.RowsAffected == 0 {
				reward := tx.Model(&models.User{}).Where("id = ?", target.AuthorUserID).
					UpdateColumn("exp", gorm.Expr("exp + ?", themeFirstPublishRewardExp))
				if reward.Error != nil {
					return reward.Error
				}
				if reward.RowsAffected != 1 {
					return newThemeError(http.StatusConflict, ThemeCodeConflict, "", "投稿作者已不存在")
				}
				message += fmt.Sprintf("，获得 %d 经验", themeFirstPublishRewardExp)
			}

			if err := tx.Create(&models.AdminLog{
				AdminID:   adminID,
				AdminName: admin.Nickname,
				Action:    "审核通过主题",
				Target:    target.ID,
				Detail:    fmt.Sprintf("%s v%d (%s)", target.Name, target.Version, target.FamilyID),
			}).Error; err != nil {
				return err
			}
			if err := tx.Create(&models.Notification{
				UserID:  target.AuthorUserID,
				Type:    "theme_review",
				Content: message,
				FromUID: adminID,
			}).Error; err != nil {
				return err
			}
		} else {
			res := tx.Model(&models.ThemePack{}).
				Where("id = ? AND status = ?", target.ID, models.ThemeStatusPending).
				Updates(map[string]any{
					"status":             models.ThemeStatusRejected,
					"review_reason_code": reasonCode,
					"review_note":        note,
					"reviewed_by":        adminID,
					"reviewed_at":        now,
				})
			if res.Error != nil {
				return res.Error
			}
			if res.RowsAffected != 1 {
				return newThemeError(http.StatusConflict, ThemeCodeConflict, "", "状态已变化，请刷新后重试")
			}

			reasonText := ThemeReviewReasonMessages[reasonCode]
			detail := reasonText
			if note != "" {
				detail = reasonText + "：" + note
			}
			if err := tx.Create(&models.AdminLog{
				AdminID:   adminID,
				AdminName: admin.Nickname,
				Action:    "拒绝主题投稿",
				Target:    target.ID,
				Detail:    fmt.Sprintf("%s v%d [%s] %s", target.Name, target.Version, reasonCode, note),
			}).Error; err != nil {
				return err
			}
			if err := tx.Create(&models.Notification{
				UserID:  target.AuthorUserID,
				Type:    "theme_review",
				Content: fmt.Sprintf("你的主题《%s》v%d 未通过审核：%s", target.Name, target.Version, detail),
				FromUID: adminID,
			}).Error; err != nil {
				return err
			}
		}

		return tx.First(&updated, "id = ?", target.ID).Error
	})
	if err != nil {
		return nil, err
	}
	return &updated, nil
}

// Withdraw 撤回本人投稿：待审仅撤回单版本；已上架则撤回整个版本族的公开与待审记录。
func (s *ThemePackService) Withdraw(ctx context.Context, id string, userID uint) error {
	id = strings.ToLower(strings.TrimSpace(id))
	if !themeUUIDPattern.MatchString(id) {
		return newThemeError(http.StatusNotFound, ThemeCodeNotFound, "", "主题投稿不存在")
	}
	return s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var probe models.ThemePack
		if err := tx.Where("id = ? AND author_user_id = ?", id, userID).First(&probe).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return newThemeError(http.StatusNotFound, ThemeCodeNotFound, "", "主题投稿不存在")
			}
			return err
		}

		var root models.ThemePack
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&root, "id = ?", probe.FamilyID).Error; err != nil {
			return err
		}
		var target models.ThemePack
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&target, "id = ?", id).Error; err != nil {
			return err
		}

		switch target.Status {
		case models.ThemeStatusPending:
			return tx.Model(&models.ThemePack{}).
				Where("id = ?", target.ID).
				Update("status", models.ThemeStatusWithdrawn).Error
		case models.ThemeStatusApproved:
			return tx.Model(&models.ThemePack{}).
				Where("family_id = ? AND (status IN ? OR id = ?)",
					target.FamilyID,
					[]string{models.ThemeStatusApproved, models.ThemeStatusSuperseded, models.ThemeStatusPending},
					target.FamilyID,
				).
				Update("status", models.ThemeStatusWithdrawn).Error
		default:
			return newThemeError(http.StatusConflict, ThemeCodeConflict, "", "当前状态不支持撤回")
		}
	})
}

// Remove 下架整个版本族并记录原因。
func (s *ThemePackService) Remove(ctx context.Context, familyID string, adminID uint, reasonCode, note string) error {
	familyID = strings.ToLower(strings.TrimSpace(familyID))
	reasonCode = strings.TrimSpace(reasonCode)
	note = strings.TrimSpace(note)

	if !themeUUIDPattern.MatchString(familyID) {
		return newThemeError(http.StatusNotFound, ThemeCodeNotFound, "", "主题不存在")
	}
	if _, ok := ThemeReviewReasonMessages[reasonCode]; !ok {
		return themeFieldError("reasonCode")
	}
	if utf8.RuneCountInString(note) > 500 {
		return themeFieldError("note")
	}

	return s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var admin models.User
		if err := tx.Clauses(clause.Locking{Strength: "SHARE"}).First(&admin, adminID).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "无管理员权限")
			}
			return err
		}
		if (admin.AccountStatus != "" && admin.AccountStatus != "active") || (admin.Role != models.RoleAdmin && admin.Role != models.RoleSuperAdmin) {
			return newThemeError(http.StatusForbidden, ThemeCodeForbidden, "", "无管理员权限")
		}
		return RemoveThemeFamilyInTx(tx, familyID, adminID, admin.Nickname, reasonCode, note)
	})
}

// RemoveThemeFamilyInTx 供管理员下架路由与举报确认治理复用同一把根记录锁。
func RemoveThemeFamilyInTx(tx *gorm.DB, familyID string, adminID uint, adminName, reasonCode, note string) error {
	var root models.ThemePack
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&root, "id = ?", familyID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return newThemeError(http.StatusNotFound, ThemeCodeNotFound, "", "主题不存在")
		}
		return err
	}
	if root.FamilyID != root.ID {
		return newThemeError(http.StatusNotFound, ThemeCodeNotFound, "", "主题不存在")
	}
	now := time.Now()
	if err := tx.Model(&models.ThemePack{}).
		Where("family_id = ?", familyID).
		Updates(map[string]any{
			"status":             models.ThemeStatusRemoved,
			"review_reason_code": reasonCode,
			"review_note":        note,
			"reviewed_by":        adminID,
			"reviewed_at":        now,
		}).Error; err != nil {
		return err
	}
	reasonText := ThemeReviewReasonMessages[reasonCode]
	if reasonText == "" {
		reasonText = reasonCode
	}
	detail := reasonText
	if note != "" {
		detail = detail + "：" + note
	}
	if err := tx.Create(&models.AdminLog{
		AdminID:   adminID,
		AdminName: adminName,
		Action:    "下架主题",
		Target:    familyID,
		Detail:    detail,
	}).Error; err != nil {
		return err
	}
	return tx.Create(&models.Notification{
		UserID:  root.AuthorUserID,
		Type:    "theme_review",
		Content: fmt.Sprintf("你的主题《%s》已被下架：%s", root.Name, detail),
		FromUID: adminID,
	}).Error
}

const ThemeCardPrice = 3

func CanDownloadTheme(db *gorm.DB, userID uint, pack models.ThemePack) (bool, error) {
	if pack.AuthorUserID == userID {
		return true, nil
	}
	var count int64
	err := db.Model(&models.ThemePurchase{}).Where("user_id = ? AND family_id = ?", userID, pack.FamilyID).Count(&count).Error
	return count > 0, err
}

// 旧版只保留设备安装记录，移动网页没有安装时间。服务端仅认可升级前实际上架的同款版本。
type InstalledThemeClaim struct {
	Version     int        `json:"version" binding:"min=1"`
	InstalledAt *time.Time `json:"installedAt"`
}

func (claim InstalledThemeClaim) valid(tx *gorm.DB, familyID string) (bool, error) {
	var migration models.AppSchemaMigration
	if err := tx.First(&migration, "version = ?", models.CheckInWeeklyCardMigrationVersion).Error; err != nil {
		return false, err
	}
	if claim.InstalledAt != nil && claim.InstalledAt.After(migration.AppliedAt) {
		return false, nil
	}
	var count int64
	err := tx.Model(&models.ThemePack{}).
		Where("family_id = ? AND version = ? AND status IN ?", familyID, claim.Version, []string{models.ThemeStatusApproved, models.ThemeStatusSuperseded}).
		Where("reviewed_at <= ? OR (idempotency_key LIKE ? AND source = ? AND created_at <= ?)", migration.AppliedAt, officialThemeReleasePrefix+"%", models.ThemeSourceOfficial, migration.AppliedAt).
		Count(&count).Error
	return count > 0, err
}

// ThemeAccess 以版本族为购买单位。查询和购买都只接受仍在架的作品。
func (s *ThemePackService) ThemeAccess(ctx context.Context, userID uint, familyID string, buy bool, expectedVersion int, claim *InstalledThemeClaim, now time.Time) (owned bool, balance int, err error) {
	err = s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var pack models.ThemePack
		if err := tx.Select("family_id", "author_user_id").Where("family_id = ? AND status = ?", familyID, models.ThemeStatusApproved).First(&pack).Error; err != nil {
			return err
		}
		if buy || claim != nil {
			// 与投稿、审核、注销保持一致，双方互购时按用户 ID 加锁。
			var users []models.User
			if err := tx.Select("id").Where("id IN ? AND COALESCE(account_status,'') IN ?", []uint{userID, pack.AuthorUserID}, []string{"", "active"}).
				Clauses(clause.Locking{Strength: "UPDATE"}).Order("id").Find(&users).Error; err != nil {
				return err
			}
			if len(users) == 0 || (userID != pack.AuthorUserID && len(users) != 2) {
				return gorm.ErrRecordNotFound
			}
		}
		var root models.ThemePack
		query := tx.Select("id", "status")
		if buy || claim != nil {
			query = query.Clauses(clause.Locking{Strength: "UPDATE"})
		}
		if err := query.First(&root, "id = ?", familyID).Error; err != nil {
			return err
		}
		if root.Status == models.ThemeStatusRemoved || root.Status == models.ThemeStatusWithdrawn {
			return gorm.ErrRecordNotFound
		}
		owned, err = CanDownloadTheme(tx, userID, pack)
		if err != nil {
			return err
		}
		if !owned && claim != nil {
			valid, err := claim.valid(tx, familyID)
			if err != nil {
				return err
			}
			if valid {
				if err := tx.Create(&models.ThemePurchase{UserID: userID, FamilyID: familyID, LegacyVersion: claim.Version}).Error; err != nil {
					return err
				}
				owned = true
			}
		} else if buy && !owned {
			// 审核与购买共用作品根锁，避免扣卡时已切换为用户没看过的版本。
			if expectedVersion > 0 {
				var current models.ThemePack
				if err := tx.Select("version").Where("family_id = ? AND status = ?", familyID, models.ThemeStatusApproved).First(&current).Error; err != nil {
					return err
				}
				if current.Version != expectedVersion {
					return newThemeError(http.StatusConflict, ThemeCodeConflict, "version", "作品版本已更新，请查看新版后重新确认")
				}
			}
			if err := SpendMakeupCards(tx, userID, now, ThemeCardPrice); err != nil {
				return err
			}
			if err := tx.Create(&models.ThemePurchase{UserID: userID, FamilyID: familyID}).Error; err != nil {
				return err
			}
			if err := RewardCommunityCard(tx, pack.AuthorUserID, now); err != nil {
				return err
			}
			owned = true
		}
		balance, err = MakeupCardBalance(tx, userID, now)
		return err
	})
	return
}

// IncrementDownload 在无 Range 或 Range 从 0 开始时对版本族根记录累加下载计数。
func (s *ThemePackService) IncrementDownload(ctx context.Context, familyID string) {
	_ = s.DB.WithContext(ctx).Model(&models.ThemePack{}).
		Where("id = ?", familyID).
		UpdateColumn("downloads", gorm.Expr("downloads + 1")).Error
}

// ReadStoredManifest 读取投稿目录下的规范化 manifest.json；旧目录没有单独落盘时从 package.sltheme 读取。
func (s *ThemePackService) ReadStoredManifest(id string) map[string]any {
	if !themeUUIDPattern.MatchString(id) {
		return nil
	}
	manifestPath := filepath.Join(s.root, id, "manifest.json")
	if raw, err := os.ReadFile(manifestPath); err == nil {
		var m map[string]any
		if json.Unmarshal(raw, &m) == nil {
			return m
		}
	}
	pkgPath := filepath.Join(s.root, id, "package.sltheme")
	zr, err := zip.OpenReader(pkgPath)
	if err != nil {
		return nil
	}
	defer zr.Close()
	for _, f := range zr.File {
		if f.Name == "manifest.json" {
			rc, err := f.Open()
			if err != nil {
				return nil
			}
			defer rc.Close()
			var m map[string]any
			if json.NewDecoder(rc).Decode(&m) == nil {
				return m
			}
		}
	}
	return nil
}

// CleanupOrphans 仅清理超过 24 小时的 .stage-* 暂存目录及无有效数据库记录或已撤回的目录。
func (s *ThemePackService) CleanupOrphans(ctx context.Context) error {
	entries, err := os.ReadDir(s.root)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	for _, entry := range entries {
		name := entry.Name()
		if !entry.IsDir() || (!strings.HasPrefix(name, ".stage-") && !themeUUIDPattern.MatchString(name)) {
			continue
		}
		info, err := entry.Info()
		if err != nil {
			return err
		}
		if time.Since(info.ModTime()) < 24*time.Hour {
			continue
		}
		if strings.HasPrefix(name, ".stage-") {
			if err := os.RemoveAll(filepath.Join(s.root, name)); err != nil {
				return err
			}
			continue
		}
		var count int64
		if err := s.DB.WithContext(ctx).Model(&models.ThemePack{}).
			Where("id = ? AND status <> ?", name, models.ThemeStatusWithdrawn).
			Count(&count).Error; err != nil {
			return err
		}
		if count == 0 {
			if err := os.RemoveAll(filepath.Join(s.root, name)); err != nil {
				return err
			}
		}
	}
	return nil
}

func (s *ThemePackService) Maintain(ctx context.Context) {
	ticker := time.NewTicker(time.Hour)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if err := s.CleanupOrphans(ctx); err != nil {
				log.Printf("theme pack maintenance unavailable: %v", err)
			}
		}
	}
}

// WithdrawThemePacksForUser 在账号注销事务中立即撤回本人全部主题投稿并停止公开访问。
func WithdrawThemePacksForUser(tx *gorm.DB, userID uint) error {
	if !tx.Migrator().HasTable(&models.ThemePack{}) {
		return nil
	}
	return tx.Model(&models.ThemePack{}).
		Where("author_user_id = ? AND status <> ?", userID, models.ThemeStatusRemoved).
		Update("status", models.ThemeStatusWithdrawn).Error
}
