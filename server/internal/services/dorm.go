package services

import (
	"errors"
	"regexp"
	"strings"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"shenliyuan/internal/models"
)

func dormWriteError(err error) error {
	if err == nil {
		return nil
	}
	lower := strings.ToLower(err.Error())
	if strings.Contains(lower, "unique constraint") || strings.Contains(lower, "duplicate key") {
		return ErrWasherConflict
	}
	return err
}

var (
	ErrDormCode     = errors.New("设备码无效")
	weimaqiCode     = regexp.MustCompile(`^[0-9A-Za-z]{4,32}$`)
	life798Code     = regexp.MustCompile(`^[0-9]{15}$`)
	dormDeviceKinds = map[string]bool{"washer": true, "dryer": true, "water": true}
)

type DormBrandSet map[string][]string

type DormBuildingView struct {
	ID     uint         `json:"id"`
	Name   string       `json:"name"`
	Active bool         `json:"active"`
	Brands DormBrandSet `json:"brands"`
}

type DormDeviceView struct {
	ID         *uint  `json:"id,omitempty"`
	Code       string `json:"code"`
	Brand      string `json:"brand"`
	Device     string `json:"device"`
	BuildingID uint   `json:"building_id"`
	Floor      int    `json:"floor"`
	Position   int    `json:"position"`
	Pending    bool   `json:"pending"`
	Mine       bool   `json:"mine"`
}

type DormHome struct {
	Buildings  []DormBuildingView `json:"buildings"`
	HomeID     *uint              `json:"home_id"`
	BuildingID *uint              `json:"building_id"`
	Devices    []DormDeviceView   `json:"devices"`
}

type DormPlace struct {
	Brand      string `json:"brand"`
	Code       string `json:"code"`
	Device     string `json:"device"`
	BuildingID uint   `json:"building_id"`
	Floor      int    `json:"floor"`
	Position   int    `json:"position"`
}

func dormWasherTaken(tx *gorm.DB, buildingID uint, floor, position int, exceptID uint) (bool, error) {
	if !tx.Migrator().HasTable(&models.DormDevice{}) {
		return false, nil
	}
	q := tx.Where("building_id = ? AND device = ? AND floor = ? AND position = ?", buildingID, "washer", floor, position)
	if exceptID != 0 {
		q = q.Where("id <> ?", exceptID)
	}
	var n int64
	err := q.Model(&models.DormDevice{}).Count(&n).Error
	return n > 0, err
}

func ujingWasherTaken(tx *gorm.DB, buildingID uint, floor, position int, exceptCode string) (bool, error) {
	var n int64
	q := tx.Model(&models.SharedWasher{}).Where("building_id = ? AND floor = ? AND position = ?", buildingID, floor, position)
	if exceptCode != "" {
		q = q.Where("code <> ?", exceptCode)
	}
	if err := q.Count(&n).Error; err != nil || n > 0 {
		return n > 0, err
	}
	err := tx.Model(&models.WasherRegistration{}).Where("building_id = ? AND floor = ? AND position = ?", buildingID, floor, position).Count(&n).Error
	return n > 0, err
}

func validDormPlace(place DormPlace) error {
	if place.Brand == "ujing" || place.Brand == "" || !dormDeviceKinds[place.Device] {
		return ErrDormCode
	}
	if place.Floor < 1 || place.Floor > 99 || place.Position < 1 || place.Position > 99 || place.BuildingID == 0 {
		return ErrDormCode
	}
	switch place.Brand {
	case "weimaqi":
		if place.Device != "washer" || !weimaqiCode.MatchString(place.Code) {
			return ErrDormCode
		}
	case "life798":
		if place.Device != "water" || !life798Code.MatchString(place.Code) {
			return ErrDormCode
		}
	default:
		return ErrDormCode
	}
	return nil
}

func dormView(row models.DormDevice, userID uint) DormDeviceView {
	id := row.ID
	mine := row.RegistrarID != nil && *row.RegistrarID == userID
	return DormDeviceView{ID: &id, Code: row.Code, Brand: row.Brand, Device: row.Device, BuildingID: row.BuildingID, Floor: row.Floor, Position: row.Position, Pending: !row.Approved, Mine: mine}
}

func ujingView(row models.SharedWasher, userID uint) DormDeviceView {
	mine := row.RegistrarID != nil && *row.RegistrarID == userID
	return DormDeviceView{Code: row.Code, Brand: "ujing", Device: "washer", BuildingID: row.BuildingID, Floor: row.Floor, Position: row.Position, Mine: mine}
}

