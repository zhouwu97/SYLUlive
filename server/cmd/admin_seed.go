package main

import (
	"errors"

	"golang.org/x/crypto/bcrypt"
	"gorm.io/gorm"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
)

func ensureSystemSuperAdmin(db *gorm.DB, studentID, password string) error {
	return db.Transaction(func(tx *gorm.DB) error {
		var user models.User
		err := tx.Where("student_id = ?", studentID).First(&user).Error
		newSeed := errors.Is(err, gorm.ErrRecordNotFound)
		switch {
		case newSeed:
			hash, err := bcrypt.GenerateFromPassword([]byte(password), bcrypt.DefaultCost)
			if err != nil {
				return err
			}
			user = models.User{StudentID: studentID, PasswordHash: string(hash), Nickname: "超级管理员",
				Role: models.RoleSuperAdmin, CreditScore: 100, AccountStatus: "active"}
			if err := tx.Create(&user).Error; err != nil {
				return err
			}
		case err != nil:
			return err
		default:
			// 已有账号重启时保留密码、固定登录名与会话，只有角色变更才撤销旧权限。
			if user.Role != models.RoleSuperAdmin {
				if err := services.UpdateUserRoleAndInvalidateToken(tx, user.ID, models.RoleSuperAdmin); err != nil {
					return err
				}
			}
			if err := tx.Model(&user).Updates(map[string]any{"nickname": "超级管理员", "credit_score": 100,
				"account_status": "active", "cancelled_at": nil}).Error; err != nil {
				return err
			}
		}

		// 固定种子登录名独立于教务认证。旧版首次建库漏写别名时，只修复仍匹配配置密码且没有其他登录名的原超管。
		if newSeed || (user.Role == models.RoleSuperAdmin && user.EmailVerifiedAt == nil && user.AccountStatus == "active") {
			if err := ensureSeedLogin(tx, user, password, newSeed); err != nil {
				return err
			}
		}

		var legacy models.User
		err = tx.Select("id", "role").Where("student_id = ? AND role = ?", "admin", models.RoleAdmin).First(&legacy).Error
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil
		}
		if err != nil {
			return err
		}
		return services.UpdateUserRoleAndInvalidateToken(tx, legacy.ID, models.RoleUser)
	})
}

func ensureSeedLogin(tx *gorm.DB, user models.User, password string, newSeed bool) error {
	if !newSeed {
		var aliases int64
		if err := tx.Model(&models.AccountLoginAlias{}).Where("user_id = ?", user.ID).Count(&aliases).Error; err != nil {
			return err
		}
		if aliases > 0 || bcrypt.CompareHashAndPassword([]byte(user.PasswordHash), []byte(password)) != nil {
			return nil
		}
	}
	var owners int64
	if err := tx.Model(&models.AccountLoginAlias{}).Where("value = ?", user.StudentID).Count(&owners).Error; err != nil {
		return err
	}
	if owners != 0 {
		return errors.New("种子登录名已有归属")
	}
	return tx.Create(&models.AccountLoginAlias{UserID: user.ID, Value: user.StudentID, Source: "system_seed"}).Error
}
