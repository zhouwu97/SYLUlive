package services

import (
	"errors"

	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

// 合并期间保留现有目标评价。冲突的记录进入历史，其他记录更新同一条主记录和去重键。
func moveGovernanceSubmission(tx *gorm.DB, sub models.CourseEvaluationSubmission, course, teacher, reason string, changes map[string]any) (bool, error) {
	key := models.CourseEvaluationDedupKey(sub.UserID, course, teacher)
	var existing models.CourseEvaluationSubmission
	err := tx.Select("id").Where("user_id = ? AND dedup_key = ? AND id <> ? AND status <> ?", sub.UserID, key, sub.ID, models.CourseEvaluationStatusSuperseded).First(&existing).Error
	superseded := err == nil
	switch {
	case superseded:
		changes["status"] = models.CourseEvaluationStatusSuperseded
		changes["moderation_reason"] = reason
	case errors.Is(err, gorm.ErrRecordNotFound):
		changes["dedup_key"] = key
	default:
		return false, err
	}
	if err := tx.Model(&sub).Updates(changes).Error; err != nil {
		return false, err
	}
	return superseded, nil
}

// 配对教师随课程合并改名时也必须同步评价，否则随后编辑会匹配到旧姓名。
func renameGovernanceTeacher(tx *gorm.DB, id uint, course, name string) error {
	if err := tx.Model(&models.Teacher{}).Where("id = ?", id).Updates(map[string]any{
		"name": name, "name_normalized": models.NormalizeTeacherName(name),
	}).Error; err != nil {
		return governanceErr(CodeTeacherNotFound, "更新教师规范名称失败", err)
	}
	var subs []models.CourseEvaluationSubmission
	if err := tx.Where("teacher_id = ? AND status <> ?", id, models.CourseEvaluationStatusSuperseded).Order("id ASC").Find(&subs).Error; err != nil {
		return err
	}
	for _, sub := range subs {
		cName := sub.CourseSubjectName
		if cName == "" {
			cName = course
		}
		if err := tx.Model(&sub).Updates(map[string]any{
			"teacher_name": name, "dedup_key": models.CourseEvaluationDedupKey(sub.UserID, cName, name),
		}).Error; err != nil {
			return err
		}
	}
	return nil
}

func moveCourseSubmissions(tx *gorm.DB, keeperID uint, losers []uint, name string) error {
	// 在迁入旧课的记录前先对齐保留课程，确保更名后的冲突仍以保留课程为准。
	var kept []models.CourseEvaluationSubmission
	if err := tx.Where("course_subject_id = ? AND status <> ?", keeperID, models.CourseEvaluationStatusSuperseded).Order("id ASC").Find(&kept).Error; err != nil {
		return err
	}
	for _, sub := range kept {
		key := models.CourseEvaluationDedupKey(sub.UserID, name, sub.TeacherName)
		if sub.CourseSubjectName == name && sub.DedupKey == key {
			continue
		}
		if err := tx.Model(&sub).Updates(map[string]any{"course_subject_name": name, "dedup_key": key}).Error; err != nil {
			return err
		}
	}
	var incoming []models.CourseEvaluationSubmission
	if err := tx.Where("course_subject_id IN ? AND status <> ?", losers, models.CourseEvaluationStatusSuperseded).Order("id ASC").Find(&incoming).Error; err != nil {
		return err
	}
	for _, sub := range incoming {
		if _, err := moveGovernanceSubmission(tx, sub, name, sub.TeacherName, "course_merge_submission_superseded", map[string]any{
			"course_subject_id": keeperID, "course_subject_name": name,
		}); err != nil {
			return err
		}
	}
	return nil
}
