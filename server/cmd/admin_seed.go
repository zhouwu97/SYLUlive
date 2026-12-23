package main

import (
	"errors"
	"strconv"
	"strings"
	"time"

	"golang.org/x/crypto/bcrypt"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/config"
	"shenliyuan/internal/models"
)

func ensureSystemSuperAdmin(db *gorm.DB, cfg *config.Config) error {
	return db.Transaction(func(tx *gorm.DB) error {
		// 首次启动还没有可锁的用户行，多实例必须串行确认同一个固定登录名。
		if tx.Dialector.Name() == "postgres" {
			if err := tx.Exec("SELECT pg_advisory_xact_lock(hashtext(?))", "sylulive-system-seed").Error; err != nil {
				return err
			}
		}
		// 旧部署曾按固定字符串降权，未证实归属的管理员必须先在独立流程中处置。
		var legacy int64
		if err := tx.Model(&models.User{}).Where("student_id = ? AND role = ?", "admin", models.RoleAdmin).Count(&legacy).Error; err != nil {
			return err
		}
		if legacy > 0 {
			return errors.New("存在仍持有管理员角色的遗留 admin 登录名，请核对归属和角色")
		}
		return ensureSeedIdentity(tx, cfg)
	})
}

func ensureSeedIdentity(tx *gorm.DB, cfg *config.Config) error {
	studentID, password := cfg.SuperAdminID, cfg.SuperAdminPass
	conflict := errors.New("系统超管登录标识与现有身份冲突，请核对种子配置和账号归属")
	if strings.TrimSpace(studentID) == "" || strings.TrimSpace(studentID) != studentID {
		return conflict
	}
	var users []models.User
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("student_id = ?", studentID).Limit(2).Find(&users).Error; err != nil {
		return err
	}
	if len(users) > 1 {
		return conflict
	}
	var user models.User
	if len(users) == 1 {
		user = users[0]
		if user.Role != models.RoleSuperAdmin || user.AccountStatus != "active" || user.CancelledAt != nil || user.AccountBanMessage(time.Now()) != "" {
			return conflict
		}
	}
	pinned := cfg.SuperAdminLegacyUserID
	if pinned != "" && (user.ID == 0 || pinned != strconv.FormatUint(uint64(user.ID), 10)) {
		return conflict
	}

	var bound int64
	if err := tx.Model(&models.AcademicIdentityBinding{}).Where("student_id = ? OR user_id = ?", studentID, user.ID).Count(&bound).Error; err != nil {
		return err
	}
	if bound != 0 {
		return conflict
	}

	var aliases []models.AccountLoginAlias
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("value = ? OR user_id = ?", studentID, user.ID).Limit(2).Find(&aliases).Error; err != nil {
		return err
	}
	trusted := len(aliases) == 1 && user.ID != 0 && aliases[0].UserID == user.ID && aliases[0].Value == studentID && aliases[0].Source == "system_seed"
	if len(aliases) > 0 && !trusted {
		return conflict
	}
	if len(users) == 0 {
		hash, err := bcrypt.GenerateFromPassword([]byte(password), bcrypt.DefaultCost)
		if err != nil {
			return err
		}
		user = models.User{StudentID: studentID, PasswordHash: string(hash), Nickname: "超级管理员", Role: models.RoleSuperAdmin, CreditScore: 100, AccountStatus: "active"}
		if err := tx.Create(&user).Error; err != nil {
			return err
		}
	} else if !trusted {
		if user.EmailVerifiedAt != nil || user.AcademicProviderID != "" || user.EduBound || user.EduAuthorized || user.EduStudentID != "" || bcrypt.CompareHashAndPassword([]byte(user.PasswordHash), []byte(password)) != nil {
			return conflict
		}
		if user.StudentVerifiedAt != nil && pinned == "" {
			return errors.New("旧超管带有历史学号标记，请核验原用户 ID 后设置 SUPER_ADMIN_LEGACY_USER_ID 完成迁移")
		}
	}
	// 旧版启动会重新写入此标记。必须在学籍回填前消费，避免给系统账号新增学校身份。
	if user.StudentVerifiedAt != nil {
		if err := tx.Model(&user).UpdateColumn("student_verified_at", nil).Error; err != nil {
			return err
		}
	}
	if trusted {
		return nil
	}
	return tx.Create(&models.AccountLoginAlias{UserID: user.ID, Value: studentID, Source: "system_seed"}).Error
}
