package services

import (
	"fmt"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/glebarez/sqlite"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

func TestCheckInIsIdempotentAndBuildsStreak(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-idempotent")
	service := NewCheckInService(db)
	loc := time.FixedZone("CST", 8*3600)

	first, err := service.CheckIn(user.ID, time.Date(2026, 7, 16, 10, 0, 0, 0, loc))
	require.NoError(t, err)
	require.False(t, first.Already)
	require.Equal(t, 1, first.StreakDays)
	require.Equal(t, 1, first.ExpEarned)
	require.Equal(t, 11, first.TotalExp)

	retry, err := service.CheckIn(user.ID, time.Date(2026, 7, 16, 10, 1, 0, 0, loc))
	require.NoError(t, err)
	require.True(t, retry.Already)
	require.Equal(t, 1, retry.StreakDays)
	require.Zero(t, retry.ExpEarned)
	require.Equal(t, 11, retry.TotalExp)

	secondDay, err := service.CheckIn(user.ID, time.Date(2026, 7, 17, 10, 0, 0, 0, loc))
	require.NoError(t, err)
	require.Equal(t, 2, secondDay.StreakDays)
	require.Equal(t, 2, secondDay.ExpEarned)

	thirdDay, err := service.CheckIn(user.ID, time.Date(2026, 7, 18, 10, 0, 0, 0, loc))
	require.NoError(t, err)
	require.Equal(t, 3, thirdDay.StreakDays)
	require.Equal(t, 3, thirdDay.ExpEarned)

	var checkInCount, ledgerCount int64
	require.NoError(t, db.Model(&models.CheckIn{}).Where("user_id = ?", user.ID).Count(&checkInCount).Error)
	require.NoError(t, db.Model(&models.UserExperienceLedger{}).Where("user_id = ? AND source_type = ?", user.ID, "checkin").Count(&ledgerCount).Error)
	require.Equal(t, int64(3), checkInCount)
	require.Equal(t, int64(3), ledgerCount)

	var stat models.UserCheckInStat
	require.NoError(t, db.First(&stat, "user_id = ?", user.ID).Error)
	require.Equal(t, 3, stat.CurrentStreak)
	require.Equal(t, 3, stat.LongestStreak)
}

func TestCheckInStatusUsesFactsAndResetsAfterGap(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-status")
	service := NewCheckInService(db)
	loc := time.FixedZone("CST", 8*3600)

	_, err := service.CheckIn(user.ID, time.Date(2026, 7, 16, 9, 0, 0, 0, loc))
	require.NoError(t, err)
	status, err := service.Status(user.ID, time.Date(2026, 7, 17, 9, 0, 0, 0, loc))
	require.NoError(t, err)
	require.False(t, status.CheckedIn)
	require.Equal(t, 1, status.StreakDays)

	status, err = service.Status(user.ID, time.Date(2026, 7, 18, 9, 0, 0, 0, loc))
	require.NoError(t, err)
	require.False(t, status.CheckedIn)
	require.Zero(t, status.StreakDays)
	require.Equal(t, 1, status.NextExp)
}

func TestCheckInAwardsPermanentWeeklyCards(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-makeup-card-award")
	service := NewCheckInService(db)
	loc := time.FixedZone("CST", 8*3600)
	start := time.Date(2026, 5, 26, 9, 0, 0, 0, loc)

	for day := 0; day < 49; day++ {
		result, err := service.CheckIn(user.ID, start.AddDate(0, 0, day))
		require.NoError(t, err)
		expectedCards := (day + 1) / 7
		if (day+1)%7 == 0 {
			require.Equal(t, 1, result.MakeupCardsAwarded)
			retry, err := service.CheckIn(user.ID, start.AddDate(0, 0, day))
			require.NoError(t, err)
			require.True(t, retry.Already)
			require.Zero(t, retry.MakeupCardsAwarded)
			require.Equal(t, result.MakeupCards, retry.MakeupCards)
		} else {
			require.Zero(t, result.MakeupCardsAwarded)
		}
		require.Equal(t, expectedCards, result.MakeupCards, "day %d", day+1)
	}

	status, err := service.Status(user.ID, start.AddDate(0, 0, 48))
	require.NoError(t, err)
	require.Equal(t, 7, status.MakeupCards)
}

func TestCheckInRestartsMakeupCardScheduleAfterEveryGap(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-makeup-card-reset")
	service := NewCheckInService(db)
	start := time.Date(2026, 5, 1, 9, 0, 0, 0, time.FixedZone("CST", 8*3600))
	expected := 0
	for segment := 0; segment < 3; segment++ {
		for day := 1; day <= 21; day++ {
			result, err := service.CheckIn(user.ID, start.AddDate(0, 0, segment*22+day-1))
			require.NoError(t, err)
			require.Equal(t, day, result.StreakDays)
			if day%7 == 0 {
				expected++
				require.Equal(t, 1, result.MakeupCardsAwarded)
			} else {
				require.Zero(t, result.MakeupCardsAwarded)
			}
			require.Equal(t, expected, result.MakeupCards, "segment %d day %d", segment+1, day)
		}
	}
}

func TestMakeupCheckInConsumesCardAndRecalculatesLaterExperience(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-makeup-recalculate")
	service := NewCheckInService(db)
	loc := time.FixedZone("CST", 8*3600)
	juneStart := time.Date(2026, 6, 12, 9, 0, 0, 0, loc)
	for day := 0; day < 7; day++ {
		_, err := service.CheckIn(user.ID, juneStart.AddDate(0, 0, day))
		require.NoError(t, err)
	}
	_, err := service.CheckIn(user.ID, time.Date(2026, 7, 1, 9, 0, 0, 0, loc))
	require.NoError(t, err)
	_, err = service.CheckIn(user.ID, time.Date(2026, 7, 3, 9, 0, 0, 0, loc))
	require.NoError(t, err)

	result, err := service.Makeup(
		user.ID,
		time.Date(2026, 7, 2, 0, 0, 0, 0, loc),
		time.Date(2026, 7, 4, 9, 0, 0, 0, loc),
	)
	require.NoError(t, err)
	require.False(t, result.Already)
	require.Equal(t, 2, result.StreakDays)
	require.Equal(t, 2, result.CheckInExp)
	require.Equal(t, 4, result.ExpEarned)
	require.Zero(t, result.MakeupCards)

	var julyThird models.CheckIn
	require.NoError(t, db.Where("user_id = ? AND check_in_date = ?", user.ID, time.Date(2026, 7, 3, 0, 0, 0, 0, time.UTC)).First(&julyThird).Error)
	require.Equal(t, 3, julyThird.StreakDays)
	require.Equal(t, 3, julyThird.ExpEarned)
	require.False(t, julyThird.IsMakeup)

	var makeupRecord models.CheckIn
	require.NoError(t, db.Where("user_id = ? AND check_in_date = ?", user.ID, time.Date(2026, 7, 2, 0, 0, 0, 0, time.UTC)).First(&makeupRecord).Error)
	require.True(t, makeupRecord.IsMakeup)

	retry, err := service.Makeup(
		user.ID,
		time.Date(2026, 7, 2, 0, 0, 0, 0, loc),
		time.Date(2026, 7, 4, 9, 0, 0, 0, loc),
	)
	require.NoError(t, err)
	require.True(t, retry.Already)
	require.Zero(t, retry.ExpEarned)
	require.Zero(t, retry.MakeupCards)

	var stat models.UserCheckInStat
	require.NoError(t, db.First(&stat, "user_id = ?", user.ID).Error)
	require.Equal(t, 1, stat.MakeupCardsEarned)
	require.Equal(t, 1, stat.MakeupCardsUsed)
	require.Equal(t, 3, stat.CurrentStreak)
}

func TestMakeupCheckInRequiresCardAndCurrentMonthPastDate(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-makeup-validation")
	service := NewCheckInService(db)
	loc := time.FixedZone("CST", 8*3600)
	now := time.Date(2026, 7, 17, 9, 0, 0, 0, loc)

	_, err := service.Makeup(user.ID, time.Date(2026, 7, 16, 0, 0, 0, 0, loc), now)
	require.ErrorIs(t, err, ErrNoMakeupCards)
	_, err = service.Makeup(user.ID, time.Date(2026, 6, 30, 0, 0, 0, 0, loc), now)
	require.ErrorIs(t, err, ErrMakeupDateNotAllowed)
	_, err = service.Makeup(user.ID, now, now)
	require.ErrorIs(t, err, ErrMakeupDateNotAllowed)
}

func TestMakeupCheckInAccountsForExperienceAlreadyCredited(t *testing.T) {
	for _, tt := range []struct {
		name       string
		credited   int
		wantMakeup int
	}{
		{name: "full difference", credited: 1, wantMakeup: 59},
		{name: "partial difference", credited: 20, wantMakeup: 40},
		{name: "already fully credited", credited: 30, wantMakeup: 30},
		{name: "preserve higher historical reward", credited: 35, wantMakeup: 30},
	} {
		t.Run(tt.name, func(t *testing.T) {
			db := newCheckInTestDB(t)
			user := createCheckInTestUser(t, db, "checkin-makeup-already-credited")
			service := NewCheckInService(db)
			now := time.Date(2026, 11, 18, 9, 0, 0, 0, time.FixedZone("CST", 8*3600))
			for offset := -50; offset <= -2; offset++ {
				_, err := service.CheckIn(user.ID, now.AddDate(0, 0, offset))
				require.NoError(t, err)
			}
			status, err := service.Status(user.ID, now)
			require.NoError(t, err)

			// 还原漏签仍存在、但今天已按历史签到记录发过经验的状态。
			signed := models.CheckIn{
				UserID: user.ID, CheckInDate: checkInDateOnly(now), StreakDays: 1, ExpEarned: tt.credited,
			}
			require.NoError(t, db.Create(&signed).Error)
			ledger := models.UserExperienceLedger{
				UserID: user.ID, SourceType: "checkin", SourceID: signed.ID, Delta: tt.credited,
			}
			require.NoError(t, db.Create(&ledger).Error)
			require.NoError(t, db.Model(&user).Update("exp", status.TotalExp+tt.credited).Error)

			makeupDate := now.AddDate(0, 0, -1)
			result, err := service.Makeup(user.ID, makeupDate, now)
			require.NoError(t, err)
			require.Equal(t, 30, result.CheckInExp)
			require.Equal(t, tt.wantMakeup, result.ExpEarned)
			require.Equal(t, status.TotalExp+tt.credited+tt.wantMakeup, result.TotalExp)

			require.NoError(t, db.First(&signed, signed.ID).Error)
			require.NoError(t, db.First(&ledger, ledger.ID).Error)
			require.Equal(t, 51, signed.StreakDays)
			require.Equal(t, max(30, tt.credited), signed.ExpEarned)
			require.Equal(t, signed.ExpEarned, ledger.Delta)

			retry, err := service.Makeup(user.ID, makeupDate, now)
			require.NoError(t, err)
			require.True(t, retry.Already)
			require.Zero(t, retry.ExpEarned)
			require.Equal(t, result.TotalExp, retry.TotalExp)
			require.Equal(t, result.MakeupCards, retry.MakeupCards)
		})
	}
}

func TestMakeupCardsRemainAvailableAfterNextMonth(t *testing.T) {
	for _, tc := range []struct {
		name                    string
		awardMonth, expiryMonth time.Month
		awardDay, expiryDay     int
	}{
		{name: "matching date", awardMonth: time.January, awardDay: 20, expiryMonth: time.February, expiryDay: 20},
		{name: "shorter next month", awardMonth: time.January, awardDay: 31, expiryMonth: time.February, expiryDay: 28},
	} {
		t.Run(tc.name, func(t *testing.T) {
			db := newCheckInTestDB(t)
			user := createCheckInTestUser(t, db, "checkin-makeup-expiring")
			service := NewCheckInService(db)
			loc := time.FixedZone("CST", 8*3600)
			award := time.Date(2026, tc.awardMonth, tc.awardDay, 9, 0, 0, 0, loc)
			expires := time.Date(2026, tc.expiryMonth, tc.expiryDay, 0, 0, 0, 0, loc)
			for day := -6; day <= 0; day++ {
				_, err := service.CheckIn(user.ID, award.AddDate(0, 0, day))
				require.NoError(t, err)
			}
			previousMonth := time.Date(2026, tc.expiryMonth, 0, 0, 0, 0, 0, loc)
			_, err := service.Makeup(user.ID, previousMonth, expires.Add(-time.Second))
			require.ErrorIs(t, err, ErrMakeupDateNotAllowed)

			before, err := service.Status(user.ID, expires.Add(-time.Second))
			require.NoError(t, err)
			require.Equal(t, 1, before.MakeupCards)
			after, err := service.Status(user.ID, expires)
			require.NoError(t, err)
			require.Equal(t, 1, after.MakeupCards)
			_, err = service.Makeup(user.ID, expires.AddDate(0, 0, -1), expires)
			require.NoError(t, err)

			_, err = service.RebuildUserStats(user.ID)
			require.NoError(t, err)
			after, err = service.Status(user.ID, expires)
			require.NoError(t, err)
			require.Zero(t, after.MakeupCards)
		})
	}
}

func TestMakeupConsumesOldestGrantFirst(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-makeup-fifo")
	service := NewCheckInService(db)
	start := time.Date(2026, 1, 25, 9, 0, 0, 0, time.FixedZone("CST", 8*3600))
	for day := range 14 {
		_, err := service.CheckIn(user.ID, start.AddDate(0, 0, day))
		require.NoError(t, err)
	}
	target := time.Date(2026, 2, 15, 0, 0, 0, 0, start.Location())
	result, err := service.Makeup(user.ID, target, target.AddDate(0, 0, 1))
	require.NoError(t, err)
	require.Equal(t, 1, result.MakeupCards)
	status, err := service.Status(user.ID, time.Date(2026, 2, 28, 0, 0, 0, 0, start.Location()))
	require.NoError(t, err)
	require.Equal(t, 1, status.MakeupCards)
	if db.Dialector.Name() == "postgres" {
		results := make(chan error, 2)
		for _, offset := range []int{2, 3} {
			go func() {
				_, err := service.Makeup(user.ID, target.AddDate(0, 0, offset),
					time.Date(2026, 2, 28, 0, 0, 0, 0, start.Location()))
				results <- err
			}()
		}
		successes := 0
		for range 2 {
			if err := <-results; err == nil {
				successes++
			} else {
				require.ErrorIs(t, err, ErrNoMakeupCards)
			}
		}
		require.Equal(t, 1, successes)
	}
}

func TestMakeupCheckInConsumesGrantedCard(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-granted-makeup-card")
	require.NoError(t, db.Create(&models.UserCheckInStat{
		UserID: user.ID, MakeupCardsGranted: 2,
	}).Error)
	service := NewCheckInService(db)
	loc := time.FixedZone("CST", 8*3600)
	require.NoError(t, models.GrantCheckInMakeupCards(db, user.ID, time.Date(2026, 7, 10, 0, 0, 0, 0, loc), 2))

	result, err := service.Makeup(
		user.ID,
		time.Date(2026, 7, 16, 0, 0, 0, 0, loc),
		time.Date(2026, 7, 17, 9, 0, 0, 0, loc),
	)
	require.NoError(t, err)
	require.Equal(t, 1, result.MakeupCards)

	var stat models.UserCheckInStat
	require.NoError(t, db.First(&stat, "user_id = ?", user.ID).Error)
	require.Zero(t, stat.MakeupCardsEarned)
	require.Equal(t, 2, stat.MakeupCardsGranted)
	require.Equal(t, 1, stat.MakeupCardsUsed)
}

func TestMakeupRecalculatesWeeklyMilestones(t *testing.T) {
	for _, tc := range []struct {
		days, missingDay, totalCards, awarded int
	}{
		{7, 4, 1, 1},
		{14, 7, 2, 1},
		{21, 7, 3, 1},
	} {
		t.Run(fmt.Sprint(tc.days), func(t *testing.T) {
			db := newCheckInTestDB(t)
			user := createCheckInTestUser(t, db, "checkin-makeup-replacement-card")
			require.NoError(t, db.Create(&models.UserCheckInStat{UserID: user.ID, MakeupCardsGranted: 1}).Error)
			service := NewCheckInService(db)
			loc := time.FixedZone("CST", 8*3600)
			start := time.Date(2026, 8, 1, 9, 0, 0, 0, loc)
			require.NoError(t, models.GrantCheckInMakeupCards(db, user.ID, start, 1))
			for day := 1; day <= tc.days; day++ {
				if day == tc.missingDay {
					continue
				}
				_, err := service.CheckIn(user.ID, start.AddDate(0, 0, day-1))
				require.NoError(t, err)
			}

			target, now := start.AddDate(0, 0, tc.missingDay-1), start.AddDate(0, 0, tc.days)
			result, err := service.Makeup(user.ID, target, now)
			require.NoError(t, err)
			require.Equal(t, tc.awarded, result.MakeupCardsAwarded)
			require.Equal(t, tc.totalCards, result.MakeupCards)

			retry, err := service.Makeup(user.ID, target, now)
			require.NoError(t, err)
			require.True(t, retry.Already)
			require.Zero(t, retry.MakeupCardsAwarded)
			require.Equal(t, result.MakeupCards, retry.MakeupCards)

			var stat models.UserCheckInStat
			require.NoError(t, db.First(&stat, "user_id = ?", user.ID).Error)
			require.Equal(t, tc.totalCards, stat.MakeupCardsEarned)
			require.Equal(t, 1, stat.MakeupCardsGranted)
			require.Equal(t, 1, stat.MakeupCardsUsed)
			require.Equal(t, tc.days, stat.CurrentStreak)
		})
	}
}

func TestMakeupJoiningRewardedStreaksPreservesIssuedCards(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-makeup-merge-rewards")
	service := NewCheckInService(db)
	start := time.Date(2026, 7, 1, 9, 0, 0, 0, time.FixedZone("CST", 8*3600))
	for day := 1; day <= 15; day++ {
		if day == 8 {
			continue
		}
		_, err := service.CheckIn(user.ID, start.AddDate(0, 0, day-1))
		require.NoError(t, err)
	}
	target, now := start.AddDate(0, 0, 7), start.AddDate(0, 0, 15)
	status, err := service.Status(user.ID, now)
	require.NoError(t, err)
	require.Equal(t, 2, status.MakeupCards)
	result, err := service.Makeup(user.ID, target, now)
	require.NoError(t, err)
	require.Equal(t, 1, result.MakeupCards)
	require.Zero(t, result.MakeupCardsAwarded)
	retry, err := service.Makeup(user.ID, target, now)
	require.NoError(t, err)
	require.True(t, retry.Already)
	require.Equal(t, 1, retry.MakeupCards)

	for range 2 {
		rebuilt, err := service.RebuildUserStats(user.ID)
		require.NoError(t, err)
		require.Equal(t, 2, rebuilt.MakeupCardsEarned)
		require.Zero(t, rebuilt.MakeupCardsGranted)
		require.Equal(t, 1, rebuilt.MakeupCardsUsed)
	}
	var log models.CheckInRepairLog
	require.NoError(t, db.Where("user_id = ? AND action = ?", user.ID, "user_makeup").First(&log).Error)
	require.NotContains(t, log.Reason, "保留历史奖励补签卡")
	for day := 16; day <= 21; day++ {
		result, err := service.CheckIn(user.ID, start.AddDate(0, 0, day-1))
		require.NoError(t, err)
		if day < 21 {
			require.Zero(t, result.MakeupCardsAwarded)
			require.Equal(t, 1, result.MakeupCards)
		} else {
			require.Equal(t, 1, result.MakeupCardsAwarded)
			require.Equal(t, 2, result.MakeupCards)
		}
	}
	makeup, err := service.Makeup(user.ID, start.AddDate(0, 0, 21), start.AddDate(0, 0, 22))
	require.NoError(t, err)
	require.Zero(t, makeup.MakeupCardsAwarded)
	require.Equal(t, 1, makeup.MakeupCards)
}

func TestCheckInExpRewardThresholds(t *testing.T) {
	tests := []struct {
		streak int
		reward int
	}{
		{streak: 1, reward: 1},
		{streak: 2, reward: 2},
		{streak: 3, reward: 3},
		{streak: 10, reward: 10},
		{streak: 15, reward: 15},
		{streak: 16, reward: 15},
		{streak: 18, reward: 16},
		{streak: 30, reward: 21},
		{streak: 49, reward: 29},
		{streak: 50, reward: 30},
		{streak: 365, reward: 30},
	}
	for _, tt := range tests {
		require.Equal(t, tt.reward, CheckInExpReward(tt.streak))
	}
	for day := 2; day <= 50; day++ {
		previous := CheckInExpReward(day - 1)
		current := CheckInExpReward(day)
		require.GreaterOrEqual(t, current, previous)
		require.LessOrEqual(t, current-previous, 1)
	}
	for day := 2; day <= 15; day++ {
		require.Equal(t, 1, CheckInExpReward(day)-CheckInExpReward(day-1))
	}
}

func TestCheckInCalendarReturnsOnlyRequestedMonth(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-calendar")
	records := []models.CheckIn{
		{UserID: user.ID, CheckInDate: time.Date(2026, 6, 30, 0, 0, 0, 0, time.UTC), StreakDays: 1, ExpEarned: 1},
		{UserID: user.ID, CheckInDate: time.Date(2026, 7, 1, 0, 0, 0, 0, time.UTC), StreakDays: 2, ExpEarned: 1},
		{UserID: user.ID, CheckInDate: time.Date(2026, 7, 16, 0, 0, 0, 0, time.UTC), StreakDays: 1, ExpEarned: 1},
		{UserID: user.ID, CheckInDate: time.Date(2026, 8, 1, 0, 0, 0, 0, time.UTC), StreakDays: 2, ExpEarned: 1},
	}
	require.NoError(t, db.Create(&records).Error)
	require.NoError(t, db.Create(&models.UserCheckInStat{UserID: user.ID, LongestStreak: 12}).Error)

	calendar, err := NewCheckInService(db).Calendar(user.ID, time.Date(2026, 7, 18, 10, 0, 0, 0, time.UTC))
	require.NoError(t, err)
	require.Equal(t, "2026-07", calendar.Month.Format("2006-01"))
	require.Equal(t, 12, calendar.LongestStreak)
	require.Len(t, calendar.Records, 2)
	require.Equal(t, "2026-07-01", FormatCheckInDate(calendar.Records[0].CheckInDate))
	require.Equal(t, "2026-07-16", FormatCheckInDate(calendar.Records[1].CheckInDate))
}

func TestRebuildUserCheckInStatsDoesNotChangeExperience(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-rebuild")
	dates := []time.Time{
		time.Date(2026, 7, 10, 0, 0, 0, 0, time.UTC),
		time.Date(2026, 7, 11, 0, 0, 0, 0, time.UTC),
		time.Date(2026, 7, 13, 0, 0, 0, 0, time.UTC),
		time.Date(2026, 7, 14, 0, 0, 0, 0, time.UTC),
		time.Date(2026, 7, 15, 0, 0, 0, 0, time.UTC),
	}
	for _, date := range dates {
		require.NoError(t, db.Create(&models.CheckIn{UserID: user.ID, CheckInDate: date, StreakDays: 99, ExpEarned: 7}).Error)
	}
	require.NoError(t, db.Create(&models.UserCheckInStat{
		UserID: user.ID, MakeupCardsGranted: 2,
	}).Error)

	rebuilt, err := models.RebuildUserCheckInStats(db, user.ID)
	require.NoError(t, err)
	require.Equal(t, 3, rebuilt.CurrentStreak)
	require.Equal(t, 3, rebuilt.LongestStreak)
	require.Equal(t, 2, rebuilt.MakeupCardsGranted)

	var refreshed models.User
	require.NoError(t, db.First(&refreshed, user.ID).Error)
	require.Equal(t, 10, refreshed.Exp)
	require.Equal(t, "2026-07-15", refreshed.LastCheckInDate)

	var records []models.CheckIn
	require.NoError(t, db.Where("user_id = ?", user.ID).Order("check_in_date ASC").Find(&records).Error)
	require.Equal(t, []int{1, 2, 1, 2, 3}, []int{records[0].StreakDays, records[1].StreakDays, records[2].StreakDays, records[3].StreakDays, records[4].StreakDays})
}

func TestRebuildUserCheckInStatsPreservesGrantedCardsWithoutRecords(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-rebuild-granted-cards")
	require.NoError(t, db.Create(&models.UserCheckInStat{
		UserID: user.ID, MakeupCardsGranted: 2,
	}).Error)

	rebuilt, err := models.RebuildUserCheckInStats(db, user.ID)
	require.NoError(t, err)
	require.Equal(t, user.ID, rebuilt.UserID)
	require.Equal(t, 2, rebuilt.MakeupCardsGranted)

	var stat models.UserCheckInStat
	require.NoError(t, db.First(&stat, "user_id = ?", user.ID).Error)
	require.Equal(t, 2, stat.MakeupCardsGranted)
}

func TestMakeupCardScheduleMigrationRebuildsHistoryAndIsIdempotent(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-weekly-migration")
	grantOnly := createCheckInTestUser(t, db, "checkin-weekly-grant-only")
	missingStat := createCheckInTestUser(t, db, "checkin-weekly-missing-stat")
	for _, segment := range []struct {
		start time.Time
		days  int
	}{
		{time.Date(2026, 5, 1, 0, 0, 0, 0, time.UTC), 30},
		{time.Date(2026, 7, 1, 0, 0, 0, 0, time.UTC), 14},
	} {
		for day := 0; day < segment.days; day++ {
			require.NoError(t, db.Create(&models.CheckIn{
				UserID: user.ID, CheckInDate: segment.start.AddDate(0, 0, day),
				StreakDays: day + 1, ExpEarned: 7, IsMakeup: segment.start.Month() == time.May && day == 2,
			}).Error)
		}
	}
	for day := 1; day <= 7; day++ {
		require.NoError(t, db.Create(&models.CheckIn{
			UserID: missingStat.ID, CheckInDate: time.Date(2026, 7, day, 0, 0, 0, 0, time.UTC),
			StreakDays: day, ExpEarned: 1,
		}).Error)
	}
	last := time.Date(2026, 7, 14, 0, 0, 0, 0, time.UTC)
	require.NoError(t, db.Create(&models.UserCheckInStat{
		UserID: user.ID, LastCheckInDate: &last, CurrentStreak: 14, LongestStreak: 30,
		MakeupCardsEarned: 1, MakeupCardsGranted: 2, MakeupCardsUsed: 1,
	}).Error)
	require.NoError(t, db.Create(&models.UserCheckInStat{UserID: grantOnly.ID, MakeupCardsGranted: 3}).Error)
	var ledgerFact models.CheckIn
	require.NoError(t, db.Where("user_id = ? AND check_in_date = ?", user.ID,
		time.Date(2026, 5, 13, 0, 0, 0, 0, time.UTC)).First(&ledgerFact).Error)
	require.NoError(t, db.Create(&models.UserExperienceLedger{
		UserID: user.ID, SourceType: "checkin", SourceID: ledgerFact.ID, Delta: 13, Reason: "历史经验",
	}).Error)
	require.NoError(t, db.Where("version = ?", models.CheckInWeeklyCardMigrationVersion).Delete(&models.AppSchemaMigration{}).Error)
	require.NoError(t, db.Where("version = ?", models.CheckInMakeupCardScheduleMigrationVersion).Delete(&models.AppSchemaMigration{}).Error)
	require.NoError(t, db.Where("version = ?", models.CheckInMakeupCardExpiryMigrationVersion).Delete(&models.AppSchemaMigration{}).Error)
	migrationDB := db.Session(&gorm.Session{NowFunc: func() time.Time { return last }})

	for range 2 {
		require.NoError(t, models.EnsureCheckInSchema(migrationDB))
		var stat models.UserCheckInStat
		require.NoError(t, db.First(&stat, "user_id = ?", user.ID).Error)
		require.Equal(t, 4, stat.MakeupCardsEarned) // 已断的 30 天保留 2 张，当前 14 天补齐至 2 张。
		require.Equal(t, 2, stat.MakeupCardsSkipped)
		require.Equal(t, 2, stat.MakeupCardsGranted)
		require.Equal(t, 1, stat.MakeupCardsUsed)
		require.Equal(t, 14, stat.CurrentStreak)
		require.Equal(t, 30, stat.LongestStreak)
		var missing models.UserCheckInStat
		require.NoError(t, db.First(&missing, "user_id = ?", missingStat.ID).Error)
		require.Equal(t, 1, missing.MakeupCardsEarned)
		var granted models.UserCheckInStat
		require.NoError(t, db.First(&granted, "user_id = ?", grantOnly.ID).Error)
		require.Equal(t, 3, granted.MakeupCardsGranted)
		var refreshed models.User
		require.NoError(t, db.First(&refreshed, user.ID).Error)
		require.Equal(t, 10, refreshed.Exp)
		var records []models.CheckIn
		require.NoError(t, db.Where("user_id = ?", user.ID).Find(&records).Error)
		require.Len(t, records, 44)
		for _, record := range records {
			require.Equal(t, 7, record.ExpEarned)
		}
		var ledger models.UserExperienceLedger
		require.NoError(t, db.Where("user_id = ?", user.ID).First(&ledger).Error)
		require.Equal(t, 13, ledger.Delta)
	}
	var count int64
	require.NoError(t, db.Model(&models.AppSchemaMigration{}).Where("version = ?", models.CheckInMakeupCardScheduleMigrationVersion).Count(&count).Error)
	require.Equal(t, int64(1), count)

	service := NewCheckInService(db)
	loc := time.FixedZone("CST", 8*3600)
	now := time.Date(2026, 7, 17, 9, 0, 0, 0, loc)
	status, err := service.Status(user.ID, now)
	require.NoError(t, err)
	require.Equal(t, 4, status.MakeupCards)
	target := now.AddDate(0, 0, -1)
	makeup, err := service.Makeup(user.ID, target, now)
	require.NoError(t, err)
	require.Equal(t, 3, makeup.MakeupCards)
	require.Zero(t, makeup.MakeupCardsAwarded)
	require.Equal(t, 11, makeup.TotalExp)
	retry, err := service.Makeup(user.ID, target, now)
	require.NoError(t, err)
	require.True(t, retry.Already)
	require.Equal(t, 3, retry.MakeupCards)
}

func TestMakeupCardScheduleMigrationRollsBackAndCanRetry(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-weekly-migration-retry")
	for day := 1; day <= 14; day++ {
		require.NoError(t, db.Create(&models.CheckIn{
			UserID: user.ID, CheckInDate: time.Date(2026, 7, day, 0, 0, 0, 0, time.UTC),
			StreakDays: day, ExpEarned: 1,
		}).Error)
	}
	require.NoError(t, db.Create(&models.UserCheckInStat{UserID: user.ID, MakeupCardsGranted: 2}).Error)
	require.NoError(t, db.Where("version = ?", models.CheckInWeeklyCardMigrationVersion).Delete(&models.AppSchemaMigration{}).Error)
	require.NoError(t, db.Where("version = ?", models.CheckInMakeupCardScheduleMigrationVersion).Delete(&models.AppSchemaMigration{}).Error)
	require.NoError(t, db.Callback().Create().Before("gorm:create").Register("test:reject_weekly_marker", func(tx *gorm.DB) {
		if marker, ok := tx.Statement.Dest.(*models.AppSchemaMigration); ok && marker.Version == models.CheckInMakeupCardScheduleMigrationVersion {
			tx.AddError(fmt.Errorf("test weekly migration marker failure"))
		}
	}))
	err := models.EnsureCheckInSchema(db)
	require.ErrorContains(t, err, "test weekly migration marker failure")
	var stat models.UserCheckInStat
	require.NoError(t, db.First(&stat, "user_id = ?", user.ID).Error)
	require.Zero(t, stat.MakeupCardsEarned)
	require.Equal(t, 2, stat.MakeupCardsGranted)
	var count int64
	require.NoError(t, db.Model(&models.AppSchemaMigration{}).Where("version = ?", models.CheckInMakeupCardScheduleMigrationVersion).Count(&count).Error)
	require.Zero(t, count)
	require.NoError(t, db.Callback().Create().Remove("test:reject_weekly_marker"))
	require.NoError(t, models.EnsureCheckInSchema(db))
	require.NoError(t, db.First(&stat, "user_id = ?", user.ID).Error)
	require.Equal(t, 1, stat.MakeupCardsEarned)
	require.Equal(t, 2, stat.MakeupCardsGranted)
}

func TestMakeupCardScheduleMigrationPreservesPreviouslyIssuedWeeklyCards(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-migration-weekly-retained")
	start := time.Date(2026, 7, 1, 9, 0, 0, 0, time.FixedZone("CST", 8*3600))
	for day := 1; day <= 14; day++ {
		require.NoError(t, db.Create(&models.CheckIn{
			UserID: user.ID, CheckInDate: checkInDateOnly(start.AddDate(0, 0, day-1)),
			StreakDays: day, ExpEarned: 1, IsMakeup: day == 4,
		}).Error)
	}
	require.NoError(t, db.Create(&models.UserCheckInStat{
		UserID: user.ID, MakeupCardsEarned: 2, MakeupCardsGranted: 2, MakeupCardsUsed: 1,
	}).Error)
	require.NoError(t, db.Create(&models.AppSchemaMigration{
		Version: "20261025_03_checkin_weekly_makeup_cards", AppliedAt: time.Now(),
	}).Error)
	require.NoError(t, db.Where("version = ?", models.CheckInWeeklyCardMigrationVersion).Delete(&models.AppSchemaMigration{}).Error)
	require.NoError(t, db.Where("version = ?", models.CheckInMakeupCardScheduleMigrationVersion).Delete(&models.AppSchemaMigration{}).Error)
	service := NewCheckInService(db)
	require.NoError(t, db.Where("version = ?", models.CheckInMakeupCardExpiryMigrationVersion).Delete(&models.AppSchemaMigration{}).Error)
	migrationDB := db.Session(&gorm.Session{NowFunc: func() time.Time { return start.AddDate(0, 0, 13) }})
	for range 2 {
		require.NoError(t, models.EnsureCheckInSchema(migrationDB))
		rebuilt, err := service.RebuildUserStats(user.ID)
		require.NoError(t, err)
		require.Equal(t, 1, rebuilt.MakeupCardsEarned)
		require.Equal(t, 3, rebuilt.MakeupCardsGranted)
		require.Equal(t, 1, rebuilt.MakeupCardsUsed)
		status, err := service.Status(user.ID, start.AddDate(0, 0, 14))
		require.NoError(t, err)
		require.Equal(t, 3, status.MakeupCards)
	}
	for day := 15; day <= 21; day++ {
		result, err := service.CheckIn(user.ID, start.AddDate(0, 0, day-1))
		require.NoError(t, err)
		if day < 21 {
			require.Zero(t, result.MakeupCardsAwarded)
			require.Equal(t, 3, result.MakeupCards)
		} else {
			require.Equal(t, 1, result.MakeupCardsAwarded)
			require.Equal(t, 4, result.MakeupCards)
		}
	}
	rebuilt, err := service.RebuildUserStats(user.ID)
	require.NoError(t, err)
	require.Equal(t, 2, rebuilt.MakeupCardsEarned)
	require.Equal(t, 3, rebuilt.MakeupCardsGranted)
	require.Equal(t, 1, rebuilt.MakeupCardsUsed)
}

func TestCheckInCompensationClaimIsIdempotent(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-compensation")
	service := NewCheckInCompensationService(db)
	loc := time.FixedZone("CST", 8*3600)
	now := time.Date(2026, 7, 16, 11, 0, 0, 0, loc)
	compensatedDate := time.Date(2026, 7, 12, 0, 0, 0, 0, time.UTC)

	campaign, err := service.PublishCampaign(CheckInCompensationCampaignInput{
		Title: "签到异常补偿", Description: "测试活动", ClaimStartDate: now, ClaimEndDate: now,
		CreatedBy: 99,
		Targets:   []CheckInCompensationTarget{{UserID: user.ID, CheckInDate: compensatedDate, ExpReward: 42, Reason: "客户端异常"}},
	}, now)
	require.NoError(t, err)

	first, err := service.Claim(user.ID, campaign.ID, compensatedDate, now)
	require.NoError(t, err)
	require.False(t, first.Already)
	require.Equal(t, 42, first.ExpReward)
	require.Equal(t, 52, first.TotalExp)

	retry, err := service.Claim(user.ID, campaign.ID, compensatedDate, now)
	require.NoError(t, err)
	require.True(t, retry.Already)
	require.Equal(t, 42, retry.ExpReward)
	require.Equal(t, 52, retry.TotalExp)

	items, err := service.ListForUser(user.ID)
	require.NoError(t, err)
	require.Len(t, items, 1)
	require.True(t, items[0].Claimed)

	var claimCount, ledgerCount int64
	require.NoError(t, db.Model(&models.CheckInCompensationClaim{}).Where("user_id = ?", user.ID).Count(&claimCount).Error)
	require.NoError(t, db.Model(&models.UserExperienceLedger{}).Where("user_id = ? AND source_type = ?", user.ID, "checkin_compensation").Count(&ledgerCount).Error)
	require.Equal(t, int64(1), claimCount)
	require.Equal(t, int64(1), ledgerCount)
}

func TestCheckInCompensationCardIsPermanent(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-compensation-card")
	checkin := NewCheckInService(db)
	compensation := NewCheckInCompensationService(db)
	loc := time.FixedZone("CST", 8*3600)
	firstDay := time.Date(2026, 1, 24, 9, 0, 0, 0, loc)
	for day := range 6 {
		_, err := checkin.CheckIn(user.ID, firstDay.AddDate(0, 0, day))
		require.NoError(t, err)
	}
	outage := firstDay.AddDate(0, 0, 6)
	claimDate := time.Date(2026, 2, 10, 9, 0, 0, 0, loc)
	campaign, err := compensation.PublishCampaign(CheckInCompensationCampaignInput{
		Title: "停机补偿", CreatedBy: 99, ClaimStartDate: claimDate, ClaimEndDate: claimDate,
		Targets: []CheckInCompensationTarget{{UserID: user.ID, CheckInDate: outage, ExpReward: 7}},
	}, claimDate)
	require.NoError(t, err)
	_, err = compensation.Claim(user.ID, campaign.ID, outage, claimDate)
	require.NoError(t, err)

	expiry := time.Date(2026, 3, 10, 0, 0, 0, 0, loc)
	status, err := checkin.Status(user.ID, expiry.Add(-time.Second))
	require.NoError(t, err)
	require.Equal(t, 1, status.MakeupCards)
	status, err = checkin.Status(user.ID, expiry)
	require.NoError(t, err)
	require.Equal(t, 1, status.MakeupCards)
}

func TestCheckInCompensationRestoresStreak(t *testing.T) {
	for _, tc := range []struct {
		name   string
		signed bool
		legacy bool
	}{
		{name: "missing day"},
		{name: "already signed", signed: true},
		{name: "historical claim", legacy: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			db := newCheckInTestDB(t)
			user := createCheckInTestUser(t, db, "checkin-compensation-streak")
			checkin := NewCheckInService(db)
			compensation := NewCheckInCompensationService(db)
			firstDay := time.Date(2026, 7, 14, 9, 0, 0, 0, time.FixedZone("CST", 8*3600))
			outage := firstDay.AddDate(0, 0, 1)
			today := outage.AddDate(0, 0, 1)
			_, err := checkin.CheckIn(user.ID, firstDay)
			require.NoError(t, err)
			if tc.signed {
				_, err := checkin.CheckIn(user.ID, outage)
				require.NoError(t, err)
			}
			signed, err := checkin.CheckIn(user.ID, today)
			require.NoError(t, err)

			const reward = 42
			campaign, err := compensation.PublishCampaign(CheckInCompensationCampaignInput{
				Title: "停机补偿", ClaimStartDate: today, ClaimEndDate: today, CreatedBy: 99,
				Targets: []CheckInCompensationTarget{{UserID: user.ID, CheckInDate: outage, ExpReward: reward}},
			}, today)
			require.NoError(t, err)
			if tc.legacy {
				require.NoError(t, db.Create(&models.CheckInCompensationClaim{
					CampaignID: campaign.ID, UserID: user.ID, CheckInDate: checkInDateOnly(outage),
					ExpReward: reward, ClaimedAt: today,
				}).Error)
				require.NoError(t, db.Model(&user).Update("exp", signed.TotalExp+reward).Error)
				require.NoError(t, db.Where("version = ?", models.CheckInCompensationStreakMigrationVersion).
					Delete(&models.AppSchemaMigration{}).Error)
				require.NoError(t, models.EnsureCheckInSchema(db))
				require.NoError(t, models.EnsureCheckInSchema(db))
			} else {
				claim, err := compensation.Claim(user.ID, campaign.ID, outage, today)
				require.NoError(t, err)
				require.False(t, claim.Already)
			}
			status, err := checkin.Status(user.ID, today)
			require.NoError(t, err)
			require.Equal(t, 3, status.StreakDays)
			require.Equal(t, signed.TotalExp+reward, status.TotalExp)

			calendar, err := checkin.Calendar(user.ID, today)
			require.NoError(t, err)
			require.Len(t, calendar.Records, 3)
			require.Equal(t, !tc.signed, calendar.Records[1].IsCompensation)
			require.Equal(t, signed.ExpEarned, calendar.Records[2].ExpEarned)
			if !tc.signed {
				require.Zero(t, calendar.Records[1].ExpEarned)
			}
			require.NoError(t, db.Model(&models.UserCheckInStat{}).
				Where("user_id = ?", user.ID).Update("makeup_cards_granted", 1).Error)
			require.NoError(t, models.GrantCheckInMakeupCards(db, user.ID, firstDay, 1))
			_, err = checkin.Makeup(user.ID, firstDay.AddDate(0, 0, -1), today)
			require.NoError(t, err)
			calendar, err = checkin.Calendar(user.ID, today)
			require.NoError(t, err)
			require.Equal(t, 4, calendar.LongestStreak)
			require.Equal(t, !tc.signed, calendar.Records[2].IsCompensation)
			require.Equal(t, signed.ExpEarned+1, calendar.Records[3].ExpEarned)
			if !tc.signed {
				require.Zero(t, calendar.Records[2].ExpEarned)
			}
			inconsistencies, err := checkin.InspectStats()
			require.NoError(t, err)
			require.Empty(t, inconsistencies)
		})
	}
}

