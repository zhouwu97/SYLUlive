package services

import (
	"fmt"
	"slices"
	"sort"
	"strings"
	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
)

// CourseMerge 执行独立课程合并
func (s *TeacherGovernanceService) CourseMerge(adminID uint, input CourseMergeInput) (*CourseMergePreviewResult, error) {
	if s == nil || s.db == nil {
		return nil, governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	if adminID == 0 {
		return nil, governanceErr(CodeTeacherGovernanceForbidden, "无权执行课程合并", nil)
	}

	// 执行与预览共用同一套归一化输入：去掉 0 与重复项、按 ID 升序，教师配对顺序
	// 本身无语义也统一排序，避免「校验 A 列表、执行 B 列表」。
	input = normalizeCourseMergeInput(input)

	// 幂等重试检查：若请求的所有 loser 课程已全部并入当前 keeper，直接返回成功
	if len(input.LoserSubjectIDs) > 0 {
		var loserSubjects []models.CourseSubject
		if err := s.db.Where("id IN ?", input.LoserSubjectIDs).Find(&loserSubjects).Error; err == nil && len(loserSubjects) == len(input.LoserSubjectIDs) {
			allMergedIntoKeeper := true
			for _, ls := range loserSubjects {
				if ls.MergedIntoID == nil || *ls.MergedIntoID != input.KeeperSubjectID {
					allMergedIntoKeeper = false
					break
				}
			}
			if allMergedIntoKeeper {
				return &CourseMergePreviewResult{
					MergeAllowed:    true,
					FinalCourseName: input.FinalCourseName,
					KeeperSubject: CourseSubjectSummary{
						ID: input.KeeperSubjectID,
					},
				}, nil
			}
		}
	}

	if strings.TrimSpace(input.SnapshotToken) == "" {
		return nil, governanceErr(CodeGovernanceSnapshotRequired, "请先重新预览合并影响", nil)
	}

	plan, err := s.buildCourseMergePlan(s.db, input)
	if err != nil {
		return nil, err
	}
	if !plan.MergeAllowed || len(plan.Conflicts) > 0 {
		return nil, governanceErrWithDetails(CodeMergeRatingConflict, "存在阻断性冲突，无法执行合并: "+plan.BlockReason, map[string]interface{}{
			"conflicts": plan.Conflicts,
		})
	}

	adminName := governanceAdminName(s.db, adminID)

	batchID := fmt.Sprintf("course-merge-%d", time.Now().UnixNano())

	allSubjectIDs := append([]uint{input.KeeperSubjectID}, input.LoserSubjectIDs...)
	sort.Slice(allSubjectIDs, func(i, j int) bool { return allSubjectIDs[i] < allSubjectIDs[j] })

	err = s.db.Transaction(func(tx *gorm.DB) error {
		// 1. 严格按 ID 顺序锁定涉及的课程实体
		lockedSubjects := make(map[uint]models.CourseSubject, len(allSubjectIDs))
		for _, id := range allSubjectIDs {
			var locked models.CourseSubject
			if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&locked, id).Error; err != nil {
				return governanceErr(CodeTeacherNotFound, fmt.Sprintf("锁定课程 #%d 失败", id), err)
			}
			lockedSubjects[id] = locked
		}

		// 1b. 幂等检查
		allIdempotent := true
		for _, id := range input.LoserSubjectIDs {
			ls, ok := lockedSubjects[id]
			if !ok || ls.MergedIntoID == nil || *ls.MergedIntoID != input.KeeperSubjectID {
				allIdempotent = false
				break
			}
		}
		if allIdempotent {
			return nil
		}

		// 2. 锁定涉及的全部教师（在校验快照前先持锁，避免并发修改竞态）
		var allTeacherIDs []uint
		for _, p := range plan.PairedTeacherMerges {
			allTeacherIDs = append(allTeacherIDs, p.KeeperTeacherID, p.LoserTeacherID)
		}
		for _, mt := range plan.MigratingTeachers {
			allTeacherIDs = append(allTeacherIDs, mt.TeacherID)
		}
		lockedTeachersMap, err := lockGovernanceTeachers(tx, allTeacherIDs)
		if err != nil {
			return err
		}

		// 3. SnapshotToken 校验（持锁后核验，确保执行的是管理员确认的数据状态与操作方案）
		currentDataDigest, currentOperationDigest, snapshotErr := computeCourseMergeDigests(tx, input)
		if snapshotErr != nil {
			return snapshotErr
		}
		if err := verifyGovernanceSnapshotToken(input.SnapshotToken, currentDataDigest, currentOperationDigest); err != nil {
			return err
		}

		keeperSubject := lockedSubjects[input.KeeperSubjectID]
		finalCourseName := plan.FinalCourseName

		// 4. 先标记并压平 loser 课程合并状态，释放唯一名称占用
		for _, lsID := range input.LoserSubjectIDs {
			if err := tx.Model(&models.CourseSubject{}).Where("merged_into_id = ?", lsID).
				Update("merged_into_id", keeperSubject.ID).Error; err != nil {
				return governanceErr(CodeTeacherNotFound, "压平历史课程合并链条失败", err)
			}
			if err := tx.Model(&models.CourseSubject{}).Where("id = ?", lsID).
				Update("merged_into_id", keeperSubject.ID).Error; err != nil {
				return governanceErr(CodeTeacherNotFound, "标记课程合并状态失败", err)
			}
		}

		// 5. 更新目标课程名称（在 loser 归档释放名称占用后执行）
		if finalCourseName != keeperSubject.Name {
			if models.NormalizeCourseSubjectName(keeperSubject.Name) != models.NormalizeCourseSubjectName(finalCourseName) {
				if err := ensureCourseSubjectAliasExcluding(tx, keeperSubject.Name, keeperSubject.ID, input.LoserSubjectIDs); err != nil {
					return err
				}
			}
			if err := tx.Model(&models.CourseSubject{}).Where("id = ?", keeperSubject.ID).Updates(map[string]interface{}{
				"name":            finalCourseName,
				"normalized_name": models.NormalizeCourseSubjectName(finalCourseName),
			}).Error; err != nil {
				return governanceErr(CodeTeacherNotFound, "更新目标课程名称失败", err)
			}
		}

		// 6. 重挂原课程别名并登记原课程名为 keeper 别名
		for _, lsID := range input.LoserSubjectIDs {
			ls := lockedSubjects[lsID]
			if err := reconcileCourseSubjectAliases(tx, ls.ID, keeperSubject.ID); err != nil {
				return err
			}
			if err := ensureCourseSubjectAliasExcluding(tx, ls.Name, keeperSubject.ID, input.LoserSubjectIDs); err != nil {
				return err
			}
		}

		// 7. 执行配对教师合并
		for _, p := range plan.PairedTeacherMerges {
			stats, err := mergeSingleTeacher(tx, adminID, p.KeeperTeacherID, p.LoserTeacherID)
			if err != nil {
				return err
			}
			finalTName := p.FinalTeacherName
			for _, name := range p.aliasesToCreate {
				if err := ensureTeacherAlias(tx, keeperSubject.ID, name, p.KeeperTeacherID, finalTName, adminID); err != nil {
					return err
				}
			}
			if finalTName != p.KeeperTeacherName {
				if err := renameGovernanceTeacher(tx, p.KeeperTeacherID, finalCourseName, finalTName); err != nil {
					return err
				}
			}

			loserSubjName := ""
			if lt, ok := lockedTeachersMap[p.LoserTeacherID]; ok && lt.CourseSubjectID != nil {
				if ls, okSub := lockedSubjects[*lt.CourseSubjectID]; okSub {
					loserSubjName = ls.Name
				}
			}
			if loserSubjName == "" {
				loserSubjName = p.LoserTeacherName
			}

			record := models.TeacherMergeRecord{
				BatchID:                   batchID,
				KeeperID:                  p.KeeperTeacherID,
				LoserID:                   p.LoserTeacherID,
				KeeperNameSnapshot:        finalTName,
				LoserNameSnapshot:         p.LoserTeacherName,
				KeeperSubjectNameSnapshot: finalCourseName,
				LoserSubjectNameSnapshot:  loserSubjName,
				MigratedRatings:           stats.MigratedRatings,
				SoftDeletedRatings:        stats.SoftDeletedRatings,
				MigratedVotes:             stats.MovedVotes,
				MigratedSubmissions:       stats.RelinkedSubmissions,
				SupersededSubmissions:     stats.SupersededSubmissions,
				TeacherAliasesAdded:       len(p.aliasesToCreate),
				AdminID:                   adminID,
				AdminName:                 adminName,
				Action:                    "course_teacher_merge",
				Reason:                    input.Reason,
				CreatedAt:                 time.Now(),
			}
			if err := tx.Create(&record).Error; err != nil {
				return governanceErr(CodeTeacherNotFound, "写入教师合并记录失败", err)
			}
		}

		// 8. 迁移未配对教师：更新 course_subject_id 和 course
		for _, mt := range plan.MigratingTeachers {
			if err := tx.Model(&models.Teacher{}).Where("id = ?", mt.TeacherID).Updates(map[string]interface{}{
				"course_subject_id": keeperSubject.ID,
				"course":            finalCourseName,
			}).Error; err != nil {
				return governanceErr(CodeTeacherNotFound, fmt.Sprintf("迁移教师 #%d 失败", mt.TeacherID), err)
			}
			if err := tx.Model(&models.TeacherAlias{}).Where("teacher_id = ?", mt.TeacherID).
				Update("course_subject_id", keeperSubject.ID).Error; err != nil {
				return governanceErr(CodeTeacherNotFound, fmt.Sprintf("迁移教师别名 #%d 失败", mt.TeacherID), err)
			}
		}

		// 9. 统一原有教师的 course 规范名称
		if err := tx.Model(&models.Teacher{}).Where("course_subject_id = ? AND merged_into_id IS NULL", keeperSubject.ID).
			Update("course", finalCourseName).Error; err != nil {
			return governanceErr(CodeTeacherNotFound, "更新教师课程名失败", err)
		}

		if err := moveCourseSubmissions(tx, keeperSubject.ID, input.LoserSubjectIDs, finalCourseName); err != nil {
			return err
		}

		// 11. 记录课程合并记录
		for i, lsID := range input.LoserSubjectIDs {
			ls := lockedSubjects[lsID]
			added := 0
			if slices.Contains(plan.CourseAliasesToCreate, ls.Name) {
				added++
			}
			// 目标课程改名前的别名在整批中只记一次。
			if i == 0 && slices.Contains(plan.CourseAliasesToCreate, keeperSubject.Name) {
				added++
			}
			cRecord := models.TeacherMergeRecord{
				BatchID:                   batchID,
				KeeperID:                  keeperSubject.ID,
				LoserID:                   ls.ID,
				KeeperNameSnapshot:        finalCourseName,
				LoserNameSnapshot:         ls.Name,
				KeeperSubjectNameSnapshot: finalCourseName,
				LoserSubjectNameSnapshot:  ls.Name,
				CourseAliasesAdded:        added,
				AdminID:                   adminID,
				AdminName:                 adminName,
				Action:                    "course_merge",
				Reason:                    input.Reason,
				CreatedAt:                 time.Now(),
			}
			if err := tx.Create(&cRecord).Error; err != nil {
				return governanceErr(CodeTeacherNotFound, "写入课程合并记录失败", err)
			}
		}

		logDetail := fmt.Sprintf("批次 %s：合并 %d 门课程为「%s」，迁移教师 %d 位，配对合并教师 %d 对",
			batchID, len(input.LoserSubjectIDs), finalCourseName, len(plan.MigratingTeachers), len(plan.PairedTeacherMerges))
		if strings.TrimSpace(input.Reason) != "" {
			logDetail += fmt.Sprintf("，原因：%s", strings.TrimSpace(input.Reason))
		}
		return writeCourseEvaluationAdminLog(tx, adminID, "合并课程", finalCourseName, logDetail)
	})

	if err != nil {
		return nil, err
	}
	return plan, nil
}

