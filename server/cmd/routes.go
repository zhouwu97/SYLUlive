package main

import (
	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"shenliyuan/internal/config"
	"shenliyuan/internal/middleware"
)

// 所有路由组使用同一个引擎和鉴权配置。只在组间共享需要复用的处理器。
type routes struct {
	engine   *gin.Engine
	db       *gorm.DB
	cfg      *config.Config
	security securityServices
}

func (api routes) withSchoolRetirement(handlers ...gin.HandlerFunc) []gin.HandlerFunc {
	if api.cfg.SchoolAuthorityRetired {
		return append([]gin.HandlerFunc{middleware.SchoolAuthorityRetiredMiddleware}, handlers...)
	}
	return handlers
}
