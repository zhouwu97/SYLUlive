package main

import (
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/services"
)

func (api routes) registerMessages(bg *backgroundTasks) {
	r, db, cfg := api.engine, api.db, api.cfg

	messageHandler := handlers.NewMessageHandler(db, services.NewNotificationService(db, cfg.JPushAppKey, cfg.JPushMasterSecret))
	messageHandler.SetUploadDir(cfg.UploadDir)
	messageHandler.SetSecurityEventService(api.security.events)
	emojiFavoriteService := services.NewEmojiFavoriteService(db, cfg.UploadDir)
	emojiFavoriteHandler := handlers.NewEmojiFavoriteHandler(emojiFavoriteService)

	// 私信路由

	messages := r.Group("/api/messages")
	messages.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		messages.GET("/conversations", messageHandler.GetConversations)
		messages.GET("/events", messageHandler.Events)
		messages.GET("/files/:file_id", messageHandler.ServePrivateFile)
		messages.GET("/users/:target_user_id/conversation", messageHandler.GetConversationWithUser)
		messages.GET("/conversations/:id", messageHandler.GetMessages)
		messages.GET("/:user_id/send-state", messageHandler.GetSendState)
		// 只有"发出私信"是发布内容；已读标记、会话拉取不触发社区规则确认。
		messages.POST("/:user_id", middleware.RequireCommunityRules(db), api.resourceWrite("", messageHandler.CanReplayMessage), messageHandler.Send)
		messages.POST("/conversations/:id/read", api.resourceWrite(":id", messageHandler.CanReplayRead), messageHandler.MarkRead)
		messages.GET("/unread_count", messageHandler.GetUnreadCount)
	}

	// 账号级自定义表情收藏路由。
	emojiPackService := registerEmojiPackRoutes(r, db, cfg.UploadDir, cfg.JWTSecret)
	bg.wg.Go(func() { emojiPackService.Maintain(bg.ctx) })
	themePackService := registerThemePackRoutes(r, db, cfg.UploadDir, cfg.JWTSecret)
	bg.wg.Go(func() { themePackService.Maintain(bg.ctx) })

	emojiFavorites := r.Group("/api/emoji/favorites")
	emojiFavorites.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency())
	{
		emojiFavorites.GET("", emojiFavoriteHandler.List)
		emojiFavorites.POST("", emojiFavoriteHandler.Create)
		emojiFavorites.POST("/from-message", emojiFavoriteHandler.CreateFromMessage)
		emojiFavorites.POST("/from-public-image", emojiFavoriteHandler.CreateFromPublicImage)
		emojiFavorites.GET("/:id/file", emojiFavoriteHandler.ServeFile)
		emojiFavorites.GET("/:id/thumbnail", emojiFavoriteHandler.ServeThumbnail)
		emojiFavorites.DELETE("/:id", emojiFavoriteHandler.Delete)
	}
}
