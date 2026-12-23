package services

import (
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"

	"gorm.io/gorm"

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

	if input.KeeperSubjectID == 0 || len(input.LoserSubjectIDs) == 0 {
		return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "必须指定保留课程与至少一门被合并课程", nil)
	}
	if strings.TrimSpace(input.SnapshotToken) == "" {
		return nil, governanceErr(CodeGovernanceSnapshotRequired, "请先重新预览合并影响", nil)
	}

	var plan *CourseMergePreviewResult
	adminName := governanceAdminName(s.db, adminID)

	batchID := fmt.Sprintf("course-merge-%d", time.Now().UnixNano())

	allSubjectIDs := append([]uint{input.KeeperSubjectID}, input.LoserSubjectIDs...)

	err := s.db.Transaction(func(tx *gorm.DB) error {
		lockedSubjects, err := lockGovernanceSubjects(tx, allSubjectIDs)
		if err != nil {
			return err
		}
		first := lockedSubjects[input.LoserSubjectIDs[0]]
		if first.MergedIntoID != nil {
			var err error
			plan, err = replayCourseMerge(tx, adminID, input)
			return err
		}

		// 先持锁复核全部关联行，含未显式配对的保留方教师，再按这份状态生成执行计划。
		data, operation, err := computeCourseMergeDigests(lockedSnapshot(tx), input)
		if err != nil {
			return err
		}
		if err := verifyGovernanceSnapshotToken(input.SnapshotToken, data, operation); err != nil {
			return err
		}
		plan, err = planStandaloneCourseMerge(tx, input)
		if err != nil {
			return err
		}
		if !plan.MergeAllowed || len(plan.Conflicts) > 0 {
			return governanceErrWithDetails(CodeMergeRatingConflict, "存在阻断性冲突，无法执行合并: "+plan.BlockReason, map[string]any{"conflicts": plan.Conflicts})
		}
		plan.SnapshotToken = input.SnapshotToken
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
			if stats.MigratedRatings != p.MigratedRatings || stats.SoftDeletedRatings != p.SoftDeletedRatings || stats.MovedVotes != p.MigratedVotes {
				return governanceErr(CodeTeacherGovernanceStateConflict, "实际评价或投票迁移与预览不一致，请重新预览", nil)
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

			loserSubjName := lockedSubjects[p.loserSubjectID].Name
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

		if len(plan.relinkedIDs) > 0 {
			var moved int64
			if err := tx.Model(&models.CourseEvaluationSubmission{}).Where("id IN ? AND course_subject_id = ?", plan.relinkedIDs, keeperSubject.ID).Count(&moved).Error; err != nil {
				return govSnapshotReadError(govSnapStageSubmissions, err)
			}
			if int(moved) != plan.TotalSubmissionsRelinked {
				return governanceErr(CodeTeacherGovernanceStateConflict, "实际迁入的评价与预览不一致，请重新预览", nil)
			}
			plan.relinkedIDs = nil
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
			if i == 0 {
				body, err := json.Marshal(plan)
				if err != nil {
					return err
				}
				cRecord.MergeReceipt = string(body)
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
			"revision":            gorm.Expr("revision + 1"),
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

// 重放只接受同一管理员确认的同一份快照。每批首条审计对应排序后的最小来源 ID。
func replayCourseMerge(tx *gorm.DB, adminID uint, input CourseMergeInput) (*CourseMergePreviewResult, error) {
	var record models.TeacherMergeRecord
	err := tx.Select("merge_receipt", "reason").Where("action = ? AND admin_id = ? AND keeper_id = ? AND loser_id = ?", "course_merge", adminID, input.KeeperSubjectID, input.LoserSubjectIDs[0]).First(&record).Error
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, governanceErr(CodeTeacherGovernanceInternalError, "读取合并记录失败", err)
	}
	if record.MergeReceipt == "" || record.Reason != input.Reason {
		return nil, governanceErr(CodeTeacherAlreadyMerged, "课程已合并，请核对原操作记录", nil)
	}
	var result CourseMergePreviewResult
	if err := json.Unmarshal([]byte(record.MergeReceipt), &result); err != nil {
		return nil, governanceErr(CodeTeacherGovernanceInternalError, "读取合并结果失败", err)
	}
	operation, err := hashGovernanceIntent(normalizeCourseMergeIntent(input))
	if err != nil {
		return nil, err
	}
	_, savedOperation, _ := strings.Cut(result.SnapshotToken, govSnapshotTokenSeparator)
	if input.SnapshotToken != result.SnapshotToken || operation != savedOperation {
		return nil, governanceErr(CodeGovernanceSnapshotStale, "与已执行的合并方案不一致，请核对原操作记录", nil)
	}
	return &result, nil
}
