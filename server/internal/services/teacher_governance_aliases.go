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

// planTeacherAlias 计算教师别名状态。
func planTeacherAlias(db *gorm.DB, subjectID uint, alias string, targetID uint, targetName string, ignoreIDs map[uint]bool) (aliasPlanItem, string, error) {
	normalized := models.NormalizeTeacherName(alias)
	item := aliasPlanItem{
		Alias:      alias,
		Normalized: normalized,
		TargetID:   targetID,
		TargetName: targetName,
		Status:     "to_create",
	}
	if normalized == "" {
		return item, "", nil
	}

	// 1. 检查是否与同学科下其他活动教师 canonical name 冲突
	var liveTeacher models.Teacher
	err := db.Where("course_subject_id = ? AND name_normalized = ? AND merged_into_id IS NULL", subjectID, normalized).
		First(&liveTeacher).Error
	if err == nil {
		if !ignoreIDs[liveTeacher.ID] && liveTeacher.ID != targetID {
			msg := fmt.Sprintf("别名 %q 与已有真实教师 %q 规范化名称冲突", alias, liveTeacher.Name)
			item.Status = "conflict"
			item.Conflict = msg
			return item, msg, nil
		}
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return item, "", err
	}

	// 2. 检查既有别名
	var existing models.TeacherAlias
	err = db.Where("course_subject_id = ? AND normalized_alias = ?", subjectID, normalized).First(&existing).Error
	if err == nil {
		if existing.TeacherID == targetID || ignoreIDs[existing.TeacherID] {
			item.Status = "existing_same_target"
			return item, "", nil
		}
		var owner models.Teacher
		if err := db.Select("name").First(&owner, existing.TeacherID).Error; err != nil {
			return item, "", govSnapshotReadError("alias_owner", err)
		}
		msg := fmt.Sprintf("别名 %q 已指向教师 %q(#%d)，无法重定向至 %q", alias, owner.Name, existing.TeacherID, targetName)
		item.Status = "conflict"
		item.Conflict = msg
		return item, msg, nil
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return item, "", err
	}
	return item, "", nil
}

// planCourseAlias 规划课程别名。
func planCourseAlias(db *gorm.DB, alias string, keeperSubjectID uint, keeperSubjectName string) (aliasPlanItem, string, error) {
	return planCourseAliasExcluding(db, alias, keeperSubjectID, keeperSubjectName, nil)
}

func planCourseAliasExcluding(db *gorm.DB, alias string, keeperSubjectID uint, keeperSubjectName string, excludeSubjectIDs []uint) (aliasPlanItem, string, error) {
	normalized := models.NormalizeCourseSubjectName(alias)
	item := aliasPlanItem{
		Alias:      alias,
		Normalized: normalized,
		TargetID:   keeperSubjectID,
		TargetName: keeperSubjectName,
		Status:     "to_create",
	}

	// 1. 检查是否与独立其他活动学科冲突
	var canonical models.CourseSubject
	if err := db.Where("normalized_name = ? AND merged_into_id IS NULL", normalized).First(&canonical).Error; err == nil {
		isExcluded := canonical.ID == keeperSubjectID
		if !isExcluded {
			for _, id := range excludeSubjectIDs {
				if canonical.ID == id {
					isExcluded = true
					break
				}
			}
		}
		if !isExcluded {
			msg := fmt.Sprintf("课程别名 %q 与已有学科 %q(#%d) 规范化名称冲突", alias, canonical.Name, canonical.ID)
			item.Status = "conflict"
			item.Conflict = msg
			return item, msg, nil
		}
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return item, "", err
	}

	// 2. 检查既有别名
	var existing models.CourseSubjectAlias
	err := db.Where("normalized_alias = ?", normalized).First(&existing).Error
	if err == nil {
		if existing.CourseSubjectID == keeperSubjectID {
			item.Status = "existing_same_target"
			return item, "", nil
		}
		isExcluded := false
		for _, id := range excludeSubjectIDs {
			if existing.CourseSubjectID == id {
				isExcluded = true
				break
			}
		}
		if isExcluded {
			item.Status = "to_repoint"
			return item, "", nil
		}
		var owner models.CourseSubject
		if err := db.Select("name").First(&owner, existing.CourseSubjectID).Error; err != nil {
			return item, "", govSnapshotReadError("alias_owner", err)
		}
		msg := fmt.Sprintf("课程别名 %q 已指向学科 %q(#%d)，无法重定向至 %q", alias, owner.Name, existing.CourseSubjectID, keeperSubjectName)
		item.Status = "conflict"
		item.Conflict = msg
		return item, msg, nil
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return item, "", err
	}
	return item, "", nil
}

