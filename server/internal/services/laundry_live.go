package services

import (
	"errors"
	"fmt"

	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"shenliyuan/internal/models"
	"shenliyuan/utils"
)

var ErrShareConflict = errors.New("该机器已有共享进度，请刷新")

const observationLife = 2 * time.Minute

type LaundrySnapshot struct {
	Estimates            map[string]time.Time       `json:"estimates"`
	Own                  []models.WasherShare       `json:"own"`
	Subscription         *models.WasherSubscription `json:"subscription"`
	Observations         []models.WasherObservation `json:"observations"`
	SubscriptionsEnabled bool                       `json:"subscriptions_enabled"`
}

func LaundryLive(db *gorm.DB, user uint) (LaundrySnapshot, error) {
	now := time.Now().UTC()
	s := LaundrySnapshot{Estimates: map[string]time.Time{}, SubscriptionsEnabled: true}
	if err := db.Table("washer_observations AS o").Select("o.*").Joins("JOIN shared_washers w ON w.code=o.code JOIN dorm_bindings b ON b.building_id=w.building_id JOIN dorm_buildings d ON d.id=w.building_id").Where("b.user_id=? AND d.active=? AND o.observed_at>?", user, true, now.Add(-observationLife)).Scan(&s.Observations).Error; err != nil {
		return s, err
	}
	var rows []models.WasherShare
	err := db.Table("washer_shares AS s").Select("s.code, s.ends_at").
		Joins("JOIN shared_washers w ON w.code = s.code JOIN dorm_bindings b ON b.building_id = w.building_id JOIN dorm_buildings d ON d.id = w.building_id").
		Where("b.user_id = ? AND d.active = ? AND s.ends_at > ?", user, true, now).Scan(&rows).Error
	if err != nil {
		return s, err
	}
	for _, r := range rows {
		s.Estimates[r.Code] = r.EndsAt
	}
	if err = db.Where("user_id = ? AND ends_at > ?", user, now).Find(&s.Own).Error; err != nil {
		return s, err
	}
	var sub models.WasherSubscription
	err = db.Where("user_id = ? AND expires_at > ?", user, now).Find(&sub).Error
	if sub.ID != 0 {
		s.Subscription = &sub
	}
	return s, err
}

func ShareWash(db *gorm.DB, row *models.WasherShare) error {
	row.EndsAt = row.EndsAt.UTC()
	return db.Transaction(func(tx *gorm.DB) error {
		var w models.SharedWasher
		if err := tx.Where("code = ?", row.Code).Take(&w).Error; err != nil {
			return err
		}
		if _, err := laundryTarget(tx, row.UserID, w.BuildingID); err != nil {
			return err
		}
		if row.ID == 0 {
			var binding models.DormBinding
			if err := tx.Where("user_id = ? AND building_id = ?", row.UserID, w.BuildingID).Take(&binding).Error; err != nil {
				return err
			}
		}
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("code = ? AND building_id = ?", row.Code, w.BuildingID).Take(&w).Error; err != nil {
			return err
		}
		now := time.Now().UTC()
		if row.ID != 0 {
			res := tx.Model(row).Where("user_id = ? AND code = ? AND ends_at > ?", row.UserID, row.Code, now).Update("ends_at", row.EndsAt)
			if res.Error == nil && res.RowsAffected == 0 {
				return gorm.ErrRecordNotFound
			}
			return res.Error
		}
		if err := tx.Where("code = ? AND ends_at <= ?", row.Code, now).Delete(&models.WasherShare{}).Error; err != nil {
			return err
		}
		res := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(row)
		if res.Error == nil && res.RowsAffected == 0 {
			return ErrShareConflict
		}
		return res.Error
	})
}

func machines(db *gorm.DB, s models.WasherSubscription) *gorm.DB {
	q := db.Model(&models.SharedWasher{}).Where("building_id = ?", s.BuildingID)
	if s.Code != "" {
		q = q.Where("code = ?", s.Code)
	}
	if s.Floor != 0 {
		q = q.Where("floor = ?", s.Floor)
	}
	return q
}

func SubscribeLaundry(db *gorm.DB, s *models.WasherSubscription) error {
	s.CreatedAt = time.Now().UTC()
	s.ExpiresAt = s.ExpiresAt.UTC()
	return db.Transaction(func(tx *gorm.DB) error {
		if _, err := laundryTarget(tx, s.UserID, s.BuildingID); err != nil {
			return err
		}
		var binding models.DormBinding
		if err := tx.Where("user_id=? AND building_id=?", s.UserID, s.BuildingID).Take(&binding).Error; err != nil {
			return err
		}
		var machine models.SharedWasher
		if err := machines(tx, *s).Take(&machine).Error; err != nil {
			return err
		}
		if err := tx.Where("user_id = ?", s.UserID).Delete(&models.WasherSubscription{}).Error; err != nil {
			return err
		}
		return tx.Create(s).Error
	})
}

