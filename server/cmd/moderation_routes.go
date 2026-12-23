package main

import (
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

func (api routes) registerModeration(community communityHandlers) {
	r, db, cfg := api.engine, api.db, api.cfg

	reportHandler := handlers.NewReportHandler(db)

	// 举报路由

	reports := r.Group("/api/reports")
	reports.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		reports.POST("", api.resourceWrite("", reportHandler.CanReplayReport), reportHandler.Create)
	}

	reportsAdmin := reports.Group("")
	reportsAdmin.Use(middleware.AdminMiddleware(), api.idempotency())
	{
		reportsAdmin.GET("", reportHandler.GetList)
		reportsAdmin.PUT("/:id/handle", reportHandler.Handle)
	}

	// 治理隐藏帖子整改复审（管理员）。
	rectificationAdmin := r.Group("/api/admin/rectification-reviews")
	rectificationAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		rectificationAdmin.GET("", community.governance.ListRectification)
		rectificationAdmin.POST("/:id/:decision", community.governance.ResolveRectification)
	}

	// 公众法庭已退役；只保留历史记录的鉴权读取和管理员收尾。
	r.GET("/api/appeals/public", handlers.RetiredCourt)

	appeals := r.Group("/api/appeals", middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		appeals.POST("/post/:id", api.idempotency(), handlers.RetiredCourt)
		appeals.POST("/report/:id", api.idempotency(), handlers.RetiredCourt)
		appeals.POST("/:id/vote", api.idempotency(), handlers.RetiredCourt)
		appeals.POST("/:id/recuse", api.idempotency(), handlers.RetiredCourt)
		appeals.GET("", community.appeals.GetList)
		appeals.GET("/:id/evidence/files/:file_id", community.appeals.GetEvidenceFile)
		appeals.GET("/:id", community.appeals.GetOne)
	}
}

func (api routes) registerViolations(teacherHandler *handlers.TeacherHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	// 违规管理

	violation := r.Group("/api/violations")
	violation.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		violation.GET("", teacherHandler.GetViolations)
		violation.POST("/:id/appeal", api.idempotency(), teacherHandler.AppealViolation)
	}

	violationAdmin := violation.Group("")
	violationAdmin.Use(middleware.AdminMiddleware(), api.idempotency())
	{
		violationAdmin.POST("", teacherHandler.AddViolation)
		violationAdmin.PUT("/:id/appeal", teacherHandler.HandleAppeal)
	}

	// 管理员违规列表使用独立资源路径，普通用户接口永远只返回当前用户记录。
	adminViolations := r.Group("/api/admin/violations")
	adminViolations.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		adminViolations.GET("", teacherHandler.GetAdminViolations)
		adminViolations.POST("", teacherHandler.AddViolation)
		adminViolations.PUT("/:id/appeal", teacherHandler.HandleAppeal)
	}
}