func ensureTeacherAlias(tx *gorm.DB, subjectID uint, alias string, teacherID uint, teacherName string, adminID uint) error {
	if subjectID == 0 || teacherID == 0 {
		return nil
	}
	normalized := models.NormalizeTeacherName(alias)
	if normalized == "" {
		return nil
	}

	// 1. 检查是否与同学科下其他活动教师规范化实名冲突
	var liveTeacher models.Teacher
	err := tx.Where("course_subject_id = ? AND name_normalized = ? AND merged_into_id IS NULL", subjectID, normalized).
		First(&liveTeacher).Error
	if err == nil && liveTeacher.ID != teacherID {
		return governanceErr(CodeCanonicalNameConflict, fmt.Sprintf("别名 %q 与已有真实教师 %q 名称冲突", alias, liveTeacher.Name), nil)
	} else if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		return err
	}

	// 2. 检查既有别名
	var existing models.TeacherAlias
	err = tx.Where("course_subject_id = ? AND normalized_alias = ?", subjectID, normalized).First(&existing).Error
	switch {
	case err == nil:
		if existing.TeacherID == teacherID {
			return nil // 幂等跳过
		}
		var owner models.Teacher
		_ = tx.Select("name").First(&owner, existing.TeacherID).Error
		return governanceErr(CodeAliasTargetConflict, fmt.Sprintf("别名 %q 已存在并指向教师 %q(#%d)", alias, owner.Name, existing.TeacherID), nil)
	case errors.Is(err, gorm.ErrRecordNotFound):
		creator := adminID
		return tx.Create(&models.TeacherAlias{
			TeacherID:       teacherID,
			CourseSubjectID: subjectID,
			Alias:           strings.TrimSpace(alias),
			NormalizedAlias: normalized,
			Source:          "merge",
			CreatedBy:       &creator,
		}).Error
	default:
		return governanceErr(CodeTeacherNotFound, "查询教师别名失败", err)
	}
}

