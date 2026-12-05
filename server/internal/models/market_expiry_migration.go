package models

import (
	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// EnsureMarketExpiry 给旧发布补齐有效期，已超期的记录保留一次七天确认窗口。
func EnsureMarketExpiry(db *gorm.DB) error {
	if err := db.AutoMigrate(&AppSchemaMigration{}); err != nil {
		return err
	}
	return db.Transaction(func(tx *gorm.DB) error {
		now := time.Now().UTC()
		result := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&AppSchemaMigration{
			Version: "20261205_01_market_expiry", AppliedAt: now,
		})
		if result.Error != nil || result.RowsAffected == 0 {
			return result.Error
		}
		for _, kind := range []string{"sell", "marketplace_sell", "buy", "marketplace_buy", "lost", "found", "proxy"} {
			lifetime := time.Duration(MarketListingHours(kind)) * time.Hour
			base := tx.Model(&Post{}).Where("board_id = ? AND post_type = ? AND status = ? AND market_expires_at IS NULL", BoardMarket, kind, PostStatusNormal)
			// 用数据库表达式按各帖原发布时间回填，避免逐条读写。
			created, bound := "created_at", "?"
			expiry := gorm.Expr("created_at + (? * interval '1 hour')", MarketListingHours(kind))
			if tx.Dialector.Name() == "sqlite" {
				created, bound = "julianday(created_at)", "julianday(?)"
				expiry = gorm.Expr("strftime('%Y-%m-%d %H:%M:%f+00:00', created_at, '+' || ? || ' hours')", MarketListingHours(kind))
			}
			if err := base.Session(&gorm.Session{}).Where(created+" <= "+bound, now.Add(-lifetime)).
				UpdateColumn("market_expires_at", now.Add(7*24*time.Hour)).Error; err != nil {
				return err
			}
			if err := base.Where(created+" > "+bound, now.Add(-lifetime)).
				UpdateColumn("market_expires_at", expiry).Error; err != nil {
				return err
			}
		}
		return nil
	})
}
