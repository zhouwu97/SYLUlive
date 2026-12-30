package main

import (
	"log"
	"log/slog"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"shenliyuan/internal/campuscats"
	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/services"
)

func newRouter(db *gorm.DB, cfg *config.Config, securityEvents *services.SecurityEventService) *gin.Engine {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{
		Level: slog.LevelInfo,
	})))
	r := gin.New()
	r.Use(middleware.RequestTraceMiddleware(), gin.Recovery())
	if err := r.SetTrustedProxies(cfg.TrustedProxyCIDRs); err != nil {
		log.Fatal("配置可信代理网段失败:", err)
	}
	if cfg.SecurityBlockEnabled {
		log.Println("安全来源封禁已启用；数据库异常时按 fail-open 处理并暴露 degraded 健康状态")
		r.Use(middleware.SecurityBlockMiddleware(securityEvents))
	} else {
		log.Println("安全来源封禁当前关闭：请完成 schema smoke 与真实 IP 验收后设置 SECURITY_BLOCK_ENABLED=true")
	}

	// CORS 仅允许显式配置的可信来源，生产环境不能反射任意 Origin。
	allowedOrigins := make(map[string]struct{})
	var allowedOriginList []string
	addAllowedOrigin := func(origin string) {
		if origin = strings.TrimSpace(origin); origin != "" {
			if _, exists := allowedOrigins[origin]; !exists {
				allowedOrigins[origin] = struct{}{}
				allowedOriginList = append(allowedOriginList, origin)
			}
		}
	}
	for _, origin := range strings.Split(os.Getenv("CORS_ALLOW_ORIGINS"), ",") {
		addAllowedOrigin(origin)
	}
	if len(allowedOrigins) == 0 && os.Getenv("GIN_MODE") != "release" {
		addAllowedOrigin("http://localhost:3000")
		addAllowedOrigin("http://localhost:8080")
	}
	r.Use(func(c *gin.Context) {
		c.Writer.Header().Add("Vary", "Origin")
		origin := c.GetHeader("Origin")
		if origin != "" {
			if _, allowed := allowedOrigins[origin]; !allowed {
				if c.Request.Method == "OPTIONS" {
					c.AbortWithStatus(http.StatusForbidden)
					return
				}
				c.Next()
				return
			}
			c.Header("Access-Control-Allow-Origin", origin)
			c.Header("Access-Control-Allow-Credentials", "true")
		}

		c.Header("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")

		c.Header("Access-Control-Allow-Headers", "Content-Type, Authorization, Idempotency-Key, X-Expected-App-User, X-Request-ID, X-Requested-With, X-Auth-Transport, X-App-Platform, X-App-Channel, X-App-Version-Name, X-App-Version-Code")
		c.Header("Access-Control-Expose-Headers", "X-Request-ID")

		if c.Request.Method == "OPTIONS" {

			c.AbortWithStatus(204)

			return

		}

		c.Next()

	})
	// CORS 只控制浏览器读取响应；写入还必须校验 Origin，并兼容显式允许的独立 Web 入口。
	r.Use(middleware.BrowserOriginGuard(allowedOriginList...))
	// 公开高成本读取接口单独限流，避免把读滥用塞进来源封禁查询，
	// 也避免攻击者用大量 GET 请求直接放大帖子和搜索查询。
	r.Use(middleware.ReadAbuseRateLimitMiddleware(
		120,
		time.Minute,
		"/api/search",
		"/api/topics/search",
		"/api/topics/recommend",
	))

	// 学校个人能力退役闸门必须先于版本检查、请求体限制和幂等性读取，
	// 确保旧教务请求连 body 都不会进入 Go 处理链路。
	r.Use(middleware.SchoolAuthorityRetirementGate(cfg.SchoolAuthorityRetired))
	r.Use(middleware.SchoolLegacySecretsFreezeGate(cfg.SchoolLegacySecretsFrozen))

	// 私聊整体下线闸门同样前置：关闭期间私聊请求不进入认证、版本检查和幂等读取，
	// 保证旧客户端无法通过任何 /api/messages 路径读写内容或建立实时通道。
	r.Use(middleware.PrivateChatRetirementGate(cfg.PrivateChatDisabled))

	// 法律页面无需登录和客户端版本头，供浏览器、下载页和分享页访问。
	registerLegalDocumentRoutes(r)
	// 公共表情使用内容寻址 ID，可长期缓存且不依赖登录态或版本请求头。
	r.GET("/stickers/:id", handlers.ServeSticker)
	r.HEAD("/stickers/:id", handlers.ServeSticker)

	// 最低支持版本拦截位于 CORS 之后、业务路由之前。公开更新接口和迁移期
	// 登录接口由中间件内部放行，避免用户在被拦截后无法获得新安装包。
	r.Use(middleware.AppVersionMiddleware(
		db,
		cfg.AppUpdateEnforcementEnabled,
		cfg.AllowMissingVersionHeaders,
	))
	// 全局请求体上限必须先于幂等性读取和业务 multipart 解析；特殊上传路径
	// 使用独立上限，普通 JSON 请求保持 1 MiB。
	r.Use(middleware.RequestBodyLimitMiddleware(
		1<<20,
		middleware.BodyLimitRule{Prefix: "/api/upload", Limit: cfg.MaxFileSize + 2<<20},
		middleware.BodyLimitRule{Prefix: "/api/upload_multiple", Limit: 9*cfg.MaxFileSize + 5<<20},
		// 机器人图片走独立上传接口，与 handler 内的 MaxBytesReader 保持同一上限。
		middleware.BodyLimitRule{Prefix: "/api/integrations/v1/bot/media", Limit: (4 << 20) + (64 << 10)},
		middleware.BodyLimitRule{Prefix: "/api/emoji/submissions", Limit: services.EmojiPackMaxUploadBytes},
		middleware.BodyLimitRule{Prefix: "/api/themes/submissions", Limit: services.ThemePackMaxRequestBodyBytes},
		middleware.BodyLimitRule{Prefix: "/api/super/gift-skins", Limit: giftSkinBodyLimit},
		middleware.BodyLimitRule{Prefix: "/api/super/gift-media", Limit: giftMediaBodyLimit},
		middleware.BodyLimitRule{Prefix: "/api/exam-papers", Limit: services.ExamPaperMaxRequestBodySize},
		middleware.BodyLimitRule{Prefix: "/api/admin/ai/knowledge/import", Limit: 9 << 20},
		middleware.BodyLimitRule{Prefix: "/api/ai/schedule-import", Limit: handlers.ScheduleImportBodyLimit},
		middleware.BodyLimitRule{Prefix: "/api/ai/exam-import", Limit: handlers.ScheduleImportBodyLimit},
		middleware.BodyLimitRule{Prefix: "/api/campus-cats/recognitions", Limit: campuscats.BodyLimit},
		middleware.BodyLimitRule{Prefix: "/api/super/app-releases", Limit: cfg.AppReleaseMaxSize + 2<<20},
	))
	return r
}
