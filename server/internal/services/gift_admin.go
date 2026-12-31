package services

import (
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"shenliyuan/internal/models"
	"shenliyuan/internal/utils"
)

type GiftError struct {
	Status        int
	Code, Message string
}

func (e *GiftError) Error() string     { return e.Message }
func giftInvalid(message string) error { return &GiftError{400, "gift_invalid", message} }

var giftNotFound = &GiftError{404, "gift_not_found", "活动不可见或已结束"}
var giftModeInvalid = &GiftError{409, "gift_mode_invalid", "当前活动不支持此操作"}

func giftLog(tx *gorm.DB, adminID uint, action string, targetID uint, detail string) error {
	var admin models.User
	if err := tx.Select("nickname").First(&admin, adminID).Error; err != nil {
		return err
	}
	return tx.Create(&models.AdminLog{AdminID: adminID, AdminName: admin.Nickname, Action: action, Target: fmt.Sprintf("节日礼盒 #%d", targetID), Detail: detail}).Error
}

type GiftInput struct {
	models.GiftConfig
	Prizes []models.GiftPrize `json:"prizes"`
}

// card_plus 是补签卡的第二档，概率和库存独立，发给客户端时仍为 card。
var giftKinds = []string{"bili", "card_plus", "card", "exp", "secret"}
var giftTopics = []string{"课表", "考试", "食堂", "社区", "宿舍设备"}

func (in *GiftInput) validate() error {
	in.Title = strings.TrimSpace(in.Title)
	in.Letter.Body = strings.TrimSpace(in.Letter.Body)
	if in.Title == "" || utf8.RuneCountInString(in.Title) > 100 || !slices.Contains([]string{"instant", "timed", "off"}, in.Mode) {
		return giftInvalid("请填写 1–100 字标题并选择开奖方式")
	}
	if in.Mode != "timed" {
		in.LotteryID = 0
	}
	if utf8.RuneCountInString(in.Letter.Body) > 600 || utf8.RuneCountInString(in.Letter.Signer) > 100 {
		return giftInvalid("正文最多 600 字，署名最多 100 字")
	}
	if _, err := time.Parse(time.DateOnly, in.Letter.Date); err != nil && in.Letter.Date != "" {
		return giftInvalid("信件日期应为 YYYY-MM-DD")
	}
	seen := map[string]bool{}
	sum := 0
	for i := range in.Prizes {
		p := &in.Prizes[i]
		if !slices.Contains(giftKinds, p.Kind) || seen[p.Kind] {
			return giftInvalid("五种奖品必须各有一行")
		}
		seen[p.Kind] = true
		p.Name = strings.TrimSpace(p.Name)
		if p.Name == "" || utf8.RuneCountInString(p.Name) > 100 || utf8.RuneCountInString(p.Description) > 500 {
			return giftInvalid("奖名限 1–100 字，说明最多 500 字")
		}
		if !slices.Contains([]string{"fire", "paper", "lantern", "log", "own", "off"}, p.Animation) ||
			(p.Animation == "own" && p.AnimationURL == "") ||
			(p.AnimationURL != "" && !validGiftMediaURL("animation", p.AnimationURL)) ||
			(p.ImageURL != "" && !validGiftMediaURL("prize", p.ImageURL)) {
			return giftInvalid("请选择有效动画并使用已上传的礼盒素材")
		}
		if p.Kind == "exp" {
			p.Rate = 0
			p.Stock = 0
		}
		if p.Kind == "bili" || p.Kind == "secret" {
			p.Amount = 1
		}
		if p.Amount < 1 || p.Amount > 100000 || p.Rate < 0 || p.Rate > 10000 || p.Stock < 0 {
			return giftInvalid("数量须为 1–100000，概率须为 0–10000，库存不能为负")
		}
		sum += p.Rate
	}
	if len(seen) != len(giftKinds) || sum > 10000 {
		return giftInvalid("请配置五种奖品，有限奖概率之和不能超过 100%")
	}
	return nil
}

