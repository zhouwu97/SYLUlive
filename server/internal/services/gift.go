package services

import (
	"crypto/rand"
	"errors"
	"fmt"
	"math/big"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"shenliyuan/internal/models"
)

type GiftLottery struct {
	ID       uint      `json:"id"`
	DrawTime time.Time `json:"draw_time"`
	Status   int       `json:"status"`
	Joined   bool      `json:"joined"`
}

type GiftSkinView struct {
	ID    uint              `json:"id"`
	Files map[string]string `gorm:"serializer:json" json:"files"`
}

type GiftView struct {
	ID           uint              `json:"id"`
	Title        string            `json:"title"`
	Mode         string            `json:"mode"`
	ReplyEnabled bool              `json:"reply_enabled"`
	StartsAt     time.Time         `json:"starts_at"`
	EndsAt       time.Time         `json:"ends_at"`
	Test         bool              `json:"test"`
	Letter       models.GiftLetter `json:"letter"`
	Skin         GiftSkinView      `json:"skin"`
	Lottery      *GiftLottery      `json:"lottery"`
}

type CurrentGift struct {
	Campaign *GiftView         `json:"campaign"`
	Verified bool              `json:"verified"`
	Entry    *models.GiftEntry `json:"entry"`
}

func visibleGift(db *gorm.DB, userID uint, super bool, now time.Time) *gorm.DB {
	drawn := db.Model(&models.GiftEntry{}).Select("1").Where("campaign_id = gift_campaigns.id AND user_id = ? AND drawn_at IS NOT NULL AND test = ?", userID, false)
	return db.Where(`(status = 'admin_only' AND ?) OR
 (status = 'published' AND starts_at <= ? AND (ends_at > ? OR (ends_at > ? AND EXISTS (?))))`, super, now, now, now.AddDate(0, 0, -7), drawn)
}

func GetCurrentGift(db *gorm.DB, userID uint) (CurrentGift, error) {
	var out CurrentGift
	var user models.User
	if err := db.Select("id", "role").First(&user, userID).Error; err != nil {
		return out, err
	}
	var c models.GiftCampaign
	err := visibleGift(db, userID, user.Role == models.RoleSuperAdmin, db.NowFunc()).
		Order("CASE WHEN status = 'admin_only' THEN 0 ELSE 1 END, id DESC").Take(&c).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return out, nil
	}
	if err != nil {
		return out, err
	}
	v := &GiftView{ID: c.ID, Title: c.Title, Mode: c.Mode, ReplyEnabled: c.ReplyEnabled, StartsAt: c.StartsAt, EndsAt: c.EndsAt, Test: c.Status == "admin_only", Letter: c.Letter}
	out.Campaign = v
	if err := db.Model(&models.GiftSkin{}).Select("id", "files").First(&v.Skin, c.SkinID).Error; err != nil {
		return out, err
	}
	if out.Verified, err = models.HasVerifiedAcademicIdentity(db, userID); err != nil {
		return out, err
	}
	var entry models.GiftEntry
	if err := db.Where("campaign_id = ? AND user_id = ? AND test = ?", c.ID, userID, v.Test).Take(&entry).Error; err == nil {
		out.Entry = &entry
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return out, err
	}
	if c.Mode == "timed" && c.LotteryID != 0 {
		lottery := &GiftLottery{}
		err := db.Model(&models.LotteryEvent{}).Select("id, draw_time, status, EXISTS (SELECT 1 FROM lottery_participants WHERE lottery_id = lottery_events.id AND user_id = ?) AS joined", userID).Where("id = ?", c.LotteryID).Take(lottery).Error
		if errors.Is(err, gorm.ErrRecordNotFound) {
			lottery = &GiftLottery{ID: c.LotteryID, Status: models.LotteryStatusCancelled}
		} else if err != nil {
			return out, err
		}
		v.Lottery = lottery
	}
	return out, nil
}

type GiftReplyInput struct {
	Score  *int     `json:"score"`
	Topics []string `json:"topics"`
	Text   string   `json:"text"`
}

func (r GiftReplyInput) apply(entry *models.GiftEntry, now time.Time) error {
	r.Text = strings.TrimSpace(r.Text)
	if r.Score == nil && r.Text == "" || r.Score != nil && (*r.Score < 1 || *r.Score > 5) || utf8.RuneCountInString(r.Text) > 300 {
		return giftInvalid("请给出 1–5 分或填写不超过 300 字的回信")
	}
	for _, topic := range r.Topics {
		if !slices.Contains(giftTopics, topic) || slices.Contains(entry.Topics, topic) {
			return giftInvalid("圈选项无效或重复")
		}
		entry.Topics = append(entry.Topics, topic)
	}
	entry.Text, entry.Score, entry.RepliedAt = r.Text, r.Score, &now
	return nil
}

