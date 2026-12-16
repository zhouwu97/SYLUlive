package main

import (
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

func (api routes) registerAdmin(account accountHandlers, community communityHandlers, examPaperHandler *handlers.ExamPaperHandler, teacherHandler *handlers.TeacherHandler, competitionHandler *handlers.CompetitionHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	feedMetricsHandler := handlers.NewFeedMetricsHandler(db)

	// 管理员邀请路由
	admin := r.Group("/api/admin")
	admin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		admin.GET("/security/overview", api.security.admin.Overview)
		admin.GET("/security/events", api.security.admin.ListEvents)
		admin.GET("/security/events/:id", api.security.admin.GetEvent)
		admin.POST("/security/events/:id/resolve", api.security.admin.Resolve)
		admin.POST("/security/events/:id/false-positive", api.security.admin.FalsePositive)
		// 管理员可从事件直接封禁来源（限当前接口／账号接口，最长 1 天）并查看、解除封禁；全站封禁仍仅超级管理员。
		admin.POST("/security/events/:id/block", api.security.admin.BlockEventSource)
		admin.GET("/security/blocks", api.security.admin.ListBlocks)
		admin.DELETE("/security/blocks/:id", api.security.admin.RevokeBlock)
		admin.GET("/security/logs", api.security.admin.ListSecurityLogs)
		admin.POST("/posts/:id/restore", community.governance.AdminRestorePost)
		admin.GET("/rectification", community.governance.ListRectification)
		admin.POST("/rectification/:id/:decision", community.governance.ResolveRectification)
		admin.GET("/rectification/:reviewId/evidence/:fileId", community.governance.ServeRectificationEvidenceFile)
		admin.GET("/appeals/review", community.appeals.AdminGetReviewList)
		admin.POST("/appeals/:id/review", community.appeals.AdminResolveReview)
		admin.GET("/exam-papers", examPaperHandler.AdminList)
		admin.GET("/exam-papers/pending-count", examPaperHandler.AdminPendingCount)
		admin.GET("/exam-papers/:id", examPaperHandler.AdminGet)
		admin.POST("/exam-papers/:id/approve", examPaperHandler.AdminApprove)
		admin.POST("/exam-papers/:id/reject", examPaperHandler.AdminReject)
		admin.PATCH("/exam-papers/:id", examPaperHandler.AdminUpdate)
		admin.POST("/exam-papers/:id/unpublish", examPaperHandler.AdminUnpublish)
		admin.GET("/candidates", account.invitations.GetCandidates)
		admin.GET("/candidates/stats", account.invitations.GetCandidatesStats)
		admin.GET("/feed/metrics", feedMetricsHandler.AdminMetrics)
		admin.GET("/feed/metrics/baseline", feedMetricsHandler.AdminBaseline)
		admin.GET("/members", account.invitations.GetMembers)
		admin.POST("/invite/:user_id", account.invitations.Create)
		admin.GET("/invitations/pending", account.invitations.GetApprovalList)
		admin.POST("/invitations/:id/vote", account.invitations.VoteApprove)
		admin.GET("/removals/pending", teacherHandler.GetRemovalRequests)
		admin.GET("/featured-applications", community.posts.AdminGetFeaturedApplications)
		admin.POST("/featured-applications/:id/approve", community.posts.AdminApproveFeaturedApplication)
		admin.POST("/featured-applications/:id/reject", community.posts.AdminRejectFeaturedApplication)
		admin.GET("/posts/pinned", community.posts.AdminGetPinnedPosts)
		admin.POST("/posts/:id/pin", community.posts.AdminPinPost)
		admin.POST("/posts/:id/unpin", community.posts.AdminUnpinPost)
		admin.POST("/posts/:id/unfeature", community.posts.AdminUnfeaturePost)
		registerCompetitionAdmin(admin, cfg, competitionHandler)
	}

	adminSuper := r.Group("/api/admin")
	adminSuper.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.SuperAdminMiddleware(), api.idempotency())
	{
		adminSuper.POST("/promote", account.invitations.DirectPromote)
		adminSuper.GET("/competition-awards/verifications", competitionHandler.ListCompetitionAwardVerifications)
		adminSuper.GET("/competition-awards/verifications/:id", competitionHandler.GetCompetitionAwardVerification)
		adminSuper.POST("/competition-awards/verifications/:id/approve", competitionHandler.ApproveCompetitionAwardVerification)
		adminSuper.POST("/competition-awards/verifications/:id/reject", competitionHandler.RejectCompetitionAwardVerification)
		adminSuper.GET("/competition-awards/verifications/:id/evidence/:file_id", competitionHandler.DownloadAdminCompetitionAwardEvidence)
	}
}