func reconcileTeacherAliases(tx *gorm.DB, loserID, keeperID, keeperSubjectID uint) error {
	var loserAliases []models.TeacherAlias
	if err := tx.Where("teacher_id = ?", loserID).Find(&loserAliases).Error; err != nil {
		return governanceErr(CodeTeacherNotFound, "读取被合并教师别名失败", err)
	}

	for _, alias := range loserAliases {
		var existing models.TeacherAlias
		err := tx.Where("course_subject_id = ? AND normalized_alias = ?", keeperSubjectID, alias.NormalizedAlias).
			First(&existing).Error
		if errors.Is(err, gorm.ErrRecordNotFound) {
			if err := tx.Model(&models.TeacherAlias{}).Where("id = ?", alias.ID).Updates(map[string]interface{}{
				"teacher_id":        keeperID,
				"course_subject_id": keeperSubjectID,
			}).Error; err != nil {
				return governanceErr(CodeTeacherNotFound, "重挂别名失败", err)
			}
		} else if err != nil {
			return err
		} else {
			if existing.ID == alias.ID {
				// 命中自身：更新指向 keeperID 与 keeperSubjectID
				if err := tx.Model(&models.TeacherAlias{}).Where("id = ?", alias.ID).Updates(map[string]interface{}{
					"teacher_id":        keeperID,
					"course_subject_id": keeperSubjectID,
				}).Error; err != nil {
					return governanceErr(CodeTeacherNotFound, "重挂教师别名失败", err)
				}
			} else if existing.TeacherID == keeperID {
				if err := tx.Delete(&models.TeacherAlias{}, alias.ID).Error; err != nil {
					return governanceErr(CodeTeacherNotFound, "删除重复别名失败", err)
				}
			} else {
				var owner models.Teacher
				if err := tx.First(&owner, existing.TeacherID).Error; err == nil && owner.MergedIntoID == nil {
					return governanceErr(CodeAliasTargetConflict, fmt.Sprintf("别名 %q 已指向其他活动教师 %q(#%d)，无法合并", alias.Alias, owner.Name, owner.ID), nil)
				} else if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
					return err
				}
				if err := tx.Delete(&models.TeacherAlias{}, alias.ID).Error; err != nil {
					return governanceErr(CodeTeacherNotFound, "清理无效别名失败", err)
				}
				if err := tx.Model(&models.TeacherAlias{}).Where("id = ?", existing.ID).Updates(map[string]interface{}{
					"teacher_id": keeperID,
				}).Error; err != nil {
					return governanceErr(CodeTeacherNotFound, "更新别名目标失败", err)
				}
			}
		}
	}

	var lingeringTeacherAliases int64
	if err := tx.Model(&models.TeacherAlias{}).Where("teacher_id = ?", loserID).Count(&lingeringTeacherAliases).Error; err != nil {
		return err
	}
	if lingeringTeacherAliases > 0 {
		return governanceErr(CodeTeacherNotFound, fmt.Sprintf("教师别名未完全重挂，仍有 %d 条指向被合并教师", lingeringTeacherAliases), nil)
	}
	return nil
}

func reconcileCourseSubjectAliases(tx *gorm.DB, loserSubjectID, keeperSubjectID uint) error {
	var loserAliases []models.CourseSubjectAlias
	if err := tx.Where("course_subject_id = ?", loserSubjectID).Find(&loserAliases).Error; err != nil {
		return governanceErr(CodeTeacherNotFound, "读取被归并课程别名失败", err)
	}

	for _, alias := range loserAliases {
		var existing models.CourseSubjectAlias
		err := tx.Where("normalized_alias = ?", alias.NormalizedAlias).First(&existing).Error
		if errors.Is(err, gorm.ErrRecordNotFound) {
			if err := tx.Model(&models.CourseSubjectAlias{}).Where("id = ?", alias.ID).
				Update("course_subject_id", keeperSubjectID).Error; err != nil {
				return governanceErr(CodeTeacherNotFound, "重挂课程别名失败", err)
			}
		} else if err != nil {
			return err
		} else {
			if existing.ID == alias.ID {
				// 命中自身：更新指向 keeperSubjectID
				if err := tx.Model(&models.CourseSubjectAlias{}).Where("id = ?", alias.ID).
					Update("course_subject_id", keeperSubjectID).Error; err != nil {
					return governanceErr(CodeTeacherNotFound, "重挂课程别名目标失败", err)
				}
			} else if existing.CourseSubjectID == keeperSubjectID {
				if err := tx.Delete(&models.CourseSubjectAlias{}, alias.ID).Error; err != nil {
					return governanceErr(CodeTeacherNotFound, "删除重复课程别名失败", err)
				}
			} else {
				var targetSub models.CourseSubject
				_ = tx.First(&targetSub, existing.CourseSubjectID).Error
				return governanceErr(CodeAliasTargetConflict, fmt.Sprintf("课程别名 %q 已指向其他课程 %q(#%d)，无法归并", alias.Alias, targetSub.Name, targetSub.ID), nil)
			}
		}
	}

	var lingeringCourseAliases int64
	if err := tx.Model(&models.CourseSubjectAlias{}).Where("course_subject_id = ?", loserSubjectID).Count(&lingeringCourseAliases).Error; err != nil {
		return err
	}
	if lingeringCourseAliases > 0 {
		return governanceErr(CodeTeacherNotFound, fmt.Sprintf("课程别名未完全重挂，仍有 %d 条指向被归并课程", lingeringCourseAliases), nil)
	}
	return nil
}

