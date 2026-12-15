package services

import (
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"

	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

// CourseMergeDecision 伴随教师合并执行的课程归并决策。
type CourseMergeDecision struct {
	LoserSubjectID     uint `json:"loser_subject_id"`
	KeeperSubjectID    uint `json:"keeper_subject_id"`
	MergeSubjectEntity bool `json:"merge_subject_entity"`
}

// GovernanceDecisions 结构化治理决策。
type GovernanceDecisions struct {
	TeacherAliases []string              `json:"teacher_aliases,omitempty"`
	CourseAliases  []string              `json:"course_aliases,omitempty"`
	SubjectMerges  []CourseMergeDecision `json:"subject_merges,omitempty"`
}

// MergeInput 合并请求体。
type MergeInput struct {
	KeeperID               uint                  `json:"keeper_id"`
	LoserIDs               []uint                `json:"loser_ids"`
	SnapshotToken          string                `json:"snapshot_token,omitempty"`
	CourseMerges           []CourseMergeDecision `json:"course_merges,omitempty"`
	RegisterTeacherAliases *bool                 `json:"register_teacher_aliases,omitempty"`
	RegisterAliasesCompat  *bool                 `json:"register_aliases,omitempty"`
	Decisions              *GovernanceDecisions  `json:"decisions,omitempty"`
	FinalTeacherName       string                `json:"final_teacher_name,omitempty"`
	Reason                 string                `json:"reason,omitempty"`
}

type aliasPlanItem struct {
	Alias      string `json:"alias"`
	Normalized string `json:"normalized_alias"`
	TargetID   uint   `json:"target_id"`
	TargetName string `json:"target_name"`
	Status     string `json:"status"` // to_create | existing_same_target | conflict
	Conflict   string `json:"conflict,omitempty"`
}

type loserPlan struct {
	Teacher               GovernanceTeacherView `json:"teacher"`
	ActiveRatings         int                   `json:"active_ratings"`
	MigratedRatings       int                   `json:"migrated_ratings"`
	SoftDeletedRatings    int                   `json:"soft_deleted_ratings"`
	MovedVotes            int                   `json:"moved_votes"`
	RelinkedSubmissions   int                   `json:"relinked_submissions"`
	SupersededSubmissions int                   `json:"superseded_submissions"`
	DuplicateUsers        []uint                `json:"duplicate_users"`
	AlreadyMerged         bool                  `json:"already_merged"`
}

type courseMergePlan struct {
	LoserSubjectID      uint   `json:"loser_subject_id"`
	LoserSubjectName    string `json:"loser_subject_name"`
	KeeperSubjectID     uint   `json:"keeper_subject_id"`
	KeeperSubjectName   string `json:"keeper_subject_name"`
	MergeSubjectEntity  bool   `json:"merge_subject_entity"`
	RehungTeachers      int    `json:"rehung_teachers"`
	CollisionTeachers   int    `json:"collision_teachers"`
	RelinkedSubmissions int    `json:"relinked_submissions"`
	CourseAlias         string `json:"course_alias,omitempty"`
	CourseAliasStatus   string `json:"course_alias_status,omitempty"`
}

// RatingConflictDetail 评价冲突明细（详尽展示给管理员）。
// RatingConflictLoserItem 冲突中被淘汰的评价明细（供治理工作台展示）。
type RatingConflictLoserItem struct {
	RatingID  uint   `json:"rating_id"`
	TeacherID uint   `json:"teacher_id"`
	Star      int    `json:"star"`
	Comment   string `json:"comment"`
}

type RatingConflictDetail struct {
	UserID              uint                      `json:"user_id"`
	Nickname            string                    `json:"nickname"`
	UserNickname        string                    `json:"user_nickname,omitempty"`
	KeeperRatingID      uint                      `json:"keeper_rating_id"`
	KeeperRatingStar    int                       `json:"keeper_rating_star"`
	KeeperRatingComment string                    `json:"keeper_rating_comment"`
	LoserRatingID       uint                      `json:"loser_rating_id"`
	LoserRatingStar     int                       `json:"loser_rating_star"`
	LoserRatingComment  string                    `json:"loser_rating_comment"`
	WinnerRatingID      uint                      `json:"winner_rating_id"`
	WinnerRatingStar    int                       `json:"winner_rating_star"`
	WinnerCreatedAt     *time.Time                `json:"winner_created_at,omitempty"`
	LoserRatings        []RatingConflictLoserItem `json:"loser_ratings"`
	WinnerSubmissionID  *uint                     `json:"winner_submission_id,omitempty"`
}

// MergePlan 合并影响预览：完全基于只读计算，绝不写数据库。
type MergePlan struct {
	SnapshotToken    string                `json:"snapshot_token"`
	MergeAllowed     bool                  `json:"merge_allowed"`
	BlockReason      string                `json:"block_reason,omitempty"`
	Keeper           GovernanceTeacherView `json:"keeper"`
	Losers           []loserPlan           `json:"losers"`
	LoserIDs         []uint                `json:"loser_ids,omitempty"`
	IdempotentLosers []uint                `json:"idempotent_losers"`
	CourseMerges     []courseMergePlan     `json:"course_merges"`
	SubjectMerges    []courseMergePlan     `json:"subject_merges,omitempty"`
	TeacherAliases   []aliasPlanItem       `json:"teacher_aliases"`
	CourseAliases    []aliasPlanItem       `json:"course_aliases"`
	Conflicts        []string              `json:"conflicts,omitempty"`
	HasConflicts     bool                  `json:"has_conflicts"`

	TotalRatingsMigrated       int                    `json:"ratings_migrated"`
	TotalRatingsSoftDeleted    int                    `json:"ratings_soft_deleted"`
	TotalRatingsPreserved      int                    `json:"ratings_preserved"`
	RatingConflictsCount       int                    `json:"rating_conflicts_count"`
	RatingConflicts            []RatingConflictDetail `json:"rating_conflicts,omitempty"`
	RatingConflictDetails      []RatingConflictDetail `json:"rating_conflict_details,omitempty"`
	TotalVotesMigrated         int                    `json:"votes_migrated"`
	TotalVoteConflictsDeduped  int                    `json:"vote_conflicts_deduped"`
	VotesDeduped               int                    `json:"votes_deduped"`
	TotalSubmissionsMigrated   int                    `json:"submissions_migrated"`
	TotalSubmissionsSuperseded int                    `json:"submissions_superseded"`

	TotalTeachersBefore int `json:"total_teachers_before"`
	TotalTeachersAfter  int `json:"total_teachers_after"`
	TotalSubjectsBefore int `json:"total_subjects_before"`
	TotalSubjectsAfter  int `json:"total_subjects_after"`
}

// buildMergePlan 构建合并计划。
func (s *TeacherGovernanceService) buildMergePlan(db *gorm.DB, input MergeInput) (*MergePlan, error) {
	if input.KeeperID == 0 || len(input.LoserIDs) == 0 {
		return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "必须指定合并目标与至少一位被合并教师", nil)
	}
	if input.Decisions != nil && len(input.Decisions.SubjectMerges) > 0 && len(input.CourseMerges) == 0 {
		input.CourseMerges = input.Decisions.SubjectMerges
	}

	loserSet := map[uint]bool{}
	uniqueLosers := make([]uint, 0, len(input.LoserIDs))
	for _, id := range input.LoserIDs {
		if id == 0 {
			continue
		}
		if id == input.KeeperID || loserSet[id] {
			return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "合并列表中包含目标教师本人或重复项", nil)
		}
		loserSet[id] = true
		uniqueLosers = append(uniqueLosers, id)
	}
	if len(uniqueLosers) == 0 {
		return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "必须指定至少一位被合并教师", nil)
	}

	var keeper models.Teacher
	if err := db.Where("id = ?", input.KeeperID).First(&keeper).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, governanceErr(CodeTeacherNotFound, "目标教师不存在", nil)
		}
		return nil, govSnapshotReadError(govSnapStageTeachers, err)
	}
	if keeper.MergedIntoID != nil {
		return nil, governanceErr(CodeTeacherAlreadyMerged, "目标教师已被合并，不能作为合并目标", nil)
	}
	keeperSubjectID := derefUint(keeper.CourseSubjectID)

	plan := &MergePlan{
		TeacherAliases:  []aliasPlanItem{},
		CourseAliases:   []aliasPlanItem{},
		Conflicts:       []string{},
		RatingConflicts: []RatingConflictDetail{},
		MergeAllowed:    true,
	}

	decisionBySubject := map[uint]CourseMergeDecision{}
	for _, decision := range input.CourseMerges {
		if decision.KeeperSubjectID == 0 || decision.LoserSubjectID == 0 {
			return nil, governanceErr(CodeInvalidGovernanceDecision, "课程归并决策缺少学科 ID", nil)
		}
		if decision.KeeperSubjectID != keeperSubjectID {
			return nil, governanceErr(CodeInvalidGovernanceDecision, "课程归并目标必须是目标教师所属学科", nil)
		}
		decisionBySubject[decision.LoserSubjectID] = decision
	}

	registerAliases := true
	if input.RegisterTeacherAliases != nil {
		registerAliases = *input.RegisterTeacherAliases
	} else if input.RegisterAliasesCompat != nil {
		registerAliases = *input.RegisterAliasesCompat
	}

	keeperView, err := teacherViewOf(db, keeper)
	if err != nil {
		return nil, err
	}
	plan.Keeper = keeperView

	finalTName := strings.TrimSpace(input.FinalTeacherName)
	if finalTName != "" {
		if len([]rune(finalTName)) > models.TeacherNameMaxLength {
			return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "最终教师名称超出长度上限", nil)
		}
		if keeperSubjectID != 0 {
			normalizedFinal := models.NormalizeTeacherName(finalTName)
			var conflictT models.Teacher
			err := db.Where("course_subject_id = ? AND name_normalized = ? AND id != ? AND merged_into_id IS NULL",
				keeperSubjectID, normalizedFinal, keeper.ID).First(&conflictT).Error
			if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
				return nil, govSnapshotReadError(govSnapStageTeachers, err)
			}
			if err == nil && !loserSet[conflictT.ID] {
				msg := fmt.Sprintf("最终教师姓名 %q 与同一学科下已有活动教师 %q(#%d) 冲突", finalTName, conflictT.Name, conflictT.ID)
				plan.Conflicts = append(plan.Conflicts, msg)
				plan.MergeAllowed = false
				plan.BlockReason = msg
			}
		}
		plan.Keeper.Name = finalTName
	}

	// 读取 keeper 上的所有活动评价（按 user_id 索引，供冲突比对）
	var keeperRatings []models.TeacherRating
	if err := db.Where("teacher_id = ? AND deleted_at IS NULL AND status = ?", keeper.ID, "normal").Find(&keeperRatings).Error; err != nil {
		return nil, govSnapshotReadError(govSnapStageRatings, err)
	}
	keeperRatingsByUser := map[uint]models.TeacherRating{}
	for _, r := range keeperRatings {
		keeperRatingsByUser[r.UserID] = r
	}

	// 汇总所有 loser 的所有活动评价
	var allLoserRatings []models.TeacherRating
	if err := db.Where("teacher_id IN ? AND deleted_at IS NULL AND status = ?", uniqueLosers, "normal").
		Order("created_at DESC, id DESC").Find(&allLoserRatings).Error; err != nil {
		return nil, govSnapshotReadError(govSnapStageRatings, err)
	}
	loserRatingsByUser := map[uint][]models.TeacherRating{}
	for _, r := range allLoserRatings {
		loserRatingsByUser[r.UserID] = append(loserRatingsByUser[r.UserID], r)
	}

	// 计算评价冲突与明细
	for userID, lRatings := range loserRatingsByUser {
		kRating, hasKeeper := keeperRatingsByUser[userID]
		if !hasKeeper && len(lRatings) == 1 {
			// 无冲突，直接迁移 1 条
			plan.TotalRatingsMigrated++
			continue
		}
		// 存在冲突（多个 loser 有同用户评价，或者 keeper 与 loser 有同用户评价）
		plan.RatingConflictsCount++
		allCandidateRatings := make([]models.TeacherRating, 0, len(lRatings)+1)
		if hasKeeper {
			allCandidateRatings = append(allCandidateRatings, kRating)
		}
		allCandidateRatings = append(allCandidateRatings, lRatings...)
		sort.Slice(allCandidateRatings, func(i, j int) bool {
			if !allCandidateRatings[i].CreatedAt.Equal(allCandidateRatings[j].CreatedAt) {
				return allCandidateRatings[i].CreatedAt.After(allCandidateRatings[j].CreatedAt)
			}
			return allCandidateRatings[i].ID > allCandidateRatings[j].ID
		})
		winner := allCandidateRatings[0]

		// 统计口径与执行一致：仅当胜出评价来自 loser 时才发生"迁移"；
		// 若 keeper 原评价胜出，则 loser 评价全部软删，迁移数为 0。
		if !hasKeeper || winner.ID != kRating.ID {
			plan.TotalRatingsMigrated++
		} else {
			plan.TotalRatingsPreserved++
		}
		plan.TotalRatingsSoftDeleted += len(allCandidateRatings) - 1

		var userObj models.User
		nickname := ""
		if err := db.Select("nickname").First(&userObj, userID).Error; err == nil {
			nickname = userObj.Nickname
		} else if !errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, govSnapshotReadError("nickname", err)
		}

		firstLoserRating := lRatings[0]
		detail := RatingConflictDetail{
			UserID:              userID,
			Nickname:            nickname,
			UserNickname:        nickname,
			KeeperRatingID:      kRating.ID,
			KeeperRatingStar:    kRating.Star,
			KeeperRatingComment: kRating.Comment,
			LoserRatingID:       firstLoserRating.ID,
			LoserRatingStar:     firstLoserRating.Star,
			LoserRatingComment:  firstLoserRating.Comment,
			WinnerRatingID:      winner.ID,
			WinnerRatingStar:    winner.Star,
			WinnerCreatedAt:     &winner.CreatedAt,
		}
		for _, cr := range allCandidateRatings {
			if cr.ID == winner.ID {
				continue
			}
			detail.LoserRatings = append(detail.LoserRatings, RatingConflictLoserItem{
				RatingID:  cr.ID,
				TeacherID: cr.TeacherID,
				Star:      cr.Star,
				Comment:   cr.Comment,
			})
		}
		var winnerSub models.CourseEvaluationSubmission
		if err := db.Where("teacher_rating_id = ?", winner.ID).First(&winnerSub).Error; err == nil {
			detail.WinnerSubmissionID = &winnerSub.ID
		} else if !errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, govSnapshotReadError(govSnapStageSubmissions, err)
		}
		plan.RatingConflicts = append(plan.RatingConflicts, detail)

		// 统计投票去重与迁移
		targets := make(map[uint]uint, len(allCandidateRatings))
		for _, r := range allCandidateRatings {
			targets[r.ID] = winner.ID
		}
		moved, duplicates, err := models.PlanTeacherRatingVotes(db, targets)
		if err != nil {
			return nil, govSnapshotReadError(govSnapStageVotes, err)
		}
		plan.TotalVoteConflictsDeduped += len(duplicates)
		plan.TotalVotesMigrated += len(moved)

		// 统计提交记录归并与 superseded 数量
		loserRatingIDs := make([]uint, 0, len(allCandidateRatings)-1)
		for _, r := range allCandidateRatings {
			if r.ID != winner.ID {
				loserRatingIDs = append(loserRatingIDs, r.ID)
			}
		}
		var supersededCount int64
		if err := db.Model(&models.CourseEvaluationSubmission{}).Where("teacher_rating_id IN ?", loserRatingIDs).Count(&supersededCount).Error; err != nil {
			return nil, govSnapshotReadError(govSnapStageSubmissions, err)
		}
		plan.TotalSubmissionsSuperseded += int(supersededCount)
	}

	// 统计普通提交迁移数量
	var normalSubCount int64
	if err := db.Model(&models.CourseEvaluationSubmission{}).
		Where("teacher_id IN ? AND status <> ?", uniqueLosers, models.CourseEvaluationStatusSuperseded).
		Count(&normalSubCount).Error; err != nil {
		return nil, govSnapshotReadError(govSnapStageSubmissions, err)
	}
	plan.TotalSubmissionsMigrated = int(normalSubCount)

	// 分析各个 loser
	mergeIgnoreTeacherIDs := map[uint]bool{keeper.ID: true}
	for _, id := range uniqueLosers {
		mergeIgnoreTeacherIDs[id] = true
	}

	var queriedLosers []models.Teacher
	for _, loserID := range uniqueLosers {
		var loser models.Teacher
		if err := db.Where("id = ?", loserID).First(&loser).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return nil, governanceErr(CodeTeacherNotFound, fmt.Sprintf("被合并教师 #%d 不存在", loserID), nil)
			}
			return nil, govSnapshotReadError(govSnapStageTeachers, err)
		}
		loserView, err := teacherViewOf(db, loser)
		if err != nil {
			return nil, err
		}
		queriedLosers = append(queriedLosers, loser)
		if loser.MergedIntoID != nil {
			if *loser.MergedIntoID == keeper.ID {
				plan.IdempotentLosers = append(plan.IdempotentLosers, loser.ID)
				plan.Losers = append(plan.Losers, loserPlan{
					Teacher:       loserView,
					AlreadyMerged: true,
				})
				continue
			}
			return nil, governanceErr(CodeTeacherAlreadyMerged, fmt.Sprintf("教师 #%d 已被合并至其他教师(#%d)", loser.ID, *loser.MergedIntoID), nil)
		}

		loserSubj := derefUint(loser.CourseSubjectID)
		if loserSubj != 0 && loserSubj != keeperSubjectID {
			decision, hasDecision := decisionBySubject[loserSubj]
			if !hasDecision {
				msg := fmt.Sprintf("教师 %q 与目标属于不同课程，请选择课程处理方式（仅合并教师或同时归并课程）", loser.Name)
				plan.Conflicts = append(plan.Conflicts, msg)
				plan.MergeAllowed = false
				plan.BlockReason = msg
			} else if decision.MergeSubjectEntity {
				// 情况 B：教师 + 课程一起合并，检查原课程是否仍有其他活动教师
				var leftoverCount int64
				if err := db.Model(&models.Teacher{}).
					Where("course_subject_id = ? AND merged_into_id IS NULL AND id NOT IN ?", loserSubj, uniqueLosers).
					Count(&leftoverCount).Error; err != nil {
					return nil, govSnapshotReadError(govSnapStageTeachers, err)
				}
				if leftoverCount > 0 {
					msg := fmt.Sprintf("原课程仍有 %d 位活动教师，不满足课程合并条件（仅在 loser 课程无其他活动教师时允许合并）", leftoverCount)
					plan.Conflicts = append(plan.Conflicts, msg)
					plan.MergeAllowed = false
					plan.BlockReason = msg
				}
			}
			// 情况 A：hasDecision && !decision.MergeSubjectEntity（仅合并教师，保留各自课程实体，允许合并）
		}

		var lRatingsThisLoser []models.TeacherRating
		if err := db.Where("teacher_id = ? AND deleted_at IS NULL AND status = ?", loser.ID, "normal").Find(&lRatingsThisLoser).Error; err != nil {
			return nil, govSnapshotReadError(govSnapStageRatings, err)
		}
		lpMigrated := 0
		lpSoftDeleted := 0
		lpMovedVotes := 0
		for _, r := range lRatingsThisLoser {
			allRatings := []models.TeacherRating{}
			if kr, ok := keeperRatingsByUser[r.UserID]; ok {
				allRatings = append(allRatings, kr)
			}
			if lrs, ok := loserRatingsByUser[r.UserID]; ok {
				allRatings = append(allRatings, lrs...)
			}
			sort.Slice(allRatings, func(i, j int) bool {
				if !allRatings[i].CreatedAt.Equal(allRatings[j].CreatedAt) {
					return allRatings[i].CreatedAt.After(allRatings[j].CreatedAt)
				}
				return allRatings[i].ID > allRatings[j].ID
			})
			if len(allRatings) > 0 {
				winner := allRatings[0]
				if winner.ID == r.ID {
					lpMigrated++
				} else {
					lpSoftDeleted++
					var vc int64
					if err := db.Model(&models.TeacherRatingVote{}).Where("rating_id = ?", r.ID).Count(&vc).Error; err != nil {
						return nil, govSnapshotReadError(govSnapStageVotes, err)
					}
					lpMovedVotes += int(vc)
				}
			}
		}

		var relinkedSubCount, supersededSubCount int64
		if err := db.Model(&models.CourseEvaluationSubmission{}).
			Where("teacher_id = ? AND status <> ?", loser.ID, models.CourseEvaluationStatusSuperseded).
			Count(&relinkedSubCount).Error; err != nil {
			return nil, govSnapshotReadError(govSnapStageSubmissions, err)
		}
		var thisLoserRatingIDs []uint
		for _, r := range lRatingsThisLoser {
			thisLoserRatingIDs = append(thisLoserRatingIDs, r.ID)
		}
		if len(thisLoserRatingIDs) > 0 {
			if err := db.Model(&models.CourseEvaluationSubmission{}).
				Where("teacher_id = ? AND teacher_rating_id IN ?", loser.ID, thisLoserRatingIDs).
				Count(&supersededSubCount).Error; err != nil {
				return nil, govSnapshotReadError(govSnapStageSubmissions, err)
			}
		}

		lp := loserPlan{
			Teacher:               loserView,
			ActiveRatings:         len(lRatingsThisLoser),
			MigratedRatings:       lpMigrated,
			SoftDeletedRatings:    lpSoftDeleted,
			MovedVotes:            lpMovedVotes,
			RelinkedSubmissions:   int(relinkedSubCount),
			SupersededSubmissions: int(supersededSubCount),
		}
		plan.Losers = append(plan.Losers, lp)

		// 教师别名规划
		if registerAliases && models.NormalizeTeacherName(loser.Name) != models.NormalizeTeacherName(keeper.Name) {
			targetSubject := keeperSubjectID
			if targetSubject != 0 {
				aliasItem, conflictMsg, err := planTeacherAlias(db, targetSubject, loser.Name, keeper.ID, keeper.Name, mergeIgnoreTeacherIDs)
				if err != nil {
					return nil, err
				}
				plan.TeacherAliases = append(plan.TeacherAliases, aliasItem)
				if conflictMsg != "" {
					plan.Conflicts = append(plan.Conflicts, conflictMsg)
					plan.MergeAllowed = false
					plan.BlockReason = conflictMsg
				}
			}
		}
	}

	// 课程归并规划：优先使用输入决策，并自动发现未配置决策的跨学科 Loser
	plannedSubjects := map[uint]bool{}
	for _, decision := range input.CourseMerges {
		cmp, err := planCourseMerge(db, decision, keeper, mergeIgnoreTeacherIDs, plan)
		if err != nil {
			return nil, err
		}
		plan.CourseMerges = append(plan.CourseMerges, *cmp)
		plannedSubjects[decision.LoserSubjectID] = true
	}
	for _, loser := range queriedLosers {
		loserSubj := derefUint(loser.CourseSubjectID)
		if loserSubj != 0 && loserSubj != keeperSubjectID && !plannedSubjects[loserSubj] {
			defaultDecision := CourseMergeDecision{
				LoserSubjectID:     loserSubj,
				KeeperSubjectID:    keeperSubjectID,
				MergeSubjectEntity: false,
			}
			cmp, err := planCourseMerge(db, defaultDecision, keeper, mergeIgnoreTeacherIDs, plan)
			if err != nil {
				return nil, err
			}
			plan.CourseMerges = append(plan.CourseMerges, *cmp)
			plannedSubjects[loserSubj] = true
		}
	}

	plan.HasConflicts = len(plan.Conflicts) > 0
	dataDigest, operationDigest, snapshotErr := computeTeacherMergeDigests(db, input)
	if snapshotErr != nil {
		return nil, snapshotErr
	}
	plan.SnapshotToken = governanceSnapshotToken(dataDigest, operationDigest)

	plan.TotalTeachersBefore = 1 + len(uniqueLosers)
	plan.TotalTeachersAfter = 1

	plan.RatingConflictDetails = plan.RatingConflicts
	plan.VotesDeduped = plan.TotalVoteConflictsDeduped
	plan.SubjectMerges = plan.CourseMerges
	plan.LoserIDs = uniqueLosers

	return plan, nil
}

