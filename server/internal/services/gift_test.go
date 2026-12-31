package services

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"fmt"
	"image/color"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

func giftFixture(t *testing.T, db *gorm.DB, kind string) (uint, GiftInput) {
	t.Helper()
	tables := []any{&models.GiftSkin{}, &models.GiftCampaign{}, &models.GiftPrize{}, &models.GiftEntry{}}
	require.NoError(t, db.AutoMigrate(tables...))
	require.NoError(t, db.AutoMigrate(&models.AdminLog{}, &models.LotteryEvent{}))
	admin := createCheckInTestUser(t, db, "admin-"+kind)
	require.NoError(t, db.Model(&admin).Update("role", models.RoleSuperAdmin).Error)
	skin := models.GiftSkin{Name: "元旦", Files: map[string]string{"closed.webp": "test"}}
	require.NoError(t, db.Create(&skin).Error)
	in := GiftInput{GiftConfig: models.GiftConfig{Title: "元旦快乐", StartsAt: time.Now().Add(-time.Hour), EndsAt: time.Now().Add(time.Hour), Mode: "instant", ReplyEnabled: true, SkinID: skin.ID,
		Letter: models.GiftLetter{Body: strings.Repeat("新年快乐", 15), Date: "2027-01-01"}}}
	for _, key := range giftKinds {
		p := models.GiftPrize{GiftReward: models.GiftReward{Kind: key, Name: key, Animation: "paper", Amount: 2}, Stock: 2}
		if key == kind && kind != "exp" {
			p.Rate = 10000
		}
		if key == "exp" {
			p.Amount = 100
		}
		in.Prizes = append(in.Prizes, p)
	}
	return admin.ID, in
}

func TestGiftPublicationAndPreview(t *testing.T) {
	db := newCheckInTestDB(t)
	admin, in := giftFixture(t, db, "bili")
	for _, tc := range []struct {
		name   string
		change func(*GiftInput)
	}{
		{"未选皮肤", func(i *GiftInput) { i.SkinID = 0 }},
		{"正文不足", func(i *GiftInput) { i.Letter.Body = "短" }},
		{"时间错误", func(i *GiftInput) { i.EndsAt = i.StartsAt }},
		{"抽奖不存在", func(i *GiftInput) { i.Mode = "timed"; i.LotteryID = 77 }},
	} {
		t.Run(tc.name, func(t *testing.T) {
			bad := in
			bad.Prizes = append([]models.GiftPrize{}, in.Prizes...)
			bad.Prizes[0].Rate = 0
			tc.change(&bad)
			id, err := SaveGift(db, admin, 0, bad)
			require.NoError(t, err)
			require.Error(t, SetGiftStatus(db, admin, id, "published"))
		})
	}
	in.Prizes[1].Rate = 1
	_, err := SaveGift(db, admin, 0, in)
	require.ErrorContains(t, err, "100%")
	in.Prizes[1].Rate = 0
	id, err := SaveGift(db, admin, 0, in)
	require.NoError(t, err)
	require.NoError(t, SetGiftStatus(db, admin, id, "admin_only"))
	for _, kind := range giftKinds {
		e, err := DrawGift(db, admin, id, &kind)
		require.NoError(t, err)
		wantKind := kind
		if kind == "card_plus" {
			wantKind = "card"
		}
		require.Equal(t, wantKind, e.Result.Kind)
		if kind == "exp" {
			require.Equal(t, 2, e.Result.Exp.After.Level)
		}
	}
	d, err := GiftDetails(db, id)
	require.NoError(t, err)
	require.Equal(t, 2, *d.Stats.Prizes[0].Remaining)
	winners, err := GiftWinners(db, id)
	require.NoError(t, err)
	require.Empty(t, winners)
	require.Zero(t, d.Stats.Drawn)
	for _, p := range d.Campaign.Prizes {
		require.Zero(t, p.Issued)
	}
	var u models.User
	require.NoError(t, db.First(&u, admin).Error)
	require.Equal(t, 10, u.Exp)
	var n int64
	for _, table := range []any{&models.UserExperienceLedger{}, &models.CheckInMakeupCardGrant{}} {
		require.NoError(t, db.Model(table).Count(&n).Error)
		require.Zero(t, n)
	}
	require.NoError(t, SetGiftStatus(db, admin, id, "published"))
	current, err := GetCurrentGift(db, admin)
	require.NoError(t, err)
	require.Nil(t, current.Entry)
	forced := "exp"
	_, err = DrawGift(db, admin, id, &forced)
	require.Error(t, err)
	require.NoError(t, db.Exec("CREATE TRIGGER fail_gift BEFORE UPDATE ON gift_entries BEGIN SELECT RAISE(ABORT, '结算失败'); END").Error)
	_, err = DrawGift(db, admin, id, nil)
	require.ErrorContains(t, err, "结算失败")
	require.NoError(t, db.Exec("DROP TRIGGER fail_gift").Error)
	// 结果写入失败后，库存仍须可分配给本次重试。
	e, err := DrawGift(db, admin, id, nil)
	require.NoError(t, err)
	require.Equal(t, "bili", e.Kind)
	in.Prizes[0].Name = "只改后续"
	_, err = SaveGift(db, admin, id, in)
	require.NoError(t, err)
	replay, err := DrawGift(db, admin, id, nil)
	require.NoError(t, err)
	require.Equal(t, e.Result, replay.Result)
	for _, status := range []string{"draft", "admin_only"} {
		require.Error(t, SetGiftStatus(db, admin, id, status))
	}
	d, err = GiftDetails(db, id)
	require.NoError(t, err)
	require.Equal(t, 1, d.Stats.Prizes[0].Issued)
	require.Equal(t, 1, *d.Stats.Prizes[0].Remaining)
	winners, err = GiftWinners(db, id)
	require.NoError(t, err)
	require.Len(t, winners, 1)
	require.Equal(t, e.TicketNo, winners[0].TicketNo)
	require.Equal(t, u.Nickname, winners[0].Nickname)
}