func OpenGift(db *gorm.DB, userID, id uint) (models.GiftEntry, error) {
	return writeGiftEntry(db, userID, id, "open", GiftReplyInput{}, nil)
}
func ReplyGift(db *gorm.DB, userID, id uint, reply GiftReplyInput) (models.GiftEntry, error) {
	return writeGiftEntry(db, userID, id, "reply", reply, nil)
}
func DrawGift(db *gorm.DB, userID, id uint, prize *string) (models.GiftEntry, error) {
	return writeGiftEntry(db, userID, id, "draw", GiftReplyInput{}, prize)
}

// 用户行串行化首次开盒与注销。活动共享锁允许不同用户并发开奖，同时阻止配置或状态切换。
func writeGiftEntry(db *gorm.DB, userID, id uint, action string, reply GiftReplyInput, prize *string) (models.GiftEntry, error) {
	var entry models.GiftEntry
	err := db.Transaction(func(tx *gorm.DB) error {
		var user models.User
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Select("id", "role", "account_status", "exp").First(&user, userID).Error; err != nil {
			return err
		}
		if user.AccountStatus != "" && user.AccountStatus != "active" {
			return &GiftError{403, "account_unavailable", "账号当前不可用"}
		}
		now := tx.NowFunc().Truncate(time.Microsecond)
		var c models.GiftCampaign
		if err := visibleGift(tx, userID, user.Role == models.RoleSuperAdmin, now).Clauses(clause.Locking{Strength: "SHARE"}).First(&c, id).Error; err != nil {
			return err
		}
		test := c.Status == "admin_only"
		err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("campaign_id = ? AND user_id = ?", id, userID).Take(&entry).Error
		if errors.Is(err, gorm.ErrRecordNotFound) {
			ticket, err := rand.Int(rand.Reader, big.NewInt(1000000))
			if err != nil {
				return err
			}
			entry = models.GiftEntry{CampaignID: id, UserID: &userID, Test: test, OpenedAt: now, TicketNo: fmt.Sprintf("%06d", ticket), Topics: []string{}}
			if err := tx.Create(&entry).Error; err != nil {
				return err
			}
		} else if err != nil {
			return err
		}
		if entry.Test != test {
			return &GiftError{409, "gift_entry_conflict", "该账号已有正式记录，不能覆盖为测试记录"}
		}
		switch action {
		case "open":
			return nil
		case "reply":
			if entry.RepliedAt != nil {
				return nil
			}
			if !c.ReplyEnabled || !test && !now.Before(c.EndsAt) {
				return giftModeInvalid
			}
			if err := reply.apply(&entry, now); err != nil {
				return err
			}
		case "draw":
			if prize != nil && (!test || !slices.Contains(giftKinds, *prize)) {
				return giftInvalid("仅测试活动可指定有效奖种")
			}
			if c.Mode != "instant" {
				return giftModeInvalid
			}
			if !test && entry.DrawnAt != nil {
				return nil
			}
			verified, err := models.HasVerifiedAcademicIdentity(tx, userID)
			if err != nil {
				return err
			}
			if !verified {
				return &GiftError{403, "academic_required", "请先完成教务认证"}
			}
			return awardGifts(tx, []giftDraw{{entry: &entry, exp: user.Exp}}, now, prize)
		}
		return tx.Save(&entry).Error
	})
	return entry, err
}

func giftLevel(exp int) models.GiftLevel {
	level := CalculateUserLevel(exp)
	out := models.GiftLevel{Level: level, Exp: exp, LevelMin: userLevelMinimum[level-1]}
	if level < len(userLevelMinimum) {
		out.NextMin = userLevelMinimum[level]
	}
	return out
}

type giftDraw struct {
	entry *models.GiftEntry
	exp   int
	kind  string
}

func drawGiftKind(prizes []models.GiftPrize) (string, error) {
	roll, err := rand.Int(rand.Reader, big.NewInt(10000))
	if err != nil {
		return "", err
	}
	n := int(roll.Int64())
	for _, p := range prizes {
		n -= p.Rate
		if n < 0 {
			return p.Kind, nil
		}
	}
	return "exp", nil
}

