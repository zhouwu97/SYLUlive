package main

import (
	"github.com/gin-gonic/gin"

	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

func (api routes) registerTeachers(teacherHandler *handlers.TeacherHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	// 避雷版块 - 教师路由

	teacher := r.Group("/api/teachers")
	{
		teacher.GET("", teacherHandler.GetList)
	}

	teacherAdmin := teacher.Group("")
	teacherAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		teacherAdmin.GET("/pending", teacherHandler.GetPending)
		teacherAdmin.GET("/logs", teacherHandler.GetLogs)
		teacherAdmin.PUT("/:id/verify", teacherHandler.Verify)
		teacherAdmin.DELETE("/:id/reject", teacherHandler.RejectTeacher)
		teacherAdmin.POST("/:id/merge-into", teacherHandler.MergeInto)
	}

	// 兼容显式管理员路径 POST /api/admin/teachers/:id/merge-into (§21.1)
	r.POST("/api/admin/teachers/:id/merge-into",
		middleware.AuthMiddleware(db, cfg.JWTSecret),
		middleware.AdminMiddleware(),
		api.idempotency(),
		teacherHandler.MergeInto)

	api.registerTeacherGovernance()

	teacherAuth := teacher.Group("")
	teacherAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency())
	{
		teacherAuth.GET("/:id", teacherHandler.GetDetail)
		teacherAuth.POST("", teacherHandler.Create)
		teacherAuth.POST("/:id/rate", teacherHandler.Rate)
		teacherAuth.DELETE("/rating/:id", teacherHandler.DeleteRating)
		teacherAuth.PUT("/ratings/:id/vote", teacherHandler.VoteRating)
		teacherAuth.POST("/rating/:id/report", teacherHandler.ReportRating)
	}

	teacherAdminVotes := teacher.Group("")
	teacherAdminVotes.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		teacherAdminVotes.POST("/admin/:id/vote-remove", teacherHandler.VoteRemoveAdmin)
		teacherAdminVotes.GET("/admin/:id/votes", teacherHandler.GetAdminVotes)
	}
}

func (api routes) registerTeacherGovernance() {
	r, db, cfg := api.engine, api.db, api.cfg

	// 教师与课程数据治理路由 (§22)
	teacherGovernanceHandler := handlers.NewTeacherGovernanceHandler(db)
	registerTeacherGovernance := func(group *gin.RouterGroup) {
		group.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware())
		{
			group.GET("/duplicate-groups", teacherGovernanceHandler.ListDuplicateGroups)
			group.POST("/merge-preview", teacherGovernanceHandler.PreviewMerge)
			group.POST("/merge", api.receiptWrite(), teacherGovernanceHandler.Merge)
			group.POST("/course-merge-preview", teacherGovernanceHandler.PreviewCourseMerge)
			group.POST("/course-merge", api.receiptWrite(), teacherGovernanceHandler.CourseMerge)
			group.GET("/courses", teacherGovernanceHandler.SearchCourses)
			group.GET("/merge-records", teacherGovernanceHandler.ListMergeRecords)
			group.GET("/teachers", teacherGovernanceHandler.ListTeachers)
			group.GET("/alias-targets", teacherGovernanceHandler.SearchAliasTargets)
			group.GET("/aliases", teacherGovernanceHandler.ListAliases)
			group.POST("/aliases", api.receiptWrite(), teacherGovernanceHandler.AddAlias)
			group.DELETE("/aliases/:id", api.receiptWrite(), teacherGovernanceHandler.DeleteAlias)
		}
	}
	registerTeacherGovernance(r.Group("/api/admin/teacher-governance"))
	registerTeacherGovernance(r.Group("/api/api/admin/teacher-governance"))
}

func (api routes) registerCourseEvaluations() {
	r, db, cfg := api.engine, api.db, api.cfg

	courseEvaluationHandler := handlers.NewCourseEvaluationHandler(db)

	// 课程评价路由

	// 标准学科：列表与详情公开可读，解析需要登录。
	courseSubjects := r.Group("/api/course-subjects")
	{
		// resolve 必须注册在 /:id 之前，否则会被当作学科 ID 解析。
		courseSubjects.GET("/resolve", middleware.AuthMiddleware(db, cfg.JWTSecret), courseEvaluationHandler.Resolve)
		courseSubjects.GET("", courseEvaluationHandler.ListSubjects)
		courseSubjects.GET("/:id", courseEvaluationHandler.GetSubject)
	}

	courseEvaluationAuth := r.Group("/api/course-evaluations")
	courseEvaluationAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		courseEvaluationAuth.POST("", api.resourceWrite("", courseEvaluationHandler.CanReplaySubmission), courseEvaluationHandler.Submit)
	}

	userCourseEvaluation := r.Group("/api/user/course-evaluations")
	userCourseEvaluation.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		userCourseEvaluation.GET("", courseEvaluationHandler.ListMine)
		userCourseEvaluation.PATCH("/:id", api.resourceWrite("", courseEvaluationHandler.CanReplaySubmission), courseEvaluationHandler.Update)
	}

	adminCourseEvaluation := r.Group("/api/admin/course-evaluations")
	adminCourseEvaluation.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		adminCourseEvaluation.GET("/pending", courseEvaluationHandler.ListPending)
		adminCourseEvaluation.PUT("/:id/approve", courseEvaluationHandler.Approve)
		adminCourseEvaluation.PUT("/:id/reject", courseEvaluationHandler.Reject)
	}
}
