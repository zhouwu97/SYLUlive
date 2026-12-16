package handlers

import (
	"context"
	"log"
	"strings"
	"time"
	"unicode/utf8"

	"shenliyuan/internal/campuscats"
	"shenliyuan/internal/models"

	"gorm.io/gorm"
)

type lostFoundDetailsError struct{ message string }

func (err *lostFoundDetailsError) Error() string { return err.message }

func setLostFoundDetails(post *models.Post, when, place, area string, now time.Time) error {
	if post.BoardID != models.BoardMarket || (post.PostType != "lost" && post.PostType != "found") {
		return nil
	}
	place = strings.TrimSpace(place)
	// 旧客户端没有结构化字段，原有纯文字发布仍可读取和编辑。
	if when == "" && place == "" && area == "" {
		return nil
	}
	eventAt, err := time.Parse(time.RFC3339, when)
	if err != nil || eventAt.Year() < 2000 || eventAt.After(now.Add(time.Minute)) {
		return &lostFoundDetailsError{"请选择有效的事发时间，时间不能晚于现在"}
	}
	if place == "" || utf8.RuneCountInString(place) > 80 {
		return &lostFoundDetailsError{"请填写 1 至 80 字的校内地点"}
	}
	if area != "" && !campuscats.HasCampusArea(area) {
		return &lostFoundDetailsError{"请选择地图上标出的校内片区"}
	}
	eventAt = eventAt.UTC()
	post.LostFoundAt = &eventAt
	post.LostFoundPlace = place
	post.LostFoundArea = area
	return nil
}

// StartMarketExpiryReminders 启动集市到期提醒循环，返回可在停机时等待退出的通道。
func StartMarketExpiryReminders(ctx context.Context, db *gorm.DB) <-chan struct{} {
	done := make(chan struct{})
	go func() {
		defer close(done)
		RunMarketExpiryReminders(ctx, db)
	}()
	return done
}

func RunMarketExpiryReminders(ctx context.Context, db *gorm.DB) {
	ticker := time.NewTicker(15 * time.Minute)
	defer ticker.Stop()
	for {
		if err := notifyMarketExpiry(db.WithContext(ctx), time.Now()); err != nil && ctx.Err() == nil {
			log.Printf("集市到期提醒写入失败: %v", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

func notifyMarketExpiry(db *gorm.DB, now time.Time) error {
	// 同一帖、同一截止时刻只生成一次通知。数据库唯一约束处理多实例并发。
	deadlineKey := "EXTRACT(EPOCH FROM market_expires_at)"
	bounds := "market_expires_at > ? AND market_expires_at <= ?"
	if db.Dialector.Name() == "sqlite" {
		deadlineKey = "julianday(market_expires_at)"
		bounds = "julianday(market_expires_at) > julianday(?) AND julianday(market_expires_at) <= julianday(?)"
	}
	return db.Exec(`
		INSERT INTO notifications (user_id, type, content, post_id, dedup_key, is_read, created_at)
		SELECT posts.author_id, ?, ?, posts.id, 'market-expiry:' || posts.id || ':' || CAST(`+deadlineKey+` AS TEXT), false, ?
		FROM posts JOIN users ON users.id = posts.author_id
		WHERE posts.board_id = ? AND posts.status = ? AND users.account_status = 'active' AND `+bounds+`
		ON CONFLICT DO NOTHING
	`, models.NotificationTypeMarketExpiry, "你的集市发布即将到期。", now.UTC(),
		models.BoardMarket, models.PostStatusNormal, now.UTC(), now.Add(72*time.Hour).UTC()).Error
}
