package main

import (
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

func (api routes) registerMajors() {
	r, db, cfg := api.engine, api.db, api.cfg

	majorHandler := handlers.NewMajorHandler(db)

	// 专业榜路由

	major := r.Group("/api/majors")
	{
		major.GET("", majorHandler.GetList)
	}

	majorAdmin := major.Group("")
	majorAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		majorAdmin.GET("/pending", majorHandler.GetPending)
		majorAdmin.PUT("/:id/verify", majorHandler.Verify)
		majorAdmin.DELETE("/:id/reject", majorHandler.Reject)
		majorAdmin.DELETE("/:id", majorHandler.DeleteMajor)
	}

	majorAuth := major.Group("")
	majorAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency())
	{
		majorAuth.GET("/:id", majorHandler.GetDetail)
		majorAuth.POST("", majorHandler.Create)
		majorAuth.POST("/:id/rate", majorHandler.Rate)
		majorAuth.DELETE("/rating/:id", majorHandler.DeleteRating)
		majorAuth.PUT("/ratings/:id/vote", majorHandler.VoteRating)
	}
}
