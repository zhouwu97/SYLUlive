package main

import (
	"gorm.io/gorm"

	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

type accountHandlers struct {
	invitations  *handlers.InvitationHandler
	checkin      *handlers.CheckInHandler
	compensation *handlers.CheckInCompensationHandler
}

func newAccountHandlers(db *gorm.DB, cfg *config.Config) accountHandlers {
	return accountHandlers{
		invitations:  handlers.NewInvitationHandler(db, cfg.JWTSecret),
		checkin:      handlers.NewCheckInHandler(db),
		compensation: handlers.NewCheckInCompensationHandler(db),
	}
}

func (api routes) registerAccounts(school schoolServices, account accountHandlers, community communityHandlers, canteenHandler *handlers.CanteenHandler, competitionHandler *handlers.CompetitionHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	authHandler := handlers.NewAuthHandlerWithEmailVerificationAndCleanup(db, cfg.JWTSecret, api.security.verification, school.cleanup)
	authHandler.SetSecurityEventService(api.security.events)
	authHandler.SetSchoolPersonalDataVisible(!cfg.SchoolAuthorityRetired)
	userHandler := handlers.NewUserHandler(db)
	userHandler.SetUploadDir(cfg.UploadDir)
	privacyHandler := handlers.NewPrivacyHandlerWithEduCredentialCleanup(db, school.cleanup)

	// 认证路由

	auth := r.Group("/api")
	{
		auth.POST("/send_code", authHandler.SendVerifyCode)
		auth.POST("/verify_code", authHandler.VerifyCode)
		auth.POST("/register", authHandler.Register)
		auth.POST("/register/email/code", authHandler.RequestEmailRegistrationCode)
		auth.POST("/register/email", authHandler.RegisterWithEmail)
		auth.POST("/login", authHandler.Login)
		auth.POST("/auth/reauthenticate", middleware.AuthMiddleware(db, cfg.JWTSecret), authHandler.Reauthenticate)
		auth.POST("/refresh", authHandler.Refresh)
		auth.POST("/auth/refresh", authHandler.Refresh)
		auth.POST("/login_edu", api.withSchoolRetirement(authHandler.LoginEdu)...)
		auth.POST("/register_with_edu", api.withSchoolRetirement(authHandler.RegisterWithEdu)...)
		auth.POST("/forgot_password", api.withSchoolRetirement(authHandler.ForgotPassword)...)
		auth.POST("/password/email/code", authHandler.RequestEmailPasswordResetCode)
		auth.POST("/password/email/reset", authHandler.ResetPasswordByEmail)
		auth.POST("/password/edu/reset", api.withSchoolRetirement(authHandler.ForgotPassword)...)
		auth.POST("/change_password", middleware.AuthMiddleware(db, cfg.JWTSecret), authHandler.ChangePassword)
		auth.POST("/logout", middleware.AuthMiddleware(db, cfg.JWTSecret), authHandler.Logout)
	}

	// 用户路由

	accountRoutes := r.Group("/api/user", middleware.AuthMiddleware(db, cfg.JWTSecret))
	user := accountRoutes.Group("", api.idempotency())
	{
		user.GET("/profile", userHandler.GetProfile)
		user.GET("/canteen-reviews", canteenHandler.GetMyCanteenReviews)
		user.GET("/canteen-contributions", canteenHandler.GetMyCanteenContributions)
		user.GET("/canteen-favorites", canteenHandler.ListFavorites)
		user.PUT("/canteen-favorites/:id", canteenHandler.AddFavorite)
		user.DELETE("/canteen-favorites/:id", canteenHandler.RemoveFavorite)
		user.PUT("/profile", userHandler.UpdateProfile)
		user.PUT("/avatar", userHandler.UpdateAvatar)
		user.PUT("/background", userHandler.UpdateBackground)
		user.PUT("/nightmode", userHandler.UpdateNightMode)
		user.GET("/account-security", authHandler.GetAccountSecurity)
		user.POST("/email/code", authHandler.RequestUserEmailCode)
		user.PUT("/email", authHandler.UpdateUserEmail)
		user.DELETE("/email", authHandler.DeleteUserEmail)
		user.PUT("/device_token", userHandler.UpdateDeviceToken)
		user.PUT("/push-settings", userHandler.UpdatePushSettings)
		user.POST("/legal-consents", authHandler.AcceptLegalConsents)
		user.POST("/community-rules", authHandler.AcceptCommunityRules)
		user.GET("/privacy/data", privacyHandler.GetMyData)
		user.POST("/privacy/requests", privacyHandler.CreateRequest)
		user.GET("/privacy/requests", privacyHandler.ListMyRequests)
		user.GET("/privacy/export", privacyHandler.ExportMyData)
		user.DELETE("/privacy/consents", privacyHandler.WithdrawConsent)
		user.DELETE("/account", privacyHandler.CancelAccount)
		accountRoutes.DELETE("/edu-binding", api.withSchoolRetirement(api.idempotency(), privacyHandler.UnbindEdu)...)
		user.GET("/invitations", account.invitations.GetPending)
		user.POST("/invitations/:id/accept", account.invitations.Accept)
		user.POST("/invitations/:id/reject", account.invitations.Reject)
		user.GET("/replies/received", community.replies.GetReceivedList)
		user.GET("/likes/received", community.likes.GetReceivedLikes)
		registerPostBookmarkListRoute(user, community.posts)
		// 旧路径兼容一段时间
		user.GET("/notifications", community.notifications.GetNotifications)
		user.GET("/notifications/replies/unread", community.notifications.GetUnreadReplyNotifications)
		user.GET("/notifications/unread_count", community.notifications.GetUnreadCount)
		user.GET("/notifications/unread-count", community.notifications.GetUnreadCount)
		user.POST("/notifications/read", community.notifications.MarkAllRead)
		user.POST("/notifications/replies/read", community.notifications.MarkAllRepliesRead)
		user.POST("/notifications/read-selected", community.notifications.MarkSelectedRead)
		user.GET("/competition-calendar", competitionHandler.GetCalendar)
		accountRoutes.POST("/competition-calendar/init", api.resourceWrite("", competitionHandler.CanReplayCalendar), competitionHandler.InitCalendar)
		accountRoutes.PUT("/competition-calendar", api.receiptWrite(), competitionHandler.UpdateCalendar)
		accountRoutes.DELETE("/competition-calendar", api.receiptWrite(), competitionHandler.DeleteCalendar)
		accountRoutes.POST("/competition-calendar/items", api.resourceWrite("", competitionHandler.CanReplayCalendarItem), competitionHandler.CreateCalendarItem)
		accountRoutes.POST("/competition-calendar/items/copy-from-official/:event_id", api.resourceWrite("item", competitionHandler.CanReplayCalendarItem), competitionHandler.CopyOfficialToCalendar)
		accountRoutes.PUT("/competition-calendar/items/:id", api.receiptWrite(), competitionHandler.UpdateCalendarItem)
		accountRoutes.DELETE("/competition-calendar/items/:id", api.receiptWrite(), competitionHandler.DeleteCalendarItem)
		accountRoutes.POST("/competition-calendar/items/batch-action", api.receiptWrite(), competitionHandler.BatchCalendarItemAction)
		accountRoutes.POST("/competition-calendar/items/:id/pin", api.receiptWrite(), competitionHandler.PinCalendarItem)
		accountRoutes.POST("/competition-calendar/items/reorder", api.receiptWrite(), competitionHandler.ReorderCalendarItems)
		user.POST("/competition-calendar/share", competitionHandler.ShareCalendar)
		accountRoutes.POST("/competition-calendar/share/:share_code/revoke", api.receiptWrite(), competitionHandler.RevokeShare)
		accountRoutes.POST("/competition-calendar/import-share/preview", competitionHandler.PreviewShareImport)
		accountRoutes.POST("/competition-calendar/import-share/commit", api.receiptWrite(), competitionHandler.CommitShareImport)
		accountRoutes.POST("/competition-calendar/import-json/preview", competitionHandler.PreviewCalendarJSONImport)
		accountRoutes.POST("/competition-calendar/import-json/commit", api.receiptWrite(), competitionHandler.CommitCalendarJSONImport)
		user.GET("/calendar/events", school.calendar.ListEvents)
		accountRoutes.POST("/calendar/events", api.resourceWrite("", school.calendar.CanReplayEvent), school.calendar.CreateEvent)
		accountRoutes.PATCH("/calendar/events/:id", api.resourceWrite("", school.calendar.CanReplayEvent), school.calendar.UpdateEvent)
		user.DELETE("/calendar/events/:id", school.calendar.DeleteEvent)
		user.GET("/calendar/events/:id/reminders", school.calendar.ListReminders)
		accountRoutes.POST("/calendar/events/:id/reminders", api.resourceWrite("", school.calendar.CanReplayReminder), school.calendar.CreateReminder)
		user.DELETE("/calendar/events/:id/reminders/:reminder_id", school.calendar.DeleteReminder)
		user.GET("/calendar/unified", school.calendar.Unified)
		user.GET("/calendar-action-drafts/:id", school.calendar.GetCalendarEventDraft)
		accountRoutes.POST("/calendar-action-drafts/:id/confirm", school.calendar.ConfirmCalendarEventDraft)
		accountRoutes.POST("/calendar-action-drafts/:id/cancel", school.calendar.CancelCalendarEventDraft)
		user.GET("/competitions/state", competitionHandler.GetUserCompetitionState)
		user.GET("/competitions/dashboard", competitionHandler.GetCompetitionDashboard)
		user.GET("/competition-preference", competitionHandler.GetCompetitionPreference)
		user.PUT("/competition-preference", competitionHandler.PutCompetitionPreference)
		user.GET("/competition-capability-profile", competitionHandler.GetCompetitionCapabilityProfile)
		user.GET("/competition-capability-profile/ai-access", competitionHandler.GetCompetitionCapabilityAIAccess)
		user.PUT("/competition-capability-profile/ai-access", competitionHandler.PutCompetitionCapabilityAIAccess)
		user.GET("/competition-awards", competitionHandler.ListCompetitionAwards)
		user.POST("/competition-awards/evidence", competitionHandler.UploadCompetitionAwardEvidence)
		user.POST("/competition-awards", competitionHandler.CreateCompetitionAward)
		user.PUT("/competition-awards/:id", competitionHandler.UpdateCompetitionAward)
		user.DELETE("/competition-awards/:id", competitionHandler.DeleteCompetitionAward)
		user.POST("/competition-awards/:id/submit-verification", competitionHandler.SubmitCompetitionAwardVerification)
		user.POST("/competition-awards/:id/cancel-verification", competitionHandler.CancelCompetitionAwardVerification)
		user.GET("/competition-awards/:id/evidence/:file_id", competitionHandler.DownloadOwnCompetitionAwardEvidence)
		user.GET("/competitions/fit", competitionHandler.ListFitEvents)
		if cfg.CompetitionCandidateEngineV2Enabled {
			user.GET("/competitions/candidates", competitionHandler.ListCompetitionCandidates)
			user.POST("/competitions/candidate-signals", competitionHandler.SubmitCompetitionCandidateSignals)
			if cfg.CompetitionAIExplanationEnabled {
				user.POST("/competitions/candidates/explain", competitionHandler.ExplainCompetitionCandidates)
			}
		}
		user.GET("/ai-action-drafts/:id", competitionHandler.GetAIActionDraft)
		accountRoutes.POST("/ai-action-drafts/:id/confirm", competitionHandler.ConfirmAIActionDraft)
		accountRoutes.POST("/ai-action-drafts/:id/cancel", competitionHandler.CancelAIActionDraft)
		user.GET("/featured-applications", community.posts.GetMyFeaturedApplications)
		user.GET("/collaboration-applications/sent", community.posts.GetMyCollaborationApplicationsSent)
		user.GET("/collaboration-applications/received", community.posts.GetMyCollaborationApplicationsReceived)
		user.GET("/revision-proposals/sent", community.posts.GetMyRevisionProposalsSent)
		user.GET("/revision-proposals/received", community.posts.GetMyRevisionProposalsReceived)
		user.POST("/checkin", account.checkin.DoCheckIn)
		user.POST("/checkin/makeup", account.checkin.DoMakeup)
		user.GET("/checkin/status", account.checkin.GetStatus)
		user.GET("/checkin/calendar", account.checkin.GetCalendar)
		user.GET("/checkin/compensations", account.compensation.ListMine)
		user.POST("/checkin/compensations/:id/claims", account.compensation.Claim)
		user.POST("/:id/follow", userHandler.Follow)
		user.DELETE("/:id/follow", userHandler.Unfollow)
		user.GET("/:id/is-following", userHandler.IsFollowing)
	}

	privacyAdmin := r.Group("/api/admin/privacy")
	privacyAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		privacyAdmin.GET("/requests", privacyHandler.ListRequestsForAdmin)
		privacyAdmin.PUT("/requests/:id", privacyHandler.HandleRequest)
	}

	userOptional := r.Group("/api/user")
	userOptional.Use(middleware.OptionalAuthMiddleware(db, cfg.JWTSecret))
	{
		userOptional.GET("/:id", userHandler.GetUserInfo)
		userOptional.GET("/:id/following", userHandler.GetFollowing)
		userOptional.GET("/:id/followers", userHandler.GetFollowers)
		userOptional.GET("/:id/posts/count", userHandler.GetUserPostCount)
		userOptional.GET("/:id/posts", userHandler.GetUserPosts)
		userOptional.GET("/:id/market-posts", userHandler.GetUserMarketPosts)
	}
}