func TestCheckInStatusFallsBackToFactsWhenStatMissing(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "checkin-status-fallback")
	loc := time.FixedZone("CST", 8*3600)
	yesterday := time.Date(2026, 11, 8, 9, 0, 0, 0, loc)
	today := time.Date(2026, 11, 9, 9, 0, 0, 0, loc)

	// 历史签到事实存在，但汇总缺失
	require.NoError(t, db.Create(&models.CheckIn{
		UserID: user.ID, CheckInDate: checkInDateOnly(yesterday), StreakDays: 5, ExpEarned: 5,
	}).Error)
	require.NoError(t, db.Where("user_id = ?", user.ID).Delete(&models.UserCheckInStat{}).Error)

	service := NewCheckInService(db)
	status, err := service.Status(user.ID, today)
	require.NoError(t, err)
	require.False(t, status.CheckedIn)
	require.Equal(t, 5, status.StreakDays)
	require.Equal(t, CheckInExpReward(6), status.NextExp)
}

func TestInspectAndReconcileInconsistentCheckInStats(t *testing.T) {
	db := newCheckInTestDB(t)

	// 用户 1：签到事实 streak_days 错乱
	user1 := createCheckInTestUser(t, db, "user-fact-drift")
	d1 := time.Date(2026, 11, 1, 0, 0, 0, 0, time.UTC)
	d2 := time.Date(2026, 11, 2, 0, 0, 0, 0, time.UTC)
	d3 := time.Date(2026, 11, 3, 0, 0, 0, 0, time.UTC)
	require.NoError(t, db.Create(&models.CheckIn{UserID: user1.ID, CheckInDate: d1, StreakDays: 1, ExpEarned: 1}).Error)
	require.NoError(t, db.Create(&models.CheckIn{UserID: user1.ID, CheckInDate: d2, StreakDays: 99, ExpEarned: 1}).Error)
	require.NoError(t, db.Create(&models.CheckIn{UserID: user1.ID, CheckInDate: d3, StreakDays: 1, ExpEarned: 1}).Error)
	require.NoError(t, db.Create(&models.UserCheckInStat{UserID: user1.ID, LastCheckInDate: &d3, CurrentStreak: 1, LongestStreak: 99}).Error)

	// 用户 2：签到汇总记录缺失
	user2 := createCheckInTestUser(t, db, "user-stat-missing")
	require.NoError(t, db.Create(&models.CheckIn{UserID: user2.ID, CheckInDate: d1, StreakDays: 1, ExpEarned: 1}).Error)
	require.NoError(t, db.Create(&models.CheckIn{UserID: user2.ID, CheckInDate: d2, StreakDays: 2, ExpEarned: 2}).Error)

	// 用户 3：签到汇总 CurrentStreak / LongestStreak 漂移
	user3 := createCheckInTestUser(t, db, "user-stat-drift")
	require.NoError(t, db.Create(&models.CheckIn{UserID: user3.ID, CheckInDate: d1, StreakDays: 1, ExpEarned: 1}).Error)
	require.NoError(t, db.Create(&models.CheckIn{UserID: user3.ID, CheckInDate: d2, StreakDays: 2, ExpEarned: 2}).Error)
	require.NoError(t, db.Create(&models.UserCheckInStat{UserID: user3.ID, LastCheckInDate: &d2, CurrentStreak: 10, LongestStreak: 50}).Error)

	// 用户 4：正常一致的用户
	user4 := createCheckInTestUser(t, db, "user-consistent")
	require.NoError(t, db.Create(&models.CheckIn{UserID: user4.ID, CheckInDate: d1, StreakDays: 1, ExpEarned: 1}).Error)
	require.NoError(t, db.Create(&models.CheckIn{UserID: user4.ID, CheckInDate: d2, StreakDays: 2, ExpEarned: 2}).Error)
	require.NoError(t, db.Create(&models.UserCheckInStat{UserID: user4.ID, LastCheckInDate: &d2, CurrentStreak: 2, LongestStreak: 2}).Error)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", user4.ID).Update("last_check_in_date", "2026-11-02").Error)

	// 1. 检查不一致账号
	inconsistencies, err := models.InspectAllUserCheckInStats(db)
	require.NoError(t, err)
	require.Len(t, inconsistencies, 3)

	inconsistentUserIDs := map[uint]bool{
		inconsistencies[0].UserID: true,
		inconsistencies[1].UserID: true,
		inconsistencies[2].UserID: true,
	}
	require.True(t, inconsistentUserIDs[user1.ID])
	require.True(t, inconsistentUserIDs[user2.ID])
	require.True(t, inconsistentUserIDs[user3.ID])
	require.False(t, inconsistentUserIDs[user4.ID])

	// 2. 执行全局对账修复
	report, err := models.ReconcileInconsistentCheckInStats(db, 9999)
	require.NoError(t, err)
	require.Equal(t, 3, report.InconsistentCount)
	require.Equal(t, 3, report.RepairedCount)

	// 3. 验证修复后的事实与汇总
	var u1Records []models.CheckIn
	require.NoError(t, db.Where("user_id = ?", user1.ID).Order("check_in_date ASC").Find(&u1Records).Error)
	require.Equal(t, []int{1, 2, 3}, []int{u1Records[0].StreakDays, u1Records[1].StreakDays, u1Records[2].StreakDays})

	var u1Stat models.UserCheckInStat
	require.NoError(t, db.Where("user_id = ?", user1.ID).First(&u1Stat).Error)
	require.Equal(t, 3, u1Stat.CurrentStreak)
	require.Equal(t, 3, u1Stat.LongestStreak)

	var u2Stat models.UserCheckInStat
	require.NoError(t, db.Where("user_id = ?", user2.ID).First(&u2Stat).Error)
	require.Equal(t, 2, u2Stat.CurrentStreak)
	require.Equal(t, 2, u2Stat.LongestStreak)

	var u3Stat models.UserCheckInStat
	require.NoError(t, db.Where("user_id = ?", user3.ID).First(&u3Stat).Error)
	require.Equal(t, 2, u3Stat.CurrentStreak)
	require.Equal(t, 2, u3Stat.LongestStreak)

	// 4. 验证审计日志记录
	var repairLogs []models.CheckInRepairLog
	require.NoError(t, db.Where("operator_id = ?", 9999).Find(&repairLogs).Error)
	require.Len(t, repairLogs, 3)

	// 5. 再次检查，确认已全部一致
	after, err := models.InspectAllUserCheckInStats(db)
	require.NoError(t, err)
	require.Empty(t, after)
}

