package main

import (
	"log"
	"os"
	"strings"
	"time"

	"gorm.io/gorm"

	"shenliyuan/internal/clients"
	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/services"
)

type schoolServices struct {
	cleanup     *services.EduCredentialCleanupJobService
	recovery    *services.EduBindingRecoveryService
	academic    *services.AcademicSnapshotService
	personal    *services.PersonalSnapshotService
	permissions *services.AIUserPermissionService
	devices     *handlers.DeviceJobHandler
	calendar    *handlers.UserCalendarHandler
	identity    *handlers.AcademicIdentityHandler
	edu         *handlers.EduHandler
}

func newSchoolServices(db *gorm.DB, cfg *config.Config) schoolServices {
	handlers.EduServiceConfig.BaseURL = cfg.EduServiceURL
	handlers.EduServiceConfig.Token = cfg.EduServiceToken
	handlers.SetSchoolPersonalDataVisible(!cfg.SchoolAuthorityRetired)

	academicSnapshotService := services.NewAcademicSnapshotService(db, time.Now)
	personalSnapshotService := services.NewPersonalSnapshotService(db, time.Now)
	var eduCredentialCleanupJobs *services.EduCredentialCleanupJobService
	var eduBindingRecovery *services.EduBindingRecoveryService
	var eduFetchOrchestrator *services.EduFetchOrchestrator
	if !cfg.SchoolAuthorityRetired {
		eduCredentialCleanupJobs = services.NewEduCredentialCleanupJobService(db, handlers.PythonEduCredentialCleanupRemote{}, time.Now)
		eduBindingRecovery = services.NewEduBindingRecoveryService(db, handlers.PythonEduBindingRecoveryRemote{}, eduCredentialCleanupJobs, time.Now)
		eduClient := clients.NewEduClient(clients.EduClientOptions{
			BaseURL: func() string { return cfg.EduServiceURL },
			Token:   func() string { return cfg.EduServiceToken },
		})
		eduFetchOrchestrator = services.NewEduFetchOrchestrator(
			db,
			eduClient,
			academicSnapshotService,
			services.EduFetchOrchestratorOptions{},
		)
	} else {
		// 退役状态不初始化任何个人教务客户端或远端抓取编排器。
		log.Println("个人教务能力已退役，跳过教务客户端初始化")
	}

	eduHandler := handlers.NewEduHandlerWithAcademicFetch(db, cfg.JWTSecret, eduCredentialCleanupJobs, eduFetchOrchestrator)
	graduateProviderBaseURL := strings.TrimRight(strings.TrimSpace(os.Getenv("GRADUATE_PROVIDER_BASE_URL")), "/")
	if strings.EqualFold(strings.TrimSpace(os.Getenv("GIN_MODE")), "release") {
		if strings.TrimSpace(os.Getenv("ACADEMIC_CHALLENGE_KEY")) == "" {
			log.Fatal("release 模式必须设置 ACADEMIC_CHALLENGE_KEY")
		}
		if graduateProviderBaseURL != "" && graduateProviderBaseURL != "https://yjsgl.sylu.edu.cn" {
			log.Fatal("release 模式的研究生教务 Provider origin 必须固定为 https://yjsgl.sylu.edu.cn")
		}
	}
	academicIdentityHandler, err := handlers.NewAcademicIdentityHandler(db, os.Getenv("ACADEMIC_CHALLENGE_KEY"))
	if err != nil {
		log.Fatal("初始化教务身份 challenge 失败:", err)
	}
	graduateIdentityProvider, err := handlers.NewGraduateAcademicIdentityProvider(graduateProviderBaseURL)
	if err != nil {
		log.Fatal("初始化研究生教务 Provider 失败:", err)
	}
	if tunnel := strings.TrimSpace(os.Getenv("GRADUATE_PROVIDER_LOOPBACK_TUNNEL")); tunnel != "" {
		if err := graduateIdentityProvider.SetLoopbackTunnel(tunnel); err != nil {
			log.Fatal("初始化研究生教务隧道失败:", err)
		}
	}
	if err := academicIdentityHandler.SetProvider(graduateIdentityProvider); err != nil {
		log.Fatal("注册研究生教务 Provider 失败:", err)
	}

	deviceJobService := services.NewDeviceJobService(db)
	deviceJobHandler := handlers.NewDeviceJobHandler(deviceJobService)
	aiUserPermissionService := services.NewAIUserPermissionService(db)

	return schoolServices{
		cleanup: eduCredentialCleanupJobs, recovery: eduBindingRecovery,
		academic: academicSnapshotService, personal: personalSnapshotService,
		permissions: aiUserPermissionService, devices: deviceJobHandler,
		calendar: handlers.NewUserCalendarHandler(db), identity: academicIdentityHandler, edu: eduHandler,
	}
}