// 手机报告仅用于展示和提醒，不能修改订单或其他用户的共享进度。
func ReportLaundry(db *gorm.DB, user uint, rows []models.WasherObservation) error {
	return db.Transaction(func(tx *gorm.DB) error {
		var binding models.DormBinding
		if err := tx.Where("user_id = ?", user).Take(&binding).Error; err != nil {
			return err
		}
		if _, err := laundryTarget(tx, user, binding.BuildingID); err != nil {
			return err
		}
		codes := make([]string, len(rows))
		for i, r := range rows {
			codes[i] = r.Code
		}
		var machines []models.SharedWasher
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("building_id=? AND code IN ?", binding.BuildingID, codes).Order("code").Find(&machines).Error; err != nil {
			return err
		}
		if len(machines) != len(rows) {
			return gorm.ErrRecordNotFound
		}
		return tx.Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "code"}}, DoUpdates: clause.AssignmentColumns([]string{"observed_at", "free"}), Where: clause.Where{Exprs: []clause.Expression{clause.Expr{SQL: "washer_observations.observed_at < excluded.observed_at"}}}}).Create(&rows).Error
	})
}

func PollLaundry(db *gorm.DB, key, secret string) error {
	return pollLaundry(db, func(user uint, content string) {
		if key == "" || secret == "" {
			return
		}
		var devices []models.PushDevice
		if db.Table("push_devices p").Select("p.*").Joins("JOIN users u ON u.id = p.user_id").Where("p.user_id = ? AND p.enabled = ? AND p.registration_id <> '' AND u.push_data_processing_enabled = ?", user, true, true).Scan(&devices).Error != nil {
			return
		}
		client := utils.NewJPushClient(key, secret)
		for _, d := range devices {
			_ = client.SendRegistrationNotification(d.RegistrationID, d.Platform, "洗衣机空闲提醒", content, map[string]interface{}{"type": "laundry", "user_id": user})
		}
	})
}

func pollLaundry(db *gorm.DB, notify func(uint, string)) error {
	now := time.Now().UTC()
	if err := db.Where("ends_at <= ?", now).Delete(&models.WasherShare{}).Error; err != nil {
		return err
	}
	if err := db.Where("expires_at <= ?", now).Delete(&models.WasherSubscription{}).Error; err != nil {
		return err
	}
	if err := db.Where("observed_at <= ?", now.Add(-observationLife)).Delete(&models.WasherObservation{}).Error; err != nil {
		return err
	}
	var subs []models.WasherSubscription
	if err := db.Table("washer_subscriptions AS s").Select("s.*").Joins("JOIN dorm_bindings b ON b.user_id=s.user_id AND b.building_id=s.building_id JOIN dorm_buildings d ON d.id = s.building_id AND d.active = ?", true).Where("s.expires_at > ?", now).Find(&subs).Error; err != nil {
		return err
	}

	for _, sub := range subs {
		var list []models.SharedWasher
		if err := machines(db, sub).Where("code IN (?)", db.Model(&models.WasherObservation{}).Select("code").Where("free = ? AND observed_at > ?", true, sub.CreatedAt)).Order("floor,position").Find(&list).Error; err != nil {
			return err
		}
		for _, w := range list {
			if err := db.Statement.Context.Err(); err != nil {
				return err
			}
			var content string
			err := db.Transaction(func(tx *gorm.DB) error {
				var user models.User
				if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id = ? AND account_status = ?", sub.UserID, "active").Take(&user).Error; err != nil {
					return err
				}
				state, err := models.LegalConsentStateForUser(tx, user)
				if err != nil || state != models.LegalConsentStateActive {
					return err
				}
				var d models.DormBuilding
				if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id = ? AND active = ?", w.BuildingID, true).Take(&d).Error; err != nil {
					return err
				}
				var current models.SharedWasher
				if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("code = ? AND building_id = ? AND floor = ? AND position = ?", w.Code, w.BuildingID, w.Floor, w.Position).Take(&current).Error; err != nil {
					return err
				}
				var observation models.WasherObservation
				if err := tx.Where("code=? AND free=? AND observed_at>? AND observed_at>?", w.Code, true, sub.CreatedAt, time.Now().UTC().Add(-observationLife)).Take(&observation).Error; err != nil {
					return err
				}
				del := tx.Where("id = ? AND expires_at > ?", sub.ID, time.Now().UTC()).Delete(&models.WasherSubscription{})
				if del.Error != nil || del.RowsAffected == 0 {
					return del.Error
				}
				content = fmt.Sprintf("%s %d 层第 %d 台有同学反馈空闲，请刷新核对。", d.Name, w.Floor, w.Position)
				return tx.Create(&models.Notification{UserID: sub.UserID, Type: "laundry", Content: content}).Error
			})
			if errors.Is(err, gorm.ErrRecordNotFound) {
				continue
			}
			if err != nil {
				return err
			}
			if content != "" {
				notify(sub.UserID, content)
			}
			break
		}
	}
	return nil
}
