package services

import (
	"errors"
	"fmt"
	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
)

// CheckInResult 是普通签到的确定性结果。重复请求会返回 Already=true 且不会再次增加经验。
type CheckInResult struct {
	Already            bool
	StreakDays         int
	ExpEarned          int
	TotalExp           int
	CheckInDate        time.Time
	MakeupCards        int
	MakeupCardsAwarded int
}

// CheckInStatus 是面向客户端的签到状态，由事实表和可重建汇总共同生成。
type CheckInStatus struct {
	CheckedIn   bool
	StreakDays  int
	TotalExp    int
	NextExp     int
	CheckInDate time.Time
	MakeupCards int
}

// CheckInCalendarRecord 是月历中的一条签到事实。
type CheckInCalendarRecord struct {
	CheckInDate    time.Time
	StreakDays     int
	ExpEarned      int
	IsMakeup       bool
	IsCompensation bool
}

// MakeupCheckInResult 是补签及其历史连续天数、经验修正后的确定性结果。
type MakeupCheckInResult struct {
	Already            bool
	CheckInDate        time.Time
	StreakDays         int
	CheckInExp         int
	ExpEarned          int
	TotalExp           int
	MakeupCards        int
	MakeupCardsAwarded int
}

var (
	ErrNoMakeupCards        = errors.New("补签卡数量不足")
	ErrMakeupDateNotAllowed = errors.New("只能补签本月今天之前的未签到日期")
)

// CheckInCalendar 是指定月份的签到记录和历史汇总。
type CheckInCalendar struct {
	Month         time.Time
	LongestStreak int
	Records       []CheckInCalendarRecord
}

// CheckInService 统一封装签到事实、汇总和经验入账，避免多个 Handler 各自维护状态。
type CheckInService struct {
	db *gorm.DB
}

func NewCheckInService(db *gorm.DB) *CheckInService {
	return &CheckInService{db: db}
}

// CheckIn 在指定业务日执行签到。调用方必须传入 Asia/Shanghai 的当前时间。
func (s *CheckInService) CheckIn(userID uint, now time.Time) (CheckInResult, error) {
	today := checkInDateOnly(now)
	yesterday := today.AddDate(0, 0, -1)
	result := CheckInResult{CheckInDate: today}
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var user models.User
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&user, userID).Error; err != nil {
			return err
		}

		var existing models.CheckIn
		err := tx.Where("user_id = ? AND check_in_date = ?", userID, today).First(&existing).Error
		if err == nil {
			result.Already = true
			result.StreakDays = existing.StreakDays
			result.TotalExp = user.Exp
			result.MakeupCards, err = MakeupCardBalance(tx, userID, today)
			return err
		}
		if !errors.Is(err, gorm.ErrRecordNotFound) {
			return err
		}

		streak := 1
		var yesterdayRecord models.CheckIn
		if err := tx.Where("user_id = ? AND check_in_date = ?", userID, yesterday).First(&yesterdayRecord).Error; err == nil {
			streak = yesterdayRecord.StreakDays + 1
		} else if !errors.Is(err, gorm.ErrRecordNotFound) {
			return err
		}
		expEarned := CheckInExpReward(streak)
		record := models.CheckIn{UserID: userID, CheckInDate: today, StreakDays: streak, ExpEarned: expEarned}
		if err := tx.Create(&record).Error; err != nil {
			return err
		}
		if err := tx.Create(&models.UserExperienceLedger{
			UserID: userID, SourceType: models.ExperienceSourceCheckIn, SourceID: record.ID, Delta: expEarned, Reason: "每日签到",
		}).Error; err != nil {
			return err
		}
		if err := tx.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
			"exp":                gorm.Expr("exp + ?", expEarned),
			"last_check_in_date": today.Format("2006-01-02"),
		}).Error; err != nil {
			return err
		}

		if _, err := upsertCheckInStat(tx, userID, today, streak); err != nil {
			return err
		}
		if models.IsCheckInMakeupCardRewardDay(streak) {
			result.MakeupCardsAwarded, err = awardStreakCards(tx, userID, today, 1, false)
			if err != nil {
				return err
			}
		}
		result.StreakDays = streak
		result.ExpEarned = expEarned
		result.TotalExp = user.Exp + expEarned
		result.MakeupCards, err = MakeupCardBalance(tx, userID, today)
		return err
	})
	return result, err
}

