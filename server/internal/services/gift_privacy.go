package services

import (
	"time"

	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

// 可分享的个人数据只导出奖种，不复制结果快照。
type GiftEntryExport struct {
	CampaignID uint       `json:"campaign_id"`
	Test       bool       `json:"test"`
	TicketNo   string     `json:"ticket_no"`
	OpenedAt   time.Time  `json:"opened_at"`
	RepliedAt  *time.Time `json:"replied_at"`
	Score      *int       `json:"score"`
	Topics     []string   `gorm:"serializer:json" json:"topics"`
	Text       string     `json:"text"`
	DrawnAt    *time.Time `json:"drawn_at"`
	Kind       string     `json:"kind"`
}

func GiftEntriesForExport(db *gorm.DB, userID uint) ([]GiftEntryExport, error) {
	var entries []GiftEntryExport
	err := db.Model(&models.GiftEntry{}).Where("user_id = ?", userID).Order("opened_at DESC").Find(&entries).Error
	return entries, err
}

// 调用方在注销或删除事务中持有用户行锁。保留发奖事实，已发数量不回退。
func ClearGiftAccountData(tx *gorm.DB, userID uint) error {
	if !tx.Migrator().HasTable(&models.GiftEntry{}) {
		return nil
	}
	if err := tx.Model(&models.GiftEntry{}).Where("user_id = ?", userID).Updates(map[string]any{
		"user_id": nil, "ticket_no": "", "result": nil,
		"replied_at": nil, "score": nil, "topics": "[]", "text": "",
	}).Error; err != nil {
		return err
	}
	if tx.Migrator().HasTable(&models.UserExperienceLedger{}) {
		return tx.Where("user_id = ? AND source_type = ?", userID, models.ExperienceSourceGift).
			Delete(&models.UserExperienceLedger{}).Error
	}
	return nil
}
