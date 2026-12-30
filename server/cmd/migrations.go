package main

import (
	"log"

	"gorm.io/gorm"

	"shenliyuan/internal/config"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
)

func migrateDatabase(db *gorm.DB, cfg *config.Config) error {
	if err := models.NormalizeConversationPairs(db); err != nil {
		log.Fatalf("failed to normalize legacy conversations: %v", err)
	}
	if err := models.PrepareCompetitionCatalogMigration(db); err != nil {
		log.Fatal("竞赛目录预迁移失败:", err)
	}
	// 空库首次启动时这两张表由 AutoMigrate 新建，其约束和迁移记录在下方直接补齐；已有库仍走版本化迁移。
	freshAIUserPermissions := !db.Migrator().HasTable(&models.AIUserPermission{})
	freshCompetitionCalendar := !db.Migrator().HasTable(&models.UserCompetitionCalendarItem{})

	migrateTables(db)
	if err := models.MigrateLaundry(db); err != nil {
		return err
	}
	if err := models.EnsureIdempotencySchema(db); err != nil {
		return err
	}
	if err := ensureSystemSuperAdmin(db, cfg); err != nil {
		return err
	}
	if err := models.EnsureCompetitionSignalIndexes(db); err != nil {
		log.Fatal("竞赛埋点唯一索引迁移失败:", err)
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
	if err := models.BackfillFeaturedCardSettlements(db); err != nil {
		log.Fatal("历史精华奖励标记迁移失败:", err)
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
	return nil
}

func migrateTables(db *gorm.DB) {
	if err := db.AutoMigrate(
		&models.User{},
		&models.AccountLoginAlias{},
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
		&models.ThemePurchase{},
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
		&models.GiftSkin{}, &models.GiftCampaign{}, &models.GiftPrize{},
		&models.GiftEntry{},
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
}