// Status 只以签到事实判断今天是否已签到；汇总缺失时降级查询事实，不会依赖旧 users 字段。
func (s *CheckInService) Status(userID uint, now time.Time) (CheckInStatus, error) {
	today := checkInDateOnly(now)
	status := CheckInStatus{CheckInDate: today}
	var user models.User
	if err := s.db.Select("id", "exp").First(&user, userID).Error; err != nil {
		return status, err
	}
	status.TotalExp = user.Exp
	balance, err := MakeupCardBalance(s.db, userID, today)
	if err != nil {
		return status, err
	}
	status.MakeupCards = balance
	var stat models.UserCheckInStat
	statErr := s.db.Where("user_id = ?", userID).First(&stat).Error
	if statErr != nil && !errors.Is(statErr, gorm.ErrRecordNotFound) {
		return status, statErr
	}
	var todayRecord models.CheckIn
	if err := s.db.Where("user_id = ? AND check_in_date = ?", userID, today).First(&todayRecord).Error; err == nil {
		status.CheckedIn = true
		status.StreakDays = todayRecord.StreakDays
		status.NextExp = CheckInExpReward(todayRecord.StreakDays + 1)
		return status, nil
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return status, err
	}

	yesterday := today.AddDate(0, 0, -1)
	var yesterdayRecord models.CheckIn
	if err := s.db.Where("user_id = ? AND check_in_date = ?", userID, yesterday).First(&yesterdayRecord).Error; err == nil {
		status.StreakDays = yesterdayRecord.StreakDays
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return status, err
	} else if statErr == nil && stat.LastCheckInDate != nil && sameCheckInDay(*stat.LastCheckInDate, yesterday) {
		status.StreakDays = stat.CurrentStreak
	}
	status.NextExp = CheckInExpReward(status.StreakDays + 1)
	return status, nil
}

// Calendar 查询指定自然月的签到事实，查询范围始终限制在一个月内。
func (s *CheckInService) Calendar(userID uint, month time.Time) (CheckInCalendar, error) {
	monthStart := time.Date(month.Year(), month.Month(), 1, 0, 0, 0, 0, time.UTC)
	result := CheckInCalendar{
		Month:   monthStart,
		Records: make([]CheckInCalendarRecord, 0),
	}

	var user models.User
	if err := s.db.Select("id").First(&user, userID).Error; err != nil {
		return result, err
	}

	var records []models.CheckIn
	if err := s.db.
		Where("user_id = ? AND check_in_date >= ? AND check_in_date < ?", userID, monthStart, monthStart.AddDate(0, 1, 0)).
		Order("check_in_date ASC").
		Find(&records).Error; err != nil {
		return result, err
	}
	for _, record := range records {
		result.Records = append(result.Records, CheckInCalendarRecord{
			CheckInDate:    record.CheckInDate,
			StreakDays:     record.StreakDays,
			ExpEarned:      record.ExpEarned,
			IsMakeup:       record.IsMakeup,
			IsCompensation: record.IsCompensation,
		})
	}

	var stat models.UserCheckInStat
	if err := s.db.Select("longest_streak").Where("user_id = ?", userID).First(&stat).Error; err == nil {
		result.LongestStreak = stat.LongestStreak
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return result, err
	}
	return result, nil
}

