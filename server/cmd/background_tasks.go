package main

import (
	"context"
	"log"
	"os"
	"sync"
	"time"

	"gorm.io/gorm"

	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
	"shenliyuan/internal/tasks"
)

// 临时维护任务与现有 cron 共用服务生命周期。停服后等待正在执行的任务退出。
type backgroundTasks struct {
	ctx     context.Context
	wg      sync.WaitGroup
	waitFor []func()
}

func (b *backgroundTasks) every(interval time.Duration, run func(time.Time)) {
	b.wg.Go(func() {
		ticker := time.NewTicker(interval)
		defer ticker.Stop()
		for b.ctx.Err() == nil {
			select {
			case <-b.ctx.Done():
				return
			case now := <-ticker.C:
				run(now)
			}
		}
	})
}

func (b *backgroundTasks) startMaintenance(db *gorm.DB) {
	cleanTokens := func(now time.Time) {
		if err := db.Where("expires_at < ?", now.Add(-7*24*time.Hour)).Delete(&models.RefreshToken{}).Error; err != nil {
			log.Printf("清理过期刷新凭据失败: %v", err)
		}
	}
	cleanTokens(time.Now())
	b.every(6*time.Hour, cleanTokens)

	purgeSecurity := func(now time.Time) {
		if err := services.PurgeSecurityData(db, now); err != nil {
			log.Printf("清理安全账本失败: %v", err)
		}
	}
	purgeSecurity(time.Now())
	b.every(12*time.Hour, purgeSecurity)

	// 关闭功能开关也继续清理历史凭证与过期草稿。
	cleanIntegrations := func(time.Time) {
		ctx, cancel := context.WithTimeout(b.ctx, 30*time.Second)
		defer cancel()
		if err := services.NewIntegrationAuthService(db).Purge(ctx); err != nil {
			log.Printf("[INTEGRATION_CLEANUP] failed")
		}
	}
	b.wg.Go(func() { cleanIntegrations(time.Now()) })
	b.every(6*time.Hour, cleanIntegrations)

	waterTeamHandler := handlers.NewWaterTeamHandler(db)
	waterTeamHandler.NotifyDeadlineSoon()
	b.every(6*time.Hour, func(time.Time) { waterTeamHandler.NotifyDeadlineSoon() })
}

func (b *backgroundTasks) startAI(db *gorm.DB, cfg *config.Config, runtime aiServices) {
	aiRuntime := runtime.runtime
	if aiRuntime == nil {
		return
	}
	appCtx := b.ctx
	if !cfg.SchoolDeviceCapabilityCut {
		reconcile := func(time.Time) {
			count, err := aiRuntime.ReconcileWaitingDeviceJobs(appCtx, 50)
			if err != nil {
				log.Printf("[AI_DEVICE_RECONCILE_FAILED] %v", err)
			} else if count > 0 {
				log.Printf("[AI_DEVICE_RECONCILE] resumed=%d", count)
			}
		}
		b.wg.Go(func() { reconcile(time.Now()) })
		b.every(5*time.Second, reconcile)
	}
	if ragErr := aiRuntime.RecoverAbandonedRuns(appCtx); ragErr != nil {
		log.Printf("[AI_RECOVERY_FAILED] %v", ragErr)
	}

	b.every(6*time.Hour, func(now time.Time) {
		if deleted, cleanupErr := aiRuntime.ReclaimObservabilityData(appCtx, now.UTC()); cleanupErr != nil {
			log.Printf("[AI_OBSERVABILITY_CLEANUP_FAILED] %v", cleanupErr)
		} else if deleted > 0 {
			log.Printf("[AI_OBSERVABILITY_CLEANUP] events=%d", deleted)
		}
	})
	ingestionWorker := services.NewKnowledgeIngestionWorker(db, runtime.rag, cfg.RAGEmbeddingModelVersion)
	b.wg.Go(func() { ingestionWorker.Start(appCtx) })
	b.every(time.Minute, func(time.Time) {
		if err := aiRuntime.ReclaimExpiredReservations(appCtx); err != nil {
			log.Printf("[AI_BUDGET_RECLAIM_FAILED] %v", err)
		}
	})
}

