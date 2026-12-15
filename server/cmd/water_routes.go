package main

import (
	"github.com/gin-gonic/gin"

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
	waterFollow.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency())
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
	adminWater.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		adminWater.GET("", waterModeratorHandler.GetModerators)
		adminWater.POST("", waterModeratorHandler.AssignModerator)
		adminWater.PATCH("/:moderator_id", waterModeratorHandler.UpdateModerator)
		adminWater.DELETE("/:moderator_id", waterModeratorHandler.RevokeModerator)
	}

	adminWaterReviews := r.Group("/api/admin/water/section-icon-reviews")
	adminWaterReviews.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		adminWaterReviews.GET("", waterSectionHandler.AdminListSectionIconReviews)
		adminWaterReviews.POST("/:id/approve", waterSectionHandler.AdminApproveSectionIconReview)
		adminWaterReviews.POST("/:id/reject", waterSectionHandler.AdminRejectSectionIconReview)
	}

	// 水帖版块内容管理接口（登录后，权限由 handler 内部判断）
	waterMod := r.Group("/api/water/sections/:slug")
	waterMod.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		waterMod.PATCH("", api.resourceWrite("section", waterSectionHandler.CanReplaySection), waterSectionHandler.Update)
		waterMod.PATCH("/level-titles", api.idempotency(), waterSectionHandler.UpdateLevelTitles)
		waterMod.POST("/tags", api.idempotency(), waterSectionHandler.CreateTag)
		waterMod.PATCH("/tags/:tag_id/status", api.idempotency(), waterSectionHandler.UpdateTagStatus)
		waterMod.PATCH("/tags/:tag_id", api.idempotency(), waterSectionHandler.UpdateTag)
		waterMod.POST("/posts/:post_id/pin", api.idempotency(), waterModerationHandler.PinPost)
		waterMod.DELETE("/posts/:post_id/pin", api.idempotency(), waterModerationHandler.UnpinPost)
		waterMod.POST("/posts/:post_id/feature", api.idempotency(), waterModerationHandler.FeaturePost)
		waterMod.DELETE("/posts/:post_id/feature", api.idempotency(), waterModerationHandler.UnfeaturePost)
		waterMod.DELETE("/posts/:post_id/moderate", api.idempotency(), waterModerationHandler.DeletePost)
		waterMod.POST("/posts/:post_id/restore", api.idempotency(), waterModerationHandler.RestorePost)
		waterMod.POST("/users/:user_id/mute", api.idempotency(), waterModerationHandler.MuteUser)
		waterMod.DELETE("/users/:user_id/mute", api.idempotency(), waterModerationHandler.UnmuteUser)
		waterMod.GET("/mutes", waterModerationHandler.ListMutes)
		waterMod.GET("/moderation/logs", waterModerationHandler.ListLogs)
		// 版块图标提交是含有文字与图片、会公开展示的用户内容，需与帖子同门禁。
		waterMod.POST("/icon-review", middleware.RequireCommunityRules(db), api.idempotency(), waterSectionHandler.SubmitSectionIconReview)
		waterMod.GET("/icon-review/current", waterSectionHandler.GetCurrentSectionIconReview)
		waterMod.POST("/icon-review/:id/cancel", middleware.RequireCommunityRules(db), api.idempotency(), waterSectionHandler.CancelSectionIconReview)
	}
}

func (api routes) registerTeams(waterTeamHandler *handlers.WaterTeamHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	team := r.Group("/api/team", middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))
	team.POST("/recruitments", api.resourceWrite("recruitment", waterTeamHandler.CanReplayRecruitment), waterTeamHandler.CreateTeamRecruitment)
	team.PATCH("/recruitments/:id", api.resourceWrite(":id", waterTeamHandler.CanReplayRecruitment), waterTeamHandler.UpdateTeamRecruitment)
	team.DELETE("/recruitments/:id", api.resourceWrite(":id", waterTeamHandler.CanReplayRecruitment), waterTeamHandler.DeleteTeamRecruitment)
	team.GET("/recruitments/mine", waterTeamHandler.GetMyTeamRecruitments)

	// 两个入口共用同一套申请人、队长和招募权限。
	waterTeam := r.Group("/api/water/team", middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))
	for _, group := range []*gin.RouterGroup{waterTeam, team} {
		owner := api.resourceWrite(":id", waterTeamHandler.CanReplayApplicationReview)
		applicant := api.resourceWrite(":id", waterTeamHandler.CanReplayApplication)
		group.POST("/recruitments/:id/apply", api.resourceWrite("", waterTeamHandler.CanReplayApplication), waterTeamHandler.Apply)
		group.GET("/recruitments/:id/applications", waterTeamHandler.GetRecruitmentApplications)
		group.POST("/applications/:id/accept", owner, waterTeamHandler.Accept)
		group.POST("/applications/:id/reject", owner, waterTeamHandler.Reject)
		group.POST("/applications/:id/cancel", applicant, waterTeamHandler.Cancel)
		group.POST("/applications/:id/leave", applicant, waterTeamHandler.Leave)
		group.POST("/applications/:id/remove", owner, waterTeamHandler.Remove)
		group.GET("/my_applications", waterTeamHandler.GetMyApplications)
		group.PATCH("/recruitments/:id/status", api.resourceWrite(":id", waterTeamHandler.CanReplayRecruitment), waterTeamHandler.UpdateRecruitmentStatus)
	}

	teamPublic := r.Group("/api/team")
	{
		// 静态 mine 路由须先注册，避免与 :id 参数路由冲突。
		// 公开读取使用可选鉴权，以便返回登录用户专属状态。
		teamPublic.GET("/recruitments", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), waterTeamHandler.ListTeamRecruitments)
		teamPublic.GET("/recruitments/:id", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), waterTeamHandler.GetTeamRecruitment)
	}
}