// Makeup 使用一张补签卡补录本月过去的某一天，并重算受影响的签到经验。
func (s *CheckInService) Makeup(userID uint, targetDate, now time.Time) (MakeupCheckInResult, error) {
	targetDate = checkInDateOnly(targetDate)
	today := checkInDateOnly(now)
	result := MakeupCheckInResult{CheckInDate: targetDate}
	if !targetDate.Before(today) || targetDate.Year() != today.Year() || targetDate.Month() != today.Month() {
		return result, ErrMakeupDateNotAllowed
	}

	err := s.db.Transaction(func(tx *gorm.DB) error {
		var user models.User
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&user, userID).Error; err != nil {
			return err
		}

		var existing models.CheckIn
		if err := tx.Where("user_id = ? AND check_in_date = ?", userID, targetDate).First(&existing).Error; err == nil {
			result.Already = true
			result.StreakDays = existing.StreakDays
			result.CheckInExp = existing.ExpEarned
			result.TotalExp = user.Exp
			result.MakeupCards, err = MakeupCardBalance(tx, userID, today)
			return err
		} else if !errors.Is(err, gorm.ErrRecordNotFound) {
			return err
		}

		var previousStat models.UserCheckInStat
		if err := tx.Where("user_id = ?", userID).Find(&previousStat).Error; err != nil {
			return err
		}
		if err := SpendMakeupCards(tx, userID, today, 1); err != nil {
			return err
		}

		makeupRecord := models.CheckIn{
			UserID: userID, CheckInDate: targetDate, StreakDays: 1, ExpEarned: 1, IsMakeup: true,
		}
		if err := tx.Create(&makeupRecord).Error; err != nil {
			return err
		}

		stat, records, err := models.RecomputeCheckInStreaks(tx, userID)
		if err != nil {
			return err
		}
		var ledgers []models.UserExperienceLedger
		if err := tx.Where("user_id = ? AND source_type = ?", userID, models.ExperienceSourceCheckIn).Find(&ledgers).Error; err != nil {
			return err
		}
		ledgerByCheckIn := make(map[uint]models.UserExperienceLedger, len(ledgers))
		for _, ledger := range ledgers {
			ledgerByCheckIn[ledger.SourceID] = ledger
		}

		expDelta := 0
		for _, record := range records {
			date := checkInDateOnly(record.CheckInDate)
			if record.IsCompensation || date.Before(targetDate) {
				continue
			}
			expectedExp := CheckInExpReward(record.StreakDays)
			ledger, hasLedger := ledgerByCheckIn[record.ID]
			if record.ID == makeupRecord.ID {
				expDelta += expectedExp
				if err := tx.Create(&models.UserExperienceLedger{
					UserID: userID, SourceType: models.ExperienceSourceCheckIn, SourceID: record.ID, Delta: expectedExp,
					Reason: fmt.Sprintf("补签：%s", FormatCheckInDate(targetDate)),
				}).Error; err != nil {
					return err
				}
				result.StreakDays = record.StreakDays
				result.CheckInExp = expectedExp
			} else if hasLedger {
				// 补签前，这段连续记录从补签日的次日开始。已到账的经验也计入补差基准。
				previousStreak := int(date.Sub(targetDate) / (24 * time.Hour))
				if previousStreak >= record.StreakDays {
					continue
				}
				baseline := max(CheckInExpReward(previousStreak), ledger.Delta)
				correction := expectedExp - baseline
				if correction <= 0 {
					continue
				}
				expectedExp = ledger.Delta + correction
				expDelta += correction
				if err := tx.Model(&models.UserExperienceLedger{}).Where("id = ?", ledger.ID).
					Update("delta", expectedExp).Error; err != nil {
					return err
				}
			} else {
				continue
			}
			if record.ExpEarned != expectedExp {
				if err := tx.Model(&models.CheckIn{}).Where("id = ?", record.ID).Update("exp_earned", expectedExp).Error; err != nil {
					return err
				}
			}
		}

		retainedCards := stat.MakeupCardsGranted - previousStat.MakeupCardsGranted
		result.MakeupCardsAwarded, err = awardStreakCards(tx, userID, today, stat.MakeupCardsEarned-previousStat.MakeupCardsEarned, true)
		if err != nil {
			return err
		}
		result.MakeupCards, err = MakeupCardBalance(tx, userID, today)
		if err != nil {
			return err
		}
		result.ExpEarned = expDelta
		result.TotalExp = user.Exp + expDelta
		if err := tx.Model(&models.User{}).Where("id = ?", userID).Update("exp", gorm.Expr("exp + ?", expDelta)).Error; err != nil {
			return err
		}
		reason := fmt.Sprintf("用户使用补签卡补签 %s", FormatCheckInDate(targetDate))
		if retainedCards > 0 {
			reason += fmt.Sprintf("；保留历史奖励补签卡 %d 张", retainedCards)
		}
		return tx.Create(&models.CheckInRepairLog{
			UserID: userID, OperatorID: userID, Action: "user_makeup",
			Reason:         reason,
			PreviousStreak: previousStat.CurrentStreak, NewStreak: stat.CurrentStreak, ExpDelta: expDelta,
		}).Error
	})
	return result, err
}

// RebuildUserStats 从事实表重建单个用户的汇总，供修复任务和运维接口调用。
func (s *CheckInService) RebuildUserStats(userID uint) (models.UserCheckInStat, error) {
	return models.RebuildUserCheckInStats(s.db, userID)
}

// InspectStats 检查系统中所有用户的签到天数与汇总一致性。
func (s *CheckInService) InspectStats() ([]models.CheckInInconsistency, error) {
	return models.InspectAllUserCheckInStats(s.db)
}

// ReconcileAll 执行全局签到连续天数对账和修复，并记录审计日志。
func (s *CheckInService) ReconcileAll(operatorID uint) (models.ReconcileReport, error) {
	return models.ReconcileInconsistentCheckInStats(s.db, operatorID)
}

// CheckInExpReward 根据连续签到天数计算经验奖励。
func CheckInExpReward(streak int) int {
	if streak >= 50 {
		return 30
	}
	if streak <= 1 {
		return 1
	}
	if streak <= 15 {
		return streak
	}
	// 第 16 天到第 50 天从 15 平缓增长到 30，每次最多增加 1 点。
	return 15 + (streak-15)*15/35
}

