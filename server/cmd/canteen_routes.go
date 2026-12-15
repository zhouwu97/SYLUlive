package main

import (
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/middleware"
)

func (api routes) registerCanteens(canteenHandler *handlers.CanteenHandler) {
	r, db, cfg := api.engine, api.db, api.cfg

	canteenDishHandler := handlers.NewCanteenDishHandler(db)
	canteenDishPhotoHandler := handlers.NewCanteenDishPhotoHandler(db)
	canteenDishPhotoAdminHandler := handlers.NewCanteenDishPhotoAdminHandler(db)

	// 食堂榜路由

	canteen := r.Group("/api/canteens")
	{
		canteen.GET("", canteenHandler.GetList)
		// 食堂发现/排行聚合接口（公开）：
		// /home 与 /rankings 是静态段，优先于 /:id 注册避免歧义。
		canteen.GET("/home", canteenHandler.GetHome)
		canteen.GET("/rankings", canteenHandler.GetRankings)
		canteen.GET("/search", canteenHandler.Search)
		canteen.GET("/meta", canteenHandler.GetMeta)
		// 食堂详情属于公开内容；存在有效登录态时附带“我的评价/投票”状态。
		canteen.GET("/:id", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetDetail)
		canteen.GET("/:id/detail", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetDetail)
		// 菜品图库公开接口
		canteen.GET("/:id/dishes", canteenDishHandler.ListDishes)
		canteen.GET("/:id/dishes/:dishId", canteenDishHandler.GetDish)
		canteen.GET("/:id/reviews", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetReviews)
		canteen.GET("/:id/display-reviews", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetDisplayReviews)
		canteen.GET("/:id/reviews/history/:userId", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetReviewHistory)
		canteen.GET("/:id/reviewers/:userId/history", middleware.OptionalAuthMiddleware(db, cfg.JWTSecret), canteenHandler.GetReviewHistory)
		canteen.GET("/:id/dish-suggestions", canteenHandler.GetDishSuggestions)
		canteen.GET("/dishes/:dishId/reviews", canteenHandler.GetDishReviews)
		canteen.GET("/dishes/hot", canteenHandler.GetHotDishes)
	}

	canteenAdmin := canteen.Group("")
	canteenAdmin.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.AdminMiddleware(), api.idempotency())
	{
		canteenAdmin.GET("/pending", canteenHandler.AdminListPending)
		canteenAdmin.GET("/admin-list", canteenHandler.AdminListCanteens)
		canteenAdmin.POST("/:id/approve", canteenHandler.ApproveCanteen)
		canteenAdmin.POST("/:id/offline", canteenHandler.OfflineCanteen)
		canteenAdmin.POST("/:id/online", canteenHandler.OnlineCanteen)
		canteenAdmin.DELETE("/:id/pending", canteenHandler.RejectCanteen)
		canteenAdmin.DELETE("/:id", canteenHandler.DeleteCanteen)
		canteenAdmin.PUT("/:id/image", canteenHandler.UpdateImage)
		canteenAdmin.PATCH("/:id", canteenHandler.AdminUpdateCanteen)
		canteenAdmin.GET("/:id/display-tags", canteenHandler.GetDisplayTags)
		canteenAdmin.PUT("/:id/display-tags", canteenHandler.UpdateDisplayTags)
		// 菜品实拍管理与事后治理
		canteenAdmin.GET("/dish-photos/:photoId", canteenDishPhotoAdminHandler.AdminGetDishPhotoDetail)
		canteenAdmin.POST("/dish-photos/:photoId/archive", canteenDishPhotoAdminHandler.ArchiveDishPhoto)
		canteenAdmin.POST("/dish-photos/:photoId/cover", canteenDishPhotoAdminHandler.SetDishPhotoCover)
		canteenAdmin.PATCH("/dishes/:dishId", canteenDishPhotoAdminHandler.AdminUpdateDish)
		canteenAdmin.POST("/dishes/:dishId/merge", canteenDishPhotoAdminHandler.AdminMergeDish)
		canteenAdmin.GET("/:id/admin-dishes", canteenDishPhotoAdminHandler.AdminListDishes)
	}

	canteenWrite := canteen.Group("", middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))

	// 食堂评价、评分与菜品实拍同样是公开展示的用户内容，必须与帖子走同一道
	// 社区规则门禁（此前按路径前缀白名单的写法漏掉了整个 /api/canteens）。
	canteenAuth := canteenWrite.Group("", api.idempotency())
	{
		canteenAuth.POST("", canteenHandler.Create)
		canteenAuth.POST("/:id/rate", canteenHandler.Rate)
		canteenWrite.POST("/:id/reviews", api.resourceWrite("review", canteenHandler.CanReplayReview), canteenHandler.CreateReview)
		canteenWrite.PATCH("/reviews/:reviewId", api.resourceWrite("review", canteenHandler.CanReplayReview), canteenHandler.UpdateReview)
		canteenAuth.GET("/reviews/:reviewId/edit-context", canteenHandler.GetReviewEditContext)
		canteenAuth.DELETE("/reviews/:reviewId", canteenHandler.DeleteReview)
		canteenAuth.DELETE("/ratings/:ratingId", canteenHandler.DeleteLegacyRating)
		canteenAuth.PUT("/reviews/:reviewId/vote", canteenHandler.VoteReview)
		canteenWrite.POST("/dishes/:dishId/reviews", api.resourceWrite("review", canteenHandler.CanReplayDishReview), canteenHandler.CreateDishReview)
		canteenAuth.PUT("/ratings/:ratingId/vote", canteenHandler.VoteRating)
		// 学生上传菜品实拍
		canteenAuth.POST("/:id/dish-photos", canteenDishPhotoHandler.SubmitDishPhoto)
		canteenAuth.POST("/:id/dish-submissions", canteenDishPhotoHandler.SubmitDishPhotoV2)
		canteenAuth.POST("/dishes/:dishId/resubmit", canteenHandler.ResubmitDish)
	}

	// 评价编辑的语义化别名，供新客户端按计划文档使用；旧 /canteens/reviews/:reviewId 保留。
	canteenReviewAuth := r.Group("/api/canteen-reviews")
	canteenReviewAuth.Use(middleware.AuthMiddleware(db, cfg.JWTSecret), middleware.RequireCommunityRules(db))
	canteenReviewAuth.PATCH("/:reviewId", api.resourceWrite("review", canteenHandler.CanReplayReview), canteenHandler.UpdateReview)
	canteenReviewAuth.DELETE("/:reviewId", api.idempotency(), canteenHandler.DeleteReview)
}
