package models

import (
	"maps"
	"slices"
	"time"

	"gorm.io/gorm"
)

// TeacherRatingVote 教师评价投票
type TeacherRatingVote struct {
	ID        uint      `gorm:"primaryKey" json:"id"`
	RatingID  uint      `gorm:"index;not null;uniqueIndex:uq_teacher_rating_vote" json:"rating_id"`
	UserID    uint      `gorm:"index;not null;uniqueIndex:uq_teacher_rating_vote" json:"user_id"`
	VoteType  string    `gorm:"size:10;not null;check:vote_type IN ('up', 'down')" json:"vote_type"`
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}

// MajorRatingVote 专业评价投票
type MajorRatingVote struct {
	ID        uint      `gorm:"primaryKey" json:"id"`
	RatingID  uint      `gorm:"index;not null;uniqueIndex:uq_major_rating_vote" json:"rating_id"`
	UserID    uint      `gorm:"index;not null;uniqueIndex:uq_major_rating_vote" json:"user_id"`
	VoteType  string    `gorm:"size:10;not null;check:vote_type IN ('up', 'down')" json:"vote_type"`
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}

// PlanTeacherRatingVotes 的 targets 将同一评价人的各条评价（包括胜出行）映射到胜出评价。
// 每个目标只保留同一投票人最新的选择。整批查询，避免按学生逐一读取投票。
func PlanTeacherRatingVotes(db *gorm.DB, targets map[uint]uint) (moving []TeacherRatingVote, duplicates []uint, err error) {
	if len(targets) == 0 {
		return nil, nil, nil
	}
	var votes []TeacherRatingVote
	if err := db.Select("id", "rating_id", "user_id").Where("rating_id IN ?", slices.Sorted(maps.Keys(targets))).Order("updated_at DESC, id DESC").Find(&votes).Error; err != nil {
		return nil, nil, err
	}
	type ballot struct{ ratingID, userID uint }
	seen := map[ballot]bool{}
	for _, v := range votes {
		target := targets[v.RatingID]
		key := ballot{target, v.UserID}
		if seen[key] {
			duplicates = append(duplicates, v.ID)
			continue
		}
		seen[key] = true
		if v.RatingID != target {
			moving = append(moving, v)
		}
	}
	return moving, duplicates, nil
}

// MergeTeacherRatingVotes 供启动迁移与在线合并共用，调用方持有评价锁及事务。
func MergeTeacherRatingVotes(tx *gorm.DB, from, to uint) (int, error) {
	moving, duplicates, err := PlanTeacherRatingVotes(tx, map[uint]uint{from: to, to: to})
	if err != nil {
		return 0, err
	}
	// 先释放 (rating_id, user_id)，保留原投票时间供同批下一次去重使用。
	if len(duplicates) > 0 {
		if err := tx.Delete(&TeacherRatingVote{}, duplicates).Error; err != nil {
			return 0, err
		}
	}
	if len(moving) > 0 {
		ids := make([]uint, len(moving))
		for i, vote := range moving {
			ids[i] = vote.ID
		}
		if err := tx.Model(&TeacherRatingVote{}).Where("id IN ?", ids).UpdateColumn("rating_id", to).Error; err != nil {
			return 0, err
		}
	}
	var counts struct{ Helpful, Unhelpful int64 }
	if err := tx.Model(&TeacherRatingVote{}).Where("rating_id = ?", to).
		Select("COUNT(CASE WHEN vote_type = 'up' THEN 1 END) AS helpful, COUNT(CASE WHEN vote_type = 'down' THEN 1 END) AS unhelpful").Scan(&counts).Error; err != nil {
		return 0, err
	}
	err = tx.Model(&TeacherRating{}).Where("id = ?", to).Updates(map[string]any{"helpful_count": counts.Helpful, "unhelpful_count": counts.Unhelpful}).Error
	return len(moving), err
}