func ensureCourseSubjectAlias(tx *gorm.DB, alias string, subjectID uint) error {
	return ensureCourseSubjectAliasExcluding(tx, alias, subjectID, nil)
}

func ensureCourseSubjectAliasExcluding(tx *gorm.DB, alias string, subjectID uint, excludeSubjectIDs []uint) error {
	normalized := models.NormalizeCourseSubjectName(alias)
	if normalized == "" || subjectID == 0 {
		return nil
	}

	// 1. 检查是否与已有其他标准学科的规范化名称冲突
	var canonical models.CourseSubject
	if err := tx.Where("normalized_name = ? AND merged_into_id IS NULL", normalized).First(&canonical).Error; err == nil {
		isExcluded := canonical.ID == subjectID
		if !isExcluded {
			for _, id := range excludeSubjectIDs {
				if canonical.ID == id {
					isExcluded = true
					break
				}
			}
		}
		if !isExcluded {
			return governanceErr(CodeCanonicalNameConflict, fmt.Sprintf("课程别名 %q 与已有学科 %q 规范化名称冲突", alias, canonical.Name), nil)
		}
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return err
	}

	// 2. 检查既有别名表
	var existing models.CourseSubjectAlias
	err := tx.Where("normalized_alias = ?", normalized).First(&existing).Error
	switch {
	case err == nil:
		if existing.CourseSubjectID == subjectID {
			return nil
		}
		isExcluded := false
		for _, id := range excludeSubjectIDs {
			if existing.CourseSubjectID == id {
				isExcluded = true
				break
			}
		}
		if isExcluded {
			return tx.Model(&models.CourseSubjectAlias{}).Where("id = ?", existing.ID).Update("course_subject_id", subjectID).Error
		}
		return governanceErr(CodeAliasTargetConflict, fmt.Sprintf("课程别名 %q 已指向其他学科", alias), nil)
	case errors.Is(err, gorm.ErrRecordNotFound):
		return tx.Create(&models.CourseSubjectAlias{
			CourseSubjectID: subjectID,
			Alias:           strings.TrimSpace(alias),
			NormalizedAlias: normalized,
		}).Error
	default:
		return err
	}
}

// AliasView 别名视图。
type AliasView struct {
	ID         uint      `json:"id"`
	Type       string    `json:"type"` // teacher | course
	SubjectID  uint      `json:"course_subject_id"`
	Subject    string    `json:"course_subject_name"`
	TargetID   uint      `json:"target_id"`
	TargetName string    `json:"target_name"`
	Alias      string    `json:"alias"`
	Normalized string    `json:"normalized_alias"`
	Source     string    `json:"source"`
	CreatedBy  *uint     `json:"created_by,omitempty"`
	CreatedAt  time.Time `json:"created_at"`
}

// AddAliasInput 别名新增输入。
type AddAliasInput struct {
	Type            string `json:"type"` // teacher | course
	CourseSubjectID uint   `json:"course_subject_id"`
	TeacherID       uint   `json:"teacher_id,omitempty"`
	Alias           string `json:"alias"`
}

