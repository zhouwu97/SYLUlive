package models

import (
	"time"

	"gorm.io/gorm"
)

type CampusCat struct {
	ID        uint   `gorm:"primaryKey"`
	Name      string `gorm:"not null;size:60"`
	Aliases   string `gorm:"size:120;default:''"`
	Coat      string `gorm:"size:40;default:''"`
	Area      string `gorm:"size:80;default:''"`
	Neutered  string `gorm:"size:16;default:'unknown'"`
	Summary   string `gorm:"size:300;default:''"`
	UpdatedAt time.Time
}

// 再次合并时将旧编号一并改指最终目标，待审快照无需改写。
type CampusCatMerge struct {
	SourceID uint      `gorm:"primaryKey;autoIncrement:false"`
	TargetID uint      `gorm:"not null;index"`
	Target   CampusCat `gorm:"foreignKey:TargetID"`
}

// CampusCatProfileSuggestion 记录普通用户提交的猫咪命名与特征补充建议，经管理员审核后合并进档案。
type CampusCatProfileSuggestion struct {
	ID               uint      `gorm:"primaryKey"`
	CatID            uint      `gorm:"not null;index"`
	Cat              CampusCat `gorm:"foreignKey:CatID;constraint:OnDelete:CASCADE"`
	OwnerID          uint      `gorm:"not null;index"`
	Owner            User      `gorm:"foreignKey:OwnerID;constraint:OnDelete:CASCADE"`
	ProposedName     string    `gorm:"size:40;default:''"`
	ProposedAliases  string    `gorm:"size:120;default:''"`
	ProposedCoat     string    `gorm:"size:40;default:''"`
	ProposedArea     string    `gorm:"size:80;default:''"`
	ProposedNeutered string    `gorm:"size:16;default:''"`
	ProposedSummary  string    `gorm:"size:300;default:''"`
	Note             string    `gorm:"size:200;default:''"`
	Status           string    `gorm:"not null;size:12;index"`
	ReviewReason     string    `gorm:"size:300;default:''"`
	ReviewedBy       *uint
	ReviewedAt       *time.Time
	CreatedAt        time.Time
}

// CampusCatSighting 按识别区域去重，同一张照片只允许一个区域归到同一档案。
type CampusCatSighting struct {
	ID             uint   `gorm:"primaryKey"`
	OwnerID        uint   `gorm:"not null;uniqueIndex:uq_campus_cat_region,priority:1;uniqueIndex:uq_campus_cat_identity,priority:1"`
	Owner          User   `gorm:"foreignKey:OwnerID;constraint:OnDelete:CASCADE"`
	Recognition    string `gorm:"not null;size:37;uniqueIndex:uq_campus_cat_region,priority:2;uniqueIndex:uq_campus_cat_identity,priority:2"`
	Region         int    `gorm:"not null;uniqueIndex:uq_campus_cat_region,priority:3"`
	CatID          *uint  `gorm:"index;uniqueIndex:uq_campus_cat_identity,priority:3"`
	Cat            *CampusCat
	Status         string     `gorm:"not null;size:12;index:idx_campus_cat_ballot_due,priority:1"`
	ExpiresAt      *time.Time `gorm:"index:idx_campus_cat_ballot_due,priority:2"`
	Observation    string     `gorm:"size:120;default:''"`
	CampusVerified bool       `gorm:"not null;default:false"`
	LatitudeE3     *int
	LongitudeE3    *int
	ObservedAt     *time.Time
	CreatedAt      time.Time
	Crop           []byte
	Thumb          []byte
	ReviewData     []byte
	ReviewReason   string `gorm:"size:300"`
}

type CampusCatOption struct {
	ID         uint              `gorm:"primaryKey"`
	SightingID uint              `gorm:"not null;index"`
	Sighting   CampusCatSighting `gorm:"foreignKey:SightingID;constraint:OnDelete:CASCADE"`
	CatID      *uint             `gorm:"index"`
	Cat        *CampusCat
	Score      float64 `gorm:"not null"`
}

type CampusCatVote struct {
	SightingID uint              `gorm:"primaryKey;autoIncrement:false"`
	Sighting   CampusCatSighting `gorm:"foreignKey:SightingID;constraint:OnDelete:CASCADE"`
	UserID     uint              `gorm:"primaryKey;autoIncrement:false;index"`
	User       User              `gorm:"foreignKey:UserID;constraint:OnDelete:CASCADE"`
	OptionID   uint              `gorm:"not null;index"`
	Option     CampusCatOption   `gorm:"foreignKey:OptionID;constraint:OnDelete:CASCADE"`
}

// DeleteCampusCatData 随账号注销移除本人投票、投稿及资料建议，外键同时清理相关投票选项。
func DeleteCampusCatData(tx *gorm.DB, userID uint) error {
	if tx.Migrator().HasTable(&CampusCatProfileSuggestion{}) {
		if err := tx.Where("owner_id = ?", userID).Delete(&CampusCatProfileSuggestion{}).Error; err != nil {
			return err
		}
	}
	if !tx.Migrator().HasTable(&CampusCatSighting{}) {
		return nil
	}
	if err := tx.Where("user_id = ?", userID).Delete(&CampusCatVote{}).Error; err != nil {
		return err
	}
	return tx.Where("owner_id = ?", userID).Delete(&CampusCatSighting{}).Error
}
