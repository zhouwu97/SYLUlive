package canteen

import (
	"math"
	"time"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"

	"gorm.io/gorm"
)

type DetailStats struct {
	Count      int
	Visits     int
	Average    float64
	Dimensions map[string]float64
}

// 店铺分数使用全部有效摘要。即使首屏只展示几条，也不能用当页评分代替整店样本。
// 与 services.ComputeCanteenAggregate 一致，旧评分只计入综合分。
func ReviewStats(db *gorm.DB, cid uint, now time.Time) (DetailStats, error) {
	samples := db.Table("canteen_ratings AS r").
		Joins("LEFT JOIN users u ON u.id = r.user_id").
		Where("r.canteen_id = ? AND (r.status = ? OR r.status IS NULL OR r.status = '')", cid, models.ReviewEventStatusActive)
	at := "r.created_at"
	if db.Migrator().HasTable(&models.CanteenReviewEvent{}) {
		samples = samples.Joins("LEFT JOIN canteen_review_events e ON e.id = r.latest_review_event_id")
		at = "COALESCE(e.created_at, r.created_at)"
	}
	days := "julianday(?) - julianday(" + at + ")"
	if db.Dialector.Name() == "postgres" {
		days = "EXTRACT(EPOCH FROM (CAST(? AS timestamptz) - " + at + ")) / 86400.0"
	}
	samples = samples.Select(`r.star, r.effective_score, r.taste_score, r.value_score, r.queue_score, r.hygiene_score, r.service_score,
 r.effective_score > 0 AND r.score_version >= 2 AS has_dimensions,
 CASE WHEN r.review_event_count > 0 THEN r.review_event_count ELSE 1 END AS visits,
 CASE WHEN u.credit_score < 0 THEN 0.5 WHEN u.credit_score BETWEEN 0 AND 100 THEN 0.5 + u.credit_score / 200.0 ELSE 1.0 END AS credit,
 `+days+` AS age_days`, now)
	weighted := db.Table("(?) AS samples", samples).Select(`*, credit *
 CASE WHEN age_days <= 0 OR age_days IS NULL THEN 1.0
 WHEN POWER(0.5, age_days / ?) < ? THEN ?
 ELSE POWER(0.5, age_days / ?) END AS weight`, services.ReviewDecayHalfLifeDays, services.ReviewDecayMinWeight, services.ReviewDecayMinWeight, services.ReviewDecayHalfLifeDays)
	var row struct {
		Count, Visits                         int
		Overall, Weight, DimensionWeight      float64
		Taste, Value, Queue, Hygiene, Service float64
	}
	err := db.Table("(?) AS weighted", weighted).Select(`COUNT(*) AS count, SUM(visits) AS visits, SUM(weight) AS weight,
 SUM(weight * CASE WHEN has_dimensions THEN effective_score ELSE star END) AS overall,
 SUM(weight) FILTER (WHERE has_dimensions) AS dimension_weight,
 SUM(weight * taste_score) FILTER (WHERE has_dimensions) AS taste,
 SUM(weight * value_score) FILTER (WHERE has_dimensions) AS value,
 SUM(weight * queue_score) FILTER (WHERE has_dimensions) AS queue,
 SUM(weight * hygiene_score) FILTER (WHERE has_dimensions) AS hygiene,
 SUM(weight * service_score) FILTER (WHERE has_dimensions) AS service`).Scan(&row).Error
	if err != nil || row.Count == 0 {
		return DetailStats{}, err
	}
	average := func(total, weight float64) float64 {
		if weight == 0 {
			return 0
		}
		return math.Round(total/weight*10000) / 10000
	}
	return DetailStats{Count: row.Count, Visits: row.Visits, Average: average(row.Overall, row.Weight),
		Dimensions: map[string]float64{
			"taste": average(row.Taste, row.DimensionWeight), "value": average(row.Value, row.DimensionWeight),
			"queue": average(row.Queue, row.DimensionWeight), "hygiene": average(row.Hygiene, row.DimensionWeight),
			"service": average(row.Service, row.DimensionWeight),
		}}, nil
}
