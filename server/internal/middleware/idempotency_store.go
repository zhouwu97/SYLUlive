package middleware

import (
	"context"
	"errors"
	"log"
	"strings"
	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
)

// 查询和占位沿用同一主体、键、方法与路径，和数据库唯一约束一致。
func matchingIdempotency(db *gorm.DB, scope string, pending *models.IdempotencyRecord) *gorm.DB {
	return db.Model(&models.IdempotencyRecord{}).Where(
		"scope = ? AND idempotency_key = ? AND method = ? AND path = ?",
		scope, pending.Key, pending.Method, pending.Path)
}

// 与反馈入口同一 IP 每小时十次、幂等记录保留一天的预算一致。
const anonymousSourceLimit = 24 * 10

var errIdempotencyQuota = errors.New("idempotency scope limit")

// PostgreSQL 对登录账号分别计数，所有匿名来源共用一个总额。SQLite 由首条 INSERT 取得写锁。
// 冲突键直接进入查询路径，达到上限仍可重放；占位超额则随事务回滚。
func reserveIdempotency(db *gorm.DB, pending *models.IdempotencyRecord) (bool, error) {
	var created bool
	err := db.Transaction(func(tx *gorm.DB) error {
		bucket := pending.Scope
		anonymous := strings.HasPrefix(bucket, "credential:")
		if anonymous {
			bucket = "anonymous"
		}
		if tx.Dialector.Name() == "postgres" {
			if err := tx.Exec("SELECT pg_advisory_xact_lock(hashtext(?))", "idempotency:"+bucket).Error; err != nil {
				return err
			}
		}
		result := tx.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "scope"}, {Name: "idempotency_key"}, {Name: "method"}, {Name: "path"}},
			DoNothing: true,
		}).Create(pending)
		if result.Error != nil || result.RowsAffected == 0 {
			return result.Error
		}
		q := tx.Model(&models.IdempotencyRecord{}).Where("expires_at > ?", time.Now().UTC())
		var active int64
		if anonymous {
			var counts struct{ Total, Source int64 }
			if err := q.Where("scope LIKE ?", "credential:%").
				Select("COUNT(*) AS total, COUNT(CASE WHEN scope = ? THEN 1 END) AS source", pending.Scope).
				Scan(&counts).Error; err != nil {
				return err
			}
			if counts.Total > idempotencyMaxActiveRecordsPerScope {
				log.Printf("[IDEMPOTENCY_QUOTA] bucket=anonymous_global limit=%d", idempotencyMaxActiveRecordsPerScope)
				return errIdempotencyQuota
			}
			if counts.Source > anonymousSourceLimit {
				log.Printf("[IDEMPOTENCY_QUOTA] bucket=anonymous_source limit=%d", anonymousSourceLimit)
				return errIdempotencyQuota
			}
		} else if err := q.Where("scope = ?", pending.Scope).Count(&active).Error; err != nil {
			return err
		} else if active > idempotencyMaxActiveRecordsPerScope {
			return errIdempotencyQuota
		}
		created = true
		return nil
	})
	return created, err
}

// 首次业务提交后即使客户端断开仍须收尾，数据库无响应时也要释放连接。
func idempotencyFinalizer(parent context.Context, db *gorm.DB) (*gorm.DB, context.CancelFunc) {
	ctx, cancel := context.WithTimeout(context.WithoutCancel(parent), idempotencyFinalizeTimeout)
	// 每个终态都是一条带条件的写语句，不需要额外开启事务。
	return db.WithContext(ctx).Session(&gorm.Session{SkipDefaultTransaction: true}), cancel
}

func releaseIdempotency(db *gorm.DB, id uint) {
	if err := db.Where("id = ? AND state = ?", id, models.IdempotencyStateProcessing).Delete(&models.IdempotencyRecord{}).Error; err != nil {
		log.Printf("[IDEMPOTENCY_RELEASE_FAILED] record_id=%d err=%v", id, err)
	}
}

func markIdempotencyFailed(db *gorm.DB, id uint) {
	if err := db.Model(&models.IdempotencyRecord{}).Where("id = ? AND state = ?", id, models.IdempotencyStateProcessing).
		Update("state", models.IdempotencyStateFailed).Error; err != nil {
		log.Printf("[IDEMPOTENCY_FAILURE_STATE_STORE_FAILED] record_id=%d err=%v", id, err)
	}
}

func completeIdempotency(db *gorm.DB, id uint, status int, contentType string, body []byte, omitted bool) {
	updates := map[string]any{
		"state":                 models.IdempotencyStateCompleted,
		"response_code":         status,
		"content_type":          contentType,
		"response_body":         body,
		"response_body_omitted": omitted,
	}
	result := db.Model(&models.IdempotencyRecord{}).
		Where("id = ? AND state = ?", id, models.IdempotencyStateProcessing).
		Updates(updates)
	if result.Error != nil {
		// 首个请求仍然返回业务响应，但日志会提示运维：后续重试无法重放。
		log.Printf("[IDEMPOTENCY_RESPONSE_STORE_FAILED] record_id=%d err=%v", id, result.Error)
	} else if result.RowsAffected != 1 {
		// 清理任务或故障恢复已经接管了这条记录时，不能让迟到的业务响应
		// 把 failed 状态改回 completed，避免状态机倒退。
		log.Printf("[IDEMPOTENCY_RESPONSE_STATE_CHANGED] record_id=%d rows=%d", id, result.RowsAffected)
	}
}
