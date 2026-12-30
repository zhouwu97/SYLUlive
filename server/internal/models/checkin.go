package models

import (
	"time"

	"gorm.io/gorm"
)

func IsCheckInMakeupCardRewardDay(streakDays int) bool {
	return streakDays > 0 && streakDays%7 == 0
}

// CheckIn 是每天签到的不可变事实记录。签到日期使用 DATE，避免时区导致同一天重复。
type CheckIn struct {
	ID             uint      `gorm:"primaryKey" json:"id"`
	UserID         uint      `gorm:"not null;index" json:"user_id"`
	CheckInDate    time.Time `gorm:"type:date;not null;index" json:"check_in_date"`
	StreakDays     int       `gorm:"not null;default:1" json:"streak_days"`
	ExpEarned      int       `gorm:"not null;default:1" json:"exp_earned"`
	IsMakeup       bool      `gorm:"not null;default:false;index" json:"is_makeup"`
	IsCompensation bool      `gorm:"not null;default:false" json:"is_compensation"`
	CreatedAt      time.Time `json:"created_at"`
}

// UserCheckInStat 保存签到事实的可重建汇总，绝不能作为签到是否成功的依据。
type UserCheckInStat struct {
	UserID            uint       `gorm:"primaryKey" json:"user_id"`
	LastCheckInDate   *time.Time `gorm:"type:date" json:"last_check_in_date,omitempty"`
	CurrentStreak     int        `gorm:"not null;default:0" json:"current_streak"`
	LongestStreak     int        `gorm:"not null;default:0" json:"longest_streak"`
	MakeupCardsEarned int        `gorm:"not null;default:0" json:"makeup_cards_earned"`
	// 未发放的周奖励只作重算基准，防止后来认证或修复汇总时追发。
	MakeupCardsSkipped int       `gorm:"not null;default:0" json:"-"`
	MakeupCardsGranted int       `gorm:"not null;default:0" json:"makeup_cards_granted"`
	MakeupCardsUsed    int       `gorm:"not null;default:0" json:"makeup_cards_used"`
	UpdatedAt          time.Time `json:"updated_at"`
}

// CheckInMakeupCardGrant 记录实际发出的补签卡。升级时仍有效的批次和新发卡使用永久有效日期，保留已过期记录。
type CheckInMakeupCardGrant struct {
	ID        uint      `gorm:"primaryKey"`
	UserID    uint      `gorm:"not null;index:idx_checkin_card_user_expiry"`
	AwardedOn time.Time `gorm:"type:date;not null"`
	ExpiresOn time.Time `gorm:"type:date;not null;index:idx_checkin_card_user_expiry"`
	Remaining int       `gorm:"not null"`
}

var permanentCardExpiry = time.Date(9999, 12, 31, 0, 0, 0, 0, time.UTC)

func legacyMakeupCardGrant(userID uint, awardDate time.Time, count int) CheckInMakeupCardGrant {
	nextMonth := time.Date(awardDate.Year(), awardDate.Month()+1, 1, 0, 0, 0, 0, time.UTC)
	lastDay := nextMonth.AddDate(0, 1, -1).Day()
	return CheckInMakeupCardGrant{
		UserID: userID, AwardedOn: dateOnly(awardDate),
		ExpiresOn: nextMonth.AddDate(0, 0, min(awardDate.Day(), lastDay)-1),
		Remaining: count,
	}
}

// GrantVerifiedCards 要求调用方在事务中已锁定用户，和解绑共用同一把行锁。
func GrantVerifiedCards(tx *gorm.DB, userID uint, awardDate time.Time, count int) (int, error) {
	if count <= 0 {
		return 0, nil
	}
	verified, err := HasVerifiedAcademicIdentity(tx, userID)
	if err != nil || !verified {
		return 0, err
	}
	return count, GrantCheckInMakeupCards(tx, userID, awardDate, count)
}

func GrantCheckInMakeupCards(tx *gorm.DB, userID uint, awardDate time.Time, count int) error {
	if count <= 0 {
		return nil
	}
	grant := CheckInMakeupCardGrant{UserID: userID, AwardedOn: dateOnly(awardDate), ExpiresOn: permanentCardExpiry, Remaining: count}
	return tx.Create(&grant).Error
}