func TestCheckInStreakReconciliationMigrationRunsOnStartup(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "migration-streak-repair")
	d1 := time.Date(2026, 11, 1, 0, 0, 0, 0, time.UTC)
	d2 := time.Date(2026, 11, 2, 0, 0, 0, 0, time.UTC)
	require.NoError(t, db.Create(&models.CheckIn{UserID: user.ID, CheckInDate: d1, StreakDays: 99, ExpEarned: 1}).Error)
	require.NoError(t, db.Create(&models.CheckIn{UserID: user.ID, CheckInDate: d2, StreakDays: 1, ExpEarned: 1}).Error)

	// 模拟未执行新迁移
	require.NoError(t, db.Where("version = ?", models.CheckInStreakReconciliationMigrationVersion).Delete(&models.AppSchemaMigration{}).Error)

	// 启动阶段 EnsureCheckInSchema 应自动执行修复
	require.NoError(t, models.EnsureCheckInSchema(db))

	var count int64
	require.NoError(t, db.Model(&models.AppSchemaMigration{}).Where("version = ?", models.CheckInStreakReconciliationMigrationVersion).Count(&count).Error)
	require.Equal(t, int64(1), count)

	var records []models.CheckIn
	require.NoError(t, db.Where("user_id = ?", user.ID).Order("check_in_date ASC").Find(&records).Error)
	require.Equal(t, []int{1, 2}, []int{records[0].StreakDays, records[1].StreakDays})

	var stat models.UserCheckInStat
	require.NoError(t, db.Where("user_id = ?", user.ID).First(&stat).Error)
	require.Equal(t, 2, stat.CurrentStreak)
}

