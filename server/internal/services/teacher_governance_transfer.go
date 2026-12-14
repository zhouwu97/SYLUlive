package services

import (
	"errors"
	"time"

	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

type loserExecutionStats struct {
	MigratedRatings       int
	SoftDeletedRatings    int
	MovedVotes            int
	RelinkedSubmissions   int
	SupersededSubmissions int
}

func mergeSingleTeacher(tx *gorm.DB, adminID, keeperID, loserID uint) (loserExecutionStats, error) {
	var stats loserExecutionStats
	if keeperID == loserID {
		return stats, nil
	}
	var keeper models.Teacher
	if err := tx.Where("id = ? AND merged_into_id IS NULL", keeperID).First(&keeper).Error; err != nil {
		return stats, governanceErr(CodeTeacherGovernanceStateConflict, "目标教师状态已变化，请刷新后重试", err)
	}
	var loser models.Teacher
	if err := tx.Where("id = ? AND merged_into_id IS NULL", loserID).First(&loser).Error; err != nil {
		return stats, governanceErr(CodeTeacherGovernanceStateConflict, "被合并教师状态已变化，请刷新后重试", err)
	}

	// 1) 迁移评价：同一用户冲突时按 (created_at DESC, id DESC) 保留最新
	var loserRatings []models.TeacherRating
	if err := tx.Where("teacher_id = ? AND deleted_at IS NULL", loser.ID).
		Order("created_at DESC, id DESC").Find(&loserRatings).Error; err != nil {
		return stats, governanceErr(CodeTeacherNotFound, "读取被合并教师评价失败", err)
	}

	for _, rating := range loserRatings {
		var keeperRating models.TeacherRating
		err := tx.Where("teacher_id = ? AND user_id = ? AND deleted_at IS NULL", keeper.ID, rating.UserID).
			First(&keeperRating).Error
		switch {
		case err == nil:
			// 存在冲突
			var winnerID, loserRatingID uint
			winnerIsLoser := false
			if keeperRating.CreatedAt.After(rating.CreatedAt) ||
				(keeperRating.CreatedAt.Equal(rating.CreatedAt) && keeperRating.ID > rating.ID) {
				winnerID = keeperRating.ID
				loserRatingID = rating.ID
			} else {
				winnerID = rating.ID
				loserRatingID = keeperRating.ID
				winnerIsLoser = true
			}

			// 必须先软删除 loser 评价（释放 keeper 上的 (teacher_id, user_id) 唯一索引槽位）
			if err := softDeleteRating(tx, loserRatingID, adminID); err != nil {
				return stats, err
			}
			stats.SoftDeletedRatings++

			// 胜出评价若来自 loser，在旧 keeper 评价已软删后重挂到 keeper
			if winnerIsLoser {
				if err := tx.Model(&models.TeacherRating{}).Where("id = ?", rating.ID).
					Update("teacher_id", keeper.ID).Error; err != nil {
					return stats, governanceErr(CodeTeacherNotFound, "重挂胜出评价失败", err)
				}
				stats.MigratedRatings++
			}

			// 投票重挂
			movedVotes, err := moveVotes(tx, loserRatingID, winnerID)
			if err != nil {
				return stats, err
			}
			stats.MovedVotes += movedVotes

			// 将 loser 评价的提交标记为 superseded
			superseded, err := supersedeSubmissionsOfDeletedRating(tx, loserRatingID, winnerID, keeper.ID)
			if err != nil {
				return stats, err
			}
			stats.SupersededSubmissions += superseded

			// 重算 winner 投票
			if err := recomputeRatingVoteCounts(tx, winnerID); err != nil {
				return stats, err
			}

		case errors.Is(err, gorm.ErrRecordNotFound):
			if err := tx.Model(&models.TeacherRating{}).Where("id = ?", rating.ID).
				Update("teacher_id", keeper.ID).Error; err != nil {
				return stats, governanceErr(CodeTeacherNotFound, "重挂评价失败", err)
			}
			stats.MigratedRatings++
		default:
			return stats, governanceErr(CodeTeacherNotFound, "查询评价冲突失败", err)
		}
	}

	// 2) 迁移未受冲突影响的普通提交并维护规范 DedupKey
	var loserSubmissions []models.CourseEvaluationSubmission
	if err := tx.Where("teacher_id = ? AND status <> ?", loser.ID, models.CourseEvaluationStatusSuperseded).
		Order("id ASC").Find(&loserSubmissions).Error; err != nil {
		return stats, governanceErr(CodeTeacherNotFound, "读取被合并教师提交记录失败", err)
	}

	targetCourseName := keeper.Course
	keeperSubjectID := derefUint(keeper.CourseSubjectID)
	if targetCourseName == "" && keeperSubjectID > 0 {
		var cs models.CourseSubject
		if err := tx.First(&cs, keeperSubjectID).Error; err == nil {
			targetCourseName = cs.Name
		} else if !errors.Is(err, gorm.ErrRecordNotFound) {
			return stats, err
		}
	}

	for _, sub := range loserSubmissions {
		cName := targetCourseName
		if cName == "" {
			cName = sub.CourseSubjectName
		}
		updates := map[string]any{"teacher_id": keeper.ID, "teacher_name": keeper.Name}
		if keeperSubjectID > 0 {
			updates["course_subject_id"] = keeperSubjectID
			updates["course_subject_name"] = cName
		}
		superseded, err := moveGovernanceSubmission(tx, sub, cName, keeper.Name, "teacher_merge_submission_superseded", updates)
		if err != nil {
			return stats, err
		}
		if superseded {
			stats.SupersededSubmissions++
		} else {
			stats.RelinkedSubmissions++
		}
	}

	// 3) 别名重挂（逐条处理，防止唯一索引冲突）
	if err := reconcileTeacherAliases(tx, loser.ID, keeper.ID, keeperSubjectID); err != nil {
		return stats, err
	}

	// 4) 压平既有合并链条
	if err := tx.Model(&models.Teacher{}).Where("merged_into_id = ?", loser.ID).Update("merged_into_id", keeper.ID).Error; err != nil {
		return stats, governanceErr(CodeTeacherNotFound, "压平历史合并链条失败", err)
	}

	// 5) 标记 loser 为 merged
	if err := tx.Model(&models.Teacher{}).Where("id = ?", loser.ID).Update("merged_into_id", keeper.ID).Error; err != nil {
		return stats, governanceErr(CodeTeacherNotFound, "标记合并状态失败", err)
	}

	// 6) 继承 verified
	if loser.Verified && !keeper.Verified {
		if err := tx.Model(&models.Teacher{}).Where("id = ?", keeper.ID).Update("verified", true).Error; err != nil {
			return stats, governanceErr(CodeTeacherNotFound, "继承审核状态失败", err)
		}
	}

	return stats, nil
}

func softDeleteRating(tx *gorm.DB, ratingID, adminID uint) error {
	now := time.Now()
	return tx.Model(&models.TeacherRating{}).Where("id = ?", ratingID).Updates(map[string]interface{}{
		"deleted_at":        now,
		"moderated_by":      adminID,
		"moderated_at":      now,
		"moderation_reason": "teacher_merge_duplicate",
	}).Error
}

func moveVotes(tx *gorm.DB, fromRatingID, toRatingID uint) (int, error) {
	if fromRatingID == 0 || toRatingID == 0 || fromRatingID == toRatingID {
		return 0, nil
	}
	var votes []models.TeacherRatingVote
	if err := tx.Where("rating_id IN ?", []uint{fromRatingID, toRatingID}).
		Order("updated_at DESC, id DESC").Find(&votes).Error; err != nil {
		return 0, governanceErr(CodeTeacherNotFound, "读取投票记录失败", err)
	}
	moved := 0
	seenVoters := map[uint]bool{}
	for _, v := range votes {
		if seenVoters[v.UserID] {
			if err := tx.Delete(&models.TeacherRatingVote{}, v.ID).Error; err != nil {
				return 0, governanceErr(CodeTeacherNotFound, "清理重复投票失败", err)
			}
		} else {
			seenVoters[v.UserID] = true
			if v.RatingID != toRatingID {
				if err := tx.Model(&models.TeacherRatingVote{}).Where("id = ?", v.ID).
					Update("rating_id", toRatingID).Error; err != nil {
					return 0, governanceErr(CodeTeacherNotFound, "重挂投票失败", err)
				}
				moved++
			}
		}
	}
	return moved, nil
}

func supersedeSubmissionsOfDeletedRating(tx *gorm.DB, deletedRatingID, survivingRatingID, keeperID uint) (int, error) {
	if deletedRatingID == 0 {
		return 0, nil
	}
	var winnerSub models.CourseEvaluationSubmission
	var winnerSubID *uint
	if survivingRatingID != 0 {
		if err := tx.Where("teacher_rating_id = ?", survivingRatingID).First(&winnerSub).Error; err == nil {
			winnerSubID = &winnerSub.ID
		} else if !errors.Is(err, gorm.ErrRecordNotFound) {
			return 0, err
		}
	}

	var loserSubs []models.CourseEvaluationSubmission
	if err := tx.Where("teacher_rating_id = ?", deletedRatingID).Find(&loserSubs).Error; err != nil {
		return 0, err
	}
	superseded := 0
	for _, sub := range loserSubs {
		if err := tx.Model(&models.CourseEvaluationSubmission{}).Where("id = ?", sub.ID).Updates(map[string]interface{}{
			"status":                      models.CourseEvaluationStatusSuperseded,
			"teacher_id":                  keeperID,
			"teacher_rating_id":           nil,
			"superseded_by_submission_id": winnerSubID,
			"superseded_reason":           "teacher_merge_duplicate",
		}).Error; err != nil {
			return 0, err
		}
		superseded++
	}
	return superseded, nil
}

func recomputeRatingVoteCounts(tx *gorm.DB, ratingID uint) error {
	if ratingID == 0 {
		return nil
	}
	var helpful, unhelpful int64
	if err := tx.Model(&models.TeacherRatingVote{}).Where("rating_id = ? AND vote_type = ?", ratingID, "up").Count(&helpful).Error; err != nil {
		return err
	}
	if err := tx.Model(&models.TeacherRatingVote{}).Where("rating_id = ? AND vote_type = ?", ratingID, "down").Count(&unhelpful).Error; err != nil {
		return err
	}
	return tx.Model(&models.TeacherRating{}).Where("id = ?", ratingID).Updates(map[string]interface{}{
		"helpful_count":   int(helpful),
		"unhelpful_count": int(unhelpful),
		"updated_at":      time.Now(),
	}).Error
}
