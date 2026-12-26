package main

import (
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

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
	g.PUT("/washers", writes, h.Place)

	admin := api.engine.Group("/api/admin/laundry", auth, middleware.AdminMiddleware())
	admin.GET("/washers", h.List)
	admin.POST("/buildings", writes, h.Building)
	admin.PATCH("/buildings/:id", writes, h.Building)
	admin.PUT("/washers", writes, h.Place)
	admin.DELETE("/washers", writes, h.Remove)
}
