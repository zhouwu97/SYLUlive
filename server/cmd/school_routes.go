package main

import (
	"github.com/gin-gonic/gin"

	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

func (api routes) registerDeviceRoutes(school schoolServices, aiUserPermissionHandler *handlers.AIUserPermissionHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	personalSnapshotHandler := handlers.NewPersonalSnapshotHandler(school.personal)
	personalSnapshotHandler.SetAIUserPermissionService(school.permissions)

	// C3 完成后不再暴露个人学校设备桥接；保留代码与数据模型用于历史迁移。
	if !cfg.SchoolDeviceCapabilityCut {
		deviceAPI := r.Group("/api/device")
		deviceAPI.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency())
		{
			deviceAPI.PUT("/registration", school.devices.Register)
			deviceAPI.GET("/jobs/pending", school.devices.Pending)
			deviceAPI.GET("/jobs/:id", school.devices.Get)
			deviceAPI.POST("/jobs/:id/claim", school.devices.Claim)
			deviceAPI.POST("/jobs/:id/waiting_user", school.devices.WaitForUser)
			deviceAPI.POST("/jobs/:id/progress", school.devices.Progress)
			deviceAPI.POST("/jobs/:id/complete", school.devices.Complete)
			deviceAPI.POST("/jobs/:id/fail", school.devices.Fail)
			deviceAPI.POST("/jobs/:id/cancel", school.devices.Cancel)
		}
	}

	personalSnapshotsAPI := r.Group("/api/personal-snapshots")
	if cfg.SchoolAuthorityRetired {
		personalSnapshotsAPI.Use(middleware.SchoolAuthorityRetiredMiddleware)
	}
	personalSnapshotsAPI.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency())
	{
		personalSnapshotsAPI.PUT("/erke", personalSnapshotHandler.PutErke)
		personalSnapshotsAPI.GET("/erke", personalSnapshotHandler.GetErke)
		personalSnapshotsAPI.DELETE("/erke", personalSnapshotHandler.DeleteErke)
	}

	personalDataAccessAPI := r.Group("/api/ai/personal-data-access")
	personalDataAccessAPI.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency())
	{
		personalDataAccessAPI.GET("", aiUserPermissionHandler.List)
		personalDataAccessAPI.PUT("", aiUserPermissionHandler.Update)
	}

	permissionModeAPI := r.Group("/api/ai/permissions/mode")
	permissionModeAPI.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency())
	{
		permissionModeAPI.GET("", aiUserPermissionHandler.GetMode)
		permissionModeAPI.PUT("", aiUserPermissionHandler.SetMode)
	}
}

func (api routes) registerAcademic(school schoolServices) {
	r, db, cfg := api.engine, api.db, api.cfg

	// 教务系统路由

	// Provider-aware 身份路由只保存最小学生身份；研究生学校会话与密码不进入 Go 服务端持久层。
	studentIdentity := r.Group("/api/student-identity")
	studentIdentity.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))

	// 过渡期仅由部署开关保留旧版流程，新版教务不再调用这些入口。
	identityMutationHandler := func(handler gin.HandlerFunc) gin.HandlerFunc {
		if cfg.SchoolAuthorityRetired || cfg.SchoolLegacySecretsFrozen {
			return handlers.FrozenAcademicIdentityMutation
		}
		return handler
	}

	// 本机绑定不经过旧学校代理开关，服务器仅保存最小身份声明。
	studentIdentity.POST("/bind", school.identity.BindLocal)
	studentIdentity.POST("/challenge", identityMutationHandler(school.identity.CreateChallenge))
	studentIdentity.POST("/verify", identityMutationHandler(school.identity.Verify))
	studentIdentity.POST("/verify-session", identityMutationHandler(school.identity.VerifySession))
	studentIdentity.POST("/change/challenge", identityMutationHandler(school.identity.CreateChangeChallenge))
	studentIdentity.POST("/change", identityMutationHandler(school.identity.Change))
	studentIdentity.GET("", school.identity.List)

	academicConfigs := handlers.NewAcademicAccountConfigHandler(db)

	configRoutes := r.Group("/api/academic-account-configs", middleware.AuthMiddleware(db, cfg.JWTSecret))
	configRoutes.GET("", academicConfigs.List)
	configRoutes.PUT("/:provider", academicConfigs.Mutate)
	configRoutes.DELETE("/:provider", academicConfigs.Mutate)

	// 扫码同步：网页出码、手机 App 扫码后上传端到端加密的本机教务资料。
	// 服务端只在内存中转密文，不落库；不依赖学校代理，因此不挂学校退役开关。
	academicTransfer := handlers.NewAcademicTransferHandler()

	transferRoutes := r.Group("/api/academic-transfer/sessions", middleware.AuthMiddleware(db, cfg.JWTSecret))
	transferRoutes.POST("", academicTransfer.Create)
	transferRoutes.GET("/:id", academicTransfer.Get)
	academicTransfer.RegisterAppRoutes(transferRoutes)

	// 已安装旧版 App 曾重复拼接 /api；只兼容这三个手机操作，鉴权及归属检查完全一致。
	legacyTransferRoutes := r.Group("/api/api/academic-transfer/sessions", middleware.AuthMiddleware(db, cfg.JWTSecret))
	academicTransfer.RegisterAppRoutes(legacyTransferRoutes)

	// 解绑是纯本机撤销操作，不访问学校系统；学校退役或旧密钥冻结期间仍必须
	// 可用，否则用户无法撤销服务端可信身份。JWT、归属校验、事务与幂等由
	// Unbind 自身保证。
	studentIdentity.DELETE("", school.identity.Unbind)

	edu := r.Group("/api/edu")
	if cfg.SchoolAuthorityRetired {
		edu.Use(middleware.SchoolAuthorityRetiredMiddleware)
	}
	{
		edu.GET("/status", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.GetEduStatus)
		edu.POST("/bind", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.BindEdu)
		edu.DELETE("/bind", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.UnbindEdu)
		edu.POST("/session/logout", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.LogoutEduSession)
		edu.POST("/session/resume", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.ResumeEduSession)
		edu.DELETE("/authorization", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.RevokeEduAuthorization)
		edu.POST("/courses", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.GetCourses)
		// 保留旧路径仅用于返回明确的客户端升级提示，绝不再代理服务端课表缓存。
		edu.GET("/courses/local", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.RetiredCourseCache)
		edu.POST("/courses/sync", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.RetiredCourseCache)
		edu.POST("/grades", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.GetGrades)
		edu.POST("/grades/detail", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.GetGradeDetail)
		edu.POST("/academic-situation", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.GetAcademicSituation)
		edu.POST("/credit-requirements", middleware.AuthMiddleware(db, cfg.JWTSecret), school.edu.GetCreditRequirements)
		edu.POST("/pre_verify", school.edu.PreVerify) // 注册前验证教务账号
	}
}

func (api routes) registerErke() {
	r, db, cfg := api.engine, api.db, api.cfg

	erkeHandler := handlers.NewErkeHandler(db)

	// 二课查询路由
	r.POST("/api/erke/scores", api.withSchoolRetirement(middleware.AuthMiddleware(db, cfg.JWTSecret), erkeHandler.GetScores)...)
}
