package main

import (
	"github.com/gin-gonic/gin"

	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

type communityHandlers struct {
	posts         *handlers.PostHandler
	replies       *handlers.ReplyHandler
	likes         *handlers.LikeHandler
	notifications *handlers.NotificationHandler
	governance    *handlers.PostGovernanceHandler
	appeals       *handlers.AppealHandler
}

func (api routes) newCommunityHandlers() communityHandlers {
	db, cfg := api.db, api.cfg

	postHandler := handlers.NewPostHandler(db, cfg.JPushAppKey, cfg.JPushMasterSecret, api.security.events)
	postHandler.SetFeedPersonalization(cfg.HomeFeedPersonalizationShadow, cfg.HomeFeedPersonalizationPercent)
	postHandler.SetFeedPersonalizationV5(cfg.HomeFeedV5PersonalizationShadow, cfg.HomeFeedV5PersonalizationPercent)
	replyHandler := handlers.NewReplyHandler(db, cfg.JPushAppKey, cfg.JPushMasterSecret, api.security.events)
	postGovernanceHandler := handlers.NewPostGovernanceHandler(db)
	postGovernanceHandler.SetUploadDir(cfg.UploadDir)
	appealHandler := handlers.NewAppealHandler(db)
	appealHandler.SetUploadDir(cfg.UploadDir)

	return communityHandlers{
		posts: postHandler, replies: replyHandler, likes: handlers.NewLikeHandler(db),
		notifications: handlers.NewNotificationHandler(db), governance: postGovernanceHandler, appeals: appealHandler,
	}
}

func (api routes) registerNotifications(community communityHandlers) {
	r, db, cfg := api.engine, api.db, api.cfg

	r.GET("/api/notifications", middleware.AuthMiddleware(db, cfg.JWTSecret), community.notifications.GetNotifications)
	r.GET("/api/notifications/replies/unread", middleware.AuthMiddleware(db, cfg.JWTSecret), community.notifications.GetUnreadReplyNotifications)
	r.GET("/api/notifications/unread-count", middleware.AuthMiddleware(db, cfg.JWTSecret), community.notifications.GetUnreadCount)
	r.GET("/api/notifications/unread_count", middleware.AuthMiddleware(db, cfg.JWTSecret), community.notifications.GetUnreadCount) // keep for backwards compatibility just in case
	r.POST("/api/notifications/read", middleware.AuthMiddleware(db, cfg.JWTSecret), api.receiptWrite(), community.notifications.MarkAllRead)
	r.POST("/api/notifications/replies/read", middleware.AuthMiddleware(db, cfg.JWTSecret), api.receiptWrite(), community.notifications.MarkAllRepliesRead)
	r.POST("/api/notifications/read-selected", middleware.AuthMiddleware(db, cfg.JWTSecret), api.receiptWrite(), community.notifications.MarkSelectedRead)
}

func (api routes) registerPostReads(community communityHandlers) gin.HandlerFunc {
	r, db, cfg := api.engine, api.db, api.cfg

	topicHandler := handlers.NewTopicHandler(db)
	searchHandler := handlers.NewSearchHandler(db, community.posts, api.security.events)

	// 帖子路由

	topics := r.Group("/api/topics")
	{
		topics.GET("/search", topicHandler.Search)
		topics.GET("/recommend", topicHandler.Recommend)
	}

	posts := r.Group("/api/posts")

	postReads := middleware.CommunityReadRateLimit()
	posts.Use(middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), postReads)
	{
		posts.GET("", community.posts.GetList)
		posts.GET("/featured", community.posts.GetFeaturedList)
		posts.GET("/:id", community.posts.GetOne)
		posts.GET("/:id/replies", community.replies.GetList)
		posts.GET("/:id/replies/:replyId/children", community.replies.GetChildren)
		posts.GET("/:id/replies/:replyId/context", community.replies.GetReplyContext)
	}
	r.GET("/api/search", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), searchHandler.Search)

	return postReads
}

func (api routes) registerCollaboration(community communityHandlers) {
	r, db, cfg := api.engine, api.db, api.cfg

	r.POST("/api/collaboration-applications/:id/approve", middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency(), community.posts.ApproveCollaborationApplication)
	r.POST("/api/collaboration-applications/:id/reject", middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency(), community.posts.RejectCollaborationApplication)
	r.POST("/api/revision-proposals/:id/approve", middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency(), community.posts.ApproveRevisionProposal)
	r.POST("/api/revision-proposals/:id/reject", middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency(), community.posts.RejectRevisionProposal)
}