func (b *backgroundTasks) startJobs(db *gorm.DB, cfg *config.Config, school schoolServices, storage examPaperStorage, campus []*services.CampusSyncService) {
	appCtx := b.ctx
	b.every(time.Minute, func(time.Time) {
		if err := services.PollLaundry(db.WithContext(b.ctx), cfg.JPushAppKey, cfg.JPushMasterSecret); err != nil {
			log.Printf("洗衣提醒同步失败: %v", err)
		}
	})
	if cfg.JWCSyncEnabled {
		b.wg.Go(func() { tasks.StartCampusSyncTask(appCtx, campus, cfg) })
	}
	marketExpiryRemindersDone := handlers.StartMarketExpiryReminders(appCtx, db)

	// 图片管线开关直接影响生产资源链路，启动时打印实际取值便于部署核对。
	log.Printf("[IMAGE_PIPELINE] worker=%t accel_redirect=%s upload_dir=%s workers=1 recipe=v%d gif_recipe=v%d",
		cfg.ImageVariantWorkerEnabled, os.Getenv("UPLOAD_USE_ACCEL_REDIRECT"), cfg.UploadDir, services.ImageVariantRecipeVersion, models.ImageVariantGIFRecipeVersion)
	if cfg.ImageVariantWorkerEnabled {
		b.waitFor = append(b.waitFor, services.StartImageVariantWorkers(appCtx, db, cfg.UploadDir, 1))
	}
	lotteryCron := tasks.StartLotteryCron(appCtx, db)
	b.wg.Go(func() { tasks.CleanupFeedSnapshots(appCtx, db) })
	feedMetricsCron := tasks.StartFeedMetricsCron(appCtx, services.NewFeedMetricsService(db))
	var examPaperStorageCron *tasks.ExamPaperStorageCron
	if storage.jobs != nil && storage.maintenance != nil {
		examPaperStorageCron = tasks.StartExamPaperStorageCron(appCtx, storage.jobs, storage.maintenance)
	}
	var eduCredentialCleanupCron *tasks.EduCredentialCleanupCron
	var eduBindingRecoveryCron *tasks.EduBindingRecoveryCron
	if cfg.SchoolAuthorityRetired || cfg.SchoolAcademicRoutesRetired {
		// 个人教务路由退役后，不再启动任何会访问 Python 教务服务的后台补偿任务。
		log.Println("服务端教务能力已退役，跳过教务凭证清理与绑定恢复后台任务")
	} else {
		eduCredentialCleanupCron = tasks.StartEduCredentialCleanupCron(appCtx, school.cleanup)
		if !cfg.SchoolLegacySecretsFrozen {
			eduBindingRecoveryCron = tasks.StartEduBindingRecoveryCron(appCtx, school.recovery)
		}
	}
	idempotencyCleanupCron := tasks.StartIdempotencyCleanupCron(appCtx, db)
	competitionObservabilityCron := tasks.StartCompetitionObservabilityCron(appCtx, db)
	uploadMaintenanceCron := tasks.StartUploadMaintenanceCron(
		appCtx,
		db,
		cfg.UploadDir,
		cfg.UploadTemporaryTTL,
		cfg.UploadTemporaryJanitorInterval,
		cfg.UploadTemporaryJanitorBatchSize,
		cfg.UploadTemporaryCleanupNotBefore,
		cfg.UploadConsistencyInterval,
	)

	b.waitFor = append(b.waitFor,
		examPaperStorageCron.Wait, eduCredentialCleanupCron.Wait, eduBindingRecoveryCron.Wait,
		idempotencyCleanupCron.Wait, competitionObservabilityCron.Wait, uploadMaintenanceCron.Wait,
		feedMetricsCron.Wait, lotteryCron.Wait, func() { <-marketExpiryRemindersDone },
	)
}

func (b *backgroundTasks) wait() {
	for _, wait := range b.waitFor {
		wait()
	}
	b.wg.Wait()
}
