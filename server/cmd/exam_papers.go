package main

import (
	"context"
	"log"
	"time"

	"gorm.io/gorm"

	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/services"
)

type examPaperStorageJobAttemptProcessor interface {
	ProcessJob(context.Context, uint) error
}

// newExamPaperStorageJobAttempt 创建上传事务提交后的即时认领回调。
func newExamPaperStorageJobAttempt(processor examPaperStorageJobAttemptProcessor) services.ExamPaperStorageJobAttempt {
	return func(jobID uint) error {
		ctx, cancel := context.WithTimeout(context.Background(), examPaperStorageJobAttemptTimeout)
		defer cancel()
		return processor.ProcessJob(ctx, jobID)
	}
}

type examPaperStorage struct {
	handler     *handlers.ExamPaperHandler
	jobs        *services.ExamPaperStorageJobService
	maintenance *services.ExamPaperStorageMaintenance
}

func newExamPaperStorage(db *gorm.DB, cfg *config.Config) examPaperStorage {
	examPaperFiles, examPaperFileErr := services.NewExamPaperFileService(cfg.ExamPaperDir)
	if examPaperFileErr != nil {
		log.Fatal("初始化试卷私有文件目录失败:", examPaperFileErr)
	}
	if examPaperFileErr = examPaperFiles.RecoverTrash(db); examPaperFileErr != nil {
		log.Fatal("恢复试卷私有文件失败:", examPaperFileErr)
	}
	var examPaperUploads *services.ExamPaperUploadService
	var examPaperRemote *services.ExamPaperRemoteClient
	var examPaperStorageJobs *services.ExamPaperStorageJobService
	var examPaperStorageMaintenance *services.ExamPaperStorageMaintenance
	if cfg.ExamPaperStorageMode != config.ExamPaperStorageModeLocal {
		grantSigner, signerErr := services.NewExamPaperStorageSigner(cfg.ExamPaperStorageSigningSecret, time.Now)
		if signerErr != nil {
			log.Fatal("初始化试卷存储授权签名器失败:", signerErr)
		}
		receiptSigner, receiptErr := services.NewExamPaperStorageSigner(cfg.ExamPaperStorageReceiptSecret, time.Now)
		if receiptErr != nil {
			log.Fatal("初始化试卷上传回执签名器失败:", receiptErr)
		}
		examPaperRemote, signerErr = services.NewExamPaperRemoteClientWithEndpoints(
			cfg.ExamPaperStoragePublicURL,
			cfg.ExamPaperStorageInternalURL,
			grantSigner,
			nil,
			time.Now,
		)
		if signerErr != nil {
			log.Fatal("初始化试卷远端存储客户端失败:", signerErr)
		}
		examPaperStorageJobs = services.NewExamPaperStorageJobService(db, examPaperRemote, time.Now)
		examPaperStorageMaintenance = services.NewExamPaperStorageMaintenance(db, examPaperRemote, nil)
		examPaperUploads = services.NewExamPaperUploadService(db, grantSigner, receiptSigner, time.Now, newExamPaperStorageJobAttempt(examPaperStorageJobs))
	}
	examPaperHandler := handlers.NewExamPaperHandlerWithStorage(
		db,
		examPaperFiles,
		cfg.ExamPaperStorageMode,
		cfg.ExamPaperStoragePublicURL,
		examPaperUploads,
		examPaperRemote,
		examPaperStorageJobs,
	)

	return examPaperStorage{handler: examPaperHandler, jobs: examPaperStorageJobs, maintenance: examPaperStorageMaintenance}
}

func (api routes) registerExamPapers(examPaperHandler *handlers.ExamPaperHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	// 试卷库路由：统一登录校验，普通用户由处理器继续校验教务认证。

	examPapers := r.Group("/api/exam-papers")
	examPapers.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency())
	{
		examPapers.GET("", examPaperHandler.List)
		examPapers.GET("/my-submissions", examPaperHandler.MySubmissions)
		examPapers.DELETE("/my-submissions/:id", examPaperHandler.Withdraw)
		examPapers.POST("/upload-sessions", examPaperHandler.CreateUploadSession)
		examPapers.POST("/upload-sessions/:id/complete", examPaperHandler.CompleteUploadSession)
		examPapers.GET("/:id", examPaperHandler.Get)
		examPapers.POST("", examPaperHandler.Upload)
		examPapers.GET("/:id/preview", examPaperHandler.Preview)
		examPapers.GET("/:id/download", examPaperHandler.Download)
	}
}
