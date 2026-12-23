package main

import (
	"log"
	"net/http"
	"time"

	"shenliyuan/internal/ai"
	"shenliyuan/internal/campuscats"
	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/services"
)

func newCampusCatVisionProvider(cfg *config.Config) (*ai.OpenAICompatibleProvider, error) {
	if cfg.AIVisionModel == "" {
		return nil, nil
	}
	// 猫照仅发往识图专用网关；不借用聊天凭据，也不跟随外部重定向。
	return ai.NewOpenAICompatibleProvider(cfg.AIVisionBaseURL, cfg.AIVisionAPIKey, cfg.AIVisionModel, "", &http.Client{
		Timeout:       time.Duration(cfg.AIRequestTimeoutSeconds) * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	})
}

func (api routes) registerCampusCats(bg *backgroundTasks) {
	r, db, cfg := api.engine, api.db, api.cfg

	if cfg.CampusCatsEnabled {
		if err := campuscats.Migrate(db); err != nil {
			log.Fatalf("校园猫 PostgreSQL 迁移失败: %v", err)
		}
		vision, visionErr := newCampusCatVisionProvider(cfg)
		if visionErr != nil {
			log.Println("校园猫视觉配置不完整或无效，识图关闭")
		}
		bg.waitFor = append(bg.waitFor, campuscats.Register(bg.ctx, r, db, cfg.JWTSecret, vision))
	}
}

func (api routes) registerLottery() {
	r, db, cfg := api.engine, api.db, api.cfg

	lotteryHandler := handlers.NewLotteryHandler(db)

	// 抽奖路由（统一要求登录访问）

	lotteryGroup := r.Group("/api/lottery")
	lotteryGroup.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		lotteryGroup.GET("/current", lotteryHandler.GetCurrent)
		lotteryGroup.GET("/history", lotteryHandler.GetHistory)
		lotteryGroup.POST("/:id/join", api.resourceWrite(":id", lotteryHandler.CanReplayJoin), lotteryHandler.Join)
		lotteryGroup.POST("/:id/boost", lotteryHandler.Boost)
	}

	lotteryAdminGroup := r.Group("/api/admin/lottery")
	lotteryAdminGroup.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.SuperAdminMiddleware(), api.receiptWrite())
	{
		lotteryAdminGroup.POST("/:id/draw", lotteryHandler.Draw)
	}
}

func (api routes) registerCampus(campusSyncServices []*services.CampusSyncService) {
	r, db, cfg := api.engine, api.db, api.cfg

	campusArticleHandler := handlers.NewCampusArticleHandler(db, campusSyncServices...)
	campusCalendarHandler := handlers.NewCampusCalendarHandler(db)
	classPeriodProfileHandler := handlers.NewClassPeriodProfileHandler(db)

	// 校园资讯公开只读路由

	campus := r.Group("/api/campus")
	{
		campus.GET("/articles/latest", campusArticleHandler.GetLatest)
		campus.GET("/articles", campusArticleHandler.List)
		campus.GET("/articles/:id", campusArticleHandler.GetDetail)
	}

	campusCalendars := r.Group("/api/campus-calendars")
	{
		campusCalendars.GET("/current", campusCalendarHandler.GetCurrent)
		campusCalendars.GET("/:academic_year", campusCalendarHandler.GetByAcademicYear)
	}

	calendarAdmin := r.Group("/api/admin/campus-calendars")
	calendarAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		calendarAdmin.POST("/preview", campusCalendarHandler.Preview)
		calendarAdmin.POST("", campusCalendarHandler.CreateDraft)
		calendarAdmin.POST("/:id/publish", campusCalendarHandler.Publish)
		calendarAdmin.POST("/:id/archive", campusCalendarHandler.Archive)
	}

	classPeriodAdmin := r.Group("/api/admin/class-period-profiles")
	classPeriodAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		classPeriodAdmin.POST("", classPeriodProfileHandler.Create)
		classPeriodAdmin.GET("", classPeriodProfileHandler.List)
		// 发布动作在 Handler 内再次校验 super_admin。
		classPeriodAdmin.POST("/:id/publish", classPeriodProfileHandler.Publish)
	}
}