func pendingUjingView(row models.WasherRegistration, userID uint) DormDeviceView {
	return DormDeviceView{Code: row.Code, Brand: "ujing", Device: "washer", BuildingID: row.BuildingID, Floor: row.Floor, Position: row.Position, Pending: true, Mine: row.RegistrarID == userID}
}

func LoadDorm(db *gorm.DB, userID uint, buildingID uint) (DormHome, error) {
	home := DormHome{Devices: []DormDeviceView{}, Buildings: []DormBuildingView{}}
	var binding models.DormBinding
	if err := db.Where("user_id = ?", userID).Find(&binding).Error; err != nil {
		return home, err
	}
	if binding.BuildingID != 0 {
		home.HomeID = &binding.BuildingID
	}
	if buildingID == 0 {
		buildingID = binding.BuildingID
	}
	var buildings []models.DormBuilding
	if err := db.Order("id").Find(&buildings).Error; err != nil {
		return home, err
	}
	brands, err := dormBrands(db, userID)
	if err != nil {
		return home, err
	}
	for _, b := range buildings {
		view := DormBuildingView{ID: b.ID, Name: b.Name, Active: b.Active, Brands: brands[b.ID]}
		if view.Brands == nil {
			view.Brands = DormBrandSet{}
		}
		home.Buildings = append(home.Buildings, view)
	}
	if buildingID == 0 {
		return home, nil
	}
	home.BuildingID = &buildingID
	var washers []models.SharedWasher
	if err := db.Where("building_id = ?", buildingID).Order("floor, position").Find(&washers).Error; err != nil {
		return home, err
	}
	for _, w := range washers {
		home.Devices = append(home.Devices, ujingView(w, userID))
	}
	var pending []models.WasherRegistration
	if err := db.Where("building_id = ? AND registrar_id = ?", buildingID, userID).Order("floor, position").Find(&pending).Error; err != nil {
		return home, err
	}
	for _, w := range pending {
		home.Devices = append(home.Devices, pendingUjingView(w, userID))
	}
	var extra []models.DormDevice
	if err := db.Where("building_id = ? AND (approved = ? OR registrar_id = ?)", buildingID, true, userID).Order("device, floor, position").Find(&extra).Error; err != nil {
		return home, err
	}
	for _, row := range extra {
		home.Devices = append(home.Devices, dormView(row, userID))
	}
	return home, nil
}

func dormBrands(db *gorm.DB, userID uint) (map[uint]DormBrandSet, error) {
	out := map[uint]DormBrandSet{}
	var rows []struct {
		BuildingID uint
		Device     string
		Brand      string
	}
	err := db.Raw(`
		SELECT building_id, 'washer' AS device, 'ujing' AS brand FROM shared_washers
		UNION
		SELECT building_id, 'washer', 'ujing' FROM washer_registrations WHERE registrar_id = ?
		UNION
		SELECT building_id, device, brand FROM dorm_devices WHERE approved = ? OR registrar_id = ?
	`, userID, true, userID).Scan(&rows).Error
	if err != nil {
		return nil, err
	}
	for _, row := range rows {
		if out[row.BuildingID] == nil {
			out[row.BuildingID] = DormBrandSet{}
		}
		out[row.BuildingID][row.Device] = append(out[row.BuildingID][row.Device], row.Brand)
	}
	return out, nil
}

func LookupDorm(db *gorm.DB, userID uint, brand, code string) (*DormDeviceView, error) {
	if brand == "ujing" {
		var washer models.SharedWasher
		if err := db.Where("code = ?", code).Find(&washer).Error; err != nil {
			return nil, err
		}
		if washer.Code != "" {
			view := ujingView(washer, userID)
			return &view, nil
		}
		var pending models.WasherRegistration
		if err := db.Where("code = ? AND registrar_id = ?", code, userID).Find(&pending).Error; err != nil {
			return nil, err
		}
		if pending.Code == "" {
			return nil, nil
		}
		view := pendingUjingView(pending, userID)
		return &view, nil
	}
	var row models.DormDevice
	if err := db.Where("brand = ? AND code = ? AND (approved = ? OR registrar_id = ?)", brand, code, true, userID).Find(&row).Error; err != nil {
		return nil, err
	}
	if row.ID == 0 {
		return nil, nil
	}
	view := dormView(row, userID)
	return &view, nil
}