func newCheckInTestDB(t *testing.T) *gorm.DB {
	t.Helper()
	if os.Getenv("INTEGRATION_TEST_POSTGRES_DSN") != "" {
		db := integrationTestDB(t)
		require.NoError(t, models.EnsureCheckInSchema(db))
		return db
	}
	db, err := gorm.Open(sqlite.Open("file:"+stringsForCheckInDB(t.Name())+"?mode=memory&cache=shared"), &gorm.Config{TranslateError: true})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(
		&models.User{}, &models.AcademicIdentityBinding{}, &models.CheckIn{}, &models.UserCheckInStat{}, &models.CheckInRepairLog{},
		&models.CheckInCompensationCampaign{}, &models.CheckInCompensationEligibility{}, &models.CheckInCompensationClaim{},
		&models.UserExperienceLedger{},
	))
	require.NoError(t, models.EnsureCheckInSchema(db))
	return db
}

func createCheckInTestUser(t *testing.T, db *gorm.DB, studentID string) models.User {
	t.Helper()
	user := models.User{StudentID: studentID, PasswordHash: "test-password", Nickname: studentID, Exp: 10}
	require.NoError(t, db.Create(&user).Error)
	require.NoError(t, db.Create(&models.AcademicIdentityBinding{UserID: user.ID, ProviderID: models.AcademicProviderUndergraduate,
		StudentID: studentID, VerifiedAt: time.Now(), VerificationMethod: models.AcademicVerificationMethodSchoolProfile}).Error)
	return user
}

