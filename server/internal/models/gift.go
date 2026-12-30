package models

import "time"

type GiftSkin struct {
	ID        uint              `gorm:"primaryKey" json:"id"`
	Name      string            `json:"name"`
	Files     map[string]string `gorm:"serializer:json" json:"files"`
	CreatedAt time.Time         `json:"created_at"`
}

type GiftLetter struct {
	Body   string `json:"body"`
	Signer string `json:"signer"`
	Date   string `json:"date"`
}

type GiftConfig struct {
	Title        string     `json:"title"`
	StartsAt     time.Time  `json:"starts_at"`
	EndsAt       time.Time  `json:"ends_at"`
	Mode         string     `json:"mode"`
	ReplyEnabled bool       `json:"reply_enabled"`
	Letter       GiftLetter `gorm:"serializer:json" json:"letter"`
	SkinID       uint       `json:"skin_id"`
	LotteryID    uint       `json:"lottery_id"`
}

type GiftCampaign struct {
	ID         uint   `gorm:"primaryKey" json:"id"`
	Status     string `gorm:"not null;uniqueIndex:ux_gift_published,where:status = 'published'" json:"status"`
	GiftConfig `gorm:"embedded"`
	Prizes     []GiftPrize `gorm:"foreignKey:CampaignID" json:"prizes,omitempty"`
}

type GiftReward struct {
	Kind         string `gorm:"not null;uniqueIndex:ux_gift_prize" json:"kind"`
	Name         string `json:"name"`
	Description  string `json:"description"`
	Amount       int    `json:"amount"`
	Animation    string `json:"animation"`
	AnimationURL string `json:"animation_url"`
	ImageURL     string `json:"image_url"`
}

type GiftPrize struct {
	ID         uint `gorm:"primaryKey" json:"-"`
	CampaignID uint `gorm:"not null;uniqueIndex:ux_gift_prize" json:"-"`
	GiftReward `gorm:"embedded"`
	Rate       int `json:"rate"`
	Stock      int `json:"stock"`
	Issued     int `json:"-"`
}

type GiftLevel struct {
	Level    int `json:"level"`
	Exp      int `json:"exp"`
	LevelMin int `json:"level_min"`
	NextMin  int `json:"next_min"`
}

type GiftExperience struct {
	Before GiftLevel `json:"before"`
	After  GiftLevel `json:"after"`
}

type GiftResult struct {
	GiftReward
	Exp *GiftExperience `json:"exp,omitempty"`
}

type GiftEntry struct {
	ID         uint        `gorm:"primaryKey" json:"-"`
	CampaignID uint        `gorm:"not null;uniqueIndex:ux_gift_entry" json:"-"`
	UserID     *uint       `gorm:"uniqueIndex:ux_gift_entry;index" json:"-"`
	Test       bool        `gorm:"not null" json:"-"`
	TicketNo   string      `json:"ticket_no"`
	OpenedAt   time.Time   `json:"opened_at"`
	RepliedAt  *time.Time  `json:"replied_at"`
	Score      *int        `json:"score"`
	Topics     []string    `gorm:"serializer:json" json:"topics"`
	Text       string      `json:"text"`
	DrawnAt    *time.Time  `json:"drawn_at"`
	Kind       string      `json:"-"`
	Result     *GiftResult `gorm:"serializer:json" json:"result"`
}
