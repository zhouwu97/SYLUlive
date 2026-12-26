package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"
	_ "time/tzdata"

	"github.com/gin-gonic/gin"
	"golang.org/x/crypto/bcrypt"

	"gorm.io/driver/postgres"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"gorm.io/gorm/logger"

	"shenliyuan/internal/academiccalendar"
	"shenliyuan/internal/ai"
	"shenliyuan/internal/ai/mcpclient"
	"shenliyuan/internal/campuscats"
	"shenliyuan/internal/clients"

	"shenliyuan/internal/config"

	"shenliyuan/internal/dto"

	"shenliyuan/internal/handlers"

	"shenliyuan/internal/middleware"

	"shenliyuan/internal/models"

	"shenliyuan/internal/services"

	"shenliyuan/internal/tasks"
)

var (
	GitSHA     = "dev"
	BuildTime  = ""
	APIVersion = "v1"
)

func newCampusCatVisionProvider(cfg *config.Config) (*ai.OpenAICompatibleProvider, error) {
	if cfg.AIVisionModel == "" {
		return nil, nil
	}
	// 猫照仅发往识图专用网关；不借用聊天凭据，也不跟随外部重定向。
	return ai.NewOpenAICompatibleProvider(cfg.AIVisionBaseURL, cfg.AIVisionAPIKey, cfg.AIVisionModel, "", &http.Client{
		Timeout:       time.Duration(cfg.AIRequestTimeoutSeconds) * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	})
}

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

type examPaperStorageJobAttemptProcessor interface {
	ProcessJob(context.Context, uint) error
}

type gracefulHTTPServer interface {
	ListenAndServe() error
	Shutdown(context.Context) error
}

// newExamPaperStorageJobAttempt 创建上传事务提交后的即时认领回调。
func newExamPaperStorageJobAttempt(processor examPaperStorageJobAttemptProcessor) services.ExamPaperStorageJobAttempt {
	return func(jobID uint) error {
		ctx, cancel := context.WithTimeout(context.Background(), examPaperStorageJobAttemptTimeout)
		defer cancel()
		return processor.ProcessJob(ctx, jobID)
	}
}

func serveUntilShutdown(ctx context.Context, server gracefulHTTPServer, shutdownTimeout time.Duration) error {
	serveErr := make(chan error, 1)
	go func() { serveErr <- server.ListenAndServe() }()
	select {
	case err := <-serveErr:
		if errors.Is(err, http.ErrServerClosed) {
			return nil
		}
		return err
	case <-ctx.Done():
	}

	shutdownCtx, cancel := context.WithTimeout(context.Background(), shutdownTimeout)
	defer cancel()
	shutdownErr := server.Shutdown(shutdownCtx)
	select {
	case err := <-serveErr:
		if shutdownErr != nil {
			return shutdownErr
		}
		if err != nil && !errors.Is(err, http.ErrServerClosed) {
			return err
		}
		return nil
	case <-shutdownCtx.Done():
		if shutdownErr != nil {
			return shutdownErr
		}
		return shutdownCtx.Err()
	}
}

