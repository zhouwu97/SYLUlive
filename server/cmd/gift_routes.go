package main

import (
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/services"
)

const (
	giftSkinBodyLimit  = services.GiftSkinMaxBytes + (64 << 10)
	giftMediaBodyLimit = services.GiftAnimationMaxBytes + (64 << 10)
)

func (api routes) registerGifts() {
	h := handlers.NewGiftHandler(api.db)
	auth := middleware.AuthMiddleware(api.db, api.cfg.JWTSecret)
	// 回信和兑奖结果仅从本人记录重读，不能写入通用幂等响应缓存。
	student := api.engine.Group("/api/gift", auth)
	student.GET("", h.Current)
	student.POST("/:id/open", h.Open)
	student.POST("/:id/reply", h.Reply)
	student.POST("/:id/draw", h.Draw)
	super := api.engine.Group("/api/super", auth, middleware.SuperAdminMiddleware())
	// 超管写回执只返回活动配置和汇总，不包含中奖名单或个人回信。
	gifts := super.Group("/gifts", api.receiptWrite())
	gifts.GET("", h.List)
	gifts.POST("", h.Create)
	gifts.GET("/:id", h.Detail)
	gifts.PUT("/:id", h.Update)
	gifts.POST("/:id/status", h.Status)
	gifts.GET("/:id/winners", h.Winners)
	gifts.GET("/:id/replies", h.Replies)
	super.GET("/gift-skins", h.Skins)
	super.POST("/gift-skins", middleware.IdempotencyForUpload(api.db, api.cfg.JWTSecret, giftSkinBodyLimit), h.UploadSkin)
	super.POST("/gift-media", middleware.IdempotencyForUpload(api.db, api.cfg.JWTSecret, giftMediaBodyLimit), h.UploadMedia)
}