func stringsForCheckInDB(value string) string {
	replacer := strings.NewReplacer("/", "_", " ", "_")
	return replacer.Replace(value)
}

func TestWeeklyCardUpgradeAndVerification(t *testing.T) {
	db := newCheckInTestDB(t)
	now := time.Date(2026, 12, 22, 0, 0, 0, 0, time.UTC)
	db = db.Session(&gorm.Session{NowFunc: func() time.Time { return now }})
	require.NoError(t, db.Where("version = ?", models.CheckInWeeklyCardMigrationVersion).Delete(&models.AppSchemaMigration{}).Error)
	service := NewCheckInService(db)
	for _, verified := range []bool{true, false} {
		u := createCheckInTestUser(t, db, fmt.Sprint("weekly-", verified))
		if !verified {
			require.NoError(t, db.Model(&models.AcademicIdentityBinding{}).Where("user_id = ?", u.ID).
				Update("verification_method", models.AcademicVerificationMethodLocalDeclaration).Error)
		}
		for day := 1; day <= 21; day++ {
			require.NoError(t, db.Create(&models.CheckIn{UserID: u.ID, CheckInDate: now.AddDate(0, 0, day-22), StreakDays: day}).Error)
		}
		last := now.AddDate(0, 0, -1)
		require.NoError(t, db.Create(&models.UserCheckInStat{UserID: u.ID, CurrentStreak: 21, LongestStreak: 21, LastCheckInDate: &last, MakeupCardsEarned: 2}).Error)
		require.NoError(t, db.Create(&[]models.CheckInMakeupCardGrant{
			{UserID: u.ID, AwardedOn: last, ExpiresOn: now, Remaining: 1},
			{UserID: u.ID, AwardedOn: last, ExpiresOn: now.AddDate(0, 0, 1), Remaining: 1},
			{UserID: u.ID, AwardedOn: last, ExpiresOn: now.AddDate(0, 0, 1), Remaining: 0},
		}).Error)
	}
	for _, id := range []string{"already-paid", "missing-stat", "broken-streak"} {
		u := createCheckInTestUser(t, db, id)
		end := now
		if id == "broken-streak" {
			end = now.AddDate(0, 0, -2)
		}
		for d := 1; d <= 14; d++ {
			require.NoError(t, db.Create(&models.CheckIn{UserID: u.ID, CheckInDate: end.AddDate(0, 0, d-14), StreakDays: d}).Error)
		}
		if id != "missing-stat" {
			earned := 1
			if id == "already-paid" {
				earned = 2
			}
			require.NoError(t, db.Create(&models.UserCheckInStat{UserID: u.ID, LastCheckInDate: &end, CurrentStreak: 14, LongestStreak: 14, MakeupCardsEarned: earned, MakeupCardsUsed: earned}).Error)
		}
	}
	require.NoError(t, db.Callback().Create().Before("gorm:create").Register("test:reject_card", func(tx *gorm.DB) {
		if _, ok := tx.Statement.Dest.(*models.CheckInMakeupCardGrant); ok {
			tx.AddError(fmt.Errorf("card rejected"))
		}
	}))
	require.ErrorContains(t, models.EnsureCheckInSchema(db), "card rejected")
	require.NoError(t, db.Callback().Create().Remove("test:reject_card"))
	for range 2 {
		require.NoError(t, models.EnsureCheckInSchema(db))
	}
	var users []models.User
	require.NoError(t, db.Find(&users).Error)
	for _, u := range users {
		if !strings.HasPrefix(u.StudentID, "weekly-") {
			balance, err := MakeupCardBalance(db, u.ID, now)
			require.NoError(t, err)
			if u.StudentID == "missing-stat" {
				require.Equal(t, 1, balance)
			} else {
				require.Zero(t, balance)
			}
			continue
		}
		want := 1
		if u.StudentID == "weekly-true" {
			want = 2
		}
		_, err := service.RebuildUserStats(u.ID)
		require.NoError(t, err)
		status, err := service.Status(u.ID, now.AddDate(2, 0, 0))
		require.NoError(t, err)
		require.Equal(t, want, status.MakeupCards)
		for offset := 0; offset < 7; offset++ {
			result, err := service.CheckIn(u.ID, now.AddDate(0, 0, offset))
			require.NoError(t, err)
			if offset == 6 {
				require.Equal(t, 28, result.StreakDays)
				require.Equal(t, want-1, result.MakeupCardsAwarded)
				require.Equal(t, 2*want-1, result.MakeupCards)
			}
		}
	}
}