func main() {
	// 校历、课表、每日经验与竞赛截止时间都按上海自然日计算。初始化失败会让
	// time.Local 保持容器默认值（通常是 UTC），之后所有"自然日"截断都会静默
	// 错 8 小时（每日额度在北京时间 08:00 翻页、截止时间提前/延后 8 小时），
	// 因此这里必须 fail-fast，而不是打条日志继续启动。
	if err := academiccalendar.InitializeTimezone(); err != nil {
		log.Fatalf("[ACADEMIC_CALENDAR_TIMEZONE_UNAVAILABLE] %v", err)
	}

	cfg := config.Load()
	middleware.SetLegalConsentEnforcement(cfg.LegalConsentEnforcement)
	appCtx, stopApp := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stopApp()

	// 确保上传目录存在

	os.MkdirAll(cfg.UploadDir, 0755)
	if err := os.MkdirAll(cfg.CompetitionAwardEvidenceDir, 0o700); err != nil {
		log.Fatal("创建竞赛证明材料私有目录失败:", err)
	}

	var db *gorm.DB

	var err error

	if strings.TrimSpace(cfg.DSN) == "" {
		log.Fatal("DSN 不能为空，后端仅支持 PostgreSQL")
	}

	db, err = gorm.Open(postgres.Open(cfg.DSN), &gorm.Config{
		// 日志使用参数化形式输出 SQL：SQL 语句本体（含表名/列名）保留，绑定值不落日志。
		// 否则 GORM 的错误日志会把帖子正文、联系方式、邮箱等绑定值内联打印出来，
		// 出现“HTTP 响应脱敏了、日志却把请求体完整写出来”的旁路泄漏。
		Logger: logger.New(log.New(os.Stdout, "\r\n", log.LstdFlags), logger.Config{
			SlowThreshold:             200 * time.Millisecond,
			LogLevel:                  logger.Warn,
			IgnoreRecordNotFoundError: true,
			ParameterizedQueries:      true,
		}),
	})
	if err != nil {
		log.Fatal("数据库连接失败:", err)
	}
	log.Println("使用 PostgreSQL 数据库")

	// 注册全局 GORM 错误日志钩子 (安全网)
	logDBError := func(db *gorm.DB) {
		if db.Error != nil && !errors.Is(db.Error, gorm.ErrRecordNotFound) {
			log.Printf("[DB_ERROR] table=%s statement=%s err=%v", db.Statement.Table, db.Statement.SQL.String(), db.Error)
		}
	}
	db.Callback().Query().After("gorm:query").Register("audit:log_errors_query", logDBError)
	db.Callback().Create().After("gorm:create").Register("audit:log_errors_create", logDBError)
	db.Callback().Update().After("gorm:update").Register("audit:log_errors_update", logDBError)
	db.Callback().Delete().After("gorm:delete").Register("audit:log_errors_delete", logDBError)
	db.Callback().Row().After("gorm:row").Register("audit:log_errors_row", logDBError)
	db.Callback().Raw().After("gorm:raw").Register("audit:log_errors_raw", logDBError)

	// 自动迁移

	if err := models.NormalizeConversationPairs(db); err != nil {
		log.Fatalf("failed to normalize legacy conversations: %v", err)
	}
	if err := models.PrepareCompetitionCatalogMigration(db); err != nil {
		log.Fatal("竞赛目录预迁移失败:", err)
	}
	// 空库首次启动时这两张表由 AutoMigrate 新建，其约束和迁移记录在下方直接补齐；已有库仍走版本化迁移。
	freshAIUserPermissions := !db.Migrator().HasTable(&models.AIUserPermission{})
	freshCompetitionCalendar := !db.Migrator().HasTable(&models.UserCompetitionCalendarItem{})

	if err := db.AutoMigrate(
		&models.User{},
		&models.AcademicIdentityBinding{},
		&models.AcademicAccountConfig{},
		&models.AcademicConfigReceipt{},
		&models.AcademicIdentityChallenge{},
		&models.IntegrationDeviceRequest{}, &models.IntegrationBinding{},
		&models.IntegrationCredential{}, &models.IntegrationAction{},
		&models.ManagedBot{},
		&models.IntegrationAudit{}, &models.IntegrationRateBucket{},
		&models.EmailVerificationChallenge{},
		&models.EmailVerificationRequest{},
		&models.VerificationAttemptBucket{},
		&models.VerificationAttempt{},
		&models.SecurityEvent{},
		&models.SecurityBlock{},
		&models.AccountSecurityAuditLog{},
		&models.IdempotencyRecord{},
		&models.FeedbackSubmission{},
		&models.LoginThrottleRecord{},
		&models.RefreshToken{},

		&models.UserLegalConsent{},

		&models.PersonalDataRequest{},
		&models.EduCredentialCleanupJob{},
		&models.AcademicSnapshot{},
		&models.PersonalUploadedSnapshot{},
		&models.AIUserPermission{},
		&models.AIScopedGrant{},
		&models.AIRunConsent{},
		&models.UserDevice{},
		&models.PushDevice{},
		&models.DeviceToolJob{},

		&models.Post{},
		&models.PostBookmark{},
		&models.Topic{},
		&models.PostTopic{},
		&models.Poll{},
		&models.PollOption{},
		&models.PollBallot{},
		&models.PollBallotChoice{},

		&models.WaterSection{},

		&models.WaterSectionIconReview{},

		&models.WaterSectionTag{},

		&models.WaterSectionModerator{},

		&models.WaterSectionPin{},

		&models.WaterSectionFeaturedPost{},

		// 水帖版块等级 / 经验 / 称号
		&models.WaterSectionUserStat{},
		&models.WaterSectionExpLog{},
		&models.WaterSectionLevelTitle{},
		&models.WaterSectionFollow{},

		&models.WaterSectionMute{},

		&models.WaterModerationLog{},

		&models.PostImage{},
		&models.WaterTeamRecruitment{},
		&models.WaterTeamApplication{},
		&models.FeaturedApplication{},
		&models.CollaborationApplication{},
		&models.PostRevisionProposal{},
		&models.ReputationLog{},

		&models.Reply{},

		&models.ReplyImage{},

		&models.Like{},

		&models.File{},
		&models.FileUploadGrant{},
		&models.ImageVariant{},
		&models.UserEmojiAsset{},
		&models.UserEmojiFavorite{},
		&models.CommunityEmojiPack{},
		&models.CommunityEmojiPackAsset{},
		&models.EmojiCreator{},
		&models.ThemePack{},

		&models.ExamPaper{},

		&models.ExamPaperUploadSession{},

		&models.ExamPaperStorageJob{},

		&models.Conversation{},

		&models.Message{},

		&models.Announcement{},

		&models.Report{},
		&models.PostRectificationReview{},

		&models.Appeal{},

		&models.AppealVote{},

		&models.Invitation{},

		&models.InvitationVote{},

		&models.AdminActionLog{},

		&models.Tutorial{},

		&models.Teacher{},

		&models.TeacherRating{},
		&models.TeacherRatingVote{},

		&models.UserViolation{},

		&models.AdminLog{},

		&models.AnnouncementRead{},

		&models.Major{},

		&models.MajorRating{},
		&models.MajorRatingVote{},

		&models.AdminVote{},

		&models.AdminRemovalVote{},

		&models.Notification{},

		&models.ExpLog{},

		&models.LotteryEvent{},

		&models.LotteryParticipant{},

		&models.LotteryWinner{},

		&models.SystemConfig{},
		&models.Canteen{},
		&models.CanteenRating{},
		&models.CanteenRatingVote{},
		&models.CanteenDish{},
		&models.CanteenDishPhoto{},
		&models.CanteenRatingDishRecommendation{},
		&models.CanteenReviewEvent{},
		&models.CanteenReviewEventDish{},
		&models.CanteenReviewEventVote{},
		&models.CanteenDishReviewEvent{},
		&models.CanteenDishRatingSummary{},
		&models.CanteenDishAlias{},
		&models.CanteenSanction{},
		&models.UserFollow{},

		// Feed 推荐系统（FEED-1 / FEED-2 / FEED-4）
		&models.FeedFeedback{},
		&models.FeedSnapshot{},
		&models.UserHiddenAuthor{},
		&models.FeedImpression{},
		&models.FeedDailyMetrics{},
		&models.FeedRankTrace{},

		// 校园资讯
		&models.CampusArticle{},
		&models.JWCSyncState{},
		&models.CampusSyncSchedule{},
		&models.CompetitionCategory{},
		&models.CompetitionCatalogPackage{},
		&models.CompetitionCatalogAuditLog{},
		&models.CompetitionCatalogLegacyMapping{},
		&models.CompetitionLegacyDuplicateResolution{},
		&models.CompetitionCatalogActivationSnapshot{},
		&models.CompetitionEvent{},
		&models.CompetitionEventAttachment{},
		&models.UserCompetitionCalendar{},
		&models.UserCompetitionCalendarItem{},
		&models.CalendarShareSnapshot{},
		&models.CalendarShareSnapshotItem{},
		&models.CompetitionImportBatch{},
		&models.UserCompetitionPreference{},
		&models.UserCompetitionProfile{},
		&models.CompetitionRecommendationSnapshot{},
		&models.CompetitionCandidateSignals{},
		&models.CompetitionRankTrace{},
		&models.AIActionDraft{},
		&models.AIActionAuditLog{},
		&models.UserCalendar{},
		&models.UserCalendarEvent{},
		&models.UserCalendarReminder{},
		&models.UserCalendarActionDraft{},
		&models.UserCalendarActionAudit{},
		&models.UserCalendarActionMigrationConflict{},
		&models.UserCompetitionAward{},
		&models.CompetitionAwardVerificationLog{},
		&models.CompetitionAwardEvidenceFile{},
		&models.CompetitionAwardEvidence{},
		&models.CompetitionAwardEvidenceAccessLog{},
		&models.CampusCalendar{},
		&models.AIKnowledgeDocument{},
		&models.AIKnowledgeAuditLog{},

		// 应用内更新：APK 发布记录
		&models.AppRelease{},

		// 反馈工单系统
		&models.FeedbackTicket{},
		&models.FeedbackMessage{},
		&models.FeedbackAttachment{},
		&models.FeedbackStatusHistory{},
	); err != nil {

		log.Fatal("数据库迁移失败:", err)

	}
	if err := models.EnsureCompetitionSignalIndexes(db); err != nil {
		log.Fatal("竞赛埋点唯一索引迁移失败:", err)
	}
	// 定期启动清理已过期且已失效一段时间的刷新凭据，避免长期累积。
	if err := db.Where("expires_at < ?", time.Now().Add(-7*24*time.Hour)).Delete(&models.RefreshToken{}).Error; err != nil {
		log.Printf("清理过期刷新凭据失败: %v", err)
	}
	go func() {
		ticker := time.NewTicker(6 * time.Hour)
		defer ticker.Stop()
		for range ticker.C {
			if err := db.Where("expires_at < ?", time.Now().Add(-7*24*time.Hour)).Delete(&models.RefreshToken{}).Error; err != nil {
				log.Printf("定期清理过期刷新凭据失败: %v", err)
			}
		}
	}()
	if err := models.MigrateLaundry(db); err != nil {
		log.Fatal("洗衣登记迁移失败:", err)
	}
	if err := services.MigrateAcademicIdentities(db); err != nil {
		log.Fatal("学生身份回填失败:", err)
	}
	if err := services.SeedAcademicAccountConfigs(db); err != nil {
		log.Fatal("教务账号配置回填失败:", err)
	}
	if err := services.MigrateAccountLoginAliases(db); err != nil {
		log.Fatal("历史登录名迁移失败:", err)
	}
	if err := models.EnsureCanteenDishSchema(db); err != nil {
		log.Fatal("食堂菜品索引迁移失败:", err)
	}
	if err := models.MigratePendingDishesAndPhotos(db); err != nil {
		log.Fatal("食堂菜品与实拍历史数据迁移失败:", err)
	}
	if err := models.MigrateCanteenLocations(db); err != nil {
		log.Fatal("食堂位置与店名索引迁移失败:", err)
	}
	if freshAIUserPermissions {
		if err := models.CreateAIUserPermissionChecks(db); err != nil {
			log.Fatal("新建 AI 授权表约束失败:", err)
		}
	}
	if err := models.ValidateAIUserPermissionSchema(db); err != nil {
		log.Fatal("AI_PERMISSION_SCHEMA_INVALID:", err)
	}
	if err := models.EnsureDeviceToolJobIndexes(db); err != nil {
		log.Fatal("设备 Agent 任务索引迁移失败:", err)
	}
	if err := ensureUserCalendarReminderLiveUniqueIndex(db); err != nil {
		log.Fatal("个人日历提醒唯一索引迁移失败:", err)
	}
	if err := models.EnsurePushDeviceIndexes(db); err != nil {
		log.Fatal("推送设备唯一索引迁移失败:", err)
	}
	if err := ensureUserCalendarAgentActionUniqueIndex(db); err != nil {
		log.Fatal("个人日历 Agent 动作幂等索引迁移失败:", err)
	}
	if err := ensureSecurityHardeningSchema(db); err != nil {
		log.Fatal("安全加固数据库迁移失败:", err)
	}
	if migrated, err := services.MigrateLegacyGIFAvatars(db, cfg.UploadDir); err != nil {
		log.Fatal("历史 GIF 头像迁移失败:", err)
	} else if migrated.AnimationReady+migrated.CoverOnly+migrated.DefaultAvatar > 0 {
		log.Printf("[AVATAR_MIGRATION] 动图=%d 静态封面=%d 默认头像=%d", migrated.AnimationReady, migrated.CoverOnly, migrated.DefaultAvatar)
	}
	if err := models.BackfillCompetitionCatalogMetadata(db); err != nil {
		log.Fatal("竞赛目录兼容数据回填失败:", err)
	}
	accountRepair, err := models.RepairLegacyAccountIdentityState(db)
	if err != nil {
		log.Fatal("历史账号身份状态修复失败:", err)
	}
	if accountRepair.VerifiedStudents > 0 || accountRepair.RestoredAuthorizations > 0 {
		log.Printf("历史账号身份状态已修复: verified_students=%d restored_authorizations=%d",
			accountRepair.VerifiedStudents, accountRepair.RestoredAuthorizations)
	}
	// 新推送授权默认关闭，旧 Token 不得被视为用户已主动同意。
	if err := db.Model(&models.User{}).
		Where("push_data_processing_enabled = ?", false).
		Updates(map[string]interface{}{
			"device_token":         "",
			"push_installation_id": "",
			"push_notice_version":  "",
			"push_enabled_at":      nil,
		}).Error; err != nil {
		log.Fatal("历史推送 Token 清理失败:", err)
	}
	// 旧客户端的一次性六项确认只保留为历史捆绑证据，不能升级成独立功能授权。
	if err := models.MarkLegacyBundledConsents(db); err != nil {
		log.Fatal("历史捆绑授权标记失败:", err)
	}
	if err := models.BackfillLegacyMarketContacts(db); err != nil {
		log.Fatal("历史集市联系方式回填失败:", err)
	}
	if err := models.EnsureMarketExpiry(db); err != nil {
		log.Fatal("历史集市有效期回填失败:", err)
	}
	// 退役类型通知（集市广播、食堂待审等）仅为历史数据，查询已过滤，启动时分批清除。
	if purged, err := models.PurgeRetiredNotifications(db); err != nil {
		log.Printf("[DB_WARN] 退役通知清理失败（不影响启动）: %v", err)
	} else if purged > 0 {
		log.Printf("已清理退役通知 %d 条", purged)
	}

	if err := models.EnsureExamPaperIndexes(db); err != nil {
		log.Fatal("试卷索引迁移失败:", err)
	}
	if err := models.EnsureCheckInSchema(db); err != nil {
		log.Fatal("签到系统迁移失败:", err)
	}
	if err := models.EnsureCampusCalendarIndexes(db); err != nil {
		log.Fatal("校历索引迁移失败:", err)
	}
	if err := models.EnsureCanteenOperatingStatusSchema(db); err != nil {
		log.Fatal("食堂营业状态迁移失败:", err)
	}
	if err := models.EnsureCanteenRatingRecommendationSchema(db); err != nil {
		log.Fatal("食堂评价菜品推荐约束迁移失败:", err)
	}
	if err := models.EnsureCanteenReviewSchema(db); err != nil {
		log.Fatal("食堂评价 V2 结构迁移失败:", err)
	}
	if err := ensureAppReleaseIndexes(db); err != nil {
		log.Fatal("应用发布索引迁移失败:", err)
	}

	if err := models.EnsureConversationIndexes(db); err != nil {
		log.Fatal("私信索引迁移失败:", err)
	}
	if err := models.ApplyCompetitionRatingMigration(db); err != nil {
		log.Fatal("竞赛评级字段迁移失败:", err)
	}
	if freshCompetitionCalendar {
		if _, err := models.ApplyCompetitionCalendarDedupMigration(db); err != nil {
			log.Fatal("新建竞赛计划去重迁移失败:", err)
		}
	}
	if err := models.VerifyCompetitionCalendarDedupMigration(db); err != nil {
		log.Fatal("竞赛计划数据约束未就绪:", err)
	}
	if err := models.EnsureCompetitionCategories(db); err != nil {
		log.Fatal("竞赛分类种子初始化失败:", err)
	}
	if err := models.EnsureWaterSections(db); err != nil {
		log.Fatal("初始化默认版块失败:", err)
	}
	if err := models.MigrateLegacyTeamRecruitmentTag(db); err != nil {
		log.Fatal("迁移历史组队标签失败:", err)
	}
	if err := models.ValidateNoDuplicateTeamTags(db); err != nil {
		log.Fatal("校验重复组队标签失败:", err)
	}
	if err := models.EnsureWaterTeamSchema(db); err != nil {
		log.Fatal("确保组队模块数据库约束失败:", err)
	}
	if err := ensureFeatureCollaborationIndexes(db); err != nil {
		log.Fatal("精华共同创作索引迁移失败:", err)
	}
	if err := ensurePostMarketTagsColumn(db); err != nil {
		log.Fatal("商品交易选项字段迁移失败:", err)
	}
	if err := ensurePostPinColumns(db); err != nil {
		log.Fatal("帖子置顶字段迁移失败:", err)
	}
	if err := ensurePostActivitySchema(db); err != nil {
		log.Fatal("帖子活跃时间迁移失败:", err)
	}
	if err := models.EnsurePollSchema(db); err != nil {
		log.Fatal("投票系统数据库约束未就绪:", err)
	}
	if err := models.EnsureRatingInteractionSchema(db); err != nil {
		log.Fatal("评价交互系统数据库约束未就绪:", err)
	}
	if err := models.EnsureCourseEvaluationSchema(db); err != nil {
		log.Fatal("课程评价系统数据库约束未就绪:", err)
	}
	if err := models.EnsureTeacherGovernanceSchema(db); err != nil {
		log.Fatal("教师治理数据库约束未就绪:", err)
	}

	// 回填旧公告的缺失字段默认值（公告模型新增 Status/DisplayMode/Priority）
	announcementBackfills := []struct {
		name      string
		statement string
	}{
		{name: "status", statement: `UPDATE announcements SET status = 'published' WHERE status = ''`},
		{name: "display_mode", statement: `UPDATE announcements SET display_mode = 'center' WHERE display_mode = ''`},
		{name: "priority", statement: `UPDATE announcements SET priority = 'normal' WHERE priority = ''`},
	}
	for _, backfill := range announcementBackfills {
		if err := db.Exec(backfill.statement).Error; err != nil {
			log.Fatal("公告字段回填失败（", backfill.name, "): ", err)
		}
	}

	// 全表统计回算不应阻塞服务启动；需要修复历史数据时使用独立运维任务执行。
	log.Println("跳过启动期全表统计回算")

	// 确保默认超级管理员

	ensureSystemSuperAdmin(db, cfg.SuperAdminID, cfg.SuperAdminPass)
	securityEvents := services.NewSecurityEventService(db, cfg.SecurityEventHMACSecret, time.Now)
	securityIPLocator, locationErr := services.NewOfflineSecurityIPLocator(cfg.SecurityIPV4DBPath, cfg.SecurityIPV6DBPath)
	if locationErr != nil {
		log.Printf("SECURITY_IP_LOCATION_DEGRADED 离线归属地查询降级: %v", locationErr)
	}
	if err := securityEvents.SetSourceAttributionValidFrom(cfg.SecurityAttributionValidFrom); err != nil {
		log.Printf("SECURITY_SOURCE_ATTRIBUTION_VALID_FROM 无效，将不标记历史归因起点: %v", err)
	}
	// 高危安全事件的外部主动告警：没有它，管理员不打开安全中心就不会知道出了事。
	// 只做「高危/严重 -> 去重冷却 -> 一封邮件」，规模不需要 SIEM，但必须真的会把人叫醒。
	if emails := cfg.SecurityAlertEmails; len(emails) > 0 {
		alerts := services.NewSecurityAlertService(
			services.NewSMTPSecurityAlertMailer(services.SMTPConfig{
				Host: cfg.SMTPHost, Port: cfg.SMTPPort, User: cfg.SMTPUser, Pass: cfg.SMTPPass, From: cfg.SMTPFrom,
			}), emails, time.Now)
		securityEvents.SetAlertService(alerts)
		if alerts.Configured() {
			log.Printf("SECURITY_ALERTS_ENABLED recipients=%d", len(emails))
		} else {
			log.Println("SECURITY_ALERTS_NOT_CONFIGURED 请同时配置有效收件人和 SMTP 发件参数")
		}
	} else {
		log.Println("SECURITY_ALERTS_DISABLED 未配置 SECURITY_ALERT_EMAILS，高危事件只入库、不会主动通知")
	}
	if err := services.PurgeSecurityData(db, time.Now()); err != nil {
		log.Printf("清理安全账本失败: %v", err)
	}
	go func() {
		ticker := time.NewTicker(12 * time.Hour)
		defer ticker.Stop()
		for now := range ticker.C {
			if err := services.PurgeSecurityData(db, now); err != nil {
				log.Printf("清理安全账本失败: %v", err)
			}
		}
	}()

	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{
		Level: slog.LevelInfo,
	})))
	r := gin.New()
	r.Use(middleware.RequestTraceMiddleware(), gin.Recovery())
	if err := r.SetTrustedProxies(cfg.TrustedProxyCIDRs); err != nil {
		log.Fatal("配置可信代理网段失败:", err)
	}
	if cfg.SecurityBlockEnabled {
		log.Println("安全来源封禁已启用；数据库异常时按 fail-open 处理并暴露 degraded 健康状态")
		r.Use(middleware.SecurityBlockMiddleware(securityEvents))
	} else {
		log.Println("安全来源封禁当前关闭：请完成 schema smoke 与真实 IP 验收后设置 SECURITY_BLOCK_ENABLED=true")
	}

	// CORS 仅允许显式配置的可信来源，生产环境不能反射任意 Origin。
	allowedOrigins := make(map[string]struct{})
	var allowedOriginList []string
	addAllowedOrigin := func(origin string) {
		if origin = strings.TrimSpace(origin); origin != "" {
			if _, exists := allowedOrigins[origin]; !exists {
				allowedOrigins[origin] = struct{}{}
				allowedOriginList = append(allowedOriginList, origin)
			}
		}
	}
	for _, origin := range strings.Split(os.Getenv("CORS_ALLOW_ORIGINS"), ",") {
		addAllowedOrigin(origin)
	}
	if len(allowedOrigins) == 0 && os.Getenv("GIN_MODE") != "release" {
		addAllowedOrigin("http://localhost:3000")
		addAllowedOrigin("http://localhost:8080")
	}
	r.Use(func(c *gin.Context) {
		c.Writer.Header().Add("Vary", "Origin")
		origin := c.GetHeader("Origin")
		if origin != "" {
			if _, allowed := allowedOrigins[origin]; !allowed {
				if c.Request.Method == "OPTIONS" {
					c.AbortWithStatus(http.StatusForbidden)
					return
				}
				c.Next()
				return
			}
			c.Header("Access-Control-Allow-Origin", origin)
			c.Header("Access-Control-Allow-Credentials", "true")
		}

		c.Header("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")

		c.Header("Access-Control-Allow-Headers", "Content-Type, Authorization, Idempotency-Key, X-Expected-App-User, X-Request-ID, X-Requested-With, X-Auth-Transport, X-App-Platform, X-App-Channel, X-App-Version-Name, X-App-Version-Code")
		c.Header("Access-Control-Expose-Headers", "X-Request-ID")

		if c.Request.Method == "OPTIONS" {

			c.AbortWithStatus(204)

			return

		}

		c.Next()

	})
	// CORS 只控制浏览器读取响应；写入还必须校验 Origin，并兼容显式允许的独立 Web 入口。
	r.Use(middleware.BrowserOriginGuard(allowedOriginList...))
	// 公开高成本读取接口单独限流，避免把读滥用塞进来源封禁查询，
	// 也避免攻击者用大量 GET 请求直接放大帖子和搜索查询。
	r.Use(middleware.ReadAbuseRateLimitMiddleware(
		120,
		time.Minute,
		"/api/search",
		"/api/topics/search",
		"/api/topics/recommend",
	))

	// 学校个人能力退役闸门必须先于版本检查、请求体限制和幂等性读取，
	// 确保旧教务请求连 body 都不会进入 Go 处理链路。
	r.Use(middleware.SchoolAuthorityRetirementGate(cfg.SchoolAuthorityRetired))
	r.Use(middleware.SchoolLegacySecretsFreezeGate(cfg.SchoolLegacySecretsFrozen))

	// 私聊整体下线闸门同样前置：关闭期间私聊请求不进入认证、版本检查和幂等读取，
	// 保证旧客户端无法通过任何 /api/messages 路径读写内容或建立实时通道。
	r.Use(middleware.PrivateChatRetirementGate(cfg.PrivateChatDisabled))

	// 法律页面无需登录和客户端版本头，供浏览器、下载页和分享页访问。
	registerLegalDocumentRoutes(r)
	registerAppAssets(r)
	// 公共表情使用内容寻址 ID，可长期缓存且不依赖登录态或版本请求头。
	r.GET("/stickers/:id", handlers.ServeSticker)
	r.HEAD("/stickers/:id", handlers.ServeSticker)

	// 最低支持版本拦截位于 CORS 之后、业务路由之前。公开更新接口和迁移期
	// 登录接口由中间件内部放行，避免用户在被拦截后无法获得新安装包。
	r.Use(middleware.AppVersionMiddleware(
		db,
		cfg.AppUpdateEnforcementEnabled,
		cfg.AllowMissingVersionHeaders,
	))
	// 全局请求体上限必须先于幂等性读取和业务 multipart 解析；特殊上传路径
	// 使用独立上限，普通 JSON 请求保持 1 MiB。
	r.Use(middleware.RequestBodyLimitMiddleware(
		1<<20,
		middleware.BodyLimitRule{Prefix: "/api/upload", Limit: cfg.MaxFileSize + 2<<20},
		middleware.BodyLimitRule{Prefix: "/api/upload_multiple", Limit: 9*cfg.MaxFileSize + 5<<20},
		// 机器人图片走独立上传接口，与 handler 内的 MaxBytesReader 保持同一上限。
		middleware.BodyLimitRule{Prefix: "/api/integrations/v1/bot/media", Limit: (4 << 20) + (64 << 10)},
		middleware.BodyLimitRule{Prefix: "/api/emoji/submissions", Limit: services.EmojiPackMaxUploadBytes},
		middleware.BodyLimitRule{Prefix: "/api/themes/submissions", Limit: services.ThemePackMaxRequestBodyBytes},
		middleware.BodyLimitRule{Prefix: "/api/exam-papers", Limit: services.ExamPaperMaxRequestBodySize},
		middleware.BodyLimitRule{Prefix: "/api/admin/ai/knowledge/import", Limit: 9 << 20},
		middleware.BodyLimitRule{Prefix: "/api/ai/schedule-import", Limit: handlers.ScheduleImportBodyLimit},
		middleware.BodyLimitRule{Prefix: "/api/ai/exam-import", Limit: handlers.ScheduleImportBodyLimit},
		middleware.BodyLimitRule{Prefix: "/api/campus-cats/recognitions", Limit: campuscats.BodyLimit},
		middleware.BodyLimitRule{Prefix: "/api/super/app-releases", Limit: cfg.AppReleaseMaxSize + 2<<20},
	))
	// 只有显式携带 Idempotency-Key 的写请求才会建立记录；无键旧客户端保持兼容。
	r.Use(middleware.IdempotencyMiddlewareWithJWT(db, cfg.JWTSecret))
	withSchoolRetirement := func(handlers ...gin.HandlerFunc) []gin.HandlerFunc {
		if cfg.SchoolAuthorityRetired {
			return append([]gin.HandlerFunc{middleware.SchoolAuthorityRetiredMiddleware}, handlers...)
		}
		return handlers
	}

	// 初始化跨服务和邮件配置。生产身份数据迁移仍由显式 SQL 完成。
	handlers.EduServiceConfig.BaseURL = cfg.EduServiceURL
	handlers.EduServiceConfig.Token = cfg.EduServiceToken
	handlers.VerifyCodeConfig.SMTPHost = cfg.SMTPHost
	handlers.VerifyCodeConfig.SMTPPort = cfg.SMTPPort
	handlers.VerifyCodeConfig.SMTPUser = cfg.SMTPUser
	handlers.VerifyCodeConfig.SMTPPass = cfg.SMTPPass
	handlers.VerifyCodeConfig.SMTPFrom = cfg.SMTPFrom
	verificationMailer := services.NewSMTPVerificationMailer(services.SMTPConfig{
		Host: cfg.SMTPHost, Port: cfg.SMTPPort, User: cfg.SMTPUser, Pass: cfg.SMTPPass, From: cfg.SMTPFrom,
	})
	emailVerification := services.NewEmailVerificationService(
		db,
		verificationMailer,
		cfg.JWTSecret,
		time.Now,
	)
	emailVerification.SetSecurityEventService(securityEvents)
	// 验证码挑战与 SMTP 投递必须共享同一次请求的结果语义：如果进程在
	// 内存队列消费前退出，异步队列会留下用户永远收不到的有效验证码。
	// 当前生产链路使用服务内置的超时同步发送；需要可恢复异步投递时应先接入
	// 数据库 outbox，再重新启用 VerificationMailDispatcher。

	// 初始化处理器

	academicSnapshotService := services.NewAcademicSnapshotService(db, time.Now)
	personalSnapshotService := services.NewPersonalSnapshotService(db, time.Now)
	var eduCredentialCleanupJobs *services.EduCredentialCleanupJobService
	var eduBindingRecovery *services.EduBindingRecoveryService
	var eduFetchOrchestrator *services.EduFetchOrchestrator
	if !cfg.SchoolAuthorityRetired {
		eduCredentialCleanupJobs = services.NewEduCredentialCleanupJobService(db, handlers.PythonEduCredentialCleanupRemote{}, time.Now)
		eduBindingRecovery = services.NewEduBindingRecoveryService(db, handlers.PythonEduBindingRecoveryRemote{}, eduCredentialCleanupJobs, time.Now)
		eduClient := clients.NewEduClient(clients.EduClientOptions{
			BaseURL: func() string { return cfg.EduServiceURL },
			Token:   func() string { return cfg.EduServiceToken },
		})
		eduFetchOrchestrator = services.NewEduFetchOrchestrator(
			db,
			eduClient,
			academicSnapshotService,
			services.EduFetchOrchestratorOptions{},
		)
	} else {
		// 退役状态不初始化任何个人教务客户端或远端抓取编排器。
		log.Println("个人教务能力已退役，跳过教务客户端初始化")
	}
	authHandler := handlers.NewAuthHandlerWithEmailVerificationAndCleanup(db, cfg.JWTSecret, emailVerification, eduCredentialCleanupJobs)
	var integrationHandler *handlers.IntegrationHandler
	if cfg.IntegrationsEnabled {
		integrationHandler = handlers.NewIntegrationHandler(db, handlers.IntegrationOptions{
			PublicOrigin: cfg.IntegrationPublicOrigin, ProposalsEnabled: cfg.IntegrationProposalsEnabled, OwnerPublishEnabled: cfg.IntegrationOwnerPublishEnabled,
			AutoReplyEnabled:    cfg.IntegrationAutoReplyEnabled,
			AutoPostEnabled:     cfg.IntegrationAutoPostEnabled,
			PersonalDataEnabled: cfg.IntegrationPersonalDataEnabled,
			AfterReplyCommit: func(n models.Notification) {
				handlers.SendJPushNotification(cfg.JPushAppKey, cfg.JPushMasterSecret, db, n.UserID, n.FromUID, n.RelatedID, n.PostID, n.Content)
			},
		})
		integrationHandler.Register(r, cfg.JWTSecret)
	}
	// 关闭功能开关也继续清理历史凭证与过期草稿。
	go func() {
		clean := func() {
			ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
			defer cancel()
			if err := services.NewIntegrationAuthService(db).Purge(ctx); err != nil {
				log.Printf("[INTEGRATION_CLEANUP] failed")
			}
		}
		clean()
		ticker := time.NewTicker(6 * time.Hour)
		defer ticker.Stop()
		for range ticker.C {
			clean()
		}
	}()

	authHandler.SetSecurityEventService(securityEvents)
	authHandler.SetSchoolPersonalDataVisible(!cfg.SchoolAuthorityRetired)

	userHandler := handlers.NewUserHandler(db)
	userHandler.SetUploadDir(cfg.UploadDir)
	handlers.SetSchoolPersonalDataVisible(!cfg.SchoolAuthorityRetired)
	privacyHandler := handlers.NewPrivacyHandlerWithEduCredentialCleanup(db, eduCredentialCleanupJobs)

	postHandler := handlers.NewPostHandler(db, cfg.JPushAppKey, cfg.JPushMasterSecret, securityEvents)
	topicHandler := handlers.NewTopicHandler(db)
	postHandler.SetFeedPersonalization(cfg.HomeFeedPersonalizationShadow, cfg.HomeFeedPersonalizationPercent)
	postHandler.SetFeedPersonalizationV5(cfg.HomeFeedV5PersonalizationShadow, cfg.HomeFeedV5PersonalizationPercent)
	feedHandler := handlers.NewFeedHandler(db)
	feedEventHandler := handlers.NewFeedEventHandler(db)
	feedMetricsHandler := handlers.NewFeedMetricsHandler(db)
	pollHandler := handlers.NewPollHandler(db)
	searchHandler := handlers.NewSearchHandler(db, postHandler, securityEvents)
	competitionHandler, competitionHandlerErr := handlers.NewCompetitionHandlerWithEvidenceStorage(
		db, cfg.CompetitionAwardEvidenceDir, cfg.MaxFileSize,
	)
	if competitionHandlerErr != nil {
		log.Fatal("初始化竞赛证明材料私有存储失败:", competitionHandlerErr)
	}
	// 排序追踪采样比例：只影响是否写追踪表，不影响任何候选结果与顺序。
	competitionHandler.SetRankTraceSample(cfg.CompetitionRankTraceSamplePercent)
	userCalendarHandler := handlers.NewUserCalendarHandler(db)

	waterSectionHandler := handlers.NewWaterSectionHandler(db)
	waterModeratorHandler := handlers.NewWaterModeratorHandler(db)
	waterModerationHandler := handlers.NewWaterModerationHandler(db)
	waterTeamHandler := handlers.NewWaterTeamHandler(db)
	waterTeamHandler.NotifyDeadlineSoon()
	go func() {
		ticker := time.NewTicker(6 * time.Hour)
		defer ticker.Stop()
		for range ticker.C {
			waterTeamHandler.NotifyDeadlineSoon()
		}
	}()
	marketExpiryRemindersDone := handlers.StartMarketExpiryReminders(appCtx, db)

	replyHandler := handlers.NewReplyHandler(db, cfg.JPushAppKey, cfg.JPushMasterSecret, securityEvents)

	likeHandler := handlers.NewLikeHandler(db)

	messageHandler := handlers.NewMessageHandler(db, services.NewNotificationService(db, cfg.JPushAppKey, cfg.JPushMasterSecret))
	messageHandler.SetUploadDir(cfg.UploadDir)
	messageHandler.SetSecurityEventService(securityEvents)

	announcementHandler := handlers.NewAnnouncementHandler(db)

	reportHandler := handlers.NewReportHandler(db)
	postGovernanceHandler := handlers.NewPostGovernanceHandler(db)
	postGovernanceHandler.SetUploadDir(cfg.UploadDir)

	appealHandler := handlers.NewAppealHandler(db)
	appealHandler.SetUploadDir(cfg.UploadDir)

	invitationHandler := handlers.NewInvitationHandler(db, cfg.JWTSecret)

	uploadHandler := handlers.NewUploadHandler(cfg.UploadDir, cfg.MaxFileSize, db)
	if integrationHandler != nil {
		integrationHandler.SetBotUploader(uploadHandler)
	}
	uploadProtectionConfig := services.UploadProtectionConfig{
		PerMinuteCountLimit:   cfg.UploadPerMinuteCountLimit,
		HourlyBytesLimit:      cfg.UploadHourlyBytesLimit,
		TemporaryUserCount:    cfg.UploadTemporaryUserCount,
		TemporaryUserBytes:    cfg.UploadTemporaryUserBytes,
		TemporaryGlobalBytes:  cfg.UploadTemporaryGlobalBytes,
		DiskWarnPercent:       cfg.UploadDiskWarnPercent,
		DiskSeverePercent:     cfg.UploadDiskSeverePercent,
		DiskCriticalPercent:   cfg.UploadDiskCriticalPercent,
		FailClosedOnDiskCheck: cfg.ReleaseMode,
	}
	if err := uploadProtectionConfig.Validate(); err != nil {
		log.Fatalf("上传保护配置无效: %v", err)
	}
	uploadHandler.SetUploadProtection(services.NewUploadProtection(db, cfg.UploadDir, uploadProtectionConfig))

	emojiFavoriteService := services.NewEmojiFavoriteService(db, cfg.UploadDir)
	emojiFavoriteHandler := handlers.NewEmojiFavoriteHandler(emojiFavoriteService)

	examPaperFiles, examPaperFileErr := services.NewExamPaperFileService(cfg.ExamPaperDir)
	if examPaperFileErr != nil {
		log.Fatal("初始化试卷私有文件目录失败:", examPaperFileErr)
	}
	if examPaperFileErr = examPaperFiles.RecoverTrash(db); examPaperFileErr != nil {
		log.Fatal("恢复试卷私有文件失败:", examPaperFileErr)
	}
	var examPaperUploads *services.ExamPaperUploadService
	var examPaperRemote *services.ExamPaperRemoteClient
	var examPaperStorageJobs *services.ExamPaperStorageJobService
	var examPaperStorageMaintenance *services.ExamPaperStorageMaintenance
	if cfg.ExamPaperStorageMode != config.ExamPaperStorageModeLocal {
		grantSigner, signerErr := services.NewExamPaperStorageSigner(cfg.ExamPaperStorageSigningSecret, time.Now)
		if signerErr != nil {
			log.Fatal("初始化试卷存储授权签名器失败:", signerErr)
		}
		receiptSigner, receiptErr := services.NewExamPaperStorageSigner(cfg.ExamPaperStorageReceiptSecret, time.Now)
		if receiptErr != nil {
			log.Fatal("初始化试卷上传回执签名器失败:", receiptErr)
		}
		examPaperRemote, signerErr = services.NewExamPaperRemoteClientWithEndpoints(
			cfg.ExamPaperStoragePublicURL,
			cfg.ExamPaperStorageInternalURL,
			grantSigner,
			nil,
			time.Now,
		)
		if signerErr != nil {
			log.Fatal("初始化试卷远端存储客户端失败:", signerErr)
		}
		examPaperStorageJobs = services.NewExamPaperStorageJobService(db, examPaperRemote, time.Now)
		examPaperStorageMaintenance = services.NewExamPaperStorageMaintenance(db, examPaperRemote, nil)
		examPaperUploads = services.NewExamPaperUploadService(db, grantSigner, receiptSigner, time.Now, newExamPaperStorageJobAttempt(examPaperStorageJobs))
	}
	examPaperHandler := handlers.NewExamPaperHandlerWithStorage(
		db,
		examPaperFiles,
		cfg.ExamPaperStorageMode,
		cfg.ExamPaperStoragePublicURL,
		examPaperUploads,
		examPaperRemote,
		examPaperStorageJobs,
	)

	superAdminHandler := handlers.NewSuperAdminHandlerWithEmailVerification(db, emailVerification)
	securityAdminHandler := handlers.NewSecurityAdminHandler(db, securityEvents)
	securityAdminHandler.SetProtectionConfig(cfg.SecurityBlockEnabled, cfg.TrustedProxyCIDRs, cfg.SecurityAttributionValidFrom)
	securityAdminHandler.SetIPLocator(securityIPLocator)
	// 安全中心的验证码额度一行要报真实阈值与可读性，而不是写死的 enabled。
	securityAdminHandler.SetVerificationLimitProber(emailVerification)
	adminAIHandler := handlers.NewAdminAIHandler(db)

	// 应用内更新：阶段 A 暴露公开版本检查接口。APK 下载路由在阶段 A5 追加。
	appReleaseService := services.NewAppReleaseService(db, cfg.AppReleaseDir, cfg.AppReleaseMaxSize)
	// 修复旧 APK 权限，并确保 nginx 的只读挂载可通过 internal X-Accel 读取最终包体。
	if err := appReleaseService.EnsureStoragePermissions(); err != nil {
		log.Fatal("初始化 APK 发布目录权限失败:", err)
	}
	if strings.EqualFold(strings.TrimSpace(os.Getenv("GIN_MODE")), "release") {
		appReleaseService.SetAndroidAPKValidationPolicy(
			cfg.AndroidPackageName,
			cfg.AndroidSigningCertificate,
			cfg.AndroidAAPT2Path,
			cfg.AndroidAPKSignerPath,
		)
	}
	appReleaseService.SetExternalMarketAllowlist(cfg.AppReleaseAllowedMarketHosts)
	appUpdateHandler := handlers.NewAppUpdateHandler(
		appReleaseService,
		cfg.AppReleaseUseAccelRedirect,
		cfg.AppReleaseAccelPrefix,
	)

	eduHandler := handlers.NewEduHandlerWithAcademicFetch(db, cfg.JWTSecret, eduCredentialCleanupJobs, eduFetchOrchestrator)
	graduateProviderBaseURL := strings.TrimRight(strings.TrimSpace(os.Getenv("GRADUATE_PROVIDER_BASE_URL")), "/")
	if strings.EqualFold(strings.TrimSpace(os.Getenv("GIN_MODE")), "release") {
		if strings.TrimSpace(os.Getenv("ACADEMIC_CHALLENGE_KEY")) == "" {
			log.Fatal("release 模式必须设置 ACADEMIC_CHALLENGE_KEY")
		}
		if graduateProviderBaseURL != "" && graduateProviderBaseURL != "https://yjsgl.sylu.edu.cn" {
			log.Fatal("release 模式的研究生教务 Provider origin 必须固定为 https://yjsgl.sylu.edu.cn")
		}
	}
	academicIdentityHandler, err := handlers.NewAcademicIdentityHandler(db, os.Getenv("ACADEMIC_CHALLENGE_KEY"))
	if err != nil {
		log.Fatal("初始化教务身份 challenge 失败:", err)
	}
	graduateIdentityProvider, err := handlers.NewGraduateAcademicIdentityProvider(graduateProviderBaseURL)
	if err != nil {
		log.Fatal("初始化研究生教务 Provider 失败:", err)
	}
	if tunnel := strings.TrimSpace(os.Getenv("GRADUATE_PROVIDER_LOOPBACK_TUNNEL")); tunnel != "" {
		if err := graduateIdentityProvider.SetLoopbackTunnel(tunnel); err != nil {
			log.Fatal("初始化研究生教务隧道失败:", err)
		}
	}
	if err := academicIdentityHandler.SetProvider(graduateIdentityProvider); err != nil {
		log.Fatal("注册研究生教务 Provider 失败:", err)
	}
	deviceJobService := services.NewDeviceJobService(db)
	deviceJobHandler := handlers.NewDeviceJobHandler(deviceJobService)
	aiUserPermissionService := services.NewAIUserPermissionService(db)
	aiUserPermissionHandler := handlers.NewAIUserPermissionHandler(aiUserPermissionService)
	personalSnapshotHandler := handlers.NewPersonalSnapshotHandler(personalSnapshotService)
	personalSnapshotHandler.SetAIUserPermissionService(aiUserPermissionService)

	teacherHandler := handlers.NewTeacherHandler(db)

	courseEvaluationHandler := handlers.NewCourseEvaluationHandler(db)

	majorHandler := handlers.NewMajorHandler(db)

	canteenHandler := handlers.NewCanteenHandler(db)
	canteenDishHandler := handlers.NewCanteenDishHandler(db)
	canteenDishPhotoHandler := handlers.NewCanteenDishPhotoHandler(db)
	canteenDishPhotoAdminHandler := handlers.NewCanteenDishPhotoAdminHandler(db)

	feedbackHandler := handlers.NewFeedbackHandler(db, cfg.UploadDir, cfg.JWTSecret)
	feedbackTicketHandler := handlers.NewFeedbackTicketHandler(db, cfg.UploadDir, services.NewNotificationService(db, cfg.JPushAppKey, cfg.JPushMasterSecret))
	feedbackHandler.SetSecurityEventService(securityEvents)
	feedbackTicketHandler.SetSecurityEventService(securityEvents)

	checkinHandler := handlers.NewCheckInHandler(db)
	checkinCompensationHandler := handlers.NewCheckInCompensationHandler(db)

	notificationHandler := handlers.NewNotificationHandler(db)

	erkeHandler := handlers.NewErkeHandler(db)

	lotteryHandler := handlers.NewLotteryHandler(db)

	handlers.SetMajorLogDB(db)

	// JWC 校园资讯同步
	var campusSyncServices []*services.CampusSyncService
	if cfg.JWCSyncEnabled {
		jwcClient := clients.NewJWCPythonClient(cfg.EduServiceURL, cfg.EduServiceToken)

		// JWC sync (教务通知 + 教务公告)
		jwcSpec := services.CrawlSourceSpec{
			Source:        "jwc",
			Categories:    []string{"jwtz", "jwgg"},
			ParserVersion: "jwc-v2",
			CrawlFunc: func(ctx context.Context, knownURLs map[string][]string, maxPages int, reconcile bool) (*clients.CrawlResponse, error) {
				return jwcClient.Crawl(ctx, &clients.CrawlRequest{
					Categories:      []string{"jwtz", "jwgg"},
					KnownSourceURLs: knownURLs,
					MaxPages:        maxPages,
					Reconcile:       reconcile,
				})
			},
		}
		campusSyncServices = append(campusSyncServices, services.NewCampusSyncService(db, jwcSpec))

		// Competition sync (创新创业学院比赛通知)
		competitionSpec := services.CrawlSourceSpec{
			Source:        "cxcy",
			Categories:    []string{"competition"},
			ParserVersion: "competition-v2",
			CrawlFunc: func(ctx context.Context, knownURLs map[string][]string, maxPages int, reconcile bool) (*clients.CrawlResponse, error) {
				// 合并所有已知 URL 为扁平列表（Python competition 端接收 list）
				var allURLs []string
				for _, urls := range knownURLs {
					allURLs = append(allURLs, urls...)
				}
				return jwcClient.CrawlCompetition(ctx, &clients.CompetitionCrawlRequest{
					KnownSourceURLs: allURLs,
					MaxPages:        maxPages,
					Reconcile:       reconcile,
				})
			},
		}
		campusSyncServices = append(campusSyncServices, services.NewCampusSyncService(db, competitionSpec))

		go tasks.StartCampusSyncTask(appCtx, campusSyncServices, cfg)
		log.Println("校园资讯同步已启用 (JWC + Competition)")
	} else {
		log.Println("校园资讯同步未启用 (JWC_SYNC_ENABLED=false)")
	}

	campusArticleHandler := handlers.NewCampusArticleHandler(db, campusSyncServices...)
	campusCalendarHandler := handlers.NewCampusCalendarHandler(db)
	classPeriodProfileHandler := handlers.NewClassPeriodProfileHandler(db)

	var ragClient *ai.RAGClient
	var aiRuntime *ai.Runtime
	var externalMCPClient *mcpclient.Client
	var toolRegistry *ai.ToolRegistry
	var capabilityRegistry *ai.AgentCapabilityRegistry
	var unifiedMCPGateway *ai.MCPV5Gateway
	// Run Scoped Grant 由 Go Control Plane 创建，MCP 只通过 Authorization 接收 opaque token。
	scopedGrantManager := ai.NewScopedGrantManager(time.Now,
		ai.WithScopedGrantDB(db),
		ai.WithScopedGrantPermissionVersionReader(aiUserPermissionService),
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
			ai.WithCampusPersonalDataPermissionReader(aiUserPermissionService),
		}
		if cfg.AICommunityReadEnabled {
			stickers := make([]ai.CommunitySticker, 0)
			for _, item := range handlers.ListBuiltinStickers() {
				stickers = append(stickers, ai.CommunitySticker{ID: item.ID, Label: item.Label})
			}
			campusOptions = append(campusOptions, ai.WithCampusCommunityReadTools(stickers))
		}
		tools := ai.NewCampusMCPTools(
			db, academicSnapshotService, personalSnapshotService,
			campusOptions...,
		)
		// Campus Agent 只允许创建待确认草稿，确认/执行仍走用户 Action Draft API。
		tools = append(tools, handlers.NewCampusCalendarActionProposalTool(userCalendarHandler))
		if strings.TrimSpace(cfg.AIUnifiedMCPURL) != "" {
			var gatewayErr error
			unifiedMCPGateway, gatewayErr = ai.NewMCPV5Gateway(cfg.AIUnifiedMCPURL, &http.Client{Timeout: time.Duration(cfg.AIRequestTimeoutSeconds) * time.Second})
			if gatewayErr != nil {
				log.Printf("[AI_UNIFIED_MCP_CONFIGURATION_INVALID] %v", gatewayErr)
			} else {
				tools = append(tools, ai.NewMCPV5Tools(
					unifiedMCPGateway,
					scopedGrantManager,
					ai.WithMCPV5PersonalDataPermissionReader(aiUserPermissionService),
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
				defer func() {
					if err := externalMCPClient.Close(); err != nil {
						log.Printf("[AI_EXTERNAL_MCP_CLOSE_FAILED] %v", err)
					}
				}()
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
							db, academicSnapshotService, personalSnapshotService, externalMCPClient, definitions,
							ai.WithHy3DecisionPersonalDataPermissionReader(aiUserPermissionService),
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
			deviceJobHandler.SetRunResumer(aiRuntime)
		}
		eduHandler.SetUserConsentRunResumer(aiRuntime)
		go func() {
			if cfg.SchoolDeviceCapabilityCut {
				return
			}
			reconcile := func() {
				count, err := aiRuntime.ReconcileWaitingDeviceJobs(appCtx, 50)
				if err != nil {
					log.Printf("[AI_DEVICE_RECONCILE_FAILED] %v", err)
				} else if count > 0 {
					log.Printf("[AI_DEVICE_RECONCILE] resumed=%d", count)
				}
			}
			reconcile()
			ticker := time.NewTicker(5 * time.Second)
			defer ticker.Stop()
			for {
				select {
				case <-appCtx.Done():
					return
				case <-ticker.C:
					reconcile()
				}
			}
		}()
		if ragErr := aiRuntime.RecoverAbandonedRuns(appCtx); ragErr != nil {
			log.Printf("[AI_RECOVERY_FAILED] %v", ragErr)
		}
		go func() {
			ticker := time.NewTicker(6 * time.Hour)
			defer ticker.Stop()
			for {
				select {
				case <-appCtx.Done():
					return
				case now := <-ticker.C:
					if deleted, cleanupErr := aiRuntime.ReclaimObservabilityData(appCtx, now.UTC()); cleanupErr != nil {
						log.Printf("[AI_OBSERVABILITY_CLEANUP_FAILED] %v", cleanupErr)
					} else if deleted > 0 {
						log.Printf("[AI_OBSERVABILITY_CLEANUP] events=%d", deleted)
					}
				}
			}
		}()
		ingestionWorker := services.NewKnowledgeIngestionWorker(db, ragClient, cfg.RAGEmbeddingModelVersion)
		go ingestionWorker.Start(appCtx)
		go func() {
			ticker := time.NewTicker(time.Minute)
			defer ticker.Stop()
			for {
				select {
				case <-appCtx.Done():
					return
				case <-ticker.C:
					if err := aiRuntime.ReclaimExpiredReservations(appCtx); err != nil {
						log.Printf("[AI_BUDGET_RECLAIM_FAILED] %v", err)
					}
				}
			}
		}()
	}
	knowledgeHandler := handlers.NewAIKnowledgeHandler(db, ragClient)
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
			IntegrationsEnabled:              integrationHandler != nil, ScheduleImportReady: scheduleImporter != nil,
			Runtime: aiRuntime, PolicyRAGEnabled: cfg.AIPolicyRAGEnabled && aiRuntime != nil,
			HourlyLimit:           cfg.AIHourlyMessageLimit,
			MaxMessageChars:       cfg.AIMaxMessageChars,
			QuotaExemptUserIDs:    cfg.AIQuotaExemptUserIDs,
			ExternalMCPConfigured: cfg.AIExternalMCPEnabled,
			ExternalMCPHealth:     externalMCPClient,
			ToolRegistry:          toolRegistry,
			CapabilityRegistry:    capabilityRegistry,
		},
	)
	var aiRuntimeHandler *handlers.AIRuntimeHandler
	if aiRuntime != nil {
		aiRuntimeHandler = handlers.NewAIRuntimeHandler(db, aiRuntime)
	}

	// 启动后台定时任务

	// 图片管线开关直接影响生产资源链路，启动时打印实际取值便于部署核对。
	log.Printf("[IMAGE_PIPELINE] worker=%t accel_redirect=%s upload_dir=%s workers=1 recipe=v%d gif_recipe=v%d",
		cfg.ImageVariantWorkerEnabled, os.Getenv("UPLOAD_USE_ACCEL_REDIRECT"), cfg.UploadDir, services.ImageVariantRecipeVersion, models.ImageVariantGIFRecipeVersion)
	if cfg.ImageVariantWorkerEnabled {
		services.StartImageVariantWorkers(appCtx, db, cfg.UploadDir, 1)
	}
	lotteryCron := tasks.StartLotteryCron(appCtx, db)
	go tasks.CleanupFeedSnapshots(appCtx, db)
	feedMetricsCron := tasks.StartFeedMetricsCron(appCtx, services.NewFeedMetricsService(db))
	var examPaperStorageCron *tasks.ExamPaperStorageCron
	if examPaperStorageJobs != nil && examPaperStorageMaintenance != nil {
		examPaperStorageCron = tasks.StartExamPaperStorageCron(appCtx, examPaperStorageJobs, examPaperStorageMaintenance)
	}
	var eduCredentialCleanupCron *tasks.EduCredentialCleanupCron
	var eduBindingRecoveryCron *tasks.EduBindingRecoveryCron
	if cfg.SchoolAuthorityRetired || cfg.SchoolAcademicRoutesRetired {
		// 个人教务路由退役后，不再启动任何会访问 Python 教务服务的后台补偿任务。
		log.Println("服务端教务能力已退役，跳过教务凭证清理与绑定恢复后台任务")
	} else {
		eduCredentialCleanupCron = tasks.StartEduCredentialCleanupCron(appCtx, eduCredentialCleanupJobs)
		if !cfg.SchoolLegacySecretsFrozen {
			eduBindingRecoveryCron = tasks.StartEduBindingRecoveryCron(appCtx, eduBindingRecovery)
		}
	}
	go func() {
		ticker := time.NewTicker(time.Minute)
		defer ticker.Stop()
		for {
			select {
			case <-appCtx.Done():
				return
			case <-ticker.C:
				if err := services.PollLaundry(db.WithContext(appCtx), cfg.JPushAppKey, cfg.JPushMasterSecret); err != nil {
					log.Printf("洗衣提醒同步失败: %v", err)
				}
			}
		}
	}()
	idempotencyCleanupCron := tasks.StartIdempotencyCleanupCron(appCtx, db)
	competitionObservabilityCron := tasks.StartCompetitionObservabilityCron(appCtx, db)
	uploadMaintenanceCron := tasks.StartUploadMaintenanceCron(
		appCtx,
		db,
		cfg.UploadDir,
		cfg.UploadTemporaryTTL,
		cfg.UploadTemporaryJanitorInterval,
		cfg.UploadTemporaryJanitorBatchSize,
		cfg.UploadTemporaryCleanupNotBefore,
		cfg.UploadConsistencyInterval,
	)

	// 应用内更新：公开版本检查接口，不需要登录。下载路由在阶段 A5 追加。
	routes{engine: r, db: db, cfg: cfg}.registerLaundry()
	appPublic := r.Group("/api/app")
	{
		appPublic.GET("/update", appUpdateHandler.CheckUpdate)
		appPublic.GET("/releases/:id/download", appUpdateHandler.Download)
		appPublic.HEAD("/releases/:id/download", appUpdateHandler.Download)
	}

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
			if ragClient != nil {
				ragCtx, ragCancel := context.WithTimeout(c.Request.Context(), 800*time.Millisecond)
				if err := ragClient.Health(ragCtx); err == nil {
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
			SecurityPublicHealthPayload(securityEvents, cfg.SecurityBlockEnabled, securityEventSchemaReady, securityBlockSchemaReady)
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
				"runtime_enabled": aiRuntime != nil,
				"external_mcp":    externalMCPHealthPayload(cfg.AIExternalMCPEnabled, externalMCPClient, toolRegistry),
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

	// C3 完成后不再暴露个人学校设备桥接；保留代码与数据模型用于历史迁移。
	if !cfg.SchoolDeviceCapabilityCut {
		deviceAPI := r.Group("/api/device")
		deviceAPI.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
		{
			deviceAPI.PUT("/registration", deviceJobHandler.Register)
			deviceAPI.GET("/jobs/pending", deviceJobHandler.Pending)
			deviceAPI.GET("/jobs/:id", deviceJobHandler.Get)
			deviceAPI.POST("/jobs/:id/claim", deviceJobHandler.Claim)
			deviceAPI.POST("/jobs/:id/waiting_user", deviceJobHandler.WaitForUser)
			deviceAPI.POST("/jobs/:id/progress", deviceJobHandler.Progress)
			deviceAPI.POST("/jobs/:id/complete", deviceJobHandler.Complete)
			deviceAPI.POST("/jobs/:id/fail", deviceJobHandler.Fail)
			deviceAPI.POST("/jobs/:id/cancel", deviceJobHandler.Cancel)
		}
	}

	personalSnapshotsAPI := r.Group("/api/personal-snapshots")
	if cfg.SchoolAuthorityRetired {
		personalSnapshotsAPI.Use(middleware.SchoolAuthorityRetiredMiddleware)
	}
	personalSnapshotsAPI.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		personalSnapshotsAPI.PUT("/erke", personalSnapshotHandler.PutErke)
		personalSnapshotsAPI.GET("/erke", personalSnapshotHandler.GetErke)
		personalSnapshotsAPI.DELETE("/erke", personalSnapshotHandler.DeleteErke)
	}

	personalDataAccessAPI := r.Group("/api/ai/personal-data-access")
	personalDataAccessAPI.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		personalDataAccessAPI.GET("", aiUserPermissionHandler.List)
		personalDataAccessAPI.PUT("", aiUserPermissionHandler.Update)
	}
	permissionModeAPI := r.Group("/api/ai/permissions/mode")
	permissionModeAPI.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		permissionModeAPI.GET("", aiUserPermissionHandler.GetMode)
		permissionModeAPI.PUT("", aiUserPermissionHandler.SetMode)
	}

	// 静态文件服务

	r.GET("/uploads/*filepath", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), uploadHandler.ServePublic)
	r.HEAD("/uploads/*filepath", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), uploadHandler.ServePublic)

	// 认证路由

	auth := r.Group("/api")

	{

		auth.POST("/send_code", authHandler.SendVerifyCode)

		auth.POST("/verify_code", authHandler.VerifyCode)

		auth.POST("/register", authHandler.Register)

		auth.POST("/register/email/code", authHandler.RequestEmailRegistrationCode)

		auth.POST("/register/email", authHandler.RegisterWithEmail)

		auth.POST("/login", authHandler.Login)
		auth.POST("/auth/reauthenticate", middleware.AuthMiddleware(db, cfg.JWTSecret), authHandler.Reauthenticate)
		auth.POST("/refresh", authHandler.Refresh)
		auth.POST("/auth/refresh", authHandler.Refresh)

		auth.POST("/login_edu", withSchoolRetirement(authHandler.LoginEdu)...)

		auth.POST("/register_with_edu", withSchoolRetirement(authHandler.RegisterWithEdu)...)

		auth.POST("/forgot_password", withSchoolRetirement(authHandler.ForgotPassword)...)

		auth.POST("/password/email/code", authHandler.RequestEmailPasswordResetCode)

		auth.POST("/password/email/reset", authHandler.ResetPasswordByEmail)

		auth.POST("/password/edu/reset", withSchoolRetirement(authHandler.ForgotPassword)...)

		auth.POST("/change_password", middleware.AuthMiddleware(db, cfg.JWTSecret), authHandler.ChangePassword)

		auth.POST("/logout", middleware.AuthMiddleware(db, cfg.JWTSecret), authHandler.Logout)

	}

	// 用户路由

	user := r.Group("/api/user")

	user.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))

	{

		user.GET("/profile", userHandler.GetProfile)
		user.GET("/canteen-reviews", canteenHandler.GetMyCanteenReviews)
		user.GET("/canteen-contributions", canteenHandler.GetMyCanteenContributions)
		user.GET("/canteen-favorites", canteenHandler.ListFavorites)
		user.PUT("/canteen-favorites/:id", canteenHandler.AddFavorite)
		user.DELETE("/canteen-favorites/:id", canteenHandler.RemoveFavorite)

		user.PUT("/profile", userHandler.UpdateProfile)

		user.PUT("/avatar", userHandler.UpdateAvatar)

		user.PUT("/background", userHandler.UpdateBackground)

		user.PUT("/nightmode", userHandler.UpdateNightMode)

		user.GET("/account-security", authHandler.GetAccountSecurity)

		user.POST("/email/code", authHandler.RequestUserEmailCode)

		user.PUT("/email", authHandler.UpdateUserEmail)

		user.DELETE("/email", authHandler.DeleteUserEmail)

		user.PUT("/device_token", userHandler.UpdateDeviceToken)
		user.PUT("/push-settings", userHandler.UpdatePushSettings)

		user.POST("/legal-consents", authHandler.AcceptLegalConsents)
		user.POST("/community-rules", authHandler.AcceptCommunityRules)
		user.GET("/privacy/data", privacyHandler.GetMyData)
		user.POST("/privacy/requests", privacyHandler.CreateRequest)
		user.GET("/privacy/requests", privacyHandler.ListMyRequests)
		user.GET("/privacy/export", privacyHandler.ExportMyData)
		user.DELETE("/privacy/consents", privacyHandler.WithdrawConsent)
		user.DELETE("/account", privacyHandler.CancelAccount)
		user.DELETE("/edu-binding", withSchoolRetirement(privacyHandler.UnbindEdu)...)

		user.GET("/invitations", invitationHandler.GetPending)

		user.POST("/invitations/:id/accept", invitationHandler.Accept)

		user.POST("/invitations/:id/reject", invitationHandler.Reject)

		user.GET("/replies/received", replyHandler.GetReceivedList)
		user.GET("/likes/received", likeHandler.GetReceivedLikes)

		registerPostBookmarkListRoute(user, postHandler)

		// 旧路径兼容一段时间
		user.GET("/notifications", notificationHandler.GetNotifications)
		user.GET("/notifications/replies/unread", notificationHandler.GetUnreadReplyNotifications)
		user.GET("/notifications/unread_count", notificationHandler.GetUnreadCount)
		user.GET("/notifications/unread-count", notificationHandler.GetUnreadCount)
		user.POST("/notifications/read", notificationHandler.MarkAllRead)
		user.POST("/notifications/replies/read", notificationHandler.MarkAllRepliesRead)
		user.POST("/notifications/read-selected", notificationHandler.MarkSelectedRead)

		user.GET("/competition-calendar", competitionHandler.GetCalendar)
		user.POST("/competition-calendar/init", competitionHandler.InitCalendar)
		user.PUT("/competition-calendar", competitionHandler.UpdateCalendar)
		user.DELETE("/competition-calendar", competitionHandler.DeleteCalendar)
		user.POST("/competition-calendar/items", competitionHandler.CreateCalendarItem)
		user.POST("/competition-calendar/items/copy-from-official/:event_id", competitionHandler.CopyOfficialToCalendar)
		user.PUT("/competition-calendar/items/:id", competitionHandler.UpdateCalendarItem)
		user.DELETE("/competition-calendar/items/:id", competitionHandler.DeleteCalendarItem)
		user.POST("/competition-calendar/items/batch-action", competitionHandler.BatchCalendarItemAction)
		user.POST("/competition-calendar/items/:id/pin", competitionHandler.PinCalendarItem)
		user.POST("/competition-calendar/items/reorder", competitionHandler.ReorderCalendarItems)
		user.POST("/competition-calendar/share", competitionHandler.ShareCalendar)
		user.POST("/competition-calendar/share/:share_code/revoke", competitionHandler.RevokeShare)
		user.POST("/competition-calendar/import-share/preview", competitionHandler.PreviewShareImport)
		user.POST("/competition-calendar/import-share/commit", competitionHandler.CommitShareImport)
		user.POST("/competition-calendar/import-json/preview", competitionHandler.PreviewCalendarJSONImport)
		user.POST("/competition-calendar/import-json/commit", competitionHandler.CommitCalendarJSONImport)
		user.GET("/calendar/events", userCalendarHandler.ListEvents)
		user.POST("/calendar/events", userCalendarHandler.CreateEvent)
		user.PATCH("/calendar/events/:id", userCalendarHandler.UpdateEvent)
		user.DELETE("/calendar/events/:id", userCalendarHandler.DeleteEvent)
		user.GET("/calendar/events/:id/reminders", userCalendarHandler.ListReminders)
		user.POST("/calendar/events/:id/reminders", userCalendarHandler.CreateReminder)
		user.DELETE("/calendar/events/:id/reminders/:reminder_id", userCalendarHandler.DeleteReminder)
		user.GET("/calendar/unified", userCalendarHandler.Unified)
		user.GET("/calendar-action-drafts/:id", userCalendarHandler.GetCalendarEventDraft)
		user.POST("/calendar-action-drafts/:id/confirm", userCalendarHandler.ConfirmCalendarEventDraft)
		user.POST("/calendar-action-drafts/:id/cancel", userCalendarHandler.CancelCalendarEventDraft)
		user.GET("/competitions/state", competitionHandler.GetUserCompetitionState)
		user.GET("/competitions/dashboard", competitionHandler.GetCompetitionDashboard)
		user.GET("/competition-preference", competitionHandler.GetCompetitionPreference)
		user.PUT("/competition-preference", competitionHandler.PutCompetitionPreference)
		user.GET("/competition-capability-profile", competitionHandler.GetCompetitionCapabilityProfile)
		user.GET("/competition-capability-profile/ai-access", competitionHandler.GetCompetitionCapabilityAIAccess)
		user.PUT("/competition-capability-profile/ai-access", competitionHandler.PutCompetitionCapabilityAIAccess)
		user.GET("/competition-awards", competitionHandler.ListCompetitionAwards)
		user.POST("/competition-awards/evidence", competitionHandler.UploadCompetitionAwardEvidence)
		user.POST("/competition-awards", competitionHandler.CreateCompetitionAward)
		user.PUT("/competition-awards/:id", competitionHandler.UpdateCompetitionAward)
		user.DELETE("/competition-awards/:id", competitionHandler.DeleteCompetitionAward)
		user.POST("/competition-awards/:id/submit-verification", competitionHandler.SubmitCompetitionAwardVerification)
		user.POST("/competition-awards/:id/cancel-verification", competitionHandler.CancelCompetitionAwardVerification)
		user.GET("/competition-awards/:id/evidence/:file_id", competitionHandler.DownloadOwnCompetitionAwardEvidence)
		user.GET("/competitions/fit", competitionHandler.ListFitEvents)
		if cfg.CompetitionCandidateEngineV2Enabled {
			user.GET("/competitions/candidates", competitionHandler.ListCompetitionCandidates)
			user.POST("/competitions/candidate-signals", competitionHandler.SubmitCompetitionCandidateSignals)
			if cfg.CompetitionAIExplanationEnabled {
				user.POST("/competitions/candidates/explain", competitionHandler.ExplainCompetitionCandidates)
			}
		}
		user.GET("/ai-action-drafts/:id", competitionHandler.GetAIActionDraft)
		user.POST("/ai-action-drafts/:id/confirm", competitionHandler.ConfirmAIActionDraft)
		user.POST("/ai-action-drafts/:id/cancel", competitionHandler.CancelAIActionDraft)
		user.GET("/featured-applications", postHandler.GetMyFeaturedApplications)
		user.GET("/collaboration-applications/sent", postHandler.GetMyCollaborationApplicationsSent)
		user.GET("/collaboration-applications/received", postHandler.GetMyCollaborationApplicationsReceived)
		user.GET("/revision-proposals/sent", postHandler.GetMyRevisionProposalsSent)
		user.GET("/revision-proposals/received", postHandler.GetMyRevisionProposalsReceived)

		user.POST("/checkin", checkinHandler.DoCheckIn)
		user.POST("/checkin/makeup", checkinHandler.DoMakeup)

		user.GET("/checkin/status", checkinHandler.GetStatus)
		user.GET("/checkin/calendar", checkinHandler.GetCalendar)
		user.GET("/checkin/compensations", checkinCompensationHandler.ListMine)
		user.POST("/checkin/compensations/:id/claims", checkinCompensationHandler.Claim)

		user.POST("/:id/follow", userHandler.Follow)
		user.DELETE("/:id/follow", userHandler.Unfollow)
		user.GET("/:id/is-following", userHandler.IsFollowing)
	}

	privacyAdmin := r.Group("/api/admin/privacy")
	privacyAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
	{
		privacyAdmin.GET("/requests", privacyHandler.ListRequestsForAdmin)
		privacyAdmin.PUT("/requests/:id", privacyHandler.HandleRequest)
	}

	userOptional := r.Group("/api/user")
	userOptional.Use(middleware.OptionalAuthMiddleware(db, cfg.JWTSecret))
	{
		userOptional.GET("/:id", userHandler.GetUserInfo)
		userOptional.GET("/:id/following", userHandler.GetFollowing)
		userOptional.GET("/:id/followers", userHandler.GetFollowers)
		userOptional.GET("/:id/posts/count", userHandler.GetUserPostCount)
		userOptional.GET("/:id/posts", userHandler.GetUserPosts)
		userOptional.GET("/:id/market-posts", userHandler.GetUserMarketPosts)
	}

	internalMCP := r.Group("/internal/mcp")
	internalMCP.Use(handlers.InternalMCPGrantOrScopedGrantMiddleware(cfg.SyluliveMCPGrant, scopedGrantManager))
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

	r.GET("/api/notifications", middleware.AuthMiddleware(db, cfg.JWTSecret), notificationHandler.GetNotifications)
	r.GET("/api/notifications/replies/unread", middleware.AuthMiddleware(db, cfg.JWTSecret), notificationHandler.GetUnreadReplyNotifications)
	r.GET("/api/notifications/unread-count", middleware.AuthMiddleware(db, cfg.JWTSecret), notificationHandler.GetUnreadCount)
	r.GET("/api/notifications/unread_count", middleware.AuthMiddleware(db, cfg.JWTSecret), notificationHandler.GetUnreadCount) // keep for backwards compatibility just in case
	r.POST("/api/notifications/read", middleware.AuthMiddleware(db, cfg.JWTSecret), notificationHandler.MarkAllRead)
	r.POST("/api/notifications/replies/read", middleware.AuthMiddleware(db, cfg.JWTSecret), notificationHandler.MarkAllRepliesRead)
	r.POST("/api/notifications/read-selected", middleware.AuthMiddleware(db, cfg.JWTSecret), notificationHandler.MarkSelectedRead)

	// 帖子路由
	topics := r.Group("/api/topics")
	{
		topics.GET("/search", topicHandler.Search)
		topics.GET("/recommend", topicHandler.Recommend)
	}

	posts := r.Group("/api/posts")

	postReads := middleware.CommunityReadRateLimit()
	posts.Use(middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), postReads)

	{

		posts.GET("", postHandler.GetList)

		posts.GET("/featured", postHandler.GetFeaturedList)

		posts.GET("/:id", postHandler.GetOne)

		posts.GET("/:id/replies", replyHandler.GetList)

		posts.GET("/:id/replies/:replyId/children", replyHandler.GetChildren)

		posts.GET("/:id/replies/:replyId/context", replyHandler.GetReplyContext)

	}

	r.GET("/api/search", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), searchHandler.Search)

	// 水帖版块读取接口（公开，可选鉴权）
	waterPublic := r.Group("/api/water/sections")
	waterPublic.Use(middleware.OptionalAuthMiddleware(db, cfg.JWTSecret))
	{
		waterPublic.GET("", waterSectionHandler.List)
		waterPublic.GET("/:slug", waterSectionHandler.Get)
		waterPublic.GET("/:slug/level-titles", waterSectionHandler.GetLevelTitles)
	}

	// 水帖版块关注相关（需要登录）
	waterFollow := r.Group("/api/water/sections")
	waterFollow.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		// 注意: /followed 必须在 /:slug 之前以防冲突
		waterFollow.GET("/followed", waterSectionHandler.GetFollowedSections)
		waterFollow.GET("/:slug/my-level", waterSectionHandler.GetMyLevel)
		waterFollow.POST("/:slug/follow", waterSectionHandler.Follow)
		waterFollow.DELETE("/:slug/follow", waterSectionHandler.Unfollow)
		waterFollow.GET("/:slug/my-permission", waterModeratorHandler.MyPermission)
	}

	// 水帖版主管理接口（仅 admin/super_admin）
	adminWater := r.Group("/api/admin/water/sections/:slug/moderators")
	adminWater.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
	{
		adminWater.GET("", waterModeratorHandler.GetModerators)
		adminWater.POST("", waterModeratorHandler.AssignModerator)
		adminWater.PATCH("/:moderator_id", waterModeratorHandler.UpdateModerator)
		adminWater.DELETE("/:moderator_id", waterModeratorHandler.RevokeModerator)
	}

	adminWaterReviews := r.Group("/api/admin/water/section-icon-reviews")
	adminWaterReviews.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
	{
		adminWaterReviews.GET("", waterSectionHandler.AdminListSectionIconReviews)
		adminWaterReviews.POST("/:id/approve", waterSectionHandler.AdminApproveSectionIconReview)
		adminWaterReviews.POST("/:id/reject", waterSectionHandler.AdminRejectSectionIconReview)
	}

	// 水帖版块内容管理接口（登录后，权限由 handler 内部判断）
	waterMod := r.Group("/api/water/sections/:slug")
	waterMod.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		waterMod.PATCH("", waterSectionHandler.Update)
		waterMod.PATCH("/level-titles", waterSectionHandler.UpdateLevelTitles)
		waterMod.POST("/tags", waterSectionHandler.CreateTag)
		waterMod.PATCH("/tags/:tag_id/status", waterSectionHandler.UpdateTagStatus)
		waterMod.PATCH("/tags/:tag_id", waterSectionHandler.UpdateTag)
		waterMod.POST("/posts/:post_id/pin", waterModerationHandler.PinPost)
		waterMod.DELETE("/posts/:post_id/pin", waterModerationHandler.UnpinPost)
		waterMod.POST("/posts/:post_id/feature", waterModerationHandler.FeaturePost)
		waterMod.DELETE("/posts/:post_id/feature", waterModerationHandler.UnfeaturePost)
		waterMod.DELETE("/posts/:post_id/moderate", waterModerationHandler.DeletePost)
		waterMod.POST("/posts/:post_id/restore", waterModerationHandler.RestorePost)
		waterMod.POST("/users/:user_id/mute", waterModerationHandler.MuteUser)
		waterMod.DELETE("/users/:user_id/mute", waterModerationHandler.UnmuteUser)
		waterMod.GET("/mutes", waterModerationHandler.ListMutes)
		waterMod.GET("/moderation/logs", waterModerationHandler.ListLogs)

		// 版块图标提交是含有文字与图片、会公开展示的用户内容，需与帖子同门禁。
		waterMod.POST("/icon-review", middleware.RequireCommunityRules(db), waterSectionHandler.SubmitSectionIconReview)
		waterMod.GET("/icon-review/current", waterSectionHandler.GetCurrentSectionIconReview)
		waterMod.POST("/icon-review/:id/cancel", middleware.RequireCommunityRules(db), waterSectionHandler.CancelSectionIconReview)
	}

	r.POST("/api/collaboration-applications/:id/approve", middleware.AuthMiddleware(db, cfg.JWTSecret), postHandler.ApproveCollaborationApplication)
	r.POST("/api/collaboration-applications/:id/reject", middleware.AuthMiddleware(db, cfg.JWTSecret), postHandler.RejectCollaborationApplication)
	r.POST("/api/revision-proposals/:id/approve", middleware.AuthMiddleware(db, cfg.JWTSecret), postHandler.ApproveRevisionProposal)
	r.POST("/api/revision-proposals/:id/reject", middleware.AuthMiddleware(db, cfg.JWTSecret), postHandler.RejectRevisionProposal)

	waterTeam := r.Group("/api/water/team")
	waterTeam.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))
	{
		waterTeam.POST("/recruitments/:id/apply", waterTeamHandler.Apply)
		waterTeam.GET("/recruitments/:id/applications", waterTeamHandler.GetRecruitmentApplications)
		waterTeam.POST("/applications/:id/accept", waterTeamHandler.Accept)
		waterTeam.POST("/applications/:id/reject", waterTeamHandler.Reject)
		waterTeam.POST("/applications/:id/cancel", waterTeamHandler.Cancel)
		waterTeam.POST("/applications/:id/leave", waterTeamHandler.Leave)
		waterTeam.POST("/applications/:id/remove", waterTeamHandler.Remove)
		waterTeam.GET("/my_applications", waterTeamHandler.GetMyApplications)
		waterTeam.PATCH("/recruitments/:id/status", waterTeamHandler.UpdateRecruitmentStatus)
	}

	// 独立组队 API — /api/team/...
	teamAuth := r.Group("/api/team")
	teamAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))
	{
		teamAuth.POST("/recruitments", waterTeamHandler.CreateTeamRecruitment)
		teamAuth.PATCH("/recruitments/:id", waterTeamHandler.UpdateTeamRecruitment)
		teamAuth.DELETE("/recruitments/:id", waterTeamHandler.DeleteTeamRecruitment)
		teamAuth.GET("/recruitments/mine", waterTeamHandler.GetMyTeamRecruitments)

		// 申请相关（复用旧 Handler 方法）
		teamAuth.POST("/recruitments/:id/apply", waterTeamHandler.Apply)
		teamAuth.GET("/recruitments/:id/applications", waterTeamHandler.GetRecruitmentApplications)
		teamAuth.POST("/applications/:id/accept", waterTeamHandler.Accept)
		teamAuth.POST("/applications/:id/reject", waterTeamHandler.Reject)
		teamAuth.POST("/applications/:id/cancel", waterTeamHandler.Cancel)
		teamAuth.POST("/applications/:id/leave", waterTeamHandler.Leave)
		teamAuth.POST("/applications/:id/remove", waterTeamHandler.Remove)

		teamAuth.GET("/my_applications", waterTeamHandler.GetMyApplications)
		teamAuth.PATCH("/recruitments/:id/status", waterTeamHandler.UpdateRecruitmentStatus)
	}
	teamPublic := r.Group("/api/team")
	{
		// 静态 mine 路由须先注册，避免与 :id 参数路由冲突。
		// 公开读取使用可选鉴权，以便返回登录用户专属状态。
		teamPublic.GET("/recruitments", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), waterTeamHandler.ListTeamRecruitments)
		teamPublic.GET("/recruitments/:id", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), waterTeamHandler.GetTeamRecruitment)
	}

	competitions := r.Group("/api/competitions")
	{
		competitions.GET("/categories", competitionHandler.GetCategories)
		competitions.GET("/overview", competitionHandler.GetOverview)
		competitions.GET("/events", competitionHandler.ListEvents)
		competitions.GET("/events/:id", competitionHandler.GetEvent)
	}

	// 投票公开读取使用可选鉴权，以返回当前用户的选择和结果权限。
	pollsPublic := r.Group("/api/polls")
	pollsPublic.Use(middleware.OptionalAuthMiddleware(db, cfg.JWTSecret))
	{
		pollsPublic.GET("", pollHandler.List)
		pollsPublic.GET("/:id", pollHandler.Get)
	}

	pollsAuth := r.Group("/api/polls")
	pollsAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		pollsAuth.POST("", middleware.RequireCommunityRules(db), pollHandler.Create)
		pollsAuth.PUT("/:id", middleware.RequireCommunityRules(db), pollHandler.Update)
		pollsAuth.DELETE("/:id", pollHandler.Delete)
		pollsAuth.PUT("/:id/ballot", pollHandler.PutBallot)
		pollsAuth.POST("/:id/close", pollHandler.Close)
	}
	r.GET("/api/me/polls", middleware.AuthMiddleware(db, cfg.JWTSecret), pollHandler.ListMine)

	postsAuth := r.Group("/api/posts")

	postsAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), postReads, middleware.RequireCommunityRules(db))

	{

		postsAuth.POST("", postHandler.Create)

		postsAuth.PUT("/:id", postHandler.Update)

		postsAuth.PATCH("/:id/status", postHandler.UpdateStatus)

		postsAuth.DELETE("/:id", postHandler.Delete)

		postsAuth.POST("/:id/featured-applications", postHandler.CreateFeaturedApplication)
		postsAuth.GET("/:id/featured-application-status", postHandler.GetFeaturedApplicationStatus)
		postsAuth.POST("/:id/collaboration-applications", postHandler.CreateCollaborationApplication)
		postsAuth.POST("/:id/revision-proposals", postHandler.CreateRevisionProposal)

		postsAuth.POST("/:id/replies", replyHandler.Create)

		registerPostBookmarkWriteRoutes(postsAuth, postHandler)

		postsAuth.POST("/:id/appeal", handlers.RetiredCourt)
		postsAuth.POST("/:id/rectification-review", postGovernanceHandler.SubmitRectification)

		postsAuth.GET("/:id/notifications/unread", notificationHandler.GetPostUnreadReplyNotifications)

	}

	// 回复路由（带认证）

	replies := r.Group("/api/replies")

	replies.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))

	{

		replies.DELETE("/:id", replyHandler.Delete)

		replies.GET("/me", replyHandler.GetMeList)

	}

	// 点赞路由

	like := r.Group("/api")

	like.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))

	{

		like.POST("/posts/:id/like", likeHandler.LikePost)

		like.DELETE("/posts/:id/like", likeHandler.UnlikePost)

		like.POST("/replies/:id/like", likeHandler.LikeReply)

		like.DELETE("/replies/:id/like", likeHandler.UnlikeReply)

	}

	// Feed 推荐路由（FEED-1 用户控制 + FEED-2 行为事件采集）

	feed := r.Group("/api/feed")

	feed.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))

	{
		feed.PUT("/posts/:post_id/not-interested", feedHandler.MarkNotInterested)
		feed.DELETE("/posts/:post_id/not-interested", feedHandler.UndoNotInterested)
		feed.PUT("/authors/:author_id/hidden", feedHandler.HideAuthor)
		feed.DELETE("/authors/:author_id/hidden", feedHandler.RestoreAuthor)
		feed.GET("/hidden-authors", feedHandler.GetHiddenAuthors)

		feed.POST("/events/batch", feedEventHandler.RecordEventsBatch)
	}

	// 私信路由

	messages := r.Group("/api/messages")

	messages.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))

	{

		messages.GET("/conversations", messageHandler.GetConversations)

		messages.GET("/events", messageHandler.Events)

		messages.GET("/files/:file_id", messageHandler.ServePrivateFile)

		messages.GET("/users/:target_user_id/conversation", messageHandler.GetConversationWithUser)

		messages.GET("/conversations/:id", messageHandler.GetMessages)

		messages.GET("/:user_id/send-state", messageHandler.GetSendState)

		// 只有"发出私信"是发布内容；已读标记、会话拉取不触发社区规则确认。
		messages.POST("/:user_id", middleware.RequireCommunityRules(db), messageHandler.Send)

		messages.POST("/conversations/:id/read", messageHandler.MarkRead)

		messages.GET("/unread_count", messageHandler.GetUnreadCount)

	}

	// 账号级自定义表情收藏路由。
	emojiPackService := registerEmojiPackRoutes(r, db, cfg.UploadDir, cfg.JWTSecret)
	go emojiPackService.Maintain(appCtx)

	themePackService := registerThemePackRoutes(r, db, cfg.UploadDir, cfg.JWTSecret)
	go themePackService.Maintain(appCtx)

	emojiFavorites := r.Group("/api/emoji/favorites")
	emojiFavorites.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		emojiFavorites.GET("", emojiFavoriteHandler.List)
		emojiFavorites.POST("", emojiFavoriteHandler.Create)
		emojiFavorites.POST("/from-message", emojiFavoriteHandler.CreateFromMessage)
		emojiFavorites.POST("/from-public-image", emojiFavoriteHandler.CreateFromPublicImage)
		emojiFavorites.GET("/:id/file", emojiFavoriteHandler.ServeFile)
		emojiFavorites.GET("/:id/thumbnail", emojiFavoriteHandler.ServeThumbnail)
		emojiFavorites.DELETE("/:id", emojiFavoriteHandler.Delete)
	}

	// 公告路由：/api/announcements 与 /api/notices 为同一资源别名，
	// 注册逻辑见 announcement_routes.go。
	registerAnnouncementRoutes(r, announcementHandler, db, cfg)
	if cfg.CampusCatsEnabled {
		if err := campuscats.Migrate(db); err != nil {
			log.Fatalf("校园猫 PostgreSQL 迁移失败: %v", err)
		}
		vision, visionErr := newCampusCatVisionProvider(cfg)
		if visionErr != nil {
			log.Println("校园猫视觉配置不完整或无效，识图关闭")
		}
		campuscats.Register(appCtx, r, db, cfg.JWTSecret, vision)
	}

	// 举报路由

	reports := r.Group("/api/reports")

	reports.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))

	{

		reports.POST("", reportHandler.Create)

	}

	reportsAdmin := reports.Group("")

	reportsAdmin.Use(middleware.AdminMiddleware())

	{

		reportsAdmin.GET("", reportHandler.GetList)

		reportsAdmin.PUT("/:id/handle", reportHandler.Handle)

	}

	// 治理隐藏帖子整改复审（管理员）。
	rectificationAdmin := r.Group("/api/admin/rectification-reviews")
	rectificationAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
	{
		rectificationAdmin.GET("", postGovernanceHandler.ListRectification)
		rectificationAdmin.POST("/:id/:decision", postGovernanceHandler.ResolveRectification)
	}

	// 公众法庭已退役；只保留历史记录的鉴权读取和管理员收尾。
	r.GET("/api/appeals/public", handlers.RetiredCourt)
	appeals := r.Group("/api/appeals", middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		appeals.POST("/post/:id", handlers.RetiredCourt)
		appeals.POST("/report/:id", handlers.RetiredCourt)
		appeals.POST("/:id/vote", handlers.RetiredCourt)
		appeals.POST("/:id/recuse", handlers.RetiredCourt)
		appeals.GET("", appealHandler.GetList)
		appeals.GET("/:id/evidence/files/:file_id", appealHandler.GetEvidenceFile)
		appeals.GET("/:id", appealHandler.GetOne)
	}

	// 试卷库路由：统一登录校验，普通用户由处理器继续校验教务认证。
	examPapers := r.Group("/api/exam-papers")
	examPapers.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		examPapers.GET("", examPaperHandler.List)
		examPapers.GET("/my-submissions", examPaperHandler.MySubmissions)
		examPapers.DELETE("/my-submissions/:id", examPaperHandler.Withdraw)
		examPapers.POST("/upload-sessions", examPaperHandler.CreateUploadSession)
		examPapers.POST("/upload-sessions/:id/complete", examPaperHandler.CompleteUploadSession)
		examPapers.GET("/:id", examPaperHandler.Get)
		examPapers.POST("", examPaperHandler.Upload)
		examPapers.GET("/:id/preview", examPaperHandler.Preview)
		examPapers.GET("/:id/download", examPaperHandler.Download)
	}
	// 管理员邀请路由

	admin := r.Group("/api/admin")

	admin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())

	{
		admin.GET("/security/overview", securityAdminHandler.Overview)
		admin.GET("/security/events", securityAdminHandler.ListEvents)
		admin.GET("/security/events/:id", securityAdminHandler.GetEvent)
		admin.POST("/security/events/:id/resolve", securityAdminHandler.Resolve)
		admin.POST("/security/events/:id/false-positive", securityAdminHandler.FalsePositive)
		// 管理员可从事件直接封禁来源（限当前接口／账号接口，最长 1 天）并查看、解除封禁；全站封禁仍仅超级管理员。
		admin.POST("/security/events/:id/block", securityAdminHandler.BlockEventSource)
		admin.GET("/security/blocks", securityAdminHandler.ListBlocks)
		admin.DELETE("/security/blocks/:id", securityAdminHandler.RevokeBlock)
		admin.GET("/security/logs", securityAdminHandler.ListSecurityLogs)

		admin.POST("/posts/:id/restore", postGovernanceHandler.AdminRestorePost)
		admin.GET("/rectification", postGovernanceHandler.ListRectification)
		admin.POST("/rectification/:id/:decision", postGovernanceHandler.ResolveRectification)
		admin.GET("/rectification/:reviewId/evidence/:fileId", postGovernanceHandler.ServeRectificationEvidenceFile)
		admin.GET("/appeals/review", appealHandler.AdminGetReviewList)
		admin.POST("/appeals/:id/review", appealHandler.AdminResolveReview)

		admin.GET("/exam-papers", examPaperHandler.AdminList)
		admin.GET("/exam-papers/pending-count", examPaperHandler.AdminPendingCount)
		admin.GET("/exam-papers/:id", examPaperHandler.AdminGet)
		admin.POST("/exam-papers/:id/approve", examPaperHandler.AdminApprove)
		admin.POST("/exam-papers/:id/reject", examPaperHandler.AdminReject)
		admin.PATCH("/exam-papers/:id", examPaperHandler.AdminUpdate)
		admin.POST("/exam-papers/:id/unpublish", examPaperHandler.AdminUnpublish)
		admin.GET("/candidates", invitationHandler.GetCandidates)
		admin.GET("/candidates/stats", invitationHandler.GetCandidatesStats)

		admin.GET("/feed/metrics", feedMetricsHandler.AdminMetrics)
		admin.GET("/feed/metrics/baseline", feedMetricsHandler.AdminBaseline)

		admin.GET("/members", invitationHandler.GetMembers)

		admin.POST("/invite/:user_id", invitationHandler.Create)

		admin.GET("/invitations/pending", invitationHandler.GetApprovalList)

		admin.POST("/invitations/:id/vote", invitationHandler.VoteApprove)

		admin.GET("/removals/pending", teacherHandler.GetRemovalRequests)

		admin.GET("/featured-applications", postHandler.AdminGetFeaturedApplications)
		admin.POST("/featured-applications/:id/approve", postHandler.AdminApproveFeaturedApplication)
		admin.POST("/featured-applications/:id/reject", postHandler.AdminRejectFeaturedApplication)
		admin.GET("/posts/pinned", postHandler.AdminGetPinnedPosts)
		admin.POST("/posts/:id/pin", postHandler.AdminPinPost)
		admin.POST("/posts/:id/unpin", postHandler.AdminUnpinPost)
		admin.POST("/posts/:id/unfeature", postHandler.AdminUnfeaturePost)
		admin.POST("/competitions/categories", competitionHandler.AdminCreateCategory)
		admin.PUT("/competitions/categories/:id", competitionHandler.AdminUpdateCategory)
		admin.DELETE("/competitions/categories/:id", competitionHandler.AdminDeleteCategory)
		admin.GET("/competitions/events", competitionHandler.AdminListEvents)
		admin.GET("/competitions/audience-options", competitionHandler.AdminCompetitionAudienceOptions)
		admin.GET("/competitions/overview", competitionHandler.AdminGetEventsOverview)
		admin.POST("/competitions/events/batch-action", competitionHandler.AdminBatchAction)
		admin.POST("/competitions/events", competitionHandler.AdminCreateEvent)
		admin.PUT("/competitions/events/:id", competitionHandler.AdminUpdateEvent)
		admin.DELETE("/competitions/events/:id", competitionHandler.AdminDeleteEvent)
		admin.POST("/competitions/events/:id/archive", competitionHandler.AdminArchiveEvent)
		admin.POST("/competitions/events/:id/publish", competitionHandler.AdminPublishEvent)
		admin.POST("/competitions/events/:id/restore", competitionHandler.AdminRestoreEvent)
		admin.POST("/competitions/events/:id/verify", competitionHandler.AdminVerifyEvent)
		admin.POST("/competitions/import-json/preview", competitionHandler.AdminImportJSONPreview)
		admin.POST("/competitions/import-json/commit", competitionHandler.AdminImportJSONCommit)
		if cfg.CompetitionCatalogV2Enabled {
			admin.POST("/competition-catalog/baseline/export", competitionHandler.AdminExportCompetitionCatalogBaseline)
			admin.POST("/competition-catalog/baseline/export-identity", competitionHandler.AdminExportCompetitionCatalogIdentityBaseline)
			admin.POST("/competition-catalog/packages/validate", competitionHandler.AdminValidateCompetitionCatalog)
			admin.POST("/competition-catalog/packages/import", competitionHandler.AdminImportCompetitionCatalog)
			admin.GET("/competition-catalog/packages", competitionHandler.AdminListCompetitionCatalogPackages)
			admin.GET("/competition-catalog/legacy-resolutions", competitionHandler.AdminListCompetitionLegacyResolutions)
			admin.GET("/competition-catalog/packages/:id", competitionHandler.AdminGetCompetitionCatalogPackage)
			admin.GET("/competition-catalog/packages/:id/diff", competitionHandler.AdminDiffCompetitionCatalogPackage)
			admin.POST("/competition-catalog/packages/:id/mappings/suggest", competitionHandler.AdminSuggestCompetitionCatalogLegacyMappings)
			admin.GET("/competition-catalog/packages/:id/mappings", competitionHandler.AdminListCompetitionCatalogLegacyMappings)
			admin.PUT("/competition-catalog/packages/:id/mappings/:mapping_id", competitionHandler.AdminReviewCompetitionCatalogLegacyMapping)
			admin.POST("/competition-catalog/packages/:id/mappings/batch-confirm", competitionHandler.AdminBatchConfirmCompetitionCatalogLegacyMappings)
			admin.POST("/competition-catalog/packages/:id/mappings/inherit", competitionHandler.AdminInheritCompetitionCatalogLegacyMappings)
			admin.POST("/competition-catalog/packages/:id/preflight", competitionHandler.AdminPreflightCompetitionCatalog)
			admin.POST("/competition-catalog/packages/:id/activate", competitionHandler.AdminActivateCompetitionCatalog)
			admin.POST("/competition-catalog/packages/:id/rollback", competitionHandler.AdminRollbackCompetitionCatalog)
		}
		admin.GET("/competitions/import-batches", competitionHandler.AdminListImportBatches)
		admin.GET("/competitions/import-batches/:batch_id", competitionHandler.AdminGetImportBatch)
		admin.GET("/competitions/share-snapshots", competitionHandler.AdminListShareSnapshots)
		admin.POST("/competitions/share-snapshots/:id/disable", competitionHandler.AdminDisableShareSnapshot)
		admin.POST("/competitions/share-snapshots/:id/restore", competitionHandler.AdminRestoreShareSnapshot)

	}

	adminSuper := r.Group("/api/admin")

	adminSuper.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.SuperAdminMiddleware())

	{

		adminSuper.POST("/promote", invitationHandler.DirectPromote)
		adminSuper.GET("/competition-awards/verifications", competitionHandler.ListCompetitionAwardVerifications)
		adminSuper.GET("/competition-awards/verifications/:id", competitionHandler.GetCompetitionAwardVerification)
		adminSuper.POST("/competition-awards/verifications/:id/approve", competitionHandler.ApproveCompetitionAwardVerification)
		adminSuper.POST("/competition-awards/verifications/:id/reject", competitionHandler.RejectCompetitionAwardVerification)
		adminSuper.GET("/competition-awards/verifications/:id/evidence/:file_id", competitionHandler.DownloadAdminCompetitionAwardEvidence)

	}

	// 上传路由

	r.POST("/api/upload", middleware.AuthMiddleware(db, cfg.JWTSecret), uploadHandler.Upload)

	r.POST("/api/upload_multiple", middleware.AuthMiddleware(db, cfg.JWTSecret), uploadHandler.UploadMultiple)

	// 教务系统路由
	// Provider-aware 身份路由只保存最小学生身份；研究生学校会话与密码不进入 Go 服务端持久层。
	studentIdentity := r.Group("/api/student-identity")
	studentIdentity.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	// 过渡期仅由部署开关保留旧版流程，新版教务不再调用这些入口。
	identityMutationHandler := func(handler gin.HandlerFunc) gin.HandlerFunc {
		if cfg.SchoolAuthorityRetired || cfg.SchoolLegacySecretsFrozen {
			return handlers.FrozenAcademicIdentityMutation
		}
		return handler
	}
	// 本机绑定不经过旧学校代理开关，服务器仅保存最小身份声明。
	studentIdentity.POST("/bind", academicIdentityHandler.BindLocal)
	studentIdentity.POST("/challenge", identityMutationHandler(academicIdentityHandler.CreateChallenge))
	studentIdentity.POST("/verify", identityMutationHandler(academicIdentityHandler.Verify))
	studentIdentity.POST("/verify-session", identityMutationHandler(academicIdentityHandler.VerifySession))
	studentIdentity.POST("/change/challenge", identityMutationHandler(academicIdentityHandler.CreateChangeChallenge))
	studentIdentity.POST("/change", identityMutationHandler(academicIdentityHandler.Change))
	studentIdentity.GET("", academicIdentityHandler.List)
	academicConfigs := handlers.NewAcademicAccountConfigHandler(db)
	configRoutes := r.Group("/api/academic-account-configs", middleware.AuthMiddleware(db, cfg.JWTSecret))
	configRoutes.GET("", academicConfigs.List)
	configRoutes.PUT("/:provider", academicConfigs.Mutate)
	configRoutes.DELETE("/:provider", academicConfigs.Mutate)

	// 扫码同步：网页出码、手机 App 扫码后上传端到端加密的本机教务资料。
	// 服务端只在内存中转密文，不落库；不依赖学校代理，因此不挂学校退役开关。
	academicTransfer := handlers.NewAcademicTransferHandler()
	transferRoutes := r.Group("/api/academic-transfer/sessions", middleware.AuthMiddleware(db, cfg.JWTSecret))
	transferRoutes.POST("", academicTransfer.Create)
	transferRoutes.GET("/:id", academicTransfer.Get)
	academicTransfer.RegisterAppRoutes(transferRoutes)
	// 已安装旧版 App 曾重复拼接 /api；只兼容这三个手机操作，鉴权及归属检查完全一致。
	legacyTransferRoutes := r.Group("/api/api/academic-transfer/sessions", middleware.AuthMiddleware(db, cfg.JWTSecret))
	academicTransfer.RegisterAppRoutes(legacyTransferRoutes)

	// 解绑是纯本机撤销操作，不访问学校系统；学校退役或旧密钥冻结期间仍必须
	// 可用，否则用户无法撤销服务端可信身份。JWT、归属校验、事务与幂等由
	// Unbind 自身保证。
	studentIdentity.DELETE("", academicIdentityHandler.Unbind)

	edu := r.Group("/api/edu")
	if cfg.SchoolAuthorityRetired {
		edu.Use(middleware.SchoolAuthorityRetiredMiddleware)
	}

	{

		edu.GET("/status", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.GetEduStatus)

		edu.POST("/bind", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.BindEdu)

		edu.DELETE("/bind", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.UnbindEdu)

		edu.POST("/session/logout", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.LogoutEduSession)

		edu.POST("/session/resume", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.ResumeEduSession)

		edu.DELETE("/authorization", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.RevokeEduAuthorization)

		edu.POST("/courses", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.GetCourses)

		// 保留旧路径仅用于返回明确的客户端升级提示，绝不再代理服务端课表缓存。
		edu.GET("/courses/local", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.RetiredCourseCache)

		edu.POST("/courses/sync", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.RetiredCourseCache)

		edu.POST("/grades", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.GetGrades)

		edu.POST("/grades/detail", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.GetGradeDetail)

		edu.POST("/academic-situation", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.GetAcademicSituation)

		edu.POST("/credit-requirements", middleware.AuthMiddleware(db, cfg.JWTSecret), eduHandler.GetCreditRequirements)

		edu.POST("/pre_verify", eduHandler.PreVerify) // 注册前验证教务账号

	}

	// 超级管理员路由

	superAdmin := r.Group("/api/super")

	superAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.SuperAdminMiddleware())

	{

		// 学生身份依据盘点：只读，用来把 legacy_migration 的真实规模搞清楚再决定要不要收紧。
		superAdmin.GET("/academic-identity/verification-inventory", academicIdentityHandler.VerificationInventory)
		superAdmin.GET("/security/blocks", securityAdminHandler.ListBlocks)
		superAdmin.POST("/security/blocks", securityAdminHandler.CreateBlock)
		superAdmin.DELETE("/security/blocks/:id", securityAdminHandler.RevokeBlock)

		superAdmin.GET("/users", superAdminHandler.GetUsers)
		superAdmin.GET("/lottery/events", superAdminHandler.GetLotteryEvents)
		superAdmin.POST("/lottery", superAdminHandler.CreateLotteryEvent)
		superAdmin.PUT("/lottery/:id", superAdminHandler.UpdateLotteryEvent)
		superAdmin.DELETE("/lottery/:id", superAdminHandler.DeleteLotteryEvent)
		superAdmin.GET("/lottery/participants", superAdminHandler.GetLotteryParticipants)
		superAdmin.DELETE("/lottery/participants/:event_id/:user_id", superAdminHandler.KickLotteryParticipant)

		superAdmin.PUT("/users/:id/role", superAdminHandler.UpdateUserRole)
		superAdmin.PUT("/users/:id/credit", superAdminHandler.UpdateUserCredit)

		superAdmin.POST("/users/:id/reset_password", superAdminHandler.ResetUserPassword)

		superAdmin.DELETE("/users/:id", superAdminHandler.DeleteUser)

		superAdmin.GET("/stats", superAdminHandler.GetStatistics)

		superAdmin.GET("/admin_logs", superAdminHandler.GetAdminLogs)

		superAdmin.POST("/admin_logs/revoke_exp", superAdminHandler.RevokeAdminExp)
		superAdmin.GET("/app-releases", appUpdateHandler.AdminList)
		superAdmin.GET("/app-releases/:id", appUpdateHandler.AdminGet)
		superAdmin.POST("/app-releases", appUpdateHandler.AdminCreate)
		superAdmin.PATCH("/app-releases/:id", appUpdateHandler.AdminUpdate)
		superAdmin.POST("/app-releases/:id/publish", appUpdateHandler.AdminPublish)
		superAdmin.POST("/app-releases/:id/withdraw", appUpdateHandler.AdminWithdraw)
		superAdmin.DELETE("/app-releases/:id", appUpdateHandler.AdminDeleteDraft)
		superAdmin.POST("/checkin/users/:id/rebuild", checkinHandler.RebuildUserStats)
		superAdmin.GET("/checkin/inspect", checkinHandler.InspectStats)
		superAdmin.POST("/checkin/rebuild-all", checkinHandler.RebuildAllStats)
		superAdmin.GET("/checkin/compensations", checkinCompensationHandler.ListCampaigns)
		superAdmin.POST("/checkin/compensations", checkinCompensationHandler.Publish)
		superAdmin.POST("/checkin/compensations/:id/close", checkinCompensationHandler.Close)

		superAdmin.GET("/invitations/pending", invitationHandler.GetApprovalList)

		superAdmin.POST("/invitations/:id/approve", invitationHandler.Approve)
	}

	// 二课查询路由

	r.POST("/api/erke/scores", withSchoolRetirement(middleware.AuthMiddleware(db, cfg.JWTSecret), erkeHandler.GetScores)...)

	// 用户反馈路由（旧版兼容）

	r.POST("/api/feedback", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), feedbackHandler.Submit)

	// 反馈工单系统（用户端）
	feedbackGroup := r.Group("/api/feedback")
	feedbackGroup.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		feedbackGroup.POST("/tickets", feedbackTicketHandler.CreateTicket)
		feedbackGroup.GET("/tickets", feedbackTicketHandler.ListMyTickets)
		feedbackGroup.GET("/tickets/unread-count", feedbackTicketHandler.GetUnreadCount)
		feedbackGroup.GET("/tickets/:id", feedbackTicketHandler.GetTicketDetail)
		feedbackGroup.POST("/tickets/:id/messages", feedbackTicketHandler.AddMessage)
		feedbackGroup.POST("/tickets/:id/reopen", feedbackTicketHandler.ReopenTicket)
		feedbackGroup.POST("/tickets/:id/confirm-resolved", feedbackTicketHandler.ConfirmResolved)
		feedbackGroup.GET("/attachments/:file_id", feedbackTicketHandler.ServeAttachment)
	}

	// 反馈工单系统（管理员端）
	feedbackAdmin := r.Group("/api/admin/feedback")
	feedbackAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
	{
		feedbackAdmin.GET("/tickets", feedbackTicketHandler.AdminListTickets)
		feedbackAdmin.GET("/tickets/stats", feedbackTicketHandler.AdminGetStats)
		feedbackAdmin.GET("/assignees", feedbackTicketHandler.AdminListAssignees)
		feedbackAdmin.GET("/tickets/:id", feedbackTicketHandler.AdminGetTicketDetail)
		feedbackAdmin.POST("/tickets/:id/messages", feedbackTicketHandler.AdminAddMessage)
		feedbackAdmin.PATCH("/tickets/:id/status", feedbackTicketHandler.AdminUpdateStatus)
		feedbackAdmin.POST("/tickets/:id/request-info", feedbackTicketHandler.AdminRequestInfo)
		feedbackAdmin.PATCH("/tickets/:id/assignee", feedbackTicketHandler.AdminUpdateAssignee)
	}

	// 教程页面路由（公开读，管理员写）

	tutorialHandler := handlers.NewTutorialHandler(db)
	r.GET("/api/tutorial/:key", tutorialHandler.Get)

	r.PUT("/api/tutorial/:key", middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), tutorialHandler.Update)

	// 避雷版块 - 教师路由

	teacher := r.Group("/api/teachers")

	{

		teacher.GET("", teacherHandler.GetList)

	}

	teacherAdmin := teacher.Group("")

	teacherAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())

	{

		teacherAdmin.GET("/pending", teacherHandler.GetPending)

		teacherAdmin.GET("/logs", teacherHandler.GetLogs)

		teacherAdmin.PUT("/:id/verify", teacherHandler.Verify)

		teacherAdmin.DELETE("/:id/reject", teacherHandler.RejectTeacher)

		teacherAdmin.POST("/:id/merge-into", teacherHandler.MergeInto)

	}

	// 兼容显式管理员路径 POST /api/admin/teachers/:id/merge-into (§21.1)
	r.POST("/api/admin/teachers/:id/merge-into",
		middleware.AuthMiddleware(db, cfg.JWTSecret),
		middleware.AdminMiddleware(),
		teacherHandler.MergeInto)

	// 教师与课程数据治理路由 (§22)
	teacherGovernanceHandler := handlers.NewTeacherGovernanceHandler(db)
	registerTeacherGovernance := func(group *gin.RouterGroup) {
		group.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
		{
			group.GET("/duplicate-groups", teacherGovernanceHandler.ListDuplicateGroups)
			group.POST("/merge-preview", teacherGovernanceHandler.PreviewMerge)
			group.POST("/merge", teacherGovernanceHandler.Merge)
			group.POST("/course-merge-preview", teacherGovernanceHandler.PreviewCourseMerge)
			group.POST("/course-merge", teacherGovernanceHandler.CourseMerge)
			group.GET("/courses", teacherGovernanceHandler.SearchCourses)
			group.GET("/merge-records", teacherGovernanceHandler.ListMergeRecords)
			group.GET("/teachers", teacherGovernanceHandler.ListTeachers)
			group.GET("/alias-targets", teacherGovernanceHandler.SearchAliasTargets)
			group.GET("/aliases", teacherGovernanceHandler.ListAliases)
			group.POST("/aliases", teacherGovernanceHandler.AddAlias)
			group.DELETE("/aliases/:id", teacherGovernanceHandler.DeleteAlias)
		}
	}
	registerTeacherGovernance(r.Group("/api/admin/teacher-governance"))
	registerTeacherGovernance(r.Group("/api/api/admin/teacher-governance"))

	teacherAuth := teacher.Group("")

	teacherAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))

	{

		teacherAuth.GET("/:id", teacherHandler.GetDetail)

		teacherAuth.POST("", teacherHandler.Create)

		teacherAuth.POST("/:id/rate", teacherHandler.Rate)

		teacherAuth.DELETE("/rating/:id", teacherHandler.DeleteRating)

		teacherAuth.PUT("/ratings/:id/vote", teacherHandler.VoteRating)

		teacherAuth.POST("/rating/:id/report", teacherHandler.ReportRating)

	}

	teacherAdminVotes := teacher.Group("")

	teacherAdminVotes.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())

	{

		teacherAdminVotes.POST("/admin/:id/vote-remove", teacherHandler.VoteRemoveAdmin)

		teacherAdminVotes.GET("/admin/:id/votes", teacherHandler.GetAdminVotes)

	}

	// 课程评价路由

	// 标准学科：列表与详情公开可读，解析需要登录。
	courseSubjects := r.Group("/api/course-subjects")

	{

		// resolve 必须注册在 /:id 之前，否则会被当作学科 ID 解析。
		courseSubjects.GET("/resolve", middleware.AuthMiddleware(db, cfg.JWTSecret), courseEvaluationHandler.Resolve)

		courseSubjects.GET("", courseEvaluationHandler.ListSubjects)

		courseSubjects.GET("/:id", courseEvaluationHandler.GetSubject)

	}

	courseEvaluationAuth := r.Group("/api/course-evaluations")

	courseEvaluationAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))

	{

		courseEvaluationAuth.POST("", courseEvaluationHandler.Submit)

	}

	userCourseEvaluation := r.Group("/api/user/course-evaluations")

	userCourseEvaluation.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))

	{

		userCourseEvaluation.GET("", courseEvaluationHandler.ListMine)

		userCourseEvaluation.PATCH("/:id", courseEvaluationHandler.Update)

	}

	adminCourseEvaluation := r.Group("/api/admin/course-evaluations")

	adminCourseEvaluation.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())

	{

		adminCourseEvaluation.GET("/pending", courseEvaluationHandler.ListPending)

		adminCourseEvaluation.PUT("/:id/approve", courseEvaluationHandler.Approve)

		adminCourseEvaluation.PUT("/:id/reject", courseEvaluationHandler.Reject)

	}

	// 专业榜路由

	major := r.Group("/api/majors")

	{

		major.GET("", majorHandler.GetList)

	}

	majorAdmin := major.Group("")

	majorAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())

	{

		majorAdmin.GET("/pending", majorHandler.GetPending)

		majorAdmin.PUT("/:id/verify", majorHandler.Verify)

		majorAdmin.DELETE("/:id/reject", majorHandler.Reject)

		majorAdmin.DELETE("/:id", majorHandler.DeleteMajor)

	}

	majorAuth := major.Group("")

	majorAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))

	{

		majorAuth.GET("/:id", majorHandler.GetDetail)

		majorAuth.POST("", majorHandler.Create)

		majorAuth.POST("/:id/rate", majorHandler.Rate)

		majorAuth.DELETE("/rating/:id", majorHandler.DeleteRating)

		majorAuth.PUT("/ratings/:id/vote", majorHandler.VoteRating)

	}

	// 食堂榜路由

	canteen := r.Group("/api/canteens")

	{

		canteen.GET("", canteenHandler.GetList)

		// 食堂发现/排行聚合接口（公开）：
		// /home 与 /rankings 是静态段，优先于 /:id 注册避免歧义。
		canteen.GET("/home", canteenHandler.GetHome)
		canteen.GET("/rankings", canteenHandler.GetRankings)
		canteen.GET("/search", canteenHandler.Search)
		canteen.GET("/meta", canteenHandler.GetMeta)

		// 食堂详情属于公开内容；存在有效登录态时附带“我的评价/投票”状态。
		canteen.GET("/:id", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetDetail)
		canteen.GET("/:id/detail", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetDetail)

		// 菜品图库公开接口
		canteen.GET("/:id/dishes", canteenDishHandler.ListDishes)
		canteen.GET("/:id/dishes/:dishId", canteenDishHandler.GetDish)
		canteen.GET("/:id/reviews", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetReviews)
		canteen.GET("/:id/display-reviews", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetDisplayReviews)
		canteen.GET("/:id/reviews/history/:userId", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetReviewHistory)
		canteen.GET("/:id/reviewers/:userId/history", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetReviewHistory)
		canteen.GET("/:id/dish-suggestions", canteenHandler.GetDishSuggestions)
		canteen.GET("/dishes/:dishId/reviews", canteenHandler.GetDishReviews)
		canteen.GET("/dishes/hot", canteenHandler.GetHotDishes)

	}

	canteenAdmin := canteen.Group("")

	canteenAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())

	{

		canteenAdmin.GET("/pending", canteenHandler.AdminListPending)
		canteenAdmin.GET("/admin-list", canteenHandler.AdminListCanteens)

		canteenAdmin.POST("/:id/approve", canteenHandler.ApproveCanteen)

		canteenAdmin.POST("/:id/offline", canteenHandler.OfflineCanteen)
		canteenAdmin.POST("/:id/online", canteenHandler.OnlineCanteen)

		canteenAdmin.DELETE("/:id/pending", canteenHandler.RejectCanteen)

		canteenAdmin.DELETE("/:id", canteenHandler.DeleteCanteen)

		canteenAdmin.PUT("/:id/image", canteenHandler.UpdateImage)
		canteenAdmin.PATCH("/:id", canteenHandler.AdminUpdateCanteen)
		canteenAdmin.GET("/:id/display-tags", canteenHandler.GetDisplayTags)
		canteenAdmin.PUT("/:id/display-tags", canteenHandler.UpdateDisplayTags)

		// 菜品实拍管理与事后治理
		canteenAdmin.GET("/dish-photos/:photoId", canteenDishPhotoAdminHandler.AdminGetDishPhotoDetail)
		canteenAdmin.POST("/dish-photos/:photoId/archive", canteenDishPhotoAdminHandler.ArchiveDishPhoto)
		canteenAdmin.POST("/dish-photos/:photoId/cover", canteenDishPhotoAdminHandler.SetDishPhotoCover)
		canteenAdmin.PATCH("/dishes/:dishId", canteenDishPhotoAdminHandler.AdminUpdateDish)
		canteenAdmin.POST("/dishes/:dishId/merge", canteenDishPhotoAdminHandler.AdminMergeDish)
		canteenAdmin.GET("/:id/admin-dishes", canteenDishPhotoAdminHandler.AdminListDishes)

	}

	canteenAuth := canteen.Group("")

	// 食堂评价、评分与菜品实拍同样是公开展示的用户内容，必须与帖子走同一道
	// 社区规则门禁（此前按路径前缀白名单的写法漏掉了整个 /api/canteens）。
	canteenAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))

	{

		canteenAuth.POST("", canteenHandler.Create)

		canteenAuth.POST("/:id/rate", canteenHandler.Rate)
		canteenAuth.POST("/:id/reviews", canteenHandler.CreateReview)
		canteenAuth.PATCH("/reviews/:reviewId", canteenHandler.UpdateReview)
		canteenAuth.GET("/reviews/:reviewId/edit-context", canteenHandler.GetReviewEditContext)
		canteenAuth.DELETE("/reviews/:reviewId", canteenHandler.DeleteReview)
		canteenAuth.DELETE("/ratings/:ratingId", canteenHandler.DeleteLegacyRating)
		canteenAuth.PUT("/reviews/:reviewId/vote", canteenHandler.VoteReview)
		canteenAuth.POST("/dishes/:dishId/reviews", canteenHandler.CreateDishReview)

		canteenAuth.PUT("/ratings/:ratingId/vote", canteenHandler.VoteRating)

		// 学生上传菜品实拍
		canteenAuth.POST("/:id/dish-photos", canteenDishPhotoHandler.SubmitDishPhoto)
		canteenAuth.POST("/:id/dish-submissions", canteenDishPhotoHandler.SubmitDishPhotoV2)
		canteenAuth.POST("/dishes/:dishId/resubmit", canteenHandler.ResubmitDish)

	}

	// 评价编辑的语义化别名，供新客户端按计划文档使用；旧 /canteens/reviews/:reviewId 保留。
	canteenReviewAuth := r.Group("/api/canteen-reviews")
	canteenReviewAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))
	canteenReviewAuth.PATCH("/:reviewId", canteenHandler.UpdateReview)
	canteenReviewAuth.DELETE("/:reviewId", canteenHandler.DeleteReview)

	// 违规管理

	violation := r.Group("/api/violations")

	violation.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))

	{

		violation.GET("", teacherHandler.GetViolations)

		violation.POST("/:id/appeal", teacherHandler.AppealViolation)

	}

	violationAdmin := violation.Group("")

	violationAdmin.Use(middleware.AdminMiddleware())

	{

		violationAdmin.POST("", teacherHandler.AddViolation)

		violationAdmin.PUT("/:id/appeal", teacherHandler.HandleAppeal)

	}

	// 管理员违规列表使用独立资源路径，普通用户接口永远只返回当前用户记录。
	adminViolations := r.Group("/api/admin/violations")
	adminViolations.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
	{
		adminViolations.GET("", teacherHandler.GetAdminViolations)
		adminViolations.POST("", teacherHandler.AddViolation)
		adminViolations.PUT("/:id/appeal", teacherHandler.HandleAppeal)
	}

	// 抽奖路由（统一要求登录访问）
	lotteryGroup := r.Group("/api/lottery")
	lotteryGroup.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		lotteryGroup.GET("/current", lotteryHandler.GetCurrent)
		lotteryGroup.GET("/history", lotteryHandler.GetHistory)
		lotteryGroup.POST("/:id/join", lotteryHandler.Join)
	}

	lotteryAdminGroup := r.Group("/api/admin/lottery")

	lotteryAdminGroup.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.SuperAdminMiddleware())

	{

		lotteryAdminGroup.POST("/:id/draw", lotteryHandler.Draw)

	}

	// 校园资讯公开只读路由
	campus := r.Group("/api/campus")
	{
		campus.GET("/articles/latest", campusArticleHandler.GetLatest)
		campus.GET("/articles", campusArticleHandler.List)
		campus.GET("/articles/:id", campusArticleHandler.GetDetail)
	}
	campusCalendars := r.Group("/api/campus-calendars")
	{
		campusCalendars.GET("/current", campusCalendarHandler.GetCurrent)
		campusCalendars.GET("/:academic_year", campusCalendarHandler.GetByAcademicYear)
	}

	calendarAdmin := r.Group("/api/admin/campus-calendars")
	calendarAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
	{
		calendarAdmin.POST("/preview", campusCalendarHandler.Preview)
		calendarAdmin.POST("", campusCalendarHandler.CreateDraft)
		calendarAdmin.POST("/:id/publish", campusCalendarHandler.Publish)
		calendarAdmin.POST("/:id/archive", campusCalendarHandler.Archive)
	}
	classPeriodAdmin := r.Group("/api/admin/class-period-profiles")
	classPeriodAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
	{
		classPeriodAdmin.POST("", classPeriodProfileHandler.Create)
		classPeriodAdmin.GET("", classPeriodProfileHandler.List)
		// 发布动作在 Handler 内再次校验 super_admin。
		classPeriodAdmin.POST("/:id/publish", classPeriodProfileHandler.Publish)
	}

	knowledgeAdmin := r.Group("/api/admin/ai/knowledge")
	knowledgeAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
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
	adminAI.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
	adminAI.GET("/metrics", adminAIHandler.GetMetrics)
	adminAI.GET("/gray-dashboard", adminAIHandler.GetGrayDashboard)
	adminAI.GET("/regression-candidates", adminAIHandler.ListRegressionCandidates)
	adminAI.POST("/regression-candidates/:run_id/review", func(c *gin.Context) {
		if aiRuntime == nil {
			c.JSON(http.StatusServiceUnavailable, gin.H{"code": "ai_runtime_unavailable"})
			return
		}
		c.Set("ai_runtime", aiRuntime)
		adminAIHandler.ReviewRegressionCandidate(c)
	})

	// 能力探测保持可达，客户端据此读取统一的服务状态与账号配额。
	aiCapabilities := r.Group("/api/ai")
	aiCapabilities.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	device := handlers.NewDeviceAgentHandler(db, cfg)
	aiCapabilities.GET("/agent/config", device.Config)
	aiCapabilities.POST("/agent/completions", device.Completions)
	{
		aiCapabilities.GET("/capabilities", aiCapabilitiesHandler.Get)
		aiCapabilities.GET("/permissions/overview", aiUserPermissionHandler.Overview(aiCapabilitiesHandler, competitionHandler))
		aiCapabilities.POST("/schedule-import", middleware.ScheduleImportRateLimit(), handlers.NewScheduleImportHandler(scheduleImporter))
		aiCapabilities.POST("/exam-import", middleware.ExamImportRateLimit(), handlers.NewExamImportHandler(scheduleImporter))
		aiCapabilities.GET("/tools/competition-capability-profile", competitionHandler.GetAICompetitionCapabilityProfile)
		aiCapabilities.POST("/action-drafts/competition-plan", competitionHandler.CreateCompetitionPlanActionDraft)
		aiCapabilities.POST("/action-drafts/calendar-event", userCalendarHandler.CreateCalendarEventDraft)
		aiCapabilities.POST("/action-drafts/calendar-reminder", userCalendarHandler.CreateCalendarReminderDraft)
	}
	if aiRuntimeHandler != nil {
		aiProtected := r.Group("/api/ai")
		aiProtected.Use(
			middleware.AuthMiddleware(db, cfg.JWTSecret),
			middleware.AIAccessMiddleware(cfg.AIEnabled),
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

	// 版本信息。/api/version 是旧客户端兼容适配器，发布版本统一从
	// AppRelease 读取，避免与 /api/app/update 维护两套版本真相。
	r.GET("/api/version", func(c *gin.Context) {
		latest, err := appReleaseService.GetLatestPublished(c.Request.Context(), models.AppReleasePlatformAndroid, models.AppReleaseChannelStable)
		if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
			c.JSON(http.StatusServiceUnavailable, gin.H{"code": "version_service_unavailable", "error": "版本服务暂不可用"})
			return
		}

		response := gin.H{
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
			"version":             "",
			"min_version":         "",
			"min_version_code":    int64(0),
			"force_update":        false,
			"download_url":        "",
			"github_download_url": "https://github.com/zhouwu97/SYLUlive/releases",
			"gitee_download_url":  "https://gitee.com/chunhezi/SYLUlive/releases",
			"update_msg":          "",
		}
		if latest == nil {
			c.JSON(http.StatusOK, response)
			return
		}

		currentVersionRaw := strings.TrimSpace(c.Query("version_code"))
		if currentVersionRaw == "" {
			currentVersionRaw = strings.TrimSpace(c.GetHeader("X-App-Version-Code"))
		}
		currentVersion, parseErr := strconv.ParseInt(currentVersionRaw, 10, 64)
		forceUpdate := parseErr == nil && currentVersion > 0 && currentVersion < latest.MinimumSupportedVersionCode
		downloadURL := "/api/app/releases/" + strconv.FormatUint(uint64(latest.ID), 10) + "/download"
		if latest.DeliveryMode == models.AppReleaseDeliveryModeExternalMarket {
			downloadURL = latest.ActionURL
		}
		response["version"] = latest.VersionName
		// 旧协议只有字符串字段，使用同源的最低支持构建号，同时提供
		// min_version_code 供能理解新协议的客户端使用。
		response["min_version"] = strconv.FormatInt(latest.MinimumSupportedVersionCode, 10)
		response["min_version_code"] = latest.MinimumSupportedVersionCode
		response["force_update"] = forceUpdate
		response["download_url"] = downloadURL
		response["update_msg"] = latest.Changelog
		c.JSON(http.StatusOK, response)
	})

	log.Printf("服务器启动在 %s", cfg.ServerListenAddr)
	server := &http.Server{
		Addr:              cfg.ServerListenAddr,
		Handler:           r,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	serveErr := serveUntilShutdown(appCtx, server, 10*time.Second)
	stopApp()
	if examPaperStorageCron != nil {
		examPaperStorageCron.Wait()
	}
	if eduCredentialCleanupCron != nil {
		eduCredentialCleanupCron.Wait()
	}
	if eduBindingRecoveryCron != nil {
		eduBindingRecoveryCron.Wait()
	}
	if idempotencyCleanupCron != nil {
		idempotencyCleanupCron.Wait()
	}
	if competitionObservabilityCron != nil {
		competitionObservabilityCron.Wait()
	}
	if uploadMaintenanceCron != nil {
		uploadMaintenanceCron.Wait()
	}
	if feedMetricsCron != nil {
		feedMetricsCron.Wait()
	}
	if lotteryCron != nil {
		lotteryCron.Wait()
	}
	<-marketExpiryRemindersDone
	if serveErr != nil {
		log.Fatal("服务器运行失败:", serveErr)
	}

}

// ensureSystemSuperAdmin 确保系统只有指定超级管理员种子账号。

func ensureSystemSuperAdmin(db *gorm.DB, studentID, password string) {

	var existing models.User
	now := time.Now()

	if err := db.Where("student_id = ?", studentID).First(&existing).Error; err == nil {
		// 已存在的种子账号不因服务重启而覆盖密码或无条件轮换令牌；
		// 只有角色真的发生变化时才通过统一 Service 失效旧会话。
		if existing.Role != models.RoleSuperAdmin {
			if err := services.UpdateUserRoleAndInvalidateToken(db, existing.ID, models.RoleSuperAdmin); err != nil {
				log.Printf("系统超级管理员角色修复失败: %v", err)
			}
		}
		if err := db.Model(&existing).Updates(map[string]interface{}{
			"nickname":       "超级管理员",
			"credit_score":   100,
			"account_status": "active",
			"cancelled_at":   nil,
		}).Error; err != nil {
			log.Printf("系统超级管理员状态更新失败: %v", err)
		}
		// 超管种子账号不经教务注册流程，但必须满足登录查询的已认证身份条件。
		db.Model(&existing).
			Where("student_verified_at IS NULL").
			UpdateColumn("student_verified_at", now)

	} else {

		hashedPassword, _ := bcrypt.GenerateFromPassword([]byte(password), bcrypt.DefaultCost)

		user := models.User{

			StudentID: studentID,

			PasswordHash: string(hashedPassword),

			Nickname: "超级管理员",

			Role: models.RoleSuperAdmin,

			CreditScore: 100,

			AccountStatus: "active",

			StudentVerifiedAt: &now,
		}

		db.Create(&user)

	}

	var legacyAdmin models.User
	if err := db.Select("id", "role").Where("student_id = ? AND role = ?", "admin", models.RoleAdmin).First(&legacyAdmin).Error; err == nil {
		if err := services.UpdateUserRoleAndInvalidateToken(db, legacyAdmin.ID, models.RoleUser); err != nil {
			log.Printf("遗留 admin 账号降权失败: %v", err)
		}
	}

	log.Printf("系统超级管理员已就绪: %s", studentID)

}

// ensureSecurityHardeningSchema 建立文件访问范围和举报 pending 唯一约束，
// 历史文件权限由带版本号的事务迁移修复，普通重启不再全量重置。
func ensureSecurityHardeningSchema(db *gorm.DB) error {
	if !db.Migrator().HasColumn(&models.File{}, "AccessScope") {
		if err := db.Migrator().AddColumn(&models.File{}, "AccessScope"); err != nil {
			return err
		}
	}
	if db.Migrator().HasTable(&models.Report{}) && !db.Migrator().HasColumn(&models.Report{}, "TargetKey") {
		if err := db.Migrator().AddColumn(&models.Report{}, "TargetKey"); err != nil {
			return err
		}
	}
	statements := []string{
		`CREATE INDEX IF NOT EXISTS idx_files_access_scope ON files (access_scope)`,
		`DROP INDEX IF EXISTS uq_pending_report_target`,
		`CREATE UNIQUE INDEX IF NOT EXISTS uq_pending_report_target
 ON reports (reporter_id, target_type, target_id, target_key)
 WHERE status = 'pending'`,
	}
	for _, statement := range statements {
		if err := db.Exec(statement).Error; err != nil {
			return err
		}
	}
	if err := services.MigrateFileAccessScopes(db); err != nil {
		return err
	}
	if err := services.MigrateDishPhotoAccessScopes(db); err != nil {
		return err
	}
	return services.BackfillPublicImageVariantTasks(db)
}

// ensureUserCalendarReminderLiveUniqueIndex 将提醒唯一性限定在未软删除记录。
// 旧版本既有表可能同时存在 SQL constraint 和 GORM index，必须先清理两者，
// 否则删除后重新添加同一提前量仍会被历史软删除行挡住。
func ensureUserCalendarReminderLiveUniqueIndex(db *gorm.DB) error {
	statements := []string{
		`DROP INDEX IF EXISTS idx_user_calendar_reminders_event_offset`,
		`CREATE UNIQUE INDEX IF NOT EXISTS uq_user_calendar_reminders_event_offset_live
 ON user_calendar_reminders (event_id, minutes_before)
 WHERE deleted_at IS NULL`,
	}
	if db.Dialector.Name() == "postgres" {
		statements = append([]string{
			`ALTER TABLE user_calendar_reminders DROP CONSTRAINT IF EXISTS uq_user_calendar_reminders_event_offset`,
		}, statements...)
	}
	for _, statement := range statements {
		if err := db.Exec(statement).Error; err != nil {
			return err
		}
	}
	return nil
}

// ensureUserCalendarAgentActionUniqueIndex 以草稿 ID 作为 Agent 写入的幂等键，
// 即使确认请求并发到达，也不允许同一草稿落出两条创建事件。
func ensureUserCalendarAgentActionUniqueIndex(db *gorm.DB) error {
	if db == nil {
		return errors.New("数据库连接为空")
	}
	var conflicts []struct {
		UserID         uint
		SourceType     string
		SourceID       string
		DuplicateCount int
	}
	if err := db.Table("user_calendar_events").
		Select("user_id, source_type, source_id, COUNT(*) AS duplicate_count").
		Where("source_type = ? AND NULLIF(TRIM(source_id), '') IS NOT NULL", models.UserCalendarSourceAgentAction).
		Group("user_id, source_type, source_id").Having("COUNT(*) > 1").Scan(&conflicts).Error; err != nil {
		return fmt.Errorf("个人日历 Agent 动作幂等预检失败: %w", err)
	}
	for _, conflict := range conflicts {
		row := models.UserCalendarActionMigrationConflict{
			UserID: conflict.UserID, SourceType: conflict.SourceType, SourceID: conflict.SourceID,
			DuplicateCount: conflict.DuplicateCount, DetectedAt: time.Now(),
		}
		if err := db.Clauses(clause.OnConflict{DoNothing: true}).Create(&row).Error; err != nil {
			return fmt.Errorf("记录个人日历 Agent 动作幂等冲突失败: %w", err)
		}
	}
	if len(conflicts) > 0 {
		return fmt.Errorf("发现 %d 组个人日历 Agent 动作历史重复，已记录到 user_calendar_action_migration_conflicts；请先显式去重", len(conflicts))
	}
	return db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_user_calendar_events_agent_action
 ON user_calendar_events (user_id, source_type, source_id)
 WHERE source_type = 'agent_action' AND source_id <> ''`).Error
}

func ensureFeatureCollaborationIndexes(db *gorm.DB) error {
	statements := []string{
		`CREATE UNIQUE INDEX IF NOT EXISTS uq_featured_application_pending_post
ON featured_applications(post_id)
WHERE status = 'pending'`,
		`CREATE UNIQUE INDEX IF NOT EXISTS uq_collaboration_pending_user_post
ON collaboration_applications(post_id, applicant_id)
WHERE status = 'pending'`,
	}
	for _, statement := range statements {
		if err := db.Exec(statement).Error; err != nil {
			return err
		}
	}
	return nil
}

func ensurePostPinColumns(db *gorm.DB) error {
	statements := []string{
		`ALTER TABLE posts ADD COLUMN IF NOT EXISTS is_pinned BOOLEAN NOT NULL DEFAULT FALSE`,
		`ALTER TABLE posts ADD COLUMN IF NOT EXISTS pinned_at TIMESTAMPTZ`,
		`ALTER TABLE posts ADD COLUMN IF NOT EXISTS pinned_until TIMESTAMPTZ`,
		`ALTER TABLE posts ADD COLUMN IF NOT EXISTS pinned_by BIGINT NOT NULL DEFAULT 0`,
		`ALTER TABLE posts ADD COLUMN IF NOT EXISTS pinned_weight INTEGER NOT NULL DEFAULT 0`,
		`ALTER TABLE posts ADD COLUMN IF NOT EXISTS pinned_reason VARCHAR(500) NOT NULL DEFAULT ''`,
		`CREATE INDEX IF NOT EXISTS idx_posts_active_pin ON posts (board_id, is_pinned, pinned_until, pinned_weight, pinned_at)`,
	}
	for _, statement := range statements {
		if err := db.Exec(statement).Error; err != nil {
			return err
		}
	}
	return nil
}

func ensurePostMarketTagsColumn(db *gorm.DB) error {
	return db.Exec(`ALTER TABLE posts ADD COLUMN IF NOT EXISTS market_tags VARCHAR(200) NOT NULL DEFAULT ''`).Error
}

// ensureAppReleaseIndexes 建立版本检查与超管列表所需的索引和数据约束。
// 版本号在同一平台和渠道下不可复用；PostgreSQL 约束以 NOT VALID 方式新增，
// 避免历史脏数据阻塞上线，同时仍会约束之后的任何新写入。
func ensureAppReleaseIndexes(db *gorm.DB) error {
	statements := []string{
		`CREATE UNIQUE INDEX IF NOT EXISTS uq_app_release_platform_channel_version
		 ON app_releases (platform, channel, version_code)
		 WHERE status IN ('draft','published','withdrawn')`,
		`CREATE INDEX IF NOT EXISTS idx_app_release_lookup
		 ON app_releases (platform, channel, status, version_code DESC)`,
		`CREATE INDEX IF NOT EXISTS idx_app_release_published_at
		 ON app_releases (published_at)`,
	}
	for _, statement := range statements {
		if err := db.Exec(statement).Error; err != nil {
			return err
		}
	}
	if db.Dialector.Name() == "postgres" {
		constraints := []string{
			`DO $$ BEGIN
				IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_app_release_version_code_positive') THEN
					ALTER TABLE app_releases ADD CONSTRAINT chk_app_release_version_code_positive CHECK (version_code > 0) NOT VALID;
				END IF;
			END $$`,
			`DO $$ BEGIN
				IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_app_release_minimum_supported') THEN
					ALTER TABLE app_releases ADD CONSTRAINT chk_app_release_minimum_supported CHECK (minimum_supported_version_code > 0 AND minimum_supported_version_code <= version_code) NOT VALID;
				END IF;
			END $$`,
			`DO $$ BEGIN
				IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_app_release_status') THEN
					ALTER TABLE app_releases ADD CONSTRAINT chk_app_release_status CHECK (status IN ('draft', 'published', 'withdrawn')) NOT VALID;
				END IF;
			END $$`,
		}
		for _, statement := range constraints {
			if err := db.Exec(statement).Error; err != nil {
				return err
			}
		}
	}
	return nil
}

// ensurePostActivitySchema 回填历史讨论时间并建立首页候选查询索引。
// Post 字段由 AutoMigrate 创建；这里的 SQL 同时兼容 PostgreSQL 与 SQLite。
func ensurePostActivitySchema(db *gorm.DB) error {
	statements := []string{
		`UPDATE posts
SET last_activity_at = COALESCE(
    (SELECT MAX(replies.created_at) FROM replies WHERE replies.post_id = posts.id AND replies.status = 'normal'),
    posts.created_at
)
WHERE last_activity_at IS NULL OR last_activity_at < posts.created_at`,
		`CREATE INDEX IF NOT EXISTS idx_posts_home_created ON posts(board_id, status, created_at DESC)`,
		`CREATE INDEX IF NOT EXISTS idx_posts_home_activity ON posts(board_id, status, last_activity_at DESC)`,
		`CREATE INDEX IF NOT EXISTS idx_posts_home_featured ON posts(board_id, is_featured, created_at DESC)`,
	}
	for _, statement := range statements {
		if err := db.Exec(statement).Error; err != nil {
			return err
		}
	}
	return nil
}
