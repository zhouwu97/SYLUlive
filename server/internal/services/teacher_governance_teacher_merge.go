package services

import (
	"fmt"
	"sort"
	"strings"
	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
)

// Merge 执行教师合并。整单一个原子事务：
// 加锁 → 校验 snapshot_token → 校验实体与课程 → 评价与投票迁移 → 提交处理 → 别名重挂 → 写审计与管理日志。
func (s *TeacherGovernanceService) Merge(adminID uint, input MergeInput) (*MergePlan, error) {
	if s == nil || s.db == nil {
		return nil, governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	if adminID == 0 {
		return nil, governanceErr(CodeTeacherGovernanceForbidden, "无权执行教师合并", nil)
	}

	if strings.TrimSpace(input.SnapshotToken) == "" {
		return nil, governanceErr(CodeGovernanceSnapshotRequired, "请先重新预览合并影响", nil)
	}

	plan, err := s.buildMergePlan(s.db, input)
	if err != nil {
		return nil, err
	}
	if !plan.MergeAllowed || plan.HasConflicts {
		return nil, governanceErrWithDetails(CodeMergeRatingConflict, "存在阻断性冲突，无法执行合并: "+plan.BlockReason, map[string]interface{}{
			"conflicts": plan.Conflicts,
		})
	}

	adminName := governanceAdminName(s.db, adminID)

	batchID := fmt.Sprintf("merge-%d", time.Now().UnixNano())

	// 执行使用与预览同一套归一化输入：keeper/loser 角色、去重排序后的 loser、
	// 最终名称与课程决策都从同一个意图里取，避免「校验的是 A 列表、执行的是 B 列表」。
	intent := normalizeTeacherMergeIntent(input)
	allIDs := append([]uint{intent.KeeperID}, intent.LoserIDs...)

	err = s.db.Transaction(func(tx *gorm.DB) error {
		lockedTeachers, err := lockGovernanceTeachers(tx, allIDs)
		if err != nil {
			return err
		}

		// 1b. 幂等重试：若所有请求的 loser 已经并入当前 keeper，说明上一次操作
		// 已成功（典型为响应在途中断后客户端重试），直接返回成功而不因 snapshot
		// 漂移误报 GOVERNANCE_SNAPSHOT_STALE。
		if len(intent.LoserIDs) > 0 {
			allIdempotent := true
			for _, id := range intent.LoserIDs {
				lt, ok := lockedTeachers[id]
				if !ok || lt.MergedIntoID == nil || *lt.MergedIntoID != intent.KeeperID {
					allIdempotent = false
					break
				}
			}
			if allIdempotent {
				return nil
			}
		}

		// 2. 校验 snapshot_token：数据快照与操作意图都要与管理员确认的那次预览一致
		currentDataDigest, currentOperationDigest, snapshotErr := computeTeacherMergeDigests(tx, input)
		if snapshotErr != nil {
			return snapshotErr
		}
		if err := verifyGovernanceSnapshotToken(input.SnapshotToken, currentDataDigest, currentOperationDigest); err != nil {
			return err
		}

		// 2b. 自定义最终教师名称更新
		originalKeeperName := lockedTeachers[input.KeeperID].Name
		finalTName := strings.TrimSpace(input.FinalTeacherName)
		if finalTName == "" {
			finalTName = originalKeeperName
		}

		keeperSubject := derefUint(plan.Keeper.SubjectID)
		registerAliases := true
		if input.RegisterTeacherAliases != nil {
			registerAliases = *input.RegisterTeacherAliases
		} else if input.RegisterAliasesCompat != nil {
			registerAliases = *input.RegisterAliasesCompat
		}

		// 2c. 先合并归档全部 loser 教师，释放唯一名称占用
		for i := range plan.Losers {
			lp := &plan.Losers[i]
			if lp.AlreadyMerged {
				continue
			}
			stats, err := mergeSingleTeacher(tx, adminID, plan.Keeper.ID, lp.Teacher.ID)
			if err != nil {
				return err
			}
			lp.MigratedRatings = stats.MigratedRatings
			lp.SoftDeletedRatings = stats.SoftDeletedRatings
			lp.MovedVotes = stats.MovedVotes
			lp.RelinkedSubmissions = stats.RelinkedSubmissions
			lp.SupersededSubmissions = stats.SupersededSubmissions

			aliasAdded := false
			if registerAliases && models.NormalizeTeacherName(lp.Teacher.Name) != models.NormalizeTeacherName(finalTName) {
				if err := ensureTeacherAlias(tx, keeperSubject, lp.Teacher.Name, plan.Keeper.ID, finalTName, adminID); err != nil {
					return err
				}
				aliasAdded = true
			}

			tAliasCount := 0
			if aliasAdded {
				tAliasCount = 1
			}

			record := models.TeacherMergeRecord{
				BatchID:                   batchID,
				KeeperID:                  plan.Keeper.ID,
				LoserID:                   lp.Teacher.ID,
				KeeperNameSnapshot:        finalTName,
				LoserNameSnapshot:         lp.Teacher.Name,
				KeeperSubjectNameSnapshot: plan.Keeper.SubjectName,
				LoserSubjectNameSnapshot:  lp.Teacher.Course,
				MigratedRatings:           stats.MigratedRatings,
				SoftDeletedRatings:        stats.SoftDeletedRatings,
				MigratedVotes:             stats.MovedVotes,
				MigratedSubmissions:       stats.RelinkedSubmissions,
				SupersededSubmissions:     stats.SupersededSubmissions,
				CourseAliasesAdded:        0,
				TeacherAliasesAdded:       tAliasCount,
				AdminID:                   adminID,
				AdminName:                 adminName,
				Action:                    "teacher_merge",
				Reason:                    input.Reason,
				CreatedAt:                 time.Now(),
			}
			if err := tx.Create(&record).Error; err != nil {
				return governanceErr(CodeTeacherNotFound, "写入合并记录失败", err)
			}
		}

		// 2d. 自定义最终教师名称更新（在 loser 归档释放唯一名称占用后执行）
		if finalTName != "" && finalTName != originalKeeperName {
			if registerAliases && models.NormalizeTeacherName(originalKeeperName) != models.NormalizeTeacherName(finalTName) {
				if err := ensureTeacherAlias(tx, keeperSubject, originalKeeperName, plan.Keeper.ID, finalTName, adminID); err != nil {
					return err
				}
			}
			if err := renameGovernanceTeacher(tx, input.KeeperID, plan.Keeper.SubjectName, finalTName); err != nil {
				return err
			}
			plan.Keeper.Name = finalTName
		}

		// 课程实体归并
		for _, cmp := range plan.CourseMerges {
			if !cmp.MergeSubjectEntity {
				continue
			}
			if err := mergeCourseSubjectEntity(tx, cmp); err != nil {
				return err
			}
		}

		logDetail := fmt.Sprintf("批次 %s：并入 %d 位教师", batchID, len(plan.Losers)-len(plan.IdempotentLosers))
		if strings.TrimSpace(input.Reason) != "" {
			logDetail += fmt.Sprintf("，原因：%s", strings.TrimSpace(input.Reason))
		}
		return writeCourseEvaluationAdminLog(tx, adminID, "合并教师", plan.Keeper.Name, logDetail)
	})

	if err != nil {
		return nil, err
	}
	return plan, nil
}

// MergePendingTeacherInto 待审教师快速并入已有教师（Section 21.1）。
func (s *TeacherGovernanceService) MergePendingTeacherInto(adminID, pendingID, keeperID uint, registerAlias bool) (string, error) {
	if s == nil || s.db == nil {
		return "", governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	if adminID == 0 {
		return "", governanceErr(CodeTeacherGovernanceForbidden, "无权执行合并", nil)
	}
	if pendingID == keeperID {
		return "", governanceErr(CodeTeacherGovernanceInvalidInput, "不能合并到教师本人", nil)
	}

	adminName := governanceAdminName(s.db, adminID)
	batchID := fmt.Sprintf("pending-merge-%d", time.Now().UnixNano())

	// 所有读取、校验与写入都在同一事务内完成，并对 pending / keeper 加确定性行锁，
	// 避免并发快速合并绕过 verified/merged 校验，或重挂后状态不一致。
	lockIDs := []uint{pendingID, keeperID}
	sort.Slice(lockIDs, func(i, j int) bool { return lockIDs[i] < lockIDs[j] })

	var keeperName string
	err := s.db.Transaction(func(tx *gorm.DB) error {
		// 1. 按 ID 顺序加写锁
		locked := map[uint]models.Teacher{}
		for _, id := range lockIDs {
			var lt models.Teacher
			if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&lt, id).Error; err != nil {
				if id == pendingID {
					return governanceErr(CodeTeacherNotFound, "待审教师不存在或已被合并", err)
				}
				return governanceErr(CodeTeacherNotFound, "目标教师不存在或已被合并", err)
			}
			locked[id] = lt
		}
		pending := locked[pendingID]
		keeper := locked[keeperID]

		// 2. 快速合并仅适用于待审（未审核）且尚未合并的教师
		if pending.Verified {
			return governanceErr(CodeUseGovernanceMerge, "目标教师已审核，禁止快速并入，请使用教师数据治理工作台", nil)
		}
		if pending.MergedIntoID != nil {
			return governanceErr(CodeTeacherAlreadyMerged, "待审教师已被合并", nil)
		}
		if keeper.MergedIntoID != nil {
			return governanceErr(CodeTeacherNotFound, "目标教师不存在或已被合并", nil)
		}

		// 3. 学科校验：解析 pending 的 canonical 学科，必须与 keeper 学科一致，
		//    否则必须走完整课程实体决策。pending 无学科时按课程名 exact → alias 解析。
		keeperSubjectID := derefUint(keeper.CourseSubjectID)
		if keeperSubjectID == 0 {
			return governanceErr(CodeCrossSubjectMergeRequiresSubjectDecision, "目标教师无学科归属，不能快速并入，请使用教师数据治理工作台", nil)
		}
		pendingSubjectID := derefUint(pending.CourseSubjectID)
		if pendingSubjectID == 0 {
			resolved, rerr := resolveCourseSubjectByAlias(tx, pending.Course)
			if rerr != nil || resolved == nil {
				return governanceErr(CodeCrossSubjectMergeRequiresSubjectDecision, "待审教师课程无法解析到目标学科，不能快速并入，请使用教师数据治理工作台", nil)
			}
			pendingSubjectID = resolved.ID
		}
		if pendingSubjectID != keeperSubjectID {
			return governanceErr(CodeCrossSubjectMergeRequiresSubjectDecision, "待审教师与目标教师不属于同一学科，不能快速并入，请使用教师数据治理工作台", nil)
		}

		// 4. 依据 §21.1 约束：active rating count 必须为 0
		var activeRatings int64
		if err := tx.Model(&models.TeacherRating{}).
			Where("teacher_id = ? AND deleted_at IS NULL", pending.ID).Count(&activeRatings).Error; err != nil {
			return governanceErr(CodeTeacherGovernanceInternalError, "统计评价失败", err)
		}
		if activeRatings > 0 {
			return governanceErr(CodeUseGovernanceMerge, "待审教师已有评价数据，禁止快速并入，请使用教师数据治理工作台", nil)
		}

		// 5. CAS 更新：仅当 pending 仍未审核、未合并时才落库
		updateFields := map[string]interface{}{
			"merged_into_id": keeper.ID,
		}
		if derefUint(pending.CourseSubjectID) != keeperSubjectID {
			updateFields["course_subject_id"] = keeperSubjectID
		}
		res := tx.Model(&models.Teacher{}).
			Where("id = ? AND merged_into_id IS NULL AND verified = ?", pending.ID, false).
			Updates(updateFields)
		if res.Error != nil {
			return governanceErr(CodeTeacherNotFound, "标记合并状态失败", res.Error)
		}
		if res.RowsAffected != 1 {
			return governanceErr(CodeTeacherGovernanceStateConflict, "待审教师状态已变更，请刷新后重试", nil)
		}

		// 6. 重挂提交记录
		if err := tx.Model(&models.CourseEvaluationSubmission{}).
			Where("teacher_id = ?", pending.ID).
			Updates(map[string]interface{}{
				"teacher_id":   keeper.ID,
				"teacher_name": keeper.Name,
			}).Error; err != nil {
			return governanceErr(CodeTeacherNotFound, "重挂待审教师提交记录失败", err)
		}

		// 7. 登记别名
		aliasAdded := false
		if registerAlias &&
			models.NormalizeTeacherName(pending.Name) != models.NormalizeTeacherName(keeper.Name) {
			if err := ensureTeacherAlias(tx, keeperSubjectID, pending.Name, keeper.ID, keeper.Name, adminID); err != nil {
				return err
			}
			aliasAdded = true
		}
		tAliasCount := 0
		if aliasAdded {
			tAliasCount = 1
		}

		if err := tx.Create(&models.TeacherMergeRecord{
			BatchID:                   batchID,
			KeeperID:                  keeper.ID,
			LoserID:                   pending.ID,
			KeeperNameSnapshot:        keeper.Name,
			LoserNameSnapshot:         pending.Name,
			KeeperSubjectNameSnapshot: keeper.Course,
			LoserSubjectNameSnapshot:  pending.Course,
			TeacherAliasesAdded:       tAliasCount,
			AdminID:                   adminID,
			AdminName:                 adminName,
			CreatedAt:                 time.Now(),
		}).Error; err != nil {
			return err
		}

		if err := writeCourseEvaluationAdminLog(tx, adminID, "待审教师快速合并",
			fmt.Sprintf("teacher:%d", pending.ID),
			fmt.Sprintf("待审教师 %s(#%d) 并入 %s(#%d)，登记别名: %t", pending.Name, pending.ID, keeper.Name, keeper.ID, aliasAdded)); err != nil {
			return err
		}
		keeperName = keeper.Name
		return nil
	})
	if err != nil {
		return "", err
	}
	return keeperName, nil
}
