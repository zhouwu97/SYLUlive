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
}