func upsertCheckInStat(tx *gorm.DB, userID uint, date time.Time, currentStreak int) (models.UserCheckInStat, error) {
	var stat models.UserCheckInStat
	err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("user_id = ?", userID).First(&stat).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		stat = models.UserCheckInStat{
			UserID: userID, LastCheckInDate: &date, CurrentStreak: currentStreak, LongestStreak: currentStreak,
		}
		return stat, tx.Create(&stat).Error
	}
	if err != nil {
		return stat, err
	}
	longest := stat.LongestStreak
	if currentStreak > longest {
		longest = currentStreak
	}
	err = tx.Model(&models.UserCheckInStat{}).Where("user_id = ?", userID).Updates(map[string]interface{}{
		"last_check_in_date": date,
		"current_streak":     currentStreak,
		"longest_streak":     longest,
	}).Error
	stat.LastCheckInDate = &date
	stat.CurrentStreak = currentStreak
	stat.LongestStreak = longest
	return stat, err
}

// 补签和补偿已重算过全部周奖励，普通签到只增加当天跨过的一档。
func awardStreakCards(tx *gorm.DB, userID uint, today time.Time, count int, rebuilt bool) (int, error) {
	if count <= 0 {
		return 0, nil
	}
	granted, err := models.GrantVerifiedCards(tx, userID, today, count)
	if err != nil {
		return 0, err
	}
	delta := granted
	if rebuilt {
		delta -= count
	}
	return granted, tx.Model(&models.UserCheckInStat{}).Where("user_id = ?", userID).
		Updates(map[string]any{"makeup_cards_earned": gorm.Expr("makeup_cards_earned + ?", delta),
			"makeup_cards_skipped": gorm.Expr("makeup_cards_skipped + ?", count-granted)}).Error
}

// RewardCommunityCard 在首次购买或加精事务中调用，用户行锁保证与解绑、签到重算串行。
func RewardCommunityCard(tx *gorm.DB, userID uint, today time.Time) error {
	return grantExtraCards(tx, userID, today, 1)
}

func grantExtraCards(tx *gorm.DB, userID uint, today time.Time, count int) error {
	granted, err := models.GrantVerifiedCards(tx, userID, today, count)
	if err != nil || granted == 0 {
		return err
	}
	return tx.Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "user_id"}},
		DoUpdates: clause.Assignments(map[string]any{"makeup_cards_granted": gorm.Expr("user_check_in_stats.makeup_cards_granted + ?", granted)}),
	}).Create(&models.UserCheckInStat{UserID: userID, MakeupCardsGranted: granted}).Error
}

// SpendMakeupCards 调用方持有用户行锁；跨批次扣款和业务记录同事务，余额不足时一起回滚。
func SpendMakeupCards(tx *gorm.DB, userID uint, today time.Time, count int) error {
	var grants []models.CheckInMakeupCardGrant
	if err := activeMakeupCardGrants(tx, userID, checkInDateOnly(today)).Order("id").Limit(count).Find(&grants).Error; err != nil {
		return err
	}
	left := count
	for _, grant := range grants {
		used := min(left, grant.Remaining)
		if err := tx.Model(&grant).UpdateColumn("remaining", grant.Remaining-used).Error; err != nil {
			return err
		}
		left -= used
		if left == 0 {
			return tx.Model(&models.UserCheckInStat{}).Where("user_id = ?", userID).
				UpdateColumn("makeup_cards_used", gorm.Expr("makeup_cards_used + ?", count)).Error
		}
	}
	return ErrNoMakeupCards
}

func activeMakeupCardGrants(db *gorm.DB, userID uint, today time.Time) *gorm.DB {
	return db.Model(&models.CheckInMakeupCardGrant{}).
		Where("user_id = ? AND awarded_on <= ? AND expires_on > ? AND remaining > 0", userID, today, today)
}

func MakeupCardBalance(db *gorm.DB, userID uint, today time.Time) (int, error) {
	var balance int
	err := activeMakeupCardGrants(db, userID, checkInDateOnly(today)).Select("COALESCE(SUM(remaining), 0)").Scan(&balance).Error
	return balance, err
}

func checkInDateOnly(value time.Time) time.Time {
	return time.Date(value.Year(), value.Month(), value.Day(), 0, 0, 0, 0, time.UTC)
}

func sameCheckInDay(left, right time.Time) bool {
	return left.Format("2006-01-02") == right.Format("2006-01-02")
}

// FormatCheckInDate 把 date-only 字段序列化为稳定的 YYYY-MM-DD，而非 RFC3339 时间戳。
func FormatCheckInDate(value time.Time) string {
	return value.Format("2006-01-02")
}
