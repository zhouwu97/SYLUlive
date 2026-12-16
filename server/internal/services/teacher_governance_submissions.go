package services

import (
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
)

// 输入按保留方优先、原主键升序排列。公开评价的冲突已按时间处理，不能用待审投稿覆盖其主记录。
func applySubmissionMoves(tx *gorm.DB, subs []models.CourseEvaluationSubmission, reason string) (int, error) {
	if len(subs) == 0 {
		return 0, nil
	}
	ids := make([]uint, 0, len(subs))
	keys := make([]string, 0, len(subs))
	winners := make(map[string]uint, len(subs))
	for i := range subs {
		sub := &subs[i]
		key := models.CourseEvaluationDedupKey(sub.UserID, sub.CourseSubjectName, sub.TeacherName)
		ids = append(ids, sub.ID)
		keys = append(keys, key)
		if winners[key] == 0 || sub.TeacherRatingID != nil {
			winners[key] = sub.ID
		}
	}
	// 目标键还可能被本批之外的待审记录或旧版本的历史行占用。
	var owners []models.CourseEvaluationSubmission
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE", Options: "NOWAIT"}).Select("id", "dedup_key", "status").Where("dedup_key IN ? AND id NOT IN ?", keys, ids).Order("id").Find(&owners).Error; err != nil {
		return 0, govSnapshotReadError(govSnapStageSubmissions, err)
	}
	for _, owner := range owners {
		if owner.Status == models.CourseEvaluationStatusSuperseded {
			ids = append(ids, owner.ID)
		} else {
			winners[owner.DedupKey] = owner.ID
		}
	}
	for i, sub := range subs {
		if sub.TeacherRatingID != nil && winners[keys[i]] != sub.ID {
			return 0, governanceErr(CodeMergeRatingConflict, "目标评价已被占用，请核对教师配对", nil)
		}
	}

	// 先统一腾出旧键，再按计划落位。即使最终名称恰为迁入方原名也不依赖更新顺序。
	if err := tx.Model(&models.CourseEvaluationSubmission{}).Where("id IN ?", ids).
		UpdateColumn("dedup_key", models.SupersededEvaluationKey()).Error; err != nil {
		return 0, err
	}
	superseded := 0
	for i, sub := range subs {
		changes := map[string]any{"teacher_id": sub.TeacherID, "teacher_name": sub.TeacherName,
			"revision":          gorm.Expr("revision + 1"),
			"course_subject_id": sub.CourseSubjectID, "course_subject_name": sub.CourseSubjectName}
		if winner := winners[keys[i]]; winner != sub.ID {
			changes["status"] = models.CourseEvaluationStatusSuperseded
			changes["superseded_reason"] = reason
			changes["superseded_by_submission_id"] = winner
			superseded++
		} else {
			changes["dedup_key"] = keys[i]
		}
		if err := tx.Model(&sub).Updates(changes).Error; err != nil {
			return 0, err
		}
	}
	return superseded, nil
}

func moveTeacherSubmissions(tx *gorm.DB, from uint, keeper models.Teacher) (int, int, error) {
	var subs []models.CourseEvaluationSubmission
	if err := tx.Where("teacher_id = ? AND status <> ?", from, models.CourseEvaluationStatusSuperseded).Order("id").Find(&subs).Error; err != nil {
		return 0, 0, err
	}
	for i := range subs {
		sub := &subs[i]
		sub.TeacherID = &keeper.ID
		sub.TeacherName = keeper.Name
		if keeper.CourseSubjectID != nil {
			sub.CourseSubjectID = keeper.CourseSubjectID
		}
		if keeper.Course != "" {
			sub.CourseSubjectName = keeper.Course
		}
	}
	n, err := applySubmissionMoves(tx, subs, "teacher_merge_submission_superseded")
	return len(subs) - n, n, err
}

func renameGovernanceTeacher(tx *gorm.DB, id uint, course, name string) error {
	if err := tx.Model(&models.Teacher{}).Where("id = ?", id).Updates(map[string]any{
		"name": name, "name_normalized": models.NormalizeTeacherName(name),
	}).Error; err != nil {
		return governanceErr(CodeTeacherNotFound, "更新教师规范名称失败", err)
	}
	_, _, err := moveTeacherSubmissions(tx, id, models.Teacher{ID: id, Name: name, Course: course})
	return err
}

func moveCourseSubmissions(tx *gorm.DB, keeperID uint, losers []uint, name string) error {
	var kept, incoming []models.CourseEvaluationSubmission
	if err := tx.Where("course_subject_id = ? AND status <> ?", keeperID, models.CourseEvaluationStatusSuperseded).Order("id").Find(&kept).Error; err != nil {
		return err
	}
	if err := tx.Where("course_subject_id IN ? AND status <> ?", losers, models.CourseEvaluationStatusSuperseded).Order("id").Find(&incoming).Error; err != nil {
		return err
	}
	subs := kept[:0]
	for _, sub := range kept {
		if sub.CourseSubjectName != name || sub.DedupKey != models.CourseEvaluationDedupKey(sub.UserID, name, sub.TeacherName) {
			subs = append(subs, sub)
		}
	}
	subs = append(subs, incoming...)
	for i := range subs {
		subs[i].CourseSubjectID = &keeperID
		subs[i].CourseSubjectName = name
	}
	_, err := applySubmissionMoves(tx, subs, "course_merge_submission_superseded")
	return err
}
