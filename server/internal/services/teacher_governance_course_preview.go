package services

import (
	"errors"
	"fmt"
	"math"
	"strings"

	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

// CourseMergeTeacherPair 课程合并中配对的教师
type CourseMergeTeacherPair struct {
	LoserTeacherID   uint   `json:"loser_teacher_id"`
	KeeperTeacherID  uint   `json:"keeper_teacher_id"`
	FinalTeacherName string `json:"final_teacher_name"`
}

// CourseMergeInput 独立课程合并输入
type CourseMergeInput struct {
	KeeperSubjectID uint                     `json:"keeper_subject_id"`
	LoserSubjectIDs []uint                   `json:"loser_subject_ids"`
	FinalCourseName string                   `json:"final_course_name"`
	TeacherPairs    []CourseMergeTeacherPair `json:"teacher_pairs"`
	Reason          string                   `json:"reason"`
	SnapshotToken   string                   `json:"snapshot_token,omitempty"`
}

type CourseSubjectSummary struct {
	ID           uint    `json:"id"`
	Name         string  `json:"name"`
	Verified     bool    `json:"verified"`
	TeacherCount int     `json:"teacher_count"`
	RatingCount  int     `json:"rating_count"`
	AverageStar  float64 `json:"average_star"`
}

type MigratingTeacherSummary struct {
	TeacherID   uint   `json:"teacher_id"`
	TeacherName string `json:"teacher_name"`
	FromSubject string `json:"from_subject"`
	ToSubject   string `json:"to_subject"`
	RatingCount int    `json:"rating_count"`
}

type PairedTeacherMergeSummary struct {
	loserSubjectID     uint
	LoserTeacherID     uint   `json:"loser_teacher_id"`
	LoserTeacherName   string `json:"loser_teacher_name"`
	KeeperTeacherID    uint   `json:"keeper_teacher_id"`
	KeeperTeacherName  string `json:"keeper_teacher_name"`
	FinalTeacherName   string `json:"final_teacher_name"`
	MigratedRatings    int    `json:"migrated_ratings"`
	SoftDeletedRatings int    `json:"soft_deleted_ratings"`
	MigratedVotes      int    `json:"migrated_votes"`
	aliasesToCreate    []string
}

// CourseMergePreviewResult 独立课程合并预览结果
type CourseMergePreviewResult struct {
	SnapshotToken               string                      `json:"snapshot_token"`
	MergeAllowed                bool                        `json:"merge_allowed"`
	BlockReason                 string                      `json:"block_reason,omitempty"`
	Conflicts                   []string                    `json:"conflicts,omitempty"`
	KeeperSubject               CourseSubjectSummary        `json:"keeper_subject"`
	LoserSubjects               []CourseSubjectSummary      `json:"loser_subjects"`
	FinalCourseName             string                      `json:"final_course_name"`
	MigratingTeachers           []MigratingTeacherSummary   `json:"migrating_teachers"`
	PairedTeacherMerges         []PairedTeacherMergeSummary `json:"paired_teacher_merges"`
	TotalRatingsMigrating       int                         `json:"total_ratings_migrating"`
	TotalRatingsDeduped         int                         `json:"total_ratings_deduped"`
	TotalVotesMigrating         int                         `json:"total_votes_migrating"`
	TotalSubmissionsRelinked    int                         `json:"total_submissions_relinked"`
	CourseAliasesToCreate       []string                    `json:"course_aliases_to_create"`
	TotalTeacherAliasesToCreate int                         `json:"total_teacher_aliases_to_create"`
}

// 同名配对、改名后仍为规范名的原名、已有别名重挂都不产生新别名。
func courseTeacherAliasesToCreate(db *gorm.DB, keeper, loser models.Teacher, finalName string) ([]string, error) {
	canonical := models.NormalizeTeacherName(finalName)
	if keeper.Name == finalName && loser.Name == finalName {
		return nil, nil
	}
	var existing []string
	if err := db.Model(&models.TeacherAlias{}).Where("teacher_id IN ?", []uint{keeper.ID, loser.ID}).
		Pluck("normalized_alias", &existing).Error; err != nil {
		return nil, err
	}
	seen := map[string]bool{canonical: true, "": true}
	for _, name := range existing {
		seen[name] = true
	}
	var aliases []string
	for _, name := range []string{keeper.Name, loser.Name} {
		normalized := models.NormalizeTeacherName(name)
		if !seen[normalized] {
			aliases = append(aliases, name)
			seen[normalized] = true
		}
	}
	return aliases, nil
}

func (s *TeacherGovernanceService) buildCourseMergePlan(db *gorm.DB, input CourseMergeInput) (*CourseMergePreviewResult, error) {
	result, err := planStandaloneCourseMerge(db, input)
	if err != nil {
		return nil, err
	}
	dataDigest, operationDigest, snapshotErr := computeCourseMergeDigests(db, input)
	if snapshotErr != nil {
		return nil, snapshotErr
	}
	result.SnapshotToken = governanceSnapshotToken(dataDigest, operationDigest)
	return result, nil
}

func planStandaloneCourseMerge(db *gorm.DB, input CourseMergeInput) (*CourseMergePreviewResult, error) {
	if input.KeeperSubjectID == 0 || len(input.LoserSubjectIDs) == 0 {
		return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "必须指定保留课程与至少一门被合并课程", nil)
	}

	uniqueLoserIDs := make([]uint, 0, len(input.LoserSubjectIDs))
	seenLoserIDs := map[uint]bool{}
	for _, id := range input.LoserSubjectIDs {
		if id == 0 {
			continue
		}
		if id == input.KeeperSubjectID || seenLoserIDs[id] {
			return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "被合并课程包含目标课程自身或重复项", nil)
		}
		seenLoserIDs[id] = true
		uniqueLoserIDs = append(uniqueLoserIDs, id)
	}
	if len(uniqueLoserIDs) == 0 {
		return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "必须指定至少一门被合并课程", nil)
	}

	var keeperSubject models.CourseSubject
	if err := db.Where("id = ?", input.KeeperSubjectID).First(&keeperSubject).Error; err != nil {
		return nil, governanceErr(CodeTeacherNotFound, "目标课程不存在", err)
	}
	if keeperSubject.MergedIntoID != nil {
		return nil, governanceErr(CodeTeacherAlreadyMerged, "目标课程已被合并，不能作为合并目标", nil)
	}

	var loserSubjects []models.CourseSubject
	if err := db.Where("id IN ?", uniqueLoserIDs).Order("id").Find(&loserSubjects).Error; err != nil {
		return nil, governanceErr(CodeTeacherNotFound, "读取被合并课程失败", err)
	}
	if len(loserSubjects) != len(uniqueLoserIDs) {
		return nil, governanceErr(CodeTeacherNotFound, "部分被合并课程不存在", nil)
	}
	for _, ls := range loserSubjects {
		if ls.MergedIntoID != nil {
			return nil, governanceErr(CodeTeacherAlreadyMerged, fmt.Sprintf("课程 %q 已被合并，不能重复合并", ls.Name), nil)
		}
	}

	finalCourseName := strings.TrimSpace(input.FinalCourseName)
	if finalCourseName == "" {
		finalCourseName = keeperSubject.Name
	}

	result := &CourseMergePreviewResult{
		MergeAllowed:          true,
		FinalCourseName:       finalCourseName,
		Conflicts:             []string{},
		LoserSubjects:         make([]CourseSubjectSummary, 0, len(loserSubjects)),
		MigratingTeachers:     []MigratingTeacherSummary{},
		PairedTeacherMerges:   []PairedTeacherMergeSummary{},
		CourseAliasesToCreate: []string{},
	}

	// 最终课程名冲突校验
	normFinal := models.NormalizeCourseSubjectName(finalCourseName)
	if normFinal == "" {
		return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "最终课程名称不能为空", nil)
	}
	var conflictSubj models.CourseSubject
	if err := db.Where("normalized_name = ? AND merged_into_id IS NULL", normFinal).First(&conflictSubj).Error; err == nil {
		isExcluded := conflictSubj.ID == keeperSubject.ID || seenLoserIDs[conflictSubj.ID]
		if !isExcluded {
			cMsg := fmt.Sprintf("最终课程名称 %q 与已有课程 %q(#%d) 冲突", finalCourseName, conflictSubj.Name, conflictSubj.ID)
			result.Conflicts = append(result.Conflicts, cMsg)
			result.MergeAllowed = false
			result.BlockReason = cMsg
		}
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, govSnapshotReadError(govSnapStageSubjects, err)
	}

	view, keeperTeachers, err := courseMergeSummary(db, keeperSubject)
	if err != nil {
		return nil, err
	}
	result.KeeperSubject = view
	keeperTeacherMap := map[uint]models.Teacher{}
	for _, t := range keeperTeachers {
		keeperTeacherMap[t.ID] = t
	}
	var allLoserTeachers []models.Teacher
	for _, ls := range loserSubjects {
		summary, teachers, err := courseMergeSummary(db, ls)
		if err != nil {
			return nil, err
		}
		allLoserTeachers = append(allLoserTeachers, teachers...)
		result.LoserSubjects = append(result.LoserSubjects, summary)

		aliasPlan, conflictMsg, err := planCourseAliasExcluding(db, ls.Name, keeperSubject.ID, keeperSubject.Name, uniqueLoserIDs)
		if err != nil {
			return nil, err
		}
		if conflictMsg != "" {
			result.Conflicts = append(result.Conflicts, conflictMsg)
			result.MergeAllowed = false
			result.BlockReason = conflictMsg
		}
		if aliasPlan.Status == "to_create" {
			result.CourseAliasesToCreate = append(result.CourseAliasesToCreate, ls.Name)
		}
	}

	if normFinal != models.NormalizeCourseSubjectName(keeperSubject.Name) {
		kAliasPlan, kConflictMsg, err := planCourseAliasExcluding(db, keeperSubject.Name, keeperSubject.ID, finalCourseName, uniqueLoserIDs)
		if err != nil {
			return nil, err
		}
		if kConflictMsg != "" {
			result.Conflicts = append(result.Conflicts, kConflictMsg)
			result.MergeAllowed = false
			result.BlockReason = kConflictMsg
		}
		if kAliasPlan.Status == "to_create" {
			result.CourseAliasesToCreate = append(result.CourseAliasesToCreate, keeperSubject.Name)
		}
	}

	loserTeacherMap := map[uint]models.Teacher{}
	for _, t := range allLoserTeachers {
		loserTeacherMap[t.ID] = t
	}

	pairedLoserIDs := map[uint]bool{}
	pairedKeeperIDs := map[uint]bool{}

	for _, pair := range input.TeacherPairs {
		loserT, lOk := loserTeacherMap[pair.LoserTeacherID]
		if !lOk {
			return nil, governanceErr(CodeTeacherNotFound, fmt.Sprintf("配对教师 #%d 不是被合并课程下的活动教师", pair.LoserTeacherID), nil)
		}
		keeperT, kOk := keeperTeacherMap[pair.KeeperTeacherID]
		if !kOk {
			return nil, governanceErr(CodeTeacherNotFound, fmt.Sprintf("配对目标教师 #%d 不是保留课程下的活动教师", pair.KeeperTeacherID), nil)
		}
		if pairedLoserIDs[pair.LoserTeacherID] {
			return nil, governanceErr(CodeTeacherGovernanceInvalidInput, fmt.Sprintf("教师 #%d 在配对中重复出现", pair.LoserTeacherID), nil)
		}
		if pairedKeeperIDs[pair.KeeperTeacherID] {
			return nil, governanceErr(CodeTeacherGovernanceInvalidInput, fmt.Sprintf("目标教师 #%d 在配对中被多次指定", pair.KeeperTeacherID), nil)
		}
		pairedLoserIDs[pair.LoserTeacherID] = true
		pairedKeeperIDs[pair.KeeperTeacherID] = true

		finalTName := strings.TrimSpace(pair.FinalTeacherName)
		if finalTName == "" {
			finalTName = keeperT.Name
		}
		aliases, err := courseTeacherAliasesToCreate(db, keeperT, loserT, finalTName)
		if err != nil {
			return nil, err
		}
		result.TotalTeacherAliasesToCreate += len(aliases)

		var lRatings []models.TeacherRating
		if err := db.Where("teacher_id = ? AND deleted_at IS NULL", loserT.ID).Find(&lRatings).Error; err != nil {
			return nil, govSnapshotReadError(govSnapStageRatings, err)
		}
		var kRatings []models.TeacherRating
		if err := db.Where("teacher_id = ? AND deleted_at IS NULL", keeperT.ID).Find(&kRatings).Error; err != nil {
			return nil, govSnapshotReadError(govSnapStageRatings, err)
		}
		kUserMap := map[uint]models.TeacherRating{}
		for _, kr := range kRatings {
			kUserMap[kr.UserID] = kr
		}

		migratedRatings := 0
		softDeletedRatings := 0
		voteTargets := map[uint]uint{}
		for _, lr := range lRatings {
			if kr, exists := kUserMap[lr.UserID]; exists {
				softDeletedRatings++
				winner := kr.ID
				if lr.CreatedAt.After(kr.CreatedAt) || (lr.CreatedAt.Equal(kr.CreatedAt) && lr.ID > kr.ID) {
					migratedRatings++
					winner = lr.ID
				}
				voteTargets[lr.ID] = winner
				voteTargets[kr.ID] = winner
			} else {
				migratedRatings++
			}
		}

		movedVotes, _, err := models.PlanTeacherRatingVotes(db, voteTargets)
		if err != nil {
			return nil, govSnapshotReadError(govSnapStageVotes, err)
		}

		result.PairedTeacherMerges = append(result.PairedTeacherMerges, PairedTeacherMergeSummary{
			LoserTeacherID:     loserT.ID,
			LoserTeacherName:   loserT.Name,
			loserSubjectID:     derefUint(loserT.CourseSubjectID),
			KeeperTeacherID:    keeperT.ID,
			KeeperTeacherName:  keeperT.Name,
			FinalTeacherName:   finalTName,
			MigratedRatings:    migratedRatings,
			SoftDeletedRatings: softDeletedRatings,
			MigratedVotes:      len(movedVotes),
			aliasesToCreate:    aliases,
		})

		result.TotalRatingsMigrating += migratedRatings
		result.TotalRatingsDeduped += softDeletedRatings
		result.TotalVotesMigrating += len(movedVotes)
	}

	keeperNormNames := map[string]models.Teacher{}
	for _, kt := range keeperTeachers {
		if !pairedKeeperIDs[kt.ID] {
			keeperNormNames[models.NormalizeTeacherName(kt.Name)] = kt
		}
	}

	for _, lt := range allLoserTeachers {
		if pairedLoserIDs[lt.ID] {
			continue
		}
		lNorm := models.NormalizeTeacherName(lt.Name)
		if existKt, exists := keeperNormNames[lNorm]; exists {
			cMsg := fmt.Sprintf("原课程教师 %q(#%d) 与目标课程教师 %q(#%d) 同名。请在配对中确认为同一教师，或在合并前调整名称。", lt.Name, lt.ID, existKt.Name, existKt.ID)
			result.Conflicts = append(result.Conflicts, cMsg)
			result.MergeAllowed = false
			result.BlockReason = cMsg
		}

		fromSubjName := ""
		for _, ls := range loserSubjects {
			if lt.CourseSubjectID != nil && *lt.CourseSubjectID == ls.ID {
				fromSubjName = ls.Name
				break
			}
		}

		var ratingCount int64
		if err := db.Model(&models.TeacherRating{}).Where("teacher_id = ? AND deleted_at IS NULL", lt.ID).Count(&ratingCount).Error; err != nil {
			return nil, govSnapshotReadError(govSnapStageRatings, err)
		}

		result.MigratingTeachers = append(result.MigratingTeachers, MigratingTeacherSummary{
			TeacherID:   lt.ID,
			TeacherName: lt.Name,
			FromSubject: fromSubjName,
			ToSubject:   finalCourseName,
			RatingCount: int(ratingCount),
		})
		result.TotalRatingsMigrating += int(ratingCount)
	}

	var submissionsRelinked int64
	if err := db.Model(&models.CourseEvaluationSubmission{}).Where("course_subject_id IN ?", uniqueLoserIDs).Count(&submissionsRelinked).Error; err != nil {
		return nil, govSnapshotReadError(govSnapStageSubmissions, err)
	}
	result.TotalSubmissionsRelinked = int(submissionsRelinked)

	return result, nil
}

func courseMergeSummary(db *gorm.DB, subject models.CourseSubject) (CourseSubjectSummary, []models.Teacher, error) {
	view := CourseSubjectSummary{ID: subject.ID, Name: subject.Name, Verified: subject.Verified}
	var teachers []models.Teacher
	if err := db.Where("course_subject_id = ? AND merged_into_id IS NULL", subject.ID).Order("id").Find(&teachers).Error; err != nil {
		return view, nil, govSnapshotReadError(govSnapStageTeachers, err)
	}
	view.TeacherCount = len(teachers)
	if len(teachers) > 0 {
		ids := make([]uint, 0, len(teachers))
		for _, teacher := range teachers {
			ids = append(ids, teacher.ID)
		}
		var stat struct {
			Total int
			Mean  float64
		}
		if err := db.Table("teacher_ratings").Select("COUNT(id) AS total, COALESCE(AVG(star), 0) AS mean").
			Where("teacher_id IN ? AND deleted_at IS NULL", ids).Scan(&stat).Error; err != nil {
			return view, nil, govSnapshotReadError(govSnapStageRatings, err)
		}
		view.RatingCount = stat.Total
		view.AverageStar = math.Round(stat.Mean*10) / 10
	}
	return view, teachers, nil
}
