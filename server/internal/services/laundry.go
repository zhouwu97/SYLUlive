package services

import (
	"errors"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"shenliyuan/internal/models"
)

var (
	ErrBuildingInactive = errors.New("该楼栋已停用，请重新选择")
	ErrWasherConflict   = errors.New("设备码或位置已有登记")
	ErrWasherPending    = errors.New("设备码或位置正在审核，请勿重复登记")
	ErrDormMoveDenied   = errors.New("只有登记人或管理员可以改位置")
)

type LaundryHome struct {
	Buildings  []models.DormBuilding `json:"buildings"`
	BuildingID *uint                 `json:"building_id"`
	Washers    []models.SharedWasher `json:"washers"`
}

func BuildingWashers(db *gorm.DB, id uint) ([]models.SharedWasher, error) {
	var items []models.SharedWasher
	err := db.Where("building_id = ?", id).Order("floor, position").Find(&items).Error
	return items, err
}

func LoadLaundry(db *gorm.DB, userID uint) (LaundryHome, error) {
	home := LaundryHome{Washers: []models.SharedWasher{}}
	var binding models.DormBinding
	if err := db.Where("user_id = ?", userID).Find(&binding).Error; err != nil {
		return home, err
	}
	if err := db.Order("id").Find(&home.Buildings).Error; err != nil {
		return home, err
	}
	if binding.BuildingID == 0 {
		return home, nil
	}
	home.BuildingID = &binding.BuildingID
	var err error
	home.Washers, err = BuildingWashers(db, binding.BuildingID)
	return home, err
}

// 与注销事务按同一顺序锁账号。目标楼行锁串行化该楼的占位与停用。
func laundryTarget(tx *gorm.DB, userID, buildingID uint) (models.User, error) {
	var user models.User
	lock := clause.Locking{Strength: "UPDATE"}
	if err := tx.Session(&gorm.Session{SkipHooks: true}).Select("id", "role").Clauses(lock).Where("id = ? AND account_status = ?", userID, "active").Take(&user).Error; err != nil {
		return user, err
	}
	var building models.DormBuilding
	err := tx.Clauses(lock).Where("id = ? AND active = ?", buildingID, true).Take(&building).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		err = ErrBuildingInactive
	}
	return user, err
}

func BindDorm(db *gorm.DB, userID, buildingID uint) error {
	if buildingID == 0 {
		return db.Where("user_id = ?", userID).Delete(&models.DormBinding{}).Error
	}
	return db.Transaction(func(tx *gorm.DB) error {
		if _, err := laundryTarget(tx, userID, buildingID); err != nil {
			return err
		}
		return tx.Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "user_id"}}, DoUpdates: clause.AssignmentColumns([]string{"building_id"})}).Create(&models.DormBinding{UserID: userID, BuildingID: buildingID}).Error
	})
}

type WasherResult struct {
	Washer  models.SharedWasher `json:"washer"`
	Pending bool                `json:"pending"`
}