func TestGiftPostgresConcurrentDraw(t *testing.T) {
	dsn := os.Getenv("TEST_DATABASE_DSN")
	if dsn == "" || os.Getenv("ALLOW_DESTRUCTIVE_INTEGRATION_TESTS") != "1" {
		if os.Getenv("REQUIRE_INTEGRATION_TESTS") == "1" {
			t.Fatal("需要隔离 PostgreSQL")
		}
		t.Skip("需设置 TEST_DATABASE_DSN 和 ALLOW_DESTRUCTIVE_INTEGRATION_TESTS=1")
	}
	for _, tc := range []struct {
		kind  string
		users int
	}{
		{"card", 12}, {"card_plus", 12}, {"bili", 12}, {"secret", 12}, {"exp", 1}, {"card", 1}, {"bili", 1},
	} {
		t.Run(fmt.Sprintf("%s-%d", tc.kind, tc.users), func(t *testing.T) {
			db := openIsolatedPostgres(t, dsn)
			require.NoError(t, db.AutoMigrate(&models.User{}, &models.AcademicIdentityBinding{}, &models.UserExperienceLedger{}, &models.CheckInMakeupCardGrant{}, &models.UserCheckInStat{}))
			admin, in := giftFixture(t, db, tc.kind)
			id, err := SaveGift(db, admin, 0, in)
			require.NoError(t, err)
			require.NoError(t, SetGiftStatus(db, admin, id, "published"))
			require.NoError(t, db.AutoMigrate(&models.GiftSkin{}, &models.GiftCampaign{}, &models.GiftPrize{}, &models.GiftEntry{}))
			ids := make([]uint, tc.users)
			for i := range ids {
				ids[i] = createCheckInTestUser(t, db, fmt.Sprint("gift-", i)).ID
			}
			var wg sync.WaitGroup
			start := make(chan struct{})
			results := make([]models.GiftEntry, 24)
			errs := make([]error, len(results))
			for i := range results {
				wg.Go(func() {
					<-start
					results[i], errs[i] = DrawGift(db, ids[i%len(ids)], id, nil)
				})
			}
			close(start)
			wg.Wait()
			seen := map[uint]models.GiftEntry{}
			winners := 0
			for i, e := range results {
				require.NoError(t, errs[i])
				require.Equal(t, ids[i%len(ids)], *e.UserID)
				if prior, ok := seen[*e.UserID]; ok {
					require.Equal(t, prior.ID, e.ID)
					require.Equal(t, prior.Result, e.Result)
					continue
				}
				seen[*e.UserID] = e
				if e.Kind == "exp" {
					require.Equal(t, 10, e.Result.Exp.Before.Exp)
					require.Equal(t, 110, e.Result.Exp.After.Exp)
					continue
				}
				require.Equal(t, tc.kind, e.Kind)
				if e.Kind == "card_plus" {
					require.Equal(t, "card", e.Result.Kind)
				}
				winners++
			}
			expect := min(2, tc.users)
			if tc.kind == "exp" {
				expect = 0
			}
			require.Equal(t, expect, winners)
			detail, err := GiftDetails(db, id)
			require.NoError(t, err)
			require.Equal(t, tc.users, detail.Stats.Drawn)
			for _, p := range detail.Stats.Prizes {
				if p.Kind == tc.kind && p.Kind != "exp" {
					require.Equal(t, expect, p.Issued)
					require.Equal(t, 2-expect, *p.Remaining)
				}
			}
			var grants, exp, ledger int
			require.NoError(t, db.Model(&models.CheckInMakeupCardGrant{}).Select("coalesce(sum(remaining),0)").Scan(&grants).Error)
			if tc.kind == "card" || tc.kind == "card_plus" {
				require.Equal(t, winners*2, grants)
			} else {
				require.Zero(t, grants)
			}
			require.NoError(t, db.Model(&models.User{}).Where("id IN ?", ids).Select("sum(exp-10)").Scan(&exp).Error)
			require.Equal(t, 100*(tc.users-winners), exp)
			require.NoError(t, db.Table("user_experience_ledgers AS l").Joins("JOIN gift_entries e ON e.id = l.source_id AND e.user_id = l.user_id").Where("l.source_type = 'gift' AND e.kind = 'exp'").Select("coalesce(sum(delta),0)").Scan(&ledger).Error)
			require.Equal(t, exp, ledger)
		})
	}
}

