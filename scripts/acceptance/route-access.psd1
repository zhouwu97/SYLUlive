@{
    Super = @{
        '^\w+ /api/super(?:/|$)' = 'server/cmd/admin_routes.go:registerSuperAdmin'
        '^POST /api/admin/promote$' = 'server/cmd/admin_routes.go:registerAdmin'
        '^\w+ /api/admin/competition-awards/verifications(?:/|$)' = 'server/cmd/admin_routes.go:registerAdmin'
        '^POST /api/admin/lottery/:id/draw$' = 'server/cmd/campus_routes.go:registerLottery'
        '^POST /api/admin/class-period-profiles/:id/publish$' = 'server/cmd/campus_routes.go:registerCampus (handler)'
        '^POST /api/admin/ai/knowledge/(release|rollback|:id/(publish|revoke|supersede))$' = 'server/cmd/ai_routes.go:registerAI (handler)'
    }
    Admin = @{
        '^\w+ /api/(api/)?admin(?:/|$)' = 'server/cmd/admin_routes.go:registerAdmin,server/cmd/teacher_routes.go:registerTeacherGovernance'
        '^(GET /api/reports|PUT /api/reports/:id/handle)$' = 'server/cmd/moderation_routes.go:registerModeration'
        '^PUT /api/tutorial/:key$' = 'server/cmd/feedback_routes.go:registerFeedback'
        '^(GET /api/(announcements|notices)/admin/list|POST /api/(announcements|notices)|(?:PUT|DELETE) /api/(announcements|notices)/:id)$' = 'server/cmd/announcement_routes.go:registerAnnouncementRoutes'
        '^((GET /api/teachers/(pending|logs|admin/:id/votes))|(PUT /api/teachers/:id/verify)|(DELETE /api/teachers/:id/reject)|(POST /api/teachers/(:id/merge-into|admin/:id/vote-remove)))$' = 'server/cmd/teacher_routes.go:registerTeachers'
        '^(GET /api/majors/pending|PUT /api/majors/:id/verify|DELETE /api/majors/:id(/reject)?)$' = 'server/cmd/major_routes.go:registerMajors'
        '^(GET /api/canteens/(pending|admin-list|:id/(display-tags|admin-dishes)|dish-photos/:photoId)|POST /api/canteens/(:id/(approve|offline|online)|dish-photos/:photoId/(archive|cover)|dishes/:dishId/merge)|DELETE /api/canteens/:id(/pending)?|PUT /api/canteens/:id/(image|display-tags)|PATCH /api/canteens/(:id|dishes/:dishId))$' = 'server/cmd/canteen_routes.go:registerCanteens'
        '^(POST /api/violations|PUT /api/violations/:id/appeal)$' = 'server/cmd/moderation_routes.go:registerViolations'
    }
}
