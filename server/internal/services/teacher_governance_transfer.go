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

// 教师与课程合并都按创建时间和主键降序保留同一人的最新评价。
func newerTeacherRating(a, b models.TeacherRating) bool {
	if a.CreatedAt.Equal(b.CreatedAt) {
		return a.ID > b.ID
	}
	return a.CreatedAt.After(b.CreatedAt)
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
			if newerTeacherRating(keeperRating, rating) {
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
			movedVotes, err := models.MergeTeacherRatingVotes(tx, loserRatingID, winnerID)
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
	keeperSubjectID := derefUint(keeper.CourseSubjectID)
	if keeper.Course == "" && keeperSubjectID > 0 {
		var cs models.CourseSubject
		if err := tx.First(&cs, keeperSubjectID).Error; err != nil {
			return stats, err
		}
		keeper.Course = cs.Name
	}
	moved, superseded, err := moveTeacherSubmissions(tx, loser.ID, keeper)
	if err != nil {
		return stats, err
	}
	stats.RelinkedSubmissions += moved
	stats.SupersededSubmissions += superseded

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
			"revision":                    gorm.Expr("revision + 1"),
			"status":                      models.CourseEvaluationStatusSuperseded,
			"dedup_key":                   models.SupersededEvaluationKey(),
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