func TestGiftSkinArchive(t *testing.T) {
	frames := map[string][][][]int{}
	for k, n := range map[string]int{"r": 20, "l": 13} {
		for range n {
			frames[k] = append(frames[k], [][]int{{0, 0, 8, 8, 0, 0}})
		}
	}
	frameJSON, err := json.Marshal(frames)
	require.NoError(t, err)
	for _, tc := range []struct {
		name, file string
		data       []byte
		want       string
	}{
		{"有效", "closed.webp", encodeSolidVP8LWebP(1024, 1390, color.NRGBA{}), ""},
		{"目录", "a/closed.webp", nil, "文件名"},
		{"重复", "bare.webp", encodeSolidVP8LWebP(960, 528, color.NRGBA{}), "重复"},
		{"错误尺寸", "closed.webp", encodeSolidVP8LWebP(1, 1, color.NRGBA{}), "1024"},
		{"损坏", "closed.webp", []byte("RIFF"), "WebP"},
		{"错误帧表", "frames.json", []byte("{}"), "帧数"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var b bytes.Buffer
			zw := zip.NewWriter(&b)
			add := func(name string, data []byte) {
				w, err := zw.Create(name)
				require.NoError(t, err)
				_, err = w.Write(data)
				require.NoError(t, err)
			}
			add(tc.file, tc.data)
			if tc.file != "frames.json" {
				add("frames.json", frameJSON)
			}
			for name, s := range giftSkinSizes {
				if name != "closed.webp" || tc.file == "frames.json" {
					add(name, encodeSolidVP8LWebP(s.X, s.Y, color.NRGBA{}))
				}
			}
			require.NoError(t, zw.Close())
			_, err := readGiftSkin(bytes.NewReader(b.Bytes()), int64(b.Len()))
			if tc.want == "" {
				require.NoError(t, err)
			} else {
				require.ErrorContains(t, err, tc.want)
			}
		})
	}
}