func (api routes) registerPolls() {
	r, db, cfg := api.engine, api.db, api.cfg

	pollHandler := handlers.NewPollHandler(db)

	// 投票公开读取使用可选鉴权，以返回当前用户的选择和结果权限。

	pollsPublic := r.Group("/api/polls")
	pollsPublic.Use(middleware.OptionalAuthMiddleware(db, cfg.JWTSecret))
	{
		pollsPublic.GET("", pollHandler.List)
		pollsPublic.GET("/:id", pollHandler.Get)
	}

	pollsAuth := r.Group("/api/polls")
	pollsAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret))
	{
		pollsAuth.POST("", middleware.RequireCommunityRules(db), api.resourceWrite("", pollHandler.CanReplayPoll), pollHandler.Create)
		pollsAuth.PUT("/:id", middleware.RequireCommunityRules(db), api.resourceWrite("", pollHandler.CanReplayPoll), pollHandler.Update)
		pollsAuth.DELETE("/:id", api.resourceWrite(":id", pollHandler.CanReplayPoll), pollHandler.Delete)
		pollsAuth.PUT("/:id/ballot", api.resourceWrite("", pollHandler.CanReplayPoll), pollHandler.PutBallot)
		pollsAuth.POST("/:id/close", api.resourceWrite("", pollHandler.CanReplayPoll), pollHandler.Close)
	}
	r.GET("/api/me/polls", middleware.AuthMiddleware(db, cfg.JWTSecret), pollHandler.ListMine)
}

func (api routes) registerPostWrites(community communityHandlers, postReads gin.HandlerFunc) {
	r, db, cfg := api.engine, api.db, api.cfg

	postsAuth := r.Group("/api/posts")
	postsAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), postReads, middleware.RequireCommunityRules(db))
	{
		postsAuth.POST("", api.resourceWrite("", community.posts.CanReplayPost), community.posts.Create)
		postsAuth.PUT("/:id", api.resourceWrite("", community.posts.CanReplayPost), community.posts.Update)
		postsAuth.PATCH("/:id/status", api.resourceWrite("", community.posts.CanReplayPost), community.posts.UpdateStatus)
		postsAuth.DELETE("/:id", api.resourceWrite(":id", community.posts.CanReplayPost), community.posts.Delete)
		postsAuth.POST("/:id/featured-applications", api.idempotency(), community.posts.CreateFeaturedApplication)
		postsAuth.GET("/:id/featured-application-status", community.posts.GetFeaturedApplicationStatus)
		postsAuth.POST("/:id/collaboration-applications", api.idempotency(), community.posts.CreateCollaborationApplication)
		postsAuth.POST("/:id/revision-proposals", api.idempotency(), community.posts.CreateRevisionProposal)
		postsAuth.POST("/:id/replies", api.resourceWrite("", community.replies.CanReplayReply), community.replies.Create)
		registerPostBookmarkWriteRoutes(postsAuth.Group("", api.idempotency()), community.posts)
		postsAuth.POST("/:id/appeal", api.idempotency(), handlers.RetiredCourt)
		postsAuth.POST("/:id/rectification-review", api.idempotency(), community.governance.SubmitRectification)
		postsAuth.GET("/:id/notifications/unread", community.notifications.GetPostUnreadReplyNotifications)
	}

	// 回复路由（带认证）

	replies := r.Group("/api/replies")
	replies.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))
	{
		replies.DELETE("/:id", api.resourceWrite(":id", community.replies.CanReplayReply), community.replies.Delete)
		replies.GET("/me", community.replies.GetMeList)
	}

	// 点赞路由

	like := r.Group("/api")
	like.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db), api.idempotency())
	{
		like.POST("/posts/:id/like", community.likes.LikePost)
		like.DELETE("/posts/:id/like", community.likes.UnlikePost)
		like.POST("/replies/:id/like", community.likes.LikeReply)
		like.DELETE("/replies/:id/like", community.likes.UnlikeReply)
	}
}

func (api routes) registerFeed() {
	r, db, cfg := api.engine, api.db, api.cfg

	feedHandler := handlers.NewFeedHandler(db)
	feedEventHandler := handlers.NewFeedEventHandler(db)

	// Feed 推荐路由（FEED-1 用户控制 + FEED-2 行为事件采集）

	feed := r.Group("/api/feed")
	feed.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), api.idempotency())
	{
		feed.PUT("/posts/:post_id/not-interested", feedHandler.MarkNotInterested)
		feed.DELETE("/posts/:post_id/not-interested", feedHandler.UndoNotInterested)
		feed.PUT("/authors/:author_id/hidden", feedHandler.HideAuthor)
		feed.DELETE("/authors/:author_id/hidden", feedHandler.RestoreAuthor)
		feed.GET("/hidden-authors", feedHandler.GetHiddenAuthors)
		feed.POST("/events/batch", feedEventHandler.RecordEventsBatch)
	}
}
