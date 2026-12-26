package handlers

import (
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
)

type LaundryHandler struct{ DB *gorm.DB }

func (h LaundryHandler) db(c *gin.Context) *gorm.DB { return h.DB.WithContext(c.Request.Context()) }

func laundryReply(c *gin.Context, data any, err error) {
	c.Header("Cache-Control", "private, no-store")
	switch {
	case err == nil:
		c.JSON(http.StatusOK, data)
	case errors.Is(err, services.ErrShareConflict):
		c.JSON(409, gin.H{"error": err.Error()})
	case errors.Is(err, services.ErrBuildingInactive):
		c.JSON(409, gin.H{"code": "building_inactive", "error": err.Error()})
	case errors.Is(err, services.ErrWasherPending):
		c.JSON(409, gin.H{"code": "washer_pending", "error": err.Error()})
	case errors.Is(err, services.ErrWasherConflict):
		c.JSON(409, gin.H{"code": "washer_conflict", "error": err.Error()})
	case errors.Is(err, services.ErrDormMoveDenied):
		c.JSON(403, gin.H{"error": err.Error()})
	case errors.Is(err, services.ErrDormCode):
		c.JSON(400, gin.H{"error": err.Error()})
	case errors.Is(err, gorm.ErrRecordNotFound):
		c.JSON(404, gin.H{"error": "登记或楼栋已不存在，请刷新"})
	case isUniqueConstraintError(err):
		c.JSON(409, gin.H{"error": "楼栋名称已存在"})
	default:
		c.JSON(500, gin.H{"error": "洗衣服务暂不可用，请稍后重试"})
	}
}

func (h LaundryHandler) Home(c *gin.Context) {
	data, err := services.LoadLaundry(h.db(c), c.GetUint("user_id"))
	laundryReply(c, data, err)
}

func (h LaundryHandler) Bind(c *gin.Context) {
	var req struct {
		BuildingID uint `json:"building_id" binding:"required"`
	}
	if c.Request.Method == http.MethodPut && c.ShouldBindJSON(&req) != nil {
		c.JSON(400, gin.H{"error": "请选择楼栋"})
		return
	}
	laundryReply(c, gin.H{"ok": true}, services.BindDorm(h.db(c), c.GetUint("user_id"), req.BuildingID))
}

type machineCode struct {
	Code string `json:"code" binding:"required,len=18,number"`
}

func (h LaundryHandler) Lookup(c *gin.Context) {
	var req machineCode
	if c.ShouldBindJSON(&req) != nil {
		c.JSON(400, gin.H{"error": "设备码无效"})
		return
	}
	var washer models.SharedWasher
	err := h.db(c).Where("code = ?", req.Code).Find(&washer).Error
	if err == nil && washer.Code == "" {
		laundryReply(c, gin.H{"washer": nil}, nil)
		return
	}
	laundryReply(c, gin.H{"washer": washer}, err)
}

func (h LaundryHandler) Place(c *gin.Context) {
	var req models.SharedWasher
	if c.ShouldBindJSON(&req) != nil {
		c.JSON(400, gin.H{"error": "请检查设备码、楼栋、楼层和位置"})
		return
	}
	result, err := services.PlaceWasher(h.db(c), c.GetUint("user_id"), req, c.Request.Method == http.MethodPut)
	if errors.Is(err, services.ErrWasherConflict) {
		c.JSON(409, gin.H{"code": "washer_conflict", "error": err.Error(), "washer": result.Washer})
		return
	}
	laundryReply(c, result, err)
}

func (h LaundryHandler) Registrations(admin bool) gin.HandlerFunc {
	return func(c *gin.Context) {
		db := h.db(c)
		if !admin {
			db = db.Where("registrar_id = ?", c.GetUint("user_id"))
		}
		var items []models.WasherRegistration
		err := db.Order("id").Find(&items).Error
		laundryReply(c, gin.H{"registrations": items}, err)
	}
}

func (h LaundryHandler) Review(c *gin.Context) {
	var req struct {
		Decision string `json:"decision" binding:"required,oneof=approve reject"`
	}
	id, err := strconv.ParseUint(c.Param("id"), 10, 32)
	if err != nil || id == 0 || c.ShouldBindJSON(&req) != nil {
		c.JSON(400, gin.H{"error": "请选择有效的登记申请和审核结果"})
		return
	}
	laundryReply(c, gin.H{"ok": true}, services.ReviewWasher(h.db(c), uint(id), req.Decision == "approve"))
}

func (h LaundryHandler) List(c *gin.Context) {
	id, err := strconv.ParseUint(c.Query("building_id"), 10, 32)
	if err != nil || id == 0 {
		c.JSON(400, gin.H{"error": "请选择楼栋"})
		return
	}
	items, err := services.BuildingWashers(h.db(c), uint(id))
	laundryReply(c, gin.H{"washers": items}, err)
}

