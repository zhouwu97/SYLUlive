package services

import (
	"context"
	"fmt"
	"github.com/glebarez/sqlite"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
	"io"
	"net/http"
	"shenliyuan/internal/models"
	"strings"
	"testing"
	"time"
)

func TestLaundryPolling(t *testing.T) {
	t.Setenv("LAUNDRY_STATUS_TOKEN", "fixture")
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
		sub.UserID = u.ID
		sub.BuildingID = 1
		sub.ExpiresAt = time.Now().Add(time.Hour)
		if i == 3 {
			sub.ExpiresAt = time.Now().Add(-time.Minute)
		}
		require.NoError(t, SubscribeLaundry(db, &sub))
	}
	require.NoError(t, db.Create(&models.WasherShare{Code: code, UserID: 1, EndsAt: time.Now().UTC().Add(-time.Minute)}).Error)
	checks := 0
	available := false
	check := func(ctx context.Context, c string) bool { checks++; require.Equal(t, code, c); return available }
	var sent []uint
	send := func(id uint, msg string) { sent = append(sent, id); require.Contains(t, msg, "第 3 台") }
	require.NoError(t, pollLaundry(db, check, send))
	require.Empty(t, sent)
	require.Equal(t, 1, checks)
	require.NoError(t, db.Create(&models.WasherShare{Code: code, UserID: 1, EndsAt: time.Now().UTC().Add(time.Hour)}).Error)
	available = true
	require.NoError(t, pollLaundry(db, check, send))
	require.NoError(t, pollLaundry(db, check, send))
	require.ElementsMatch(t, []uint{1, 2, 3}, sent)
	require.Equal(t, 2, checks)
	var count int64
	require.NoError(t, db.Model(&models.WasherShare{}).Count(&count).Error)
	require.Zero(t, count)
}

type laundryTestTransport func(*http.Request) (*http.Response, error)

func (f laundryTestTransport) RoundTrip(req *http.Request) (*http.Response, error) { return f(req) }

func TestLaundryStatusResponse(t *testing.T) {
	t.Setenv("LAUNDRY_STATUS_TOKEN", "fixture")
	original := http.DefaultTransport
	t.Cleanup(func() { http.DefaultTransport = original })
	for _, tc := range []struct {
		name   string
		status int
		body   string
		free   bool
	}{
		{"free", 200, `{"code":0,"data":{"result":{"createOrderEnabled":true}}}`, true},
		{"string", 200, `{"code":"0","data":{"result":{"createOrderEnabled":"1"}}}`, true},
		{"busy", 200, `{"code":0,"data":{"result":{"createOrderEnabled":false}}}`, false},
		{"missing", 200, `{"code":0,"data":{"result":{}}}`, false},
		{"expired", 200, `{"code":401,"data":{"result":{"createOrderEnabled":true}}}`, false},
		{"invalid", 200, `{"code":`, false},
		{"unavailable", 503, `{"code":0,"data":{"result":{"createOrderEnabled":true}}}`, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			http.DefaultTransport = laundryTestTransport(func(req *http.Request) (*http.Response, error) {
				require.Equal(t, "Bearer fixture", req.Header.Get("Authorization"))
				require.Equal(t, "/api/v1/devices/scanWasherCode", req.URL.Path)
				return &http.Response{StatusCode: tc.status, Body: io.NopCloser(strings.NewReader(tc.body))}, nil
			})
			require.Equal(t, tc.free, checkWasher(context.Background(), "123456789012345678"))
		})
	}
}