func TestUnverifiedMakeupNeverPaysSkippedMilestones(t *testing.T) {
	db := newCheckInTestDB(t)
	user := createCheckInTestUser(t, db, "skip-unverified")
	svc := NewCheckInService(db)
	require.NoError(t, db.Where("user_id = ?", user.ID).Delete(&models.AcademicIdentityBinding{}).Error)
	start := time.Date(2026, 7, 1, 0, 0, 0, 0, time.UTC)
	require.NoError(t, models.GrantCheckInMakeupCards(db, user.ID, start, 1))
	for day := 1; day <= 14; day++ {
		if day == 3 {
			continue
		}
		result, err := svc.CheckIn(user.ID, start.AddDate(0, 0, day-1))
		require.NoError(t, err)
		require.Zero(t, result.MakeupCardsAwarded)
	}
	result, err := svc.Makeup(user.ID, start.AddDate(0, 0, 2), start.AddDate(0, 0, 14))
	require.NoError(t, err)
	require.Zero(t, result.MakeupCardsAwarded)
	require.Zero(t, result.MakeupCards)
	stat, err := svc.RebuildUserStats(user.ID)
	require.NoError(t, err)
	require.Equal(t, 2, stat.MakeupCardsSkipped)
	require.Zero(t, stat.MakeupCardsEarned)
}
