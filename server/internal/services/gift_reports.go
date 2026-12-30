package services

import (
	"time"

	"gorm.io/gorm"
	"shenliyuan/internal/models"
)

type GiftStock struct {
	Issued    int  `json:"issued"`
	Remaining *int `json:"remaining"`
}
type GiftPrizeStats struct {
	Kind string `json:"kind"`
	GiftStock
}
type GiftStats struct {
	Opened       int              `json:"opened"`
	Replied      int              `json:"replied"`
	Drawn        int              `json:"drawn"`
	AverageScore *float64         `json:"average_score"`
	Prizes       []GiftPrizeStats `json:"prizes" gorm:"-"`
	Topics       map[string]int   `json:"topics" gorm:"-"`
}
type GiftDetail struct {
	Campaign models.GiftCampaign `json:"campaign"`
	Stats    GiftStats           `json:"stats"`
}

func ListGifts(db *gorm.DB) ([]models.GiftCampaign, error) {
	var rows []models.GiftCampaign
	err := db.Order("id DESC").Find(&rows).Error
	return rows, err
}

func GiftDetails(db *gorm.DB, id uint) (GiftDetail, error) {
	var out GiftDetail
	c, s := &out.Campaign, &out.Stats
	if err := db.Preload("Prizes", func(q *gorm.DB) *gorm.DB { return q.Order("id") }).First(c, id).Error; err != nil {
		return out, err
	}
	// 试放不计入真实参与、发放与回信。
	entries := db.Model(&models.GiftEntry{}).Where("campaign_id = ? AND test = ?", id, false)
	if err := entries.Session(&gorm.Session{}).Select("count(*) AS opened, count(replied_at) AS replied, count(drawn_at) AS drawn, avg(score) AS average_score").Scan(s).Error; err != nil {
		return out, err
	}
	var topics []struct {
		Topics []string `gorm:"serializer:json"`
		People int
	}
	if err := entries.Session(&gorm.Session{}).Where("replied_at IS NOT NULL").Select("topics, count(*) AS people").Group("topics").Find(&topics).Error; err != nil {
		return out, err
	}
	s.Topics = map[string]int{}
	for _, t := range giftTopics {
		s.Topics[t] = 0
	}
	for _, row := range topics {
		for _, topic := range row.Topics {
			s.Topics[topic] += row.People
		}
	}
	var expCount int64
	if err := entries.Where("kind = ?", "exp").Count(&expCount).Error; err != nil {
		return out, err
	}
	for _, p := range c.Prizes {
		remaining := p.Stock - p.Issued
		item := GiftPrizeStats{Kind: p.Kind, GiftStock: GiftStock{Issued: p.Issued, Remaining: &remaining}}
		if p.Kind == "exp" {
			item.GiftStock = GiftStock{Issued: int(expCount)}
		}
		s.Prizes = append(s.Prizes, item)
	}
	return out, nil
}

// GiftWinner 供群主核对大会员中奖人，票号与 App 票面一致。
type GiftWinner struct {
	Nickname string    `json:"nickname"`
	TicketNo string    `json:"ticket_no"`
	DrawnAt  time.Time `json:"drawn_at"`
}

func GiftWinners(db *gorm.DB, id uint) ([]GiftWinner, error) {
	rows := []GiftWinner{}
	err := db.Table("gift_entries e").Joins("JOIN users u ON u.id = e.user_id").
		Where("e.campaign_id = ? AND e.test = ? AND e.kind = ?", id, false, "bili").
		Select("u.nickname, e.ticket_no, e.drawn_at").Order("e.drawn_at, e.id").Scan(&rows).Error
	return rows, err
}

type GiftReply struct {
	Score     *int       `json:"score"`
	Topics    []string   `gorm:"serializer:json" json:"topics"`
	Text      string     `json:"text"`
	RepliedAt *time.Time `json:"replied_at"`
}
type GiftRepliesPage struct {
	Items    []GiftReply `json:"items"`
	Total    int64       `json:"total"`
	Page     int         `json:"page"`
	PageSize int         `json:"page_size"`
}

func GiftReplies(db *gorm.DB, id uint, page int) (GiftRepliesPage, error) {
	out := GiftRepliesPage{Page: page, PageSize: 20}
	var c models.GiftCampaign
	if err := db.Select("id").First(&c, id).Error; err != nil {
		return out, err
	}
	q := db.Model(&models.GiftEntry{}).Where("campaign_id = ? AND test = ? AND replied_at IS NOT NULL", id, false)
	if err := q.Count(&out.Total).Error; err != nil {
		return out, err
	}
	err := q.Select("score", "topics", "text", "replied_at").Order("replied_at DESC, id DESC").Offset((page - 1) * out.PageSize).Limit(out.PageSize).Find(&out.Items).Error
	return out, err
}
