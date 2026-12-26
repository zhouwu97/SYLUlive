package handlers

import (
	"errors"
	"net/http"
	"strconv"
	"strings"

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
	case errors.Is(err, services.ErrBuildingInactive):
		c.JSON(409, gin.H{"code": "building_inactive", "error": err.Error()})
	case errors.Is(err, services.ErrWasherPending):
		c.JSON(409, gin.H{"code": "washer_pending", "error": err.Error()})
	case errors.Is(err, services.ErrWasherConflict):
		c.JSON(409, gin.H{"code": "washer_conflict", "error": err.Error()})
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
