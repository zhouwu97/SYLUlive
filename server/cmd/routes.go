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

// 写入幂等必须放在该路由的全部身份、角色、社区和功能权限检查之后。
func (api routes) idempotency() gin.HandlerFunc {
	return middleware.IdempotencyMiddlewareWithJWT(api.db, api.cfg.JWTSecret)
}

func (api routes) resourceWrite(field string, check middleware.ReplayCheck) gin.HandlerFunc {
	return middleware.IdempotencyWithReplayCheck(api.db, api.cfg.JWTSecret, field, check)
}

// 仅用于路由权限即完整读取权限的回执。返回资源对象时使用 resourceWrite。
func (api routes) receiptWrite() gin.HandlerFunc {
	return middleware.IdempotencyForReceipt(api.db, api.cfg.JWTSecret)
}
