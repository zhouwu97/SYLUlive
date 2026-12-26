package main

import (
	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

type routes struct {
	engine *gin.Engine
	db     *gorm.DB
	cfg    *config.Config
}

func (api routes) registerLaundry() {
	h := handlers.LaundryHandler{DB: api.db}
	auth := middleware.ConsentedAuth(api.db, api.cfg.JWTSecret)
	writes := middleware.LaundryWriteRateLimit()
	g := api.engine.Group("/api/laundry", auth)
	g.GET("", h.Home)
	g.GET("/live", h.Live)
	g.PUT("/observations", writes, h.Report)
	g.PUT("/share", writes, h.Share)
	g.DELETE("/share", writes, h.StopSharing)
	g.PUT("/subscription", writes, h.Subscribe)
	g.DELETE("/subscription", writes, h.Unsubscribe)
	g.POST("/lookup", h.Lookup)
	g.PUT("/building", writes, h.Bind)
	g.DELETE("/building", writes, h.Bind)
	g.POST("/washers", writes, h.Place)
	g.GET("/registrations", h.Registrations(false))
	g.PUT("/washers", writes, h.Place)

	admin := api.engine.Group("/api/admin/laundry", auth, middleware.AdminMiddleware())
	admin.GET("/washers", h.List)
	admin.GET("/registrations", h.Registrations(true))
	admin.POST("/registrations/:id/review", writes, h.Review)
	admin.POST("/buildings", writes, h.Building)
	admin.PATCH("/buildings/:id", writes, h.Building)
	admin.PUT("/washers", writes, h.Place)
	admin.DELETE("/washers", writes, h.Remove)

	dorm := api.engine.Group("/api/dorm", auth)
	dorm.GET("", h.DormHome)
	dorm.POST("/lookup", h.DormLookup)
	dorm.POST("/devices", writes, h.PlaceDorm)
	dorm.PUT("/devices/:id", writes, h.MoveDorm)

	dormAdmin := api.engine.Group("/api/admin/dorm", auth, middleware.AdminMiddleware())
	dormAdmin.GET("/pending", h.PendingDorm)
	dormAdmin.POST("/devices/:id/review", writes, h.ReviewDorm)
	dormAdmin.DELETE("/devices/:id", writes, h.RemoveDorm)
}
