package models

import (
	"fmt"
	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

type DormBuilding struct {
	ID     uint   `gorm:"primaryKey" json:"id"`
	Name   string `gorm:"size:32;uniqueIndex;not null" json:"name"`
	Active bool   `gorm:"not null" json:"active"`
	Seed   *uint  `gorm:"uniqueIndex" json:"-"`
}

// 楼栋偏好不挂在 User 上，避免进入公开资料或关联用户序列化。
type DormBinding struct {
	UserID     uint `gorm:"primaryKey;autoIncrement:false" json:"-"`
	BuildingID uint `gorm:"not null" json:"building_id"`
}

type SharedWasher struct {
	Code        string `gorm:"primaryKey;size:18" json:"code" binding:"required,len=18,number"`
	BuildingID  uint   `gorm:"uniqueIndex:idx_washer_place;not null" json:"building_id" binding:"required"`
	Floor       int    `gorm:"uniqueIndex:idx_washer_place;not null" json:"floor" binding:"min=1,max=99"`
	Position    int    `gorm:"uniqueIndex:idx_washer_place;not null" json:"position" binding:"min=1,max=99"`
	RegistrarID *uint  `gorm:"index" json:"-"`
}

// 待审申请与已上线的机器分表，所有共享读取只访问 SharedWasher。
type WasherRegistration struct {
	ID          uint      `gorm:"primaryKey" json:"id"`
	Code        string    `gorm:"size:18;uniqueIndex;not null" json:"code"`
	BuildingID  uint      `gorm:"uniqueIndex:idx_registration_place;not null" json:"building_id"`
	Floor       int       `gorm:"uniqueIndex:idx_registration_place;not null" json:"floor"`
	Position    int       `gorm:"uniqueIndex:idx_registration_place;not null" json:"position"`
	RegistrarID uint      `gorm:"index;not null" json:"-"`
	CreatedAt   time.Time `json:"created_at"`
}

type WasherCorrection struct {
	Code       string `gorm:"primaryKey;size:18" json:"-"`
	UserID     uint   `gorm:"primaryKey;autoIncrement:false;index" json:"-"`
	BuildingID uint
	Floor      int
	Position   int
}

type WasherShare struct {
	UpdatedAt int64     `gorm:"autoUpdateTime:nano" json:"-"`
	ID        uint      `gorm:"primaryKey" json:"id"`
	UserID    uint      `gorm:"index;not null" json:"-"`
	Code      string    `gorm:"size:18;uniqueIndex;not null" json:"code"`
	EndsAt    time.Time `gorm:"index;not null" json:"ends_at"`
}

type WasherObservation struct {
	Code       string    `gorm:"primaryKey;size:18" json:"code"`
	Free       bool      `json:"free"`
	ObservedAt time.Time `gorm:"index;not null" json:"observed_at"`
}
type WasherSubscription struct {
	CreatedAt  time.Time `json:"-"`
	ID         uint      `gorm:"primaryKey" json:"id"`
	UserID     uint      `gorm:"uniqueIndex;not null" json:"-"`
	BuildingID uint      `gorm:"index;not null" json:"building_id"`
	Floor      int       `json:"floor"`
	Code       string    `gorm:"size:18" json:"code"`
	ExpiresAt  time.Time `gorm:"index;not null" json:"expires_at"`
}

// 新平台设备单独成表。U净 仍只在 shared_washers，没有双写。
type DormDevice struct {
	ID          uint      `gorm:"primaryKey" json:"id"`
	Brand       string    `gorm:"size:16;uniqueIndex:idx_dorm_brand_code;not null" json:"brand"`
	Code        string    `gorm:"size:32;uniqueIndex:idx_dorm_brand_code;not null" json:"code"`
	Device      string    `gorm:"size:16;uniqueIndex:idx_dorm_place;not null" json:"device"`
	BuildingID  uint      `gorm:"uniqueIndex:idx_dorm_place;not null" json:"building_id"`
	Floor       int       `gorm:"uniqueIndex:idx_dorm_place;not null" json:"floor"`
	Position    int       `gorm:"uniqueIndex:idx_dorm_place;not null" json:"position"`
	Approved    bool      `gorm:"not null" json:"-"`
	RegistrarID *uint     `gorm:"index" json:"-"`
	CreatedAt   time.Time `json:"created_at"`
}

func ClearLaundryLive(tx *gorm.DB, id uint) error {
	if !tx.Migrator().HasTable(&WasherShare{}) {
		return nil
	}
	if err := tx.Where("user_id = ?", id).Delete(&WasherShare{}).Error; err != nil {
		return err
	}
	return tx.Where("user_id = ?", id).Delete(&WasherSubscription{}).Error
}

const InitialDormBuildings = 17

func MigrateLaundry(db *gorm.DB) error {
	if err := db.AutoMigrate(&DormBuilding{}, &DormBinding{}, &SharedWasher{}, &WasherRegistration{}, &WasherCorrection{}, &WasherShare{}, &WasherSubscription{}, &WasherObservation{}, &DormDevice{}); err != nil {
		return err
	}
	// 迁移按稳定种子标识补缺，管理员改名或停用后重启不覆盖。
	var seeds []DormBuilding
	for i := uint(1); i <= InitialDormBuildings; i++ {
		seeds = append(seeds, DormBuilding{Name: fmt.Sprintf("%d 号楼", i), Active: true, Seed: &i})
	}
	return db.Clauses(clause.OnConflict{DoNothing: true}).Create(&seeds).Error
}

func DeleteLaundryAccountData(tx *gorm.DB, id uint) error {
	if err := ClearLaundryLive(tx, id); err != nil {
		return err
	}
	if !tx.Migrator().HasTable(&DormBinding{}) {
		return nil
	}
	if err := tx.Where("user_id = ?", id).Delete(&DormBinding{}).Error; err != nil {
		return err
	}
	if err := tx.Where("user_id = ?", id).Delete(&WasherCorrection{}).Error; err != nil {
		return err
	}
	if err := tx.Where("registrar_id = ?", id).Delete(&WasherRegistration{}).Error; err != nil {
		return err
	}
	if err := tx.Model(&SharedWasher{}).Where("registrar_id = ?", id).Update("registrar_id", nil).Error; err != nil {
		return err
	}
	if !tx.Migrator().HasTable(&DormDevice{}) {
		return nil
	}
	if err := tx.Where("registrar_id = ? AND approved = ?", id, false).Delete(&DormDevice{}).Error; err != nil {
		return err
	}
	return tx.Model(&DormDevice{}).Where("registrar_id = ?", id).Update("registrar_id", nil).Error
}