func (s *TeacherGovernanceService) ListAliases(aliasType, q string, page, limit int) ([]AliasView, bool, int, error) {
	if s == nil || s.db == nil {
		return nil, false, 0, governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	if page <= 0 {
		page = 1
	}
	if limit <= 0 || limit > 100 {
		limit = 50
	}
	out := []AliasView{}
	aliasType = strings.ToLower(strings.TrimSpace(aliasType))

	if aliasType == "" || aliasType == "course" {
		var courseAliases []models.CourseSubjectAlias
		if err := s.db.Order("id DESC").Find(&courseAliases).Error; err != nil {
			return nil, false, 0, governanceErr(CodeTeacherNotFound, "读取课程别名失败", err)
		}
		subjectIDs := []uint{}
		for _, a := range courseAliases {
			subjectIDs = append(subjectIDs, a.CourseSubjectID)
		}
		subjects := map[uint]models.CourseSubject{}
		if len(subjectIDs) > 0 {
			var list []models.CourseSubject
			s.db.Where("id IN ?", subjectIDs).Find(&list)
			for _, subj := range list {
				subjects[subj.ID] = subj
			}
		}
		for _, a := range courseAliases {
			subj := subjects[a.CourseSubjectID]
			out = append(out, AliasView{
				ID:         a.ID,
				Type:       "course",
				SubjectID:  a.CourseSubjectID,
				Subject:    subj.Name,
				TargetID:   subj.ID,
				TargetName: subj.Name,
				Alias:      a.Alias,
				Normalized: a.NormalizedAlias,
				Source:     "admin",
				CreatedAt:  a.CreatedAt,
			})
		}
	}

	if aliasType == "" || aliasType == "teacher" {
		var teacherAliases []models.TeacherAlias
		if err := s.db.Order("id DESC").Find(&teacherAliases).Error; err != nil {
			return nil, false, 0, governanceErr(CodeTeacherNotFound, "读取教师别名失败", err)
		}
		tIDs := []uint{}
		sIDs := []uint{}
		for _, a := range teacherAliases {
			tIDs = append(tIDs, a.TeacherID)
			sIDs = append(sIDs, a.CourseSubjectID)
		}
		teachers := map[uint]models.Teacher{}
		if len(tIDs) > 0 {
			var list []models.Teacher
			s.db.Where("id IN ?", tIDs).Find(&list)
			for _, t := range list {
				teachers[t.ID] = t
			}
		}
		subjects := map[uint]models.CourseSubject{}
		if len(sIDs) > 0 {
			var list []models.CourseSubject
			s.db.Where("id IN ?", sIDs).Find(&list)
			for _, subj := range list {
				subjects[subj.ID] = subj
			}
		}
		for _, a := range teacherAliases {
			t := teachers[a.TeacherID]
			subj := subjects[a.CourseSubjectID]
			out = append(out, AliasView{
				ID:         a.ID,
				Type:       "teacher",
				SubjectID:  a.CourseSubjectID,
				Subject:    subj.Name,
				TargetID:   t.ID,
				TargetName: t.Name,
				Alias:      a.Alias,
				Normalized: a.NormalizedAlias,
				Source:     a.Source,
				CreatedBy:  a.CreatedBy,
				CreatedAt:  a.CreatedAt,
			})
		}
	}

	if q := strings.TrimSpace(q); q != "" {
		filtered := make([]AliasView, 0, len(out))
		for _, item := range out {
			if strings.Contains(item.Alias, q) || strings.Contains(item.TargetName, q) || strings.Contains(item.Subject, q) {
				filtered = append(filtered, item)
			}
		}
		out = filtered
	}

	sort.Slice(out, func(i, j int) bool {
		return out[i].CreatedAt.After(out[j].CreatedAt)
	})

	offset := (page - 1) * limit
	hasMore := false
	if offset < len(out) {
		end := offset + limit
		if end < len(out) {
			hasMore = true
			out = out[offset:end]
		} else {
			out = out[offset:]
		}
	} else {
		out = []AliasView{}
	}

	return out, hasMore, page, nil
}

func (s *TeacherGovernanceService) AddAlias(adminID uint, input AddAliasInput) (*AliasView, error) {
	if s == nil || s.db == nil {
		return nil, governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	if adminID == 0 {
		return nil, governanceErr(CodeTeacherGovernanceForbidden, "无权管理别名", nil)
	}
	alias := strings.TrimSpace(input.Alias)
	if alias == "" {
		return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "别名不能为空", nil)
	}

	switch strings.ToLower(input.Type) {
	case "course":
		if input.CourseSubjectID == 0 {
			return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "必须指定目标学科", nil)
		}
		var subject models.CourseSubject
		if err := s.db.First(&subject, input.CourseSubjectID).Error; err != nil {
			return nil, governanceErr(CodeTeacherNotFound, "目标学科不存在", err)
		}
		if err := ensureCourseSubjectAlias(s.db, alias, subject.ID); err != nil {
			return nil, err
		}
		return &AliasView{
			Type:       "course",
			SubjectID:  subject.ID,
			Subject:    subject.Name,
			TargetID:   subject.ID,
			TargetName: subject.Name,
			Alias:      alias,
			Normalized: models.NormalizeCourseSubjectName(alias),
			Source:     "admin",
			CreatedAt:  time.Now(),
		}, nil

	case "teacher":
		if input.TeacherID == 0 {
			return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "必须指定目标教师", nil)
		}
		var teacher models.Teacher
		if err := models.ScopeActiveTeachers(s.db).First(&teacher, input.TeacherID).Error; err != nil {
			return nil, governanceErr(CodeTeacherNotFound, "目标教师不存在或已被合并", err)
		}
		subjectID := derefUint(teacher.CourseSubjectID)
		if subjectID == 0 && input.CourseSubjectID != 0 {
			subjectID = input.CourseSubjectID
		}
		if subjectID == 0 {
			return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "目标教师未归属任何学科", nil)
		}
		if err := ensureTeacherAlias(s.db, subjectID, alias, teacher.ID, teacher.Name, adminID); err != nil {
			return nil, err
		}
		return &AliasView{
			Type:       "teacher",
			SubjectID:  subjectID,
			TargetID:   teacher.ID,
			TargetName: teacher.Name,
			Alias:      alias,
			Normalized: models.NormalizeTeacherName(alias),
			Source:     "admin",
			CreatedBy:  &adminID,
			CreatedAt:  time.Now(),
		}, nil

	default:
		return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "未知的别名类型", nil)
	}
}