func PlaceWasher(db *gorm.DB, userID uint, place models.SharedWasher, correct bool) (WasherResult, error) {
	var result WasherResult
	err := db.Transaction(func(tx *gorm.DB) error {
		user, err := laundryTarget(tx, userID, place.BuildingID)
		if err != nil {
			return err
		}
		if !correct {
			reg := models.WasherRegistration{Code: place.Code, BuildingID: place.BuildingID, Floor: place.Floor, Position: place.Position, RegistrarID: userID}
			insert := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&reg)
			if insert.Error != nil {
				return insert.Error
			}
			if insert.RowsAffected == 0 {
				return ErrWasherPending
			}
			// 先取得待审唯一键，再检查已发布记录，冲突时事务撤回申请。
			if err := tx.Where("code = ?", place.Code).Find(&result.Washer).Error; err != nil {
				return err
			}
			if result.Washer.Code != "" {
				return ErrWasherConflict
			}
		} else {
			if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("code = ?", place.Code).Take(&result.Washer).Error; err != nil {
				return err
			}
		}
		var occupied models.SharedWasher
		if err := tx.Where("building_id = ? AND floor = ? AND position = ?", place.BuildingID, place.Floor, place.Position).Find(&occupied).Error; err != nil {
			return err
		}
		if occupied.Code != "" && occupied.Code != place.Code {
			result.Washer = occupied
			return ErrWasherConflict
		}
		if taken, err := dormWasherTaken(tx, place.BuildingID, place.Floor, place.Position, 0); err != nil {
			return err
		} else if taken {
			return ErrWasherConflict
		}
		if !correct {
			result = WasherResult{Washer: place, Pending: true}
			return nil
		}
		owner := result.Washer.RegistrarID
		if !user.IsAdmin() && (owner == nil || *owner != userID) {
			if occupied.Code == place.Code {
				return tx.Where("code = ? AND user_id = ?", place.Code, userID).Delete(&models.WasherCorrection{}).Error
			}
			// 一人一票，改口覆盖原意见，生效只统计同一目标位置。
			vote := models.WasherCorrection{Code: place.Code, UserID: userID, BuildingID: place.BuildingID, Floor: place.Floor, Position: place.Position}
			if err := tx.Clauses(clause.OnConflict{UpdateAll: true}).Create(&vote).Error; err != nil {
				return err
			}
			var count int64
			if err := tx.Model(&models.WasherCorrection{}).Where("code = ? AND building_id = ? AND floor = ? AND position = ?", place.Code, place.BuildingID, place.Floor, place.Position).Count(&count).Error; err != nil {
				return err
			}
			if count < 2 {
				result.Pending = true
				return nil
			}
		}
		if err := tx.Model(&result.Washer).Select("building_id", "floor", "position").Updates(&place).Error; err != nil {
			return err
		}
		result.Washer = place
		if err := clearMachine(tx, place.Code); err != nil {
			return err
		}
		return tx.Where("code = ?", place.Code).Delete(&models.WasherCorrection{}).Error
	})
	return result, err
}

func ReviewWasher(db *gorm.DB, id uint, approve bool) error {
	return db.Transaction(func(tx *gorm.DB) error {
		var reg models.WasherRegistration
		if err := tx.First(&reg, id).Error; err != nil {
			return err
		}
		if approve {
			if _, err := laundryTarget(tx, reg.RegistrarID, reg.BuildingID); err != nil {
				return err
			}
		}
		// 按申请 ID 竞争审核权。若位置已被纠错占用，回滚后仍可驳回。
		del := tx.Delete(&reg)
		if del.Error != nil {
			return del.Error
		}
		if del.RowsAffected == 0 {
			return gorm.ErrRecordNotFound
		}
		if !approve {
			return nil
		}
		if taken, err := dormWasherTaken(tx, reg.BuildingID, reg.Floor, reg.Position, 0); err != nil {
			return err
		} else if taken {
			return ErrWasherConflict
		}
		w := models.SharedWasher{Code: reg.Code, BuildingID: reg.BuildingID, Floor: reg.Floor, Position: reg.Position, RegistrarID: &reg.RegistrarID}
		insert := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&w)
		if insert.Error == nil && insert.RowsAffected == 0 {
			return ErrWasherConflict
		}
		return insert.Error
	})
}

func clearMachine(tx *gorm.DB, code string) error {
	if err := tx.Where("code = ?", code).Delete(&models.WasherObservation{}).Error; err != nil {
		return err
	}
	if err := tx.Where("code = ?", code).Delete(&models.WasherShare{}).Error; err != nil {
		return err
	}
	return tx.Where("code = ?", code).Delete(&models.WasherSubscription{}).Error
}

func RemoveWasher(db *gorm.DB, code string) error {
	return db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Where("code = ?", code).Delete(&models.SharedWasher{}).Error; err != nil {
			return err
		}
		if err := clearMachine(tx, code); err != nil {
			return err
		}
		return tx.Where("code = ?", code).Delete(&models.WasherCorrection{}).Error
	})
}
