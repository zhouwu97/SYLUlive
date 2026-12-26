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

const InitialDormBuildings = 17

func MigrateLaundry(db *gorm.DB) error {
	if err := db.AutoMigrate(&DormBuilding{}, &DormBinding{}, &SharedWasher{}, &WasherRegistration{}, &WasherCorrection{}); err != nil {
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
	return tx.Model(&SharedWasher{}).Where("registrar_id = ?", id).Update("registrar_id", nil).Error
}