// 即时与定时共用发放事务。先抽一次，再只锁命中的有限奖，按锁内余量分配。
func awardGifts(tx *gorm.DB, draws []giftDraw, now time.Time, forced *string) error {
	campaignID := draws[0].entry.CampaignID
	var prizes []models.GiftPrize
	if err := tx.Where("campaign_id = ?", campaignID).Order("id").Find(&prizes).Error; err != nil {
		return err
	}
	rewards := map[string]models.GiftReward{}
	for _, p := range prizes {
		rewards[p.Kind] = p.GiftReward
	}
	want := map[string]int{}
	var finite []string
	for i := range draws {
		if forced != nil {
			draws[i].kind = *forced
		} else {
			k, err := drawGiftKind(prizes)
			if err != nil {
				return err
			}
			draws[i].kind = k
		}
		k := draws[i].kind
		if k != "exp" && !draws[i].entry.Test {
			if want[k] == 0 {
				finite = append(finite, k)
			}
			want[k]++
		}
	}
	available := map[string]int{}
	if len(finite) > 0 {
		var locked []models.GiftPrize
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("campaign_id = ? AND kind IN ?", campaignID, finite).Order("id").Find(&locked).Error; err != nil {
			return err
		}
		for _, p := range locked {
			available[p.Kind] = min(want[p.Kind], p.Stock-p.Issued)
			if available[p.Kind] > 0 {
				if err := tx.Model(&p).Update("issued", p.Issued+available[p.Kind]).Error; err != nil {
					return err
				}
			}
		}
	}
	for _, d := range draws {
		e, k := d.entry, d.kind
		if k != "exp" && !e.Test {
			if available[k] == 0 {
				k = "exp"
			} else {
				available[k]--
			}
		}
		result := &models.GiftResult{GiftReward: rewards[k]}
		switch k {
		case "exp":
			result.Exp = &models.GiftExperience{Before: giftLevel(d.exp), After: giftLevel(d.exp + result.Amount)}
			if !e.Test {
				if err := tx.Create(&models.UserExperienceLedger{UserID: *e.UserID, SourceType: models.ExperienceSourceGift, SourceID: e.ID, Delta: result.Amount, Reason: "节日礼盒"}).Error; err != nil {
					return err
				}
				if err := tx.Model(&models.User{}).Where("id = ?", *e.UserID).Update("exp", gorm.Expr("exp + ?", result.Amount)).Error; err != nil {
					return err
				}
			}
		case "card", "card_plus":
			result.Kind = "card"
			if !e.Test {
				if err := grantExtraCards(tx, *e.UserID, now, result.Amount); err != nil {
					return err
				}
			}
		}
		e.Result, e.DrawnAt, e.Kind = result, &now, k
		if err := tx.Model(e).Select("Result", "DrawnAt", "Kind").Updates(e).Error; err != nil {
			return err
		}
	}
	return nil
}

// SettleTimedGifts 在原抽奖的开奖事务内执行，不改变原有权重、名额和中奖通知。
func SettleTimedGifts(tx *gorm.DB, event models.LotteryEvent, now time.Time) error {
	if !tx.Migrator().HasTable(&models.GiftCampaign{}) {
		return nil
	}
	var c models.GiftCampaign
	err := tx.Clauses(clause.Locking{Strength: "SHARE"}).Where("status = 'published' AND mode = 'timed' AND lottery_id = ? AND starts_at <= ?", event.ID, event.DrawTime).Take(&c).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil
	}
	if err != nil {
		return err
	}
	participants := tx.Model(&models.LotteryParticipant{}).Select("user_id").Where("lottery_id = ?", event.ID)
	pending := tx.Model(&models.GiftEntry{}).Select("user_id").Where("campaign_id = ? AND test = ? AND drawn_at IS NULL AND opened_at <= ?", c.ID, false, event.DrawTime)
	var users []models.User
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Select("id", "exp").Where("account_status IN ? AND id IN (?) AND id IN (?)", []string{"", "active"}, participants, pending).Order("id").Find(&users).Error; err != nil {
		return err
	}
	if len(users) == 0 {
		return nil
	}
	balances := map[uint]int{}
	ids := make([]uint, 0, len(users))
	for _, u := range users {
		ids = append(ids, u.ID)
		balances[u.ID] = u.Exp
	}
	verified := models.TrustedAcademicBindingScope(tx.Model(&models.AcademicIdentityBinding{}).Select("user_id").Where("verified_at > ?", time.Time{}))
	var entries []models.GiftEntry
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Select("id", "campaign_id", "user_id").Where("campaign_id = ? AND user_id IN ? AND user_id IN (?) AND drawn_at IS NULL", c.ID, ids, verified).Order("id").Find(&entries).Error; err != nil {
		return err
	}
	if len(entries) == 0 {
		return nil
	}
	draws := make([]giftDraw, len(entries))
	for i := range entries {
		draws[i] = giftDraw{entry: &entries[i], exp: balances[*entries[i].UserID]}
	}
	return awardGifts(tx, draws, now, nil)
}
