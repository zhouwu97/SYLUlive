package handlers

import (
	"encoding/json"
	"errors"
	"net/http"
	"strconv"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"shenliyuan/internal/services"
)

type GiftHandler struct{ db *gorm.DB }

func NewGiftHandler(db *gorm.DB) *GiftHandler           { return &GiftHandler{db: db} }
func (h *GiftHandler) database(c *gin.Context) *gorm.DB { return h.db.WithContext(c.Request.Context()) }

func giftResponse(c *gin.Context, value any, err error) {
	if err == nil {
		c.JSON(http.StatusOK, value)
		return
	}
	var e *services.GiftError
	switch {
	case errors.As(err, &e):
		c.JSON(e.Status, gin.H{"error": e.Message, "code": e.Code})
	case errors.Is(err, gorm.ErrRecordNotFound):
		c.JSON(404, gin.H{"error": "活动不可见或已结束", "code": "gift_not_found"})
	default:
		c.JSON(500, gin.H{"error": "礼盒操作失败，请稍后重试", "code": "gift_failed"})
	}
}

func giftID(c *gin.Context) uint {
	id, err := strconv.ParseUint(c.Param("id"), 10, 63)
	if err != nil || id == 0 {
		c.JSON(400, gin.H{"error": "活动编号无效", "code": "gift_id_invalid"})
		return 0
	}
	return uint(id)
}

func bindGift(c *gin.Context, v any) bool {
	if err := c.ShouldBindJSON(v); err != nil {
		c.JSON(400, gin.H{"error": "请求内容无效", "code": "gift_invalid"})
		return false
	}
	return true
}

func (h *GiftHandler) Current(c *gin.Context) {
	out, err := services.GetCurrentGift(h.database(c), c.GetUint("user_id"))
	if err == nil && out.Campaign == nil {
		c.JSON(200, gin.H{"campaign": nil})
		return
	}
	giftResponse(c, out, err)
}

func (h *GiftHandler) Open(c *gin.Context) {
	id := giftID(c)
	if id == 0 {
		return
	}
	entry, err := services.OpenGift(h.database(c), c.GetUint("user_id"), id)
	giftResponse(c, gin.H{"entry": entry}, err)
}

func (h *GiftHandler) Reply(c *gin.Context) {
	var input services.GiftReplyInput
	id := giftID(c)
	if id == 0 || !bindGift(c, &input) {
		return
	}
	entry, err := services.ReplyGift(h.database(c), c.GetUint("user_id"), id, input)
	giftResponse(c, gin.H{"entry": entry}, err)
}

func (h *GiftHandler) Draw(c *gin.Context) {
	var input struct {
		Prize json.RawMessage `json:"prize"`
	}
	id := giftID(c)
	if id == 0 || !bindGift(c, &input) {
		return
	}
	var prize *string
	if input.Prize != nil {
		prize = new(string)
		if json.Unmarshal(input.Prize, prize) != nil {
			c.JSON(400, gin.H{"error": "奖种无效", "code": "gift_invalid"})
			return
		}
	}
	entry, err := services.DrawGift(h.database(c), c.GetUint("user_id"), id, prize)
	giftResponse(c, gin.H{"entry": entry}, err)
}

func (h *GiftHandler) List(c *gin.Context) {
	rows, err := services.ListGifts(h.database(c))
	giftResponse(c, gin.H{"items": rows}, err)
}
func (h *GiftHandler) detail(c *gin.Context, id uint, err error) {
	if err != nil {
		giftResponse(c, nil, err)
		return
	}
	out, err := services.GiftDetails(h.database(c), id)
	giftResponse(c, out, err)
}
func (h *GiftHandler) Detail(c *gin.Context) {
	if id := giftID(c); id != 0 {
		h.detail(c, id, nil)
	}
}
func (h *GiftHandler) save(c *gin.Context, id uint) {
	var input services.GiftInput
	if !bindGift(c, &input) {
		return
	}
	id, err := services.SaveGift(h.database(c), c.GetUint("user_id"), id, input)
	h.detail(c, id, err)
}
func (h *GiftHandler) Create(c *gin.Context) { h.save(c, 0) }
func (h *GiftHandler) Update(c *gin.Context) {
	if id := giftID(c); id != 0 {
		h.save(c, id)
	}
}
func (h *GiftHandler) Status(c *gin.Context) {
	var input struct {
		Status string `json:"status"`
	}
	id := giftID(c)
	if id == 0 || !bindGift(c, &input) {
		return
	}
	h.detail(c, id, services.SetGiftStatus(h.database(c), c.GetUint("user_id"), id, input.Status))
}
func (h *GiftHandler) Winners(c *gin.Context) {
	if id := giftID(c); id != 0 {
		rows, err := services.GiftWinners(h.database(c), id)
		giftResponse(c, gin.H{"items": rows}, err)
	}
}
func (h *GiftHandler) Replies(c *gin.Context) {
	id := giftID(c)
	if id == 0 {
		return
	}
	page, err := strconv.ParseUint(c.DefaultQuery("page", "1"), 10, 31)
	if err != nil || page == 0 {
		c.JSON(400, gin.H{"error": "页码无效", "code": "gift_page_invalid"})
		return
	}
	out, err := services.GiftReplies(h.database(c), id, int(page))
	giftResponse(c, out, err)
}
func (h *GiftHandler) Skins(c *gin.Context) {
	rows, err := services.ListGiftSkins(h.database(c))
	giftResponse(c, gin.H{"items": rows}, err)
}
func (h *GiftHandler) UploadSkin(c *gin.Context) {
	file, err := c.FormFile("file")
	if err != nil {
		c.JSON(400, gin.H{"error": "请选择皮肤文件", "code": "gift_invalid"})
		return
	}
	skin, err := services.UploadGiftSkin(h.database(c), c.GetUint("user_id"), c.PostForm("name"), file)
	giftResponse(c, gin.H{"skin": skin}, err)
}
func (h *GiftHandler) UploadMedia(c *gin.Context) {
	file, err := c.FormFile("file")
	if err != nil {
		c.JSON(400, gin.H{"error": "请选择图片文件", "code": "gift_invalid"})
		return
	}
	url, err := services.UploadGiftMedia(h.database(c), c.GetUint("user_id"), c.PostForm("kind"), file)
	giftResponse(c, gin.H{"url": url}, err)
}