func (api routes) registerSuperAdmin(account accountHandlers, school schoolServices, appUpdateHandler *handlers.AppUpdateHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	superAdminHandler := handlers.NewSuperAdminHandlerWithEmailVerification(db, api.security.verification)

	// 超级管理员路由

	superAdmin := r.Group("/api/super")
	superAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.SuperAdminMiddleware(), api.idempotency())
	{
		// 学生身份依据盘点：只读，用来把 legacy_migration 的真实规模搞清楚再决定要不要收紧。
		superAdmin.GET("/academic-identity/verification-inventory", school.identity.VerificationInventory)
		superAdmin.GET("/security/blocks", api.security.admin.ListBlocks)
		superAdmin.POST("/security/blocks", api.security.admin.CreateBlock)
		superAdmin.DELETE("/security/blocks/:id", api.security.admin.RevokeBlock)
		superAdmin.GET("/users", superAdminHandler.GetUsers)
		superAdmin.GET("/lottery/events", superAdminHandler.GetLotteryEvents)
		superAdmin.POST("/lottery", superAdminHandler.CreateLotteryEvent)
		superAdmin.PUT("/lottery/:id", superAdminHandler.UpdateLotteryEvent)
		superAdmin.DELETE("/lottery/:id", superAdminHandler.DeleteLotteryEvent)
		superAdmin.GET("/lottery/participants", superAdminHandler.GetLotteryParticipants)
		superAdmin.DELETE("/lottery/participants/:event_id/:user_id", superAdminHandler.KickLotteryParticipant)
		superAdmin.PUT("/users/:id/role", superAdminHandler.UpdateUserRole)
		superAdmin.PUT("/users/:id/credit", superAdminHandler.UpdateUserCredit)
		superAdmin.POST("/users/:id/reset_password", superAdminHandler.ResetUserPassword)
		superAdmin.DELETE("/users/:id", superAdminHandler.DeleteUser)
		superAdmin.GET("/stats", superAdminHandler.GetStatistics)
		superAdmin.GET("/admin_logs", superAdminHandler.GetAdminLogs)
		superAdmin.POST("/admin_logs/revoke_exp", superAdminHandler.RevokeAdminExp)
		superAdmin.GET("/app-releases", appUpdateHandler.AdminList)
		superAdmin.GET("/app-releases/:id", appUpdateHandler.AdminGet)
		superAdmin.POST("/app-releases", appUpdateHandler.AdminCreate)
		superAdmin.PATCH("/app-releases/:id", appUpdateHandler.AdminUpdate)
		superAdmin.POST("/app-releases/:id/publish", appUpdateHandler.AdminPublish)
		superAdmin.POST("/app-releases/:id/withdraw", appUpdateHandler.AdminWithdraw)
		superAdmin.DELETE("/app-releases/:id", appUpdateHandler.AdminDeleteDraft)
		superAdmin.POST("/checkin/users/:id/rebuild", account.checkin.RebuildUserStats)
		superAdmin.GET("/checkin/inspect", account.checkin.InspectStats)
		superAdmin.POST("/checkin/rebuild-all", account.checkin.RebuildAllStats)
		superAdmin.GET("/checkin/compensations", account.compensation.ListCampaigns)
		superAdmin.POST("/checkin/compensations", account.compensation.Publish)
		superAdmin.POST("/checkin/compensations/:id/close", account.compensation.Close)
		superAdmin.GET("/invitations/pending", account.invitations.GetApprovalList)
		superAdmin.POST("/invitations/:id/approve", account.invitations.Approve)
	}
}