func (h LaundryHandler) Remove(c *gin.Context) {
	var req machineCode
	if c.ShouldBindJSON(&req) != nil {
		c.JSON(400, gin.H{"error": "设备码无效"})
		return
	}
	laundryReply(c, gin.H{"ok": true}, services.RemoveWasher(h.db(c), req.Code))
}

func (h LaundryHandler) Building(c *gin.Context) {
	var req struct {
		Name   *string `json:"name" binding:"omitempty,max=32"`
		Active *bool   `json:"active"`
	}
	newBuilding := c.Request.Method == http.MethodPost
	if c.ShouldBindJSON(&req) != nil || (req.Name == nil && (newBuilding || req.Active == nil)) || (req.Name != nil && strings.TrimSpace(*req.Name) == "") {
		c.JSON(400, gin.H{"error": "请填写有效楼栋信息"})
		return
	}
	if newBuilding {
		b := models.DormBuilding{Name: strings.TrimSpace(*req.Name), Active: req.Active == nil || *req.Active}
		err := h.db(c).Create(&b).Error
		laundryReply(c, b, err)
		return
	}
	id, err := strconv.ParseUint(c.Param("id"), 10, 32)
	if err != nil || id == 0 {
		c.JSON(400, gin.H{"error": "楼栋编号无效"})
		return
	}
	attrs := map[string]any{}
	if req.Name != nil {
		attrs["name"] = strings.TrimSpace(*req.Name)
	}
	if req.Active != nil {
		attrs["active"] = *req.Active
	}
	res := h.db(c).Model(&models.DormBuilding{}).Where("id = ?", id).Updates(attrs)
	err = res.Error
	if err == nil && res.RowsAffected == 0 {
		err = gorm.ErrRecordNotFound
	}
	laundryReply(c, gin.H{"ok": true}, err)
}

func (h LaundryHandler) Live(c *gin.Context) {
	data, err := services.LaundryLive(h.db(c), c.GetUint("user_id"))
	laundryReply(c, data, err)
}

func (h LaundryHandler) Share(c *gin.Context) {
	var req struct {
		ID     uint      `json:"id"`
		Code   string    `json:"code" binding:"required,len=18,number"`
		EndsAt time.Time `json:"ends_at" binding:"required"`
	}
	now := time.Now()
	if c.ShouldBindJSON(&req) != nil || !req.EndsAt.After(now) || req.EndsAt.After(now.Add(3*time.Hour)) {
		c.JSON(400, gin.H{"error": "请选择正在洗衣的机器，预计结束时间须在三小时内"})
		return
	}
	row := models.WasherShare{ID: req.ID, Code: req.Code, EndsAt: req.EndsAt, UserID: c.GetUint("user_id")}
	err := services.ShareWash(h.db(c), &row)
	laundryReply(c, row, err)
}

func (h LaundryHandler) StopSharing(c *gin.Context) {
	var req struct {
		ID uint `json:"id" binding:"required"`
	}
	if c.ShouldBindJSON(&req) != nil {
		c.JSON(400, gin.H{"error": "请选择共享记录"})
		return
	}
	err := h.db(c).Where("id = ? AND user_id = ?", req.ID, c.GetUint("user_id")).Delete(&models.WasherShare{}).Error
	laundryReply(c, gin.H{"ok": true}, err)
}

func (h LaundryHandler) Subscribe(c *gin.Context) {
	var req struct {
		BuildingID uint   `json:"building_id" binding:"required"`
		Floor      int    `json:"floor" binding:"min=0,max=99"`
		Code       string `json:"code" binding:"omitempty,len=18,number"`
	}
	if c.ShouldBindJSON(&req) != nil || (req.Code != "" && req.Floor != 0) {
		c.JSON(400, gin.H{"error": "请选择一台机器、一层或一栋楼"})
		return
	}
	row := models.WasherSubscription{UserID: c.GetUint("user_id"), BuildingID: req.BuildingID, Floor: req.Floor, Code: req.Code, ExpiresAt: time.Now().Add(2 * time.Hour)}
	err := services.SubscribeLaundry(h.db(c), &row)
	laundryReply(c, row, err)
}

func (h LaundryHandler) Unsubscribe(c *gin.Context) {
	err := h.db(c).Where("user_id = ?", c.GetUint("user_id")).Delete(&models.WasherSubscription{}).Error
	laundryReply(c, gin.H{"ok": true}, err)
}

func (h LaundryHandler) DormHome(c *gin.Context) {
	var buildingID uint
	if raw := c.Query("building_id"); raw != "" {
		id, err := strconv.ParseUint(raw, 10, 32)
		if err != nil || id == 0 {
			c.JSON(400, gin.H{"error": "请选择楼栋"})
			return
		}
		buildingID = uint(id)
	}
	data, err := services.LoadDorm(h.db(c), c.GetUint("user_id"), buildingID)
	laundryReply(c, data, err)
}

