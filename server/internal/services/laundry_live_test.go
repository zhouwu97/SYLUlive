package services

import (
	"fmt"
	"github.com/glebarez/sqlite"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"shenliyuan/internal/models"

	"testing"
	"time"
)

func TestLaundryPolling(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	conn, err := db.DB()
	require.NoError(t, err)
	conn.SetMaxOpenConns(1)
	defer conn.Close()
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}, &models.Notification{}))
	require.NoError(t, models.MigrateLaundry(db))
	const code = "123456789012345678"
	require.NoError(t, db.Create(&models.SharedWasher{Code: code, BuildingID: 1, Floor: 2, Position: 3}).Error)
	for i, sub := range []models.WasherSubscription{{Code: code}, {Floor: 2}, {}, {}} {
		u := models.User{StudentID: fmt.Sprint(20264000 + i), Role: models.RoleUser, PasswordHash: "fixture"}
		require.NoError(t, db.Create(&u).Error)
		require.NoError(t, models.RecordLegalDocuments(db, u.ID, models.RequiredLegalDocuments(false), "registration", time.Now()))
		require.NoError(t, BindDorm(db, u.ID, 1))
		sub.UserID = u.ID
		sub.BuildingID = 1
		sub.ExpiresAt = time.Now().Add(time.Hour)
		if i == 3 {
			sub.ExpiresAt = time.Now().Add(-time.Minute)
		}
		require.NoError(t, SubscribeLaundry(db, &sub))
	}
	require.NoError(t, db.Create(&models.WasherShare{Code: code, UserID: 1, EndsAt: time.Now().UTC().Add(-time.Minute)}).Error)
	require.NoError(t, BindDorm(db, 1, 1))
	now := time.Now().UTC()
	report := func(free bool, at time.Time) {
		require.NoError(t, ReportLaundry(db, 1, []models.WasherObservation{{Code: code, Free: free, ObservedAt: at}}))
	}
	report(true, now.Add(-time.Minute))
	var sent []uint
	send := func(id uint, msg string) { sent = append(sent, id); require.Contains(t, msg, "第 3 台") }
	require.NoError(t, pollLaundry(db, send))
	require.Empty(t, sent)
	report(false, now)
	report(true, now.Add(-time.Second))
	require.NoError(t, pollLaundry(db, send))
	require.Empty(t, sent)
	report(true, now.Add(time.Millisecond))
	require.NoError(t, pollLaundry(db, send))
	require.NoError(t, pollLaundry(db, send))
	require.ElementsMatch(t, []uint{1, 2, 3}, sent)
}
