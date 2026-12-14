package main

import (
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

func (api routes) registerWaterSections() {
	r, db, cfg := api.engine, api.db, api.cfg

	waterSectionHandler := handlers.NewWaterSectionHandler(db)
	waterModeratorHandler := handlers.NewWaterModeratorHandler(db)
	waterModerationHandler := handlers.NewWaterModerationHandler(db)

	// 水帖版块读取接口（公开，可选鉴权）

	waterPublic := r.Group("/api/water/sections")
	waterPublic.Use(middleware.OptionalAuthMiddleware(db, cfg.JWTSecret))
	{
		waterPublic.GET("", waterSectionHandler.List)
		waterPublic.GET("/:slug", waterSectionHandler.Get)
		waterPublic.GET("/:slug/level-titles", waterSectionHandler.GetLevelTitles)
	}

	// 水帖版块关注相关（需要登录）
	waterFollow := r.Group("/api/water/sections")
	waterFollow.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		// 注意: /followed 必须在 /:slug 之前以防冲突
		waterFollow.GET("/followed", waterSectionHandler.GetFollowedSections)
		waterFollow.GET("/:slug/my-level", waterSectionHandler.GetMyLevel)
		waterFollow.POST("/:slug/follow", waterSectionHandler.Follow)
		waterFollow.DELETE("/:slug/follow", waterSectionHandler.Unfollow)
		waterFollow.GET("/:slug/my-permission", waterModeratorHandler.MyPermission)
	}

	// 水帖版主管理接口（仅 admin/super_admin）
	adminWater := r.Group("/api/admin/water/sections/:slug/moderators")
	adminWater.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
	{
		adminWater.GET("", waterModeratorHandler.GetModerators)
		adminWater.POST("", waterModeratorHandler.AssignModerator)
		adminWater.PATCH("/:moderator_id", waterModeratorHandler.UpdateModerator)
		adminWater.DELETE("/:moderator_id", waterModeratorHandler.RevokeModerator)
	}

	adminWaterReviews := r.Group("/api/admin/water/section-icon-reviews")
	adminWaterReviews.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
	{
		adminWaterReviews.GET("", waterSectionHandler.AdminListSectionIconReviews)
		adminWaterReviews.POST("/:id/approve", waterSectionHandler.AdminApproveSectionIconReview)
		adminWaterReviews.POST("/:id/reject", waterSectionHandler.AdminRejectSectionIconReview)
	}

	// 水帖版块内容管理接口（登录后，权限由 handler 内部判断）
	waterMod := r.Group("/api/water/sections/:slug")
	waterMod.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		waterMod.PATCH("", waterSectionHandler.Update)
		waterMod.PATCH("/level-titles", waterSectionHandler.UpdateLevelTitles)
		waterMod.POST("/tags", waterSectionHandler.CreateTag)
		waterMod.PATCH("/tags/:tag_id/status", waterSectionHandler.UpdateTagStatus)
		waterMod.PATCH("/tags/:tag_id", waterSectionHandler.UpdateTag)
		waterMod.POST("/posts/:post_id/pin", waterModerationHandler.PinPost)
		waterMod.DELETE("/posts/:post_id/pin", waterModerationHandler.UnpinPost)
		waterMod.POST("/posts/:post_id/feature", waterModerationHandler.FeaturePost)
		waterMod.DELETE("/posts/:post_id/feature", waterModerationHandler.UnfeaturePost)
		waterMod.DELETE("/posts/:post_id/moderate", waterModerationHandler.DeletePost)
		waterMod.POST("/posts/:post_id/restore", waterModerationHandler.RestorePost)
		waterMod.POST("/users/:user_id/mute", waterModerationHandler.MuteUser)
		waterMod.DELETE("/users/:user_id/mute", waterModerationHandler.UnmuteUser)
		waterMod.GET("/mutes", waterModerationHandler.ListMutes)
		waterMod.GET("/moderation/logs", waterModerationHandler.ListLogs)
		// 版块图标提交是含有文字与图片、会公开展示的用户内容，需与帖子同门禁。
		waterMod.POST("/icon-review", middleware.RequireCommunityRules(db), waterSectionHandler.SubmitSectionIconReview)
		waterMod.GET("/icon-review/current", waterSectionHandler.GetCurrentSectionIconReview)
		waterMod.POST("/icon-review/:id/cancel", middleware.RequireCommunityRules(db), waterSectionHandler.CancelSectionIconReview)
	}
}

func (api routes) registerTeams(waterTeamHandler *handlers.WaterTeamHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	waterTeam := r.Group("/api/water/team")
	waterTeam.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))
	{
		waterTeam.POST("/recruitments/:id/apply", waterTeamHandler.Apply)
		waterTeam.GET("/recruitments/:id/applications", waterTeamHandler.GetRecruitmentApplications)
		waterTeam.POST("/applications/:id/accept", waterTeamHandler.Accept)
		waterTeam.POST("/applications/:id/reject", waterTeamHandler.Reject)
		waterTeam.POST("/applications/:id/cancel", waterTeamHandler.Cancel)
		waterTeam.POST("/applications/:id/leave", waterTeamHandler.Leave)
		waterTeam.POST("/applications/:id/remove", waterTeamHandler.Remove)
		waterTeam.GET("/my_applications", waterTeamHandler.GetMyApplications)
		waterTeam.PATCH("/recruitments/:id/status", waterTeamHandler.UpdateRecruitmentStatus)
	}

	// 独立组队 API — /api/team/...
	teamAuth := r.Group("/api/team")
	teamAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))
	{
		teamAuth.POST("/recruitments", waterTeamHandler.CreateTeamRecruitment)
		teamAuth.PATCH("/recruitments/:id", waterTeamHandler.UpdateTeamRecruitment)
		teamAuth.DELETE("/recruitments/:id", waterTeamHandler.DeleteTeamRecruitment)
		teamAuth.GET("/recruitments/mine", waterTeamHandler.GetMyTeamRecruitments)
		// 申请相关（复用旧 Handler 方法）
		teamAuth.POST("/recruitments/:id/apply", waterTeamHandler.Apply)
		teamAuth.GET("/recruitments/:id/applications", waterTeamHandler.GetRecruitmentApplications)
		teamAuth.POST("/applications/:id/accept", waterTeamHandler.Accept)
		teamAuth.POST("/applications/:id/reject", waterTeamHandler.Reject)
		teamAuth.POST("/applications/:id/cancel", waterTeamHandler.Cancel)
		teamAuth.POST("/applications/:id/leave", waterTeamHandler.Leave)
		teamAuth.POST("/applications/:id/remove", waterTeamHandler.Remove)
		teamAuth.GET("/my_applications", waterTeamHandler.GetMyApplications)
		teamAuth.PATCH("/recruitments/:id/status", waterTeamHandler.UpdateRecruitmentStatus)
	}

	teamPublic := r.Group("/api/team")
	{
		// 静态 mine 路由须先注册，避免与 :id 参数路由冲突。
		// 公开读取使用可选鉴权，以便返回登录用户专属状态。
		teamPublic.GET("/recruitments", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), waterTeamHandler.ListTeamRecruitments)
		teamPublic.GET("/recruitments/:id", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), waterTeamHandler.GetTeamRecruitment)
	}
}
