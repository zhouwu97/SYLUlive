package services

import (
	"time"

	"shenliyuan/internal/models"

	"gorm.io/gorm"
)

// UpdateUserRoleAndInvalidateToken 更新用户角色并让旧登录态立即失效。
func UpdateUserRoleAndInvalidateToken(db *gorm.DB, userID uint, role models.Role) error {
	return UpdateUserAndRevokeSessions(db, userID, map[string]any{"role": role})
}

// UpdateUserAndRevokeSessions 将凭据或角色变更与会话撤销一起提交，避免撤销失败后留下部分更新。
func UpdateUserAndRevokeSessions(db *gorm.DB, userID uint, changes map[string]any) error {
	return db.Transaction(func(tx *gorm.DB) error {
		changes["token_version"] = gorm.Expr("token_version + 1")
		result := tx.Model(&models.User{}).Where("id = ?", userID).Updates(changes)
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected == 0 {
			return gorm.ErrRecordNotFound
		}
		return RevokeUserSessions(tx, userID)
	})
}

func RevokeUserSessions(tx *gorm.DB, userID uint) error {
	return tx.Model(&models.RefreshToken{}).
		Where("user_id = ? AND revoked_at IS NULL", userID).
		Update("revoked_at", time.Now()).Error
}