// planCourseMerge 规划课程合并。
func planCourseMerge(db *gorm.DB, decision CourseMergeDecision, keeper models.Teacher, mergeIgnoreIDs map[uint]bool, plan *MergePlan) (*courseMergePlan, error) {
	var loserSubject, keeperSubject models.CourseSubject
	if err := db.First(&loserSubject, decision.LoserSubjectID).Error; err != nil {
		return nil, governanceErr(CodeTeacherNotFound, "课程归并源学科不存在", err)
	}
	if err := db.First(&keeperSubject, decision.KeeperSubjectID).Error; err != nil {
		return nil, governanceErr(CodeTeacherNotFound, "课程归并目标学科不存在", err)
	}

	cmp := &courseMergePlan{
		LoserSubjectID:     loserSubject.ID,
		LoserSubjectName:   loserSubject.Name,
		KeeperSubjectID:    keeperSubject.ID,
		KeeperSubjectName:  keeperSubject.Name,
		MergeSubjectEntity: decision.MergeSubjectEntity,
	}

	if decision.MergeSubjectEntity {
		aliasItem, conflictMsg, err := planCourseAliasExcluding(db, loserSubject.Name, keeperSubject.ID, keeperSubject.Name, []uint{loserSubject.ID})
		if err != nil {
			return nil, err
		}
		cmp.CourseAlias = loserSubject.Name
		cmp.CourseAliasStatus = aliasItem.Status
		plan.CourseAliases = append(plan.CourseAliases, aliasItem)
		if conflictMsg != "" {
			plan.Conflicts = append(plan.Conflicts, conflictMsg)
			plan.MergeAllowed = false
			plan.BlockReason = conflictMsg
		}
	}
	return cmp, nil
}