func (s *TeacherGovernanceService) DeleteAlias(adminID uint, aliasType string, id uint) error {
	if s == nil || s.db == nil {
		return governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	if adminID == 0 {
		return governanceErr(CodeTeacherGovernanceForbidden, "无权管理别名", nil)
	}
	switch strings.ToLower(aliasType) {
	case "course":
		return s.db.Delete(&models.CourseSubjectAlias{}, id).Error
	case "teacher":
		return s.db.Delete(&models.TeacherAlias{}, id).Error
	default:
		return governanceErr(CodeTeacherGovernanceInvalidInput, "未知的别名类型", nil)
	}
}

// resolveCourseSubjectByAlias 按课程名解析 canonical 学科（精确 → 别名），不创建。
func resolveCourseSubjectByAlias(tx *gorm.DB, courseName string) (*models.CourseSubject, error) {
	normalized := models.NormalizeCourseSubjectName(courseName)
	if normalized == "" {
		return nil, gorm.ErrRecordNotFound
	}
	var subject models.CourseSubject
	if err := tx.Where("normalized_name = ?", normalized).Order("verified DESC, id ASC").First(&subject).Error; err == nil {
		return &subject, nil
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, err
	}
	var alias models.CourseSubjectAlias
	if err := tx.Where("normalized_alias = ?", normalized).Order("id ASC").First(&alias).Error; err == nil {
		if err := tx.First(&subject, alias.CourseSubjectID).Error; err == nil {
			return &subject, nil
		}
	}
	return nil, gorm.ErrRecordNotFound
}
