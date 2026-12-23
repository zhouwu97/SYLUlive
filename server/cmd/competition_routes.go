package main

import (
	"log"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
)

func newCompetitionHandler(db *gorm.DB, cfg *config.Config) *handlers.CompetitionHandler {
	competitionHandler, competitionHandlerErr := handlers.NewCompetitionHandlerWithEvidenceStorage(
		db, cfg.CompetitionAwardEvidenceDir, cfg.MaxFileSize,
	)
	if competitionHandlerErr != nil {
		log.Fatal("初始化竞赛证明材料私有存储失败:", competitionHandlerErr)
	}
	// 排序追踪采样比例：只影响是否写追踪表，不影响任何候选结果与顺序。
	competitionHandler.SetRankTraceSample(cfg.CompetitionRankTraceSamplePercent)

	return competitionHandler
}

func (api routes) registerCompetitions(competitionHandler *handlers.CompetitionHandler) {
	r := api.engine

	competitions := r.Group("/api/competitions")
	{
		competitions.GET("/categories", competitionHandler.GetCategories)
		competitions.GET("/overview", competitionHandler.GetOverview)
		competitions.GET("/events", competitionHandler.ListEvents)
		competitions.GET("/events/:id", competitionHandler.GetEvent)
	}
}

func registerCompetitionAdmin(admin *gin.RouterGroup, cfg *config.Config, competitionHandler *handlers.CompetitionHandler) {
	admin.POST("/competitions/categories", competitionHandler.AdminCreateCategory)
	admin.PUT("/competitions/categories/:id", competitionHandler.AdminUpdateCategory)
	admin.DELETE("/competitions/categories/:id", competitionHandler.AdminDeleteCategory)
	admin.GET("/competitions/events", competitionHandler.AdminListEvents)
	admin.GET("/competitions/audience-options", competitionHandler.AdminCompetitionAudienceOptions)
	admin.GET("/competitions/overview", competitionHandler.AdminGetEventsOverview)
	admin.POST("/competitions/events/batch-action", competitionHandler.AdminBatchAction)
	admin.POST("/competitions/events", competitionHandler.AdminCreateEvent)
	admin.PUT("/competitions/events/:id", competitionHandler.AdminUpdateEvent)
	admin.DELETE("/competitions/events/:id", competitionHandler.AdminDeleteEvent)
	admin.POST("/competitions/events/:id/archive", competitionHandler.AdminArchiveEvent)
	admin.POST("/competitions/events/:id/publish", competitionHandler.AdminPublishEvent)
	admin.POST("/competitions/events/:id/restore", competitionHandler.AdminRestoreEvent)
	admin.POST("/competitions/events/:id/verify", competitionHandler.AdminVerifyEvent)
	admin.POST("/competitions/import-json/preview", competitionHandler.AdminImportJSONPreview)
	admin.POST("/competitions/import-json/commit", competitionHandler.AdminImportJSONCommit)
	if cfg.CompetitionCatalogV2Enabled {
		admin.POST("/competition-catalog/baseline/export", competitionHandler.AdminExportCompetitionCatalogBaseline)
		admin.POST("/competition-catalog/baseline/export-identity", competitionHandler.AdminExportCompetitionCatalogIdentityBaseline)
		admin.POST("/competition-catalog/packages/validate", competitionHandler.AdminValidateCompetitionCatalog)
		admin.POST("/competition-catalog/packages/import", competitionHandler.AdminImportCompetitionCatalog)
		admin.GET("/competition-catalog/packages", competitionHandler.AdminListCompetitionCatalogPackages)
		admin.GET("/competition-catalog/legacy-resolutions", competitionHandler.AdminListCompetitionLegacyResolutions)
		admin.GET("/competition-catalog/packages/:id", competitionHandler.AdminGetCompetitionCatalogPackage)
		admin.GET("/competition-catalog/packages/:id/diff", competitionHandler.AdminDiffCompetitionCatalogPackage)
		admin.POST("/competition-catalog/packages/:id/mappings/suggest", competitionHandler.AdminSuggestCompetitionCatalogLegacyMappings)
		admin.GET("/competition-catalog/packages/:id/mappings", competitionHandler.AdminListCompetitionCatalogLegacyMappings)
		admin.PUT("/competition-catalog/packages/:id/mappings/:mapping_id", competitionHandler.AdminReviewCompetitionCatalogLegacyMapping)
		admin.POST("/competition-catalog/packages/:id/mappings/batch-confirm", competitionHandler.AdminBatchConfirmCompetitionCatalogLegacyMappings)
		admin.POST("/competition-catalog/packages/:id/mappings/inherit", competitionHandler.AdminInheritCompetitionCatalogLegacyMappings)
		admin.POST("/competition-catalog/packages/:id/preflight", competitionHandler.AdminPreflightCompetitionCatalog)
		admin.POST("/competition-catalog/packages/:id/activate", competitionHandler.AdminActivateCompetitionCatalog)
		admin.POST("/competition-catalog/packages/:id/rollback", competitionHandler.AdminRollbackCompetitionCatalog)
	}
	admin.GET("/competitions/import-batches", competitionHandler.AdminListImportBatches)
	admin.GET("/competitions/import-batches/:batch_id", competitionHandler.AdminGetImportBatch)
	admin.GET("/competitions/share-snapshots", competitionHandler.AdminListShareSnapshots)
	admin.POST("/competitions/share-snapshots/:id/disable", competitionHandler.AdminDisableShareSnapshot)
	admin.POST("/competitions/share-snapshots/:id/restore", competitionHandler.AdminRestoreShareSnapshot)
}
