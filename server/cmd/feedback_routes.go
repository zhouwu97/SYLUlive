package main

import (
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/services"
)

func (api routes) registerFeedback() {
	r, db, cfg := api.engine, api.db, api.cfg

	feedbackHandler := handlers.NewFeedbackHandler(db, cfg.UploadDir, cfg.JWTSecret)
	feedbackTicketHandler := handlers.NewFeedbackTicketHandler(db, cfg.UploadDir, services.NewNotificationService(db, cfg.JPushAppKey, cfg.JPushMasterSecret))
	feedbackHandler.SetSecurityEventService(api.security.events)
	feedbackTicketHandler.SetSecurityEventService(api.security.events)

	// 用户反馈路由（旧版兼容）
	r.POST("/api/feedback", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), middleware.IdempotencyForOptionalAuth(db, cfg.JWTSecret), feedbackHandler.Submit)

	// 反馈工单系统（用户端）
	feedback := r.Group("/api/feedback", middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		feedback.POST("/tickets", api.resourceWrite("ticket", feedbackTicketHandler.CanReplayTicket), feedbackTicketHandler.CreateTicket)
		feedback.GET("/tickets", feedbackTicketHandler.ListMyTickets)
		feedback.GET("/tickets/unread-count", feedbackTicketHandler.GetUnreadCount)
		feedback.GET("/tickets/:id", feedbackTicketHandler.GetTicketDetail)
		feedback.POST("/tickets/:id/messages", api.resourceWrite("message", feedbackTicketHandler.CanReplayTicketMessage), feedbackTicketHandler.AddMessage)
		feedback.POST("/tickets/:id/reopen", api.resourceWrite("ticket", feedbackTicketHandler.CanReplayTicket), feedbackTicketHandler.ReopenTicket)
		feedback.POST("/tickets/:id/confirm-resolved", api.resourceWrite("ticket", feedbackTicketHandler.CanReplayTicket), feedbackTicketHandler.ConfirmResolved)
		feedback.GET("/attachments/:file_id", feedbackTicketHandler.ServeAttachment)
	}

	// 反馈工单系统（管理员端）
	feedbackAdmin := r.Group("/api/admin/feedback")
	feedbackAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.resourceWrite("ticket", feedbackTicketHandler.CanReplayAdminTicket))
	{
		feedbackAdmin.GET("/tickets", feedbackTicketHandler.AdminListTickets)
		feedbackAdmin.GET("/tickets/stats", feedbackTicketHandler.AdminGetStats)
		feedbackAdmin.GET("/assignees", feedbackTicketHandler.AdminListAssignees)
		feedbackAdmin.GET("/tickets/:id", feedbackTicketHandler.AdminGetTicketDetail)
		feedbackAdmin.POST("/tickets/:id/messages", feedbackTicketHandler.AdminAddMessage)
		feedbackAdmin.PATCH("/tickets/:id/status", feedbackTicketHandler.AdminUpdateStatus)
		feedbackAdmin.POST("/tickets/:id/request-info", feedbackTicketHandler.AdminRequestInfo)
		feedbackAdmin.PATCH("/tickets/:id/assignee", feedbackTicketHandler.AdminUpdateAssignee)
	}

	// 教程页面路由（公开读，管理员写）

	tutorialHandler := handlers.NewTutorialHandler(db)
	r.GET("/api/tutorial/:key", tutorialHandler.Get)
	r.PUT("/api/tutorial/:key", middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency(), tutorialHandler.Update)
}
