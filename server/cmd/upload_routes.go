package main

import (
	"log"

	"gorm.io/gorm"

	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
)

func newUploadHandler(db *gorm.DB, cfg *config.Config, integrationHandler *handlers.IntegrationHandler) *handlers.UploadHandler {
	uploadHandler := handlers.NewUploadHandler(cfg.UploadDir, cfg.MaxFileSize, db)
	if integrationHandler != nil {
		integrationHandler.SetBotUploader(uploadHandler)
	}
	uploadProtectionConfig := services.UploadProtectionConfig{
		PerMinuteCountLimit:   cfg.UploadPerMinuteCountLimit,
		HourlyBytesLimit:      cfg.UploadHourlyBytesLimit,
		TemporaryUserCount:    cfg.UploadTemporaryUserCount,
		TemporaryUserBytes:    cfg.UploadTemporaryUserBytes,
		TemporaryGlobalBytes:  cfg.UploadTemporaryGlobalBytes,
		DiskWarnPercent:       cfg.UploadDiskWarnPercent,
		DiskSeverePercent:     cfg.UploadDiskSeverePercent,
		DiskCriticalPercent:   cfg.UploadDiskCriticalPercent,
		FailClosedOnDiskCheck: cfg.ReleaseMode,
	}
	if err := uploadProtectionConfig.Validate(); err != nil {
		log.Fatalf("上传保护配置无效: %v", err)
	}
	uploadHandler.SetUploadProtection(services.NewUploadProtection(db, cfg.UploadDir, uploadProtectionConfig))

	return uploadHandler
}

func (api routes) registerPublicFiles(uploadHandler *handlers.UploadHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	// 静态文件服务
	r.GET("/uploads/*filepath", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), uploadHandler.ServePublic)
	r.HEAD("/uploads/*filepath", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), uploadHandler.ServePublic)
}

func (api routes) registerUploads(uploadHandler *handlers.UploadHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	// 上传路由
	r.POST("/api/upload", middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency(), uploadHandler.Upload)
	r.POST("/api/upload_multiple", middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency(), uploadHandler.UploadMultiple)
}

func (api routes) registerIntegrations() *handlers.IntegrationHandler {
	r, db, cfg := api.engine, api.db, api.cfg

	var integrationHandler *handlers.IntegrationHandler
	if cfg.IntegrationsEnabled {
		integrationHandler = handlers.NewIntegrationHandler(db, handlers.IntegrationOptions{
			PublicOrigin: cfg.IntegrationPublicOrigin, ProposalsEnabled: cfg.IntegrationProposalsEnabled, OwnerPublishEnabled: cfg.IntegrationOwnerPublishEnabled,
			AutoReplyEnabled:    cfg.IntegrationAutoReplyEnabled,
			AutoPostEnabled:     cfg.IntegrationAutoPostEnabled,
			PersonalDataEnabled: cfg.IntegrationPersonalDataEnabled,
			AfterReplyCommit: func(n models.Notification) {
				handlers.SendJPushNotification(cfg.JPushAppKey, cfg.JPushMasterSecret, db, n.UserID, n.FromUID, n.RelatedID, n.PostID, n.Content)
			},
		})
		integrationHandler.Register(r, cfg.JWTSecret)
	}

	return integrationHandler
}