func mergeCourseSubjectEntity(tx *gorm.DB, cmp courseMergePlan) error {
	// 1. 再次确认 loser 学科无本次操作之外的活动教师
	var activeTeacherCount int64
	if err := tx.Model(&models.Teacher{}).
		Where("course_subject_id = ? AND merged_into_id IS NULL", cmp.LoserSubjectID).
		Count(&activeTeacherCount).Error; err != nil {
		return err
	}
	if activeTeacherCount > 0 {
		return governanceErr(CodeSubjectNotEmpty, fmt.Sprintf("原课程仍有 %d 位活动教师，不能合并课程实体", activeTeacherCount), nil)
	}

	// 2. 将 merged Teacher 的 course_subject_id 更新为 keeper 学科
	if err := tx.Model(&models.Teacher{}).Where("course_subject_id = ?", cmp.LoserSubjectID).
		Update("course_subject_id", cmp.KeeperSubjectID).Error; err != nil {
		return governanceErr(CodeTeacherNotFound, "更新教师所属课程失败", err)
	}

	if err := moveCourseSubmissions(tx, cmp.KeeperSubjectID, []uint{cmp.LoserSubjectID}, cmp.KeeperSubjectName); err != nil {
		return err
	}
	if err := tx.Model(&models.CourseEvaluationSubmission{}).Where("course_subject_id = ? AND status = ?", cmp.LoserSubjectID, models.CourseEvaluationStatusSuperseded).
		Updates(map[string]interface{}{
			"course_subject_id":   cmp.KeeperSubjectID,
			"course_subject_name": cmp.KeeperSubjectName,
		}).Error; err != nil {
		return governanceErr(CodeTeacherNotFound, "更新提交所属课程失败", err)
	}

	// 4. 重挂原课程别名（逐条处理，防止唯一索引冲突）
	if err := reconcileCourseSubjectAliases(tx, cmp.LoserSubjectID, cmp.KeeperSubjectID); err != nil {
		return err
	}

	// 5. 将 loser 课程名登记为 keeper 课程别名（排除 loser 课程自身，防止名称自冲突）
	if err := ensureCourseSubjectAliasExcluding(tx, cmp.LoserSubjectName, cmp.KeeperSubjectID, []uint{cmp.LoserSubjectID}); err != nil {
		return err
	}

	// 6. 标记 loser 课程实体为已合并（软合并），压平历史合并链条
	if err := tx.Model(&models.CourseSubject{}).Where("merged_into_id = ?", cmp.LoserSubjectID).Update("merged_into_id", cmp.KeeperSubjectID).Error; err != nil {
		return governanceErr(CodeTeacherNotFound, "压平历史课程合并链条失败", err)
	}
	if err := tx.Model(&models.CourseSubject{}).Where("id = ?", cmp.LoserSubjectID).Update("merged_into_id", cmp.KeeperSubjectID).Error; err != nil {
		return governanceErr(CodeTeacherNotFound, "标记已合并课程实体失败", err)
	}

	return nil
}