func (h LaundryHandler) DormLookup(c *gin.Context) {
	var req struct {
		Brand string `json:"brand" binding:"required"`
		Code  string `json:"code" binding:"required"`
	}
	if c.ShouldBindJSON(&req) != nil {
		c.JSON(400, gin.H{"error": "设备码无效"})
		return
	}
	device, err := services.LookupDorm(h.db(c), c.GetUint("user_id"), req.Brand, req.Code)
	laundryReply(c, gin.H{"device": device}, err)
}

func (h LaundryHandler) PlaceDorm(c *gin.Context) {
	var req services.DormPlace
	if c.ShouldBindJSON(&req) != nil {
		c.JSON(400, gin.H{"error": "请检查设备码、楼栋、楼层和位置"})
		return
	}
	device, err := services.PlaceDormDevice(h.db(c), c.GetUint("user_id"), req)
	if err != nil {
		laundryReply(c, nil, err)
		return
	}
	laundryReply(c, gin.H{"device": device, "pending": true}, nil)
}

func (h LaundryHandler) MoveDorm(c *gin.Context) {
	id, err := strconv.ParseUint(c.Param("id"), 10, 32)
	var req struct {
		BuildingID uint `json:"building_id" binding:"required"`
		Floor      int  `json:"floor" binding:"required"`
		Position   int  `json:"position" binding:"required"`
	}
	if err != nil || id == 0 || c.ShouldBindJSON(&req) != nil {
		c.JSON(400, gin.H{"error": "请检查楼栋、楼层和位置"})
		return
	}
	device, moveErr := services.MoveDormDevice(h.db(c), c.GetUint("user_id"), uint(id), services.DormPlace{BuildingID: req.BuildingID, Floor: req.Floor, Position: req.Position})
	laundryReply(c, gin.H{"device": device, "pending": device.Pending}, moveErr)
}

func (h LaundryHandler) PendingDorm(c *gin.Context) {
	items, err := services.PendingDormDevices(h.db(c))
	if err != nil {
		laundryReply(c, nil, err)
		return
	}
	devices := make([]gin.H, 0, len(items))
	for _, row := range items {
		devices = append(devices, gin.H{
			"id": row.ID, "code": row.Code, "brand": row.Brand, "device": row.Device,
			"building_id": row.BuildingID, "floor": row.Floor, "position": row.Position,
			"pending": true, "created_at": row.CreatedAt,
		})
	}
	laundryReply(c, gin.H{"devices": devices}, nil)
}

func (h LaundryHandler) ReviewDorm(c *gin.Context) {
	var req struct {
		Decision string `json:"decision" binding:"required,oneof=approve reject"`
	}
	id, err := strconv.ParseUint(c.Param("id"), 10, 32)
	if err != nil || id == 0 || c.ShouldBindJSON(&req) != nil {
		c.JSON(400, gin.H{"error": "请选择有效的登记申请和审核结果"})
		return
	}
	laundryReply(c, gin.H{"ok": true}, services.ReviewDormDevice(h.db(c), uint(id), req.Decision == "approve"))
}

func (h LaundryHandler) RemoveDorm(c *gin.Context) {
	id, err := strconv.ParseUint(c.Param("id"), 10, 32)
	if err != nil || id == 0 {
		c.JSON(400, gin.H{"error": "设备编号无效"})
		return
	}
	laundryReply(c, gin.H{"ok": true}, services.RemoveDormDevice(h.db(c), uint(id)))
}

func (h LaundryHandler) Report(c *gin.Context) {
	var req struct {
		Items []struct {
			Code string    `json:"code" binding:"required,len=18,number"`
			Free *bool     `json:"free" binding:"required"`
			At   time.Time `json:"observed_at" binding:"required"`
		} `json:"items" binding:"required,min=1,max=100,dive"`
	}
	if c.ShouldBindJSON(&req) != nil {
		c.JSON(400, gin.H{"error": "查询结果无效"})
		return
	}
	now := time.Now().UTC()
	rows := make([]models.WasherObservation, len(req.Items))
	for i, item := range req.Items {
		if item.At.Before(now.Add(-2*time.Minute)) || item.At.After(now.Add(10*time.Second)) {
			c.JSON(400, gin.H{"error": "请重新查询机器状态"})
			return
		}
		rows[i] = models.WasherObservation{Code: item.Code, Free: *item.Free, ObservedAt: item.At.UTC()}
	}
	laundryReply(c, gin.H{"ok": true}, services.ReportLaundry(h.db(c), c.GetUint("user_id"), rows))
}