// CheckInRepairLog 记录人工补录、回算等修改签到事实或汇总的操作，便于审计和回滚追踪。
type CheckInRepairLog struct {
	ID             uint      `gorm:"primaryKey" json:"id"`
	UserID         uint      `gorm:"not null;index" json:"user_id"`
	OperatorID     uint      `gorm:"not null;index" json:"operator_id"`
	Action         string    `gorm:"size:50;not null;index" json:"action"`
	Reason         string    `gorm:"size:500;not null" json:"reason"`
	PreviousStreak int       `gorm:"not null;default:0" json:"previous_streak"`
	NewStreak      int       `gorm:"not null;default:0" json:"new_streak"`
	ExpDelta       int       `gorm:"not null;default:0" json:"exp_delta"`
	CreatedAt      time.Time `json:"created_at"`
}

const (
	CheckInCompensationCampaignPublished = "published"
	CheckInCompensationCampaignClosed    = "closed"
)

// CheckInCompensationCampaign 是一次补偿活动的定义；资格必须在发布时快照化。
type CheckInCompensationCampaign struct {
	ID             uint      `gorm:"primaryKey" json:"id"`
	Title          string    `gorm:"size:120;not null" json:"title"`
	Description    string    `gorm:"size:1000;not null;default:''" json:"description"`
	Status         string    `gorm:"size:20;not null;index" json:"status"`
	ClaimStartDate time.Time `gorm:"type:date;not null" json:"claim_start_date"`
	ClaimEndDate   time.Time `gorm:"type:date;not null" json:"claim_end_date"`
	PublishedAt    time.Time `json:"published_at"`
	CreatedBy      uint      `gorm:"not null;index" json:"created_by"`
	CreatedAt      time.Time `json:"created_at"`
	UpdatedAt      time.Time `json:"updated_at"`
}

// CheckInCompensationEligibility 是活动发布时写入的资格快照；一条对应一个补偿日期。
type CheckInCompensationEligibility struct {
	ID          uint      `gorm:"primaryKey" json:"id"`
	CampaignID  uint      `gorm:"not null;index" json:"campaign_id"`
	UserID      uint      `gorm:"not null;index" json:"user_id"`
	CheckInDate time.Time `gorm:"type:date;not null;index" json:"check_in_date"`
	ExpReward   int       `gorm:"not null" json:"exp_reward"`
	Reason      string    `gorm:"size:500;not null;default:''" json:"reason"`
	CreatedAt   time.Time `json:"created_at"`
}

// CheckInCompensationClaim 是用户实际领取的流水。一日一条，支持多日活动逐日领取。
type CheckInCompensationClaim struct {
	ID          uint      `gorm:"primaryKey" json:"id"`
	CampaignID  uint      `gorm:"not null;index" json:"campaign_id"`
	UserID      uint      `gorm:"not null;index" json:"user_id"`
	CheckInDate time.Time `gorm:"type:date;not null;index" json:"check_in_date"`
	ExpReward   int       `gorm:"not null" json:"exp_reward"`
	ClaimedAt   time.Time `json:"claimed_at"`
	CreatedAt   time.Time `json:"created_at"`
}

const (
	ExperienceSourceCheckIn             = "checkin"
	ExperienceSourceCheckInCompensation = "checkin_compensation"
	ExperienceSourceGift                = "gift"
)

// UserExperienceLedger 的来源 ID 只在同一来源内唯一，重算和回收都需限定来源。
type UserExperienceLedger struct {
	ID         uint      `gorm:"primaryKey" json:"id"`
	UserID     uint      `gorm:"not null;index" json:"user_id"`
	SourceType string    `gorm:"size:50;not null;index" json:"source_type"`
	SourceID   uint      `gorm:"not null;index" json:"source_id"`
	Delta      int       `gorm:"not null" json:"delta"`
	Reason     string    `gorm:"size:500;not null;default:''" json:"reason"`
	CreatedAt  time.Time `json:"created_at"`
}
