package main

import (
	"errors"
	"fmt"
	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
)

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