func PlaceDormDevice(db *gorm.DB, userID uint, place DormPlace) (DormDeviceView, error) {
	var view DormDeviceView
	if err := validDormPlace(place); err != nil {
		return view, err
	}
	err := db.Transaction(func(tx *gorm.DB) error {
		if _, err := laundryTarget(tx, userID, place.BuildingID); err != nil {
			return err
		}
		var existing models.DormDevice
		if err := tx.Where("brand = ? AND code = ?", place.Brand, place.Code).Find(&existing).Error; err != nil {
			return err
		}
		if existing.ID != 0 {
			if existing.Approved || (existing.RegistrarID != nil && *existing.RegistrarID == userID) {
				return ErrWasherConflict
			}
			return ErrWasherPending
		}
		var occupied models.DormDevice
		if err := tx.Where("building_id = ? AND device = ? AND floor = ? AND position = ?", place.BuildingID, place.Device, place.Floor, place.Position).Find(&occupied).Error; err != nil {
			return err
		}
		if occupied.ID != 0 {
			if occupied.Approved || (occupied.RegistrarID != nil && *occupied.RegistrarID == userID) {
				return ErrWasherConflict
			}
			return ErrWasherPending
		}
		if place.Device == "washer" {
			taken, err := ujingWasherTaken(tx, place.BuildingID, place.Floor, place.Position, "")
			if err != nil {
				return err
			}
			if taken {
				return ErrWasherConflict
			}
		}
		row := models.DormDevice{Brand: place.Brand, Code: place.Code, Device: place.Device, BuildingID: place.BuildingID, Floor: place.Floor, Position: place.Position, RegistrarID: &userID}
		if err := tx.Create(&row).Error; err != nil {
			return dormWriteError(err)
		}
		view = dormView(row, userID)
		return nil
	})
	return view, err
}

func MoveDormDevice(db *gorm.DB, userID, id uint, place DormPlace) (DormDeviceView, error) {
	var view DormDeviceView
	err := db.Transaction(func(tx *gorm.DB) error {
		user, err := laundryTarget(tx, userID, place.BuildingID)
		if err != nil {
			return err
		}
		var row models.DormDevice
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&row, id).Error; err != nil {
			return err
		}
		if !user.IsAdmin() && (row.RegistrarID == nil || *row.RegistrarID != userID) {
			return ErrDormMoveDenied
		}
		if place.Floor < 1 || place.Floor > 99 || place.Position < 1 || place.Position > 99 {
			return ErrDormCode
		}
		var occupied models.DormDevice
		if err := tx.Where("building_id = ? AND device = ? AND floor = ? AND position = ? AND id <> ?", place.BuildingID, row.Device, place.Floor, place.Position, row.ID).Find(&occupied).Error; err != nil {
			return err
		}
		if occupied.ID != 0 {
			return ErrWasherConflict
		}
		if row.Device == "washer" {
			taken, err := ujingWasherTaken(tx, place.BuildingID, place.Floor, place.Position, "")
			if err != nil {
				return err
			}
			if taken {
				return ErrWasherConflict
			}
		}
		if err := tx.Model(&row).Select("building_id", "floor", "position").Updates(models.DormDevice{BuildingID: place.BuildingID, Floor: place.Floor, Position: place.Position}).Error; err != nil {
			return dormWriteError(err)
		}
		row.BuildingID, row.Floor, row.Position = place.BuildingID, place.Floor, place.Position
		view = dormView(row, userID)
		return nil
	})
	return view, err
}

func PendingDormDevices(db *gorm.DB) ([]models.DormDevice, error) {
	var items []models.DormDevice
	err := db.Where("approved = ?", false).Order("id").Find(&items).Error
	return items, err
}

func ReviewDormDevice(db *gorm.DB, id uint, approve bool) error {
	return db.Transaction(func(tx *gorm.DB) error {
		var row models.DormDevice
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id = ? AND approved = ?", id, false).Take(&row).Error; err != nil {
			return err
		}
		if !approve {
			return tx.Delete(&row).Error
		}
		if row.RegistrarID == nil {
			return gorm.ErrRecordNotFound
		}
		if _, err := laundryTarget(tx, *row.RegistrarID, row.BuildingID); err != nil {
			return err
		}
		if row.Device == "washer" {
			taken, err := ujingWasherTaken(tx, row.BuildingID, row.Floor, row.Position, "")
			if err != nil {
				return err
			}
			if taken {
				return ErrWasherConflict
			}
		}
		return tx.Model(&row).Update("approved", true).Error
	})
}

func RemoveDormDevice(db *gorm.DB, id uint) error {
	res := db.Delete(&models.DormDevice{}, id)
	if res.Error != nil {
		return res.Error
	}
	if res.RowsAffected == 0 {
		return gorm.ErrRecordNotFound
	}
	return nil
}
