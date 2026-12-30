package main

import (
	"context"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
	_ "time/tzdata"

	"shenliyuan/internal/academiccalendar"
	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

var (
	GitSHA     = "dev"
	BuildTime  = ""
	APIVersion = "v1"
)

const shutdownBudget = 10 * time.Second

func main() {
	// 校历、课表、每日经验与竞赛截止时间都按上海自然日计算。初始化失败会让
	// time.Local 保持容器默认值（通常是 UTC），之后所有"自然日"截断都会静默
	// 错 8 小时（每日额度在北京时间 08:00 翻页、截止时间提前/延后 8 小时），
	// 因此这里必须 fail-fast，而不是打条日志继续启动。
	if err := academiccalendar.InitializeTimezone(); err != nil {
		log.Fatalf("[ACADEMIC_CALENDAR_TIMEZONE_UNAVAILABLE] %v", err)
	}

	cfg := config.Load()
	middleware.SetLegalConsentEnforcement(cfg.LegalConsentEnforcement)
	appCtx, stopApp := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stopApp()

	if err := runWithShutdownBudget(appCtx, shutdownBudget, func() error { return run(appCtx, stopApp, cfg) }); err != nil {
		log.Fatal("服务器运行失败:", err)
	}
}

func run(appCtx context.Context, stopApp context.CancelFunc, cfg *config.Config) error {
	if err := os.MkdirAll(cfg.UploadDir, 0755); err != nil {
		return fmt.Errorf("创建上传目录失败: %w", err)
	}
	if err := os.MkdirAll(cfg.CompetitionAwardEvidenceDir, 0o700); err != nil {
		return fmt.Errorf("创建竞赛证明材料私有目录失败: %w", err)
	}

	db := openDatabase(cfg)
	pool, err := db.DB()
	if err != nil {
		return fmt.Errorf("获取数据库连接池失败: %w", err)
	}
	defer pool.Close()
	if err := migrateDatabase(db, cfg); err != nil {
		return fmt.Errorf("初始化系统超级管理员失败: %w", err)
	}

	security := newSecurityServices(db, cfg)
	r := newRouter(db, cfg, security.events)
	api := routes{engine: r, db: db, cfg: cfg, security: security}
	school := newSchoolServices(db, cfg)
	integrationHandler := api.registerIntegrations()
	account := newAccountHandlers(db, cfg)
	community := api.newCommunityHandlers()
	competitionHandler := newCompetitionHandler(db, cfg)
	waterTeamHandler := handlers.NewWaterTeamHandler(db)
	uploadHandler := newUploadHandler(db, cfg, integrationHandler)
	examStorage := newExamPaperStorage(db, cfg)
	appReleaseService := newAppReleaseService(db, cfg)
	appUpdateHandler := handlers.NewAppUpdateHandler(
		appReleaseService,
		cfg.AppReleaseUseAccelRedirect,
		cfg.AppReleaseAccelPrefix,
	)
	aiUserPermissionHandler := handlers.NewAIUserPermissionHandler(school.permissions)
	teacherHandler := handlers.NewTeacherHandler(db)
	canteenHandler := handlers.NewCanteenHandler(db)
	handlers.SetMajorLogDB(db)
	campusSyncServices := newCampusSyncServices(db, cfg)
	runtime := newAIServices(appCtx, db, cfg, school, competitionHandler)
	defer runtime.close()

	bg := &backgroundTasks{ctx: appCtx}
	jobDB := db.WithContext(appCtx)
	bg.startMaintenance(jobDB)
	bg.startAI(jobDB, cfg, runtime)
	bg.startJobs(jobDB, cfg, school, examStorage, campusSyncServices)

	api.registerAppUpdates(appUpdateHandler)
	api.registerHealth(runtime)
	api.registerDeviceRoutes(school, aiUserPermissionHandler)
	api.registerPublicFiles(uploadHandler)
	api.registerAccounts(school, account, community, canteenHandler, competitionHandler)
	api.registerInternalMCP(runtime, competitionHandler)

	api.registerNotifications(community)
	postReads := api.registerPostReads(community)
	api.registerWaterSections()
	api.registerCollaboration(community)
	api.registerTeams(waterTeamHandler)
	api.registerCompetitions(competitionHandler)
	api.registerPolls()
	api.registerPostWrites(community, postReads)
	api.registerFeed()
	api.registerMessages(bg)
	registerAnnouncementRoutes(api.engine, handlers.NewAnnouncementHandler(db), db, cfg)
	api.registerCampusCats(bg)

	api.registerModeration(community)
	api.registerExamPapers(examStorage.handler)
	api.registerAdmin(account, community, examStorage.handler, teacherHandler, competitionHandler)
	api.registerUploads(uploadHandler)
	api.registerAcademic(school)
	api.registerSuperAdmin(account, appUpdateHandler)
	api.registerErke()
	api.registerFeedback()

	api.registerTeachers(teacherHandler)
	api.registerCourseEvaluations()
	api.registerMajors()
	api.registerCanteens(canteenHandler)
	api.registerLaundry()
	api.registerViolations(teacherHandler)
	api.registerLottery()
	api.registerGifts()
	api.registerCampus(campusSyncServices)
	api.registerAI(runtime, school, integrationHandler, competitionHandler, aiUserPermissionHandler)
	api.registerLegacyVersion(appReleaseService)

	log.Printf("服务器启动在 %s", cfg.ServerListenAddr)
	server := &http.Server{
		Addr:              cfg.ServerListenAddr,
		Handler:           r,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	serveErr := serveUntilShutdown(appCtx, server, shutdownBudget)
	stopApp()
	bg.wait()
	return serveErr
}