func validateGiftPublication(tx *gorm.DB, c *models.GiftCampaign, publishing bool) error {
	if c.SkinID == 0 {
		return giftInvalid("请先选择皮肤")
	}
	if c.Status != "published" {
		return nil
	}
	if utf8.RuneCountInString(c.Letter.Body) < 60 {
		return giftInvalid("信件正文须为 60–600 字")
	}
	if c.StartsAt.IsZero() || !c.EndsAt.After(c.StartsAt) || (publishing && !c.EndsAt.After(tx.NowFunc())) {
		return giftInvalid("请设置有效的活动起止时间")
	}
	if c.Mode == "timed" {
		var n int64
		if err := tx.Model(&models.LotteryEvent{}).Where("id = ? AND status = ? AND draw_time > ?", c.LotteryID, models.LotteryStatusOngoing, tx.NowFunc()).Count(&n).Error; err != nil {
			return err
		}
		if n == 0 {
			return giftInvalid("请选择正在进行的抽奖")
		}
	}
	return nil
}

func lockGift(tx *gorm.DB, id uint) (models.GiftCampaign, error) {
	var c models.GiftCampaign
	err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Preload("Prizes").First(&c, id).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		err = giftNotFound
	}
	return c, err
}

func SaveGift(db *gorm.DB, adminID, id uint, in GiftInput) (uint, error) {
	if err := in.validate(); err != nil {
		return 0, err
	}
	err := db.Transaction(func(tx *gorm.DB) error {
		if in.SkinID != 0 {
			var count int64
			if err := tx.Model(&models.GiftSkin{}).Where("id = ?", in.SkinID).Count(&count).Error; err != nil {
				return err
			}
			if count == 0 {
				return giftInvalid("所选皮肤不存在")
			}
		}
		if id == 0 {
			c := models.GiftCampaign{Status: "draft", GiftConfig: in.GiftConfig, Prizes: in.Prizes}
			if err := tx.Create(&c).Error; err != nil {
				return err
			}
			id = c.ID
			return giftLog(tx, adminID, "gift_create", id, "新建草稿")
		}
		c, err := lockGift(tx, id)
		if err != nil {
			return err
		}
		issued := map[string]int{}
		for _, p := range c.Prizes {
			issued[p.Kind] = p.Issued
		}
		for i := range in.Prizes {
			p := &in.Prizes[i]
			p.CampaignID = id
			if p.Kind != "exp" && p.Stock < issued[p.Kind] {
				return giftInvalid("总库存不能小于已发数量")
			}
		}
		c.GiftConfig = in.GiftConfig
		c.Prizes = in.Prizes
		if c.Status == "published" || c.Status == "admin_only" {
			if err := validateGiftPublication(tx, &c, false); err != nil {
				return err
			}
		}
		if err := tx.Omit("Prizes").Save(&c).Error; err != nil {
			return err
		}
		if err := tx.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "campaign_id"}, {Name: "kind"}},
			DoUpdates: clause.AssignmentColumns([]string{"name", "description", "amount", "animation", "animation_url", "image_url", "rate", "stock"}),
		}).Create(&in.Prizes).Error; err != nil {
			return err
		}
		return giftLog(tx, adminID, "gift_update", id, "更新活动配置")
	})
	return id, err
}

func SetGiftStatus(db *gorm.DB, adminID, id uint, status string) error {
	if !slices.Contains([]string{"draft", "admin_only", "published", "closed"}, status) {
		return giftInvalid("活动状态无效")
	}
	return db.Transaction(func(tx *gorm.DB) error {
		c, err := lockGift(tx, id)
		if err != nil {
			return err
		}
		if c.Status == status {
			return nil
		}
		old := c.Status
		c.Status = status
		if status == "admin_only" || status == "draft" {
			var n int64
			if err := tx.Model(&models.GiftEntry{}).Where("campaign_id = ? AND test = ? AND drawn_at IS NOT NULL", id, false).Count(&n).Error; err != nil {
				return err
			}
			if n > 0 {
				return &GiftError{409, "gift_already_drawn", "已有真实开奖记录，不能转为草稿或测试"}
			}
		}
		if status == "published" || status == "admin_only" {
			if err := validateGiftPublication(tx, &c, true); err != nil {
				return err
			}
		}
		if status == "published" {
			if err := tx.Where("campaign_id = ? AND test = ?", id, true).Delete(&models.GiftEntry{}).Error; err != nil {
				return err
			}
		}
		err = tx.Model(&c).Update("status", status).Error
		if utils.IsPostgresUniqueViolation(err) || errors.Is(err, gorm.ErrDuplicatedKey) {
			return &GiftError{409, "gift_already_published", "请先关闭已发布的礼盒"}
		}
		if err != nil {
			return err
		}
		return giftLog(tx, adminID, "gift_status", id, old+" → "+status)
	})
}
