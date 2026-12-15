package services

import (
	"math"
	"strings"
	"time"

	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

// GovernanceTeacherView 治理视角的教师行。
type GovernanceTeacherView struct {
	ID                     uint      `json:"id"`
	Name                   string    `json:"name"`
	Course                 string    `json:"course"`
	SubjectID              *uint     `json:"course_subject_id,omitempty"`
	SubjectName            string    `json:"course_subject_name,omitempty"`
	SubjectNameCompat      string    `json:"subject_name,omitempty"`
	SubjectVerified        bool      `json:"course_subject_verified"`
	SubjectVerifiedCompat  bool      `json:"subject_verified"`
	AliasCount             int       `json:"alias_count"`
	Verified               bool      `json:"verified"`
	CanonicalSource        string    `json:"canonical_source"`
	RatingCount            int       `json:"rating_count"`
	PendingSubmissionCount int       `json:"pending_submission_count"`
	PendingCount           int       `json:"pending_count"`
	CreatedAt              time.Time `json:"created_at"`
	MergedIntoID           *uint     `json:"merged_into_id,omitempty"`
	IsMerged               bool      `json:"is_merged"`
}

type governanceTeacherRow struct {
	ID              uint      `gorm:"column:id"`
	Name            string    `gorm:"column:name"`
	Course          string    `gorm:"column:course"`
	Verified        bool      `gorm:"column:verified"`
	SubjectID       *uint     `gorm:"column:course_subject_id"`
	SubjectName     string    `gorm:"column:course_subject_name"`
	SubjectVerified bool      `gorm:"column:course_subject_verified"`
	CanonicalSource string    `gorm:"column:canonical_source"`
	RatingCount     int       `gorm:"column:rating_count"`
	CreatedAt       time.Time `gorm:"column:created_at"`
	MergedIntoID    *uint     `gorm:"column:merged_into_id"`
}

type teacherCountMaps struct {
	ratings  map[uint]int
	pendings map[uint]int
	aliases  map[uint]int
}

func loadTeacherCountMapsForIDs(db *gorm.DB, teacherIDs []uint) (*teacherCountMaps, error) {
	maps := &teacherCountMaps{ratings: map[uint]int{}, pendings: map[uint]int{}, aliases: map[uint]int{}}
	if teacherIDs != nil && len(teacherIDs) == 0 {
		return maps, nil
	}

	var ratingRows []struct {
		TeacherID uint
		Total     int64
	}
	rq := db.Model(&models.TeacherRating{}).
		Select("teacher_id, COUNT(*) AS total").
		Where("deleted_at IS NULL AND status = ?", "normal")
	if len(teacherIDs) > 0 {
		rq = rq.Where("teacher_id IN (?)", teacherIDs)
	}
	if err := rq.Group("teacher_id").Scan(&ratingRows).Error; err == nil {
		for _, row := range ratingRows {
			maps.ratings[row.TeacherID] = int(row.Total)
		}
	} else {
		return nil, err
	}

	var pendingRows []struct {
		TeacherID uint
		Total     int64
	}
	pq := db.Model(&models.CourseEvaluationSubmission{}).
		Select("teacher_id, COUNT(*) AS total").
		Where("status = ? AND teacher_id IS NOT NULL", models.CourseEvaluationStatusPending)
	if len(teacherIDs) > 0 {
		pq = pq.Where("teacher_id IN (?)", teacherIDs)
	}
	if err := pq.Group("teacher_id").Scan(&pendingRows).Error; err == nil {
		for _, row := range pendingRows {
			maps.pendings[row.TeacherID] = int(row.Total)
		}
	} else {
		return nil, err
	}

	var aliasRows []struct {
		TeacherID uint
		Total     int64
	}
	aq := db.Model(&models.TeacherAlias{}).
		Select("teacher_id, COUNT(*) AS total")
	if len(teacherIDs) > 0 {
		aq = aq.Where("teacher_id IN (?)", teacherIDs)
	}
	if err := aq.Group("teacher_id").Scan(&aliasRows).Error; err == nil {
		for _, row := range aliasRows {
			maps.aliases[row.TeacherID] = int(row.Total)
		}
	} else {
		return nil, err
	}
	return maps, nil
}

func loadTeacherCountMaps(db *gorm.DB) (*teacherCountMaps, error) {
	return loadTeacherCountMapsForIDs(db, nil)
}

func (m *teacherCountMaps) view(row governanceTeacherRow) GovernanceTeacherView {
	return GovernanceTeacherView{
		ID:                     row.ID,
		Name:                   row.Name,
		Course:                 row.Course,
		SubjectID:              row.SubjectID,
		SubjectName:            row.SubjectName,
		SubjectNameCompat:      row.SubjectName,
		SubjectVerified:        row.SubjectVerified,
		SubjectVerifiedCompat:  row.SubjectVerified,
		AliasCount:             m.aliases[row.ID],
		Verified:               row.Verified,
		CanonicalSource:        row.CanonicalSource,
		RatingCount:            m.ratings[row.ID],
		PendingSubmissionCount: m.pendings[row.ID],
		PendingCount:           m.pendings[row.ID],
		CreatedAt:              row.CreatedAt,
		MergedIntoID:           row.MergedIntoID,
		IsMerged:               row.MergedIntoID != nil,
	}
}

func loadGovernanceTeacherRows(db *gorm.DB, q string, cursor uint, limit int, includeMerged bool, subjectID *uint) ([]governanceTeacherRow, bool, uint, *teacherCountMaps, error) {
	query := db.Table("teachers t").
		Select("t.id AS id, t.name AS name, t.course AS course, t.verified AS verified, " +
			"t.course_subject_id AS course_subject_id, t.canonical_source AS canonical_source, " +
			"t.created_at AS created_at, t.merged_into_id AS merged_into_id, " +
			"COALESCE(cs.name, '') AS course_subject_name, COALESCE(cs.verified, false) AS course_subject_verified, " +
			"0 AS rating_count").
		Joins("LEFT JOIN course_subjects cs ON cs.id = t.course_subject_id")
	if !includeMerged {
		query = query.Where("t.merged_into_id IS NULL")
	}
	if subjectID != nil && *subjectID != 0 {
		query = query.Where("t.course_subject_id = ?", *subjectID)
	}
	if cursor > 0 {
		query = query.Where("t.id > ?", cursor)
	}
	if strings.TrimSpace(q) != "" {
		like := "%" + escapeLike(strings.TrimSpace(q)) + "%"
		query = query.Where("t.name LIKE ? OR t.course LIKE ?", like, like)
	}
	if limit > 0 {
		query = query.Limit(limit + 1)
	}
	var rows []governanceTeacherRow
	if err := query.Order("t.id ASC").Scan(&rows).Error; err != nil {
		return nil, false, 0, nil, err
	}

	hasMore := false
	var nextCursor uint
	if limit > 0 && len(rows) > limit {
		hasMore = true
		rows = rows[:limit]
		nextCursor = rows[limit-1].ID
	} else if len(rows) > 0 {
		nextCursor = rows[len(rows)-1].ID
	}

	teacherIDs := make([]uint, 0, len(rows))
	for _, row := range rows {
		teacherIDs = append(teacherIDs, row.ID)
	}

	maps, err := loadTeacherCountMapsForIDs(db, teacherIDs)
	if err != nil {
		return nil, false, 0, nil, err
	}
	for i := range rows {
		rows[i].RatingCount = maps.ratings[rows[i].ID]
	}
	return rows, hasMore, nextCursor, maps, nil
}

type GovernanceCourseItem struct {
	ID           uint    `json:"id"`
	Name         string  `json:"name"`
	Verified     bool    `json:"verified"`
	TeacherCount int     `json:"teacher_count"`
	RatingCount  int     `json:"rating_count"`
	AverageStar  float64 `json:"average_star"`
}

// SearchGovernanceCourses 搜索课程（附带授课教师数与评分统计）
func (s *TeacherGovernanceService) SearchGovernanceCourses(q string, limit int) ([]GovernanceCourseItem, error) {
	if s == nil || s.db == nil {
		return nil, governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	if limit <= 0 || limit > 50 {
		limit = 20
	}
	query := models.ScopeActiveSubjects(s.db).Order("verified DESC, id ASC").Limit(limit)
	if q := strings.TrimSpace(q); q != "" {
		like := "%" + escapeLike(q) + "%"
		query = query.Where("name LIKE ?", like)
	}
	var subjects []models.CourseSubject
	if err := query.Find(&subjects).Error; err != nil {
		return nil, governanceErr(CodeTeacherNotFound, "读取课程失败", err)
	}
	if len(subjects) == 0 {
		return []GovernanceCourseItem{}, nil
	}

	subjectIDs := make([]uint, len(subjects))
	for i, subj := range subjects {
		subjectIDs[i] = subj.ID
	}

	type tCountRow struct {
		CourseSubjectID uint
		Count           int
	}
	var tCounts []tCountRow
	s.db.Table("teachers").
		Select("course_subject_id, COUNT(id) as count").
		Where("course_subject_id IN ? AND merged_into_id IS NULL", subjectIDs).
		Group("course_subject_id").
		Scan(&tCounts)
	teacherCountMap := map[uint]int{}
	for _, tc := range tCounts {
		teacherCountMap[tc.CourseSubjectID] = tc.Count
	}

	type rStatRow struct {
		CourseSubjectID uint
		RatingCount     int
		AvgStar         float64
	}
	var rStats []rStatRow
	s.db.Table("teachers").
		Select("teachers.course_subject_id, COUNT(teacher_ratings.id) as rating_count, COALESCE(AVG(teacher_ratings.star), 0) as avg_star").
		Joins("JOIN teacher_ratings ON teacher_ratings.teacher_id = teachers.id AND teacher_ratings.deleted_at IS NULL").
		Where("teachers.course_subject_id IN ? AND teachers.merged_into_id IS NULL", subjectIDs).
		Group("teachers.course_subject_id").
		Scan(&rStats)
	statMap := map[uint]rStatRow{}
	for _, rs := range rStats {
		statMap[rs.CourseSubjectID] = rs
	}

	items := make([]GovernanceCourseItem, 0, len(subjects))
	for _, cs := range subjects {
		stat := statMap[cs.ID]
		items = append(items, GovernanceCourseItem{
			ID:           cs.ID,
			Name:         cs.Name,
			Verified:     cs.Verified,
			TeacherCount: teacherCountMap[cs.ID],
			RatingCount:  stat.RatingCount,
			AverageStar:  math.Round(stat.AvgStar*10) / 10,
		})
	}
	return items, nil
}

// MergeRecordView 审计快照视图。
type MergeRecordView struct {
	ID                    uint      `json:"id"`
	BatchID               string    `json:"batch_id"`
	Action                string    `json:"action"`
	Reason                string    `json:"reason"`
	KeeperID              uint      `json:"keeper_id"`
	KeeperName            string    `json:"keeper_name"`
	LoserID               uint      `json:"loser_id"`
	LoserName             string    `json:"loser_name"`
	SubjectName           string    `json:"subject_name"`
	LoserCourse           string    `json:"loser_course"`
	MigratedRatings       int       `json:"migrated_ratings"`
	SoftDeletedRatings    int       `json:"soft_deleted_ratings"`
	MigratedVotes         int       `json:"migrated_votes"`
	MigratedSubmissions   int       `json:"migrated_submissions"`
	SupersededSubmissions int       `json:"superseded_submissions"`
	CourseAliasesAdded    int       `json:"course_aliases_added"`
	TeacherAliasesAdded   int       `json:"teacher_aliases_added"`
	AdminName             string    `json:"admin_name"`
	CreatedAt             time.Time `json:"created_at"`
}

func (s *TeacherGovernanceService) ListMergeRecords(cursor uint, limit int) ([]MergeRecordView, bool, uint, error) {
	if s == nil || s.db == nil {
		return nil, false, 0, governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	if limit <= 0 || limit > 200 {
		limit = 50
	}
	query := s.db.Order("id DESC")
	if cursor > 0 {
		query = query.Where("id < ?", cursor)
	}
	var rows []models.TeacherMergeRecord
	if err := query.Limit(limit + 1).Find(&rows).Error; err != nil {
		return nil, false, 0, governanceErr(CodeTeacherNotFound, "读取合并记录失败", err)
	}
	hasMore := false
	var nextCursor uint
	if len(rows) > limit {
		hasMore = true
		rows = rows[:limit]
		nextCursor = rows[limit-1].ID
	} else if len(rows) > 0 {
		nextCursor = rows[len(rows)-1].ID
	}
	out := make([]MergeRecordView, 0, len(rows))
	for _, row := range rows {
		out = append(out, MergeRecordView{
			ID:                    row.ID,
			BatchID:               row.BatchID,
			Action:                row.Action,
			Reason:                row.Reason,
			KeeperID:              row.KeeperID,
			KeeperName:            row.KeeperNameSnapshot,
			LoserID:               row.LoserID,
			LoserName:             row.LoserNameSnapshot,
			SubjectName:           row.KeeperSubjectNameSnapshot,
			LoserCourse:           row.LoserSubjectNameSnapshot,
			MigratedRatings:       row.MigratedRatings,
			SoftDeletedRatings:    row.SoftDeletedRatings,
			MigratedVotes:         row.MigratedVotes,
			MigratedSubmissions:   row.MigratedSubmissions,
			SupersededSubmissions: row.SupersededSubmissions,
			CourseAliasesAdded:    row.CourseAliasesAdded,
			TeacherAliasesAdded:   row.TeacherAliasesAdded,
			AdminName:             row.AdminName,
			CreatedAt:             row.CreatedAt,
		})
	}
	return out, hasMore, nextCursor, nil
}

func (s *TeacherGovernanceService) ListGovernanceTeachers(q string, cursor uint, limit int, includeMerged bool, subjectID *uint) ([]GovernanceTeacherView, bool, uint, error) {
	if s == nil || s.db == nil {
		return nil, false, 0, governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	if limit <= 0 || limit > 200 {
		limit = 50
	}
	rows, hasMore, nextCursor, maps, err := loadGovernanceTeacherRows(s.db, q, cursor, limit, includeMerged, subjectID)
	if err != nil {
		return nil, false, 0, governanceErr(CodeTeacherNotFound, "读取教师数据失败", err)
	}
	out := make([]GovernanceTeacherView, 0, len(rows))
	for _, row := range rows {
		out = append(out, maps.view(row))
	}
	return out, hasMore, nextCursor, nil
}

// AliasTargetView 别名目标搜索项（供治理工作台下拉选择）。
type AliasTargetView struct {
	ID        uint   `json:"id"`
	Name      string `json:"name"`
	SubjectID uint   `json:"course_subject_id,omitempty"`
	Verified  bool   `json:"verified"`
}

// SearchAliasTargets 按类型与关键词搜索别名目标（学科 / 教师），
// 供治理工作台以名称选择替代手输数据库 ID。
func (s *TeacherGovernanceService) SearchAliasTargets(targetType, q string, limit int) ([]AliasTargetView, error) {
	if s == nil || s.db == nil {
		return nil, governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	if limit <= 0 || limit > 50 {
		limit = 20
	}
	like := "%" + escapeLike(strings.TrimSpace(q)) + "%"
	out := []AliasTargetView{}

	switch strings.ToLower(strings.TrimSpace(targetType)) {
	case "course":
		var subjects []models.CourseSubject
		query := s.db.Order("verified DESC, id ASC").Limit(limit)
		if strings.TrimSpace(q) != "" {
			query = query.Where("name LIKE ?", like)
		}
		if err := query.Find(&subjects).Error; err != nil {
			return nil, governanceErr(CodeTeacherNotFound, "读取学科失败", err)
		}
		for _, cs := range subjects {
			out = append(out, AliasTargetView{ID: cs.ID, Name: cs.Name, Verified: cs.Verified})
		}
	case "teacher":
		var teachers []models.Teacher
		query := models.ScopeActiveTeachers(s.db).Order("verified DESC, id ASC").Limit(limit)
		if strings.TrimSpace(q) != "" {
			query = query.Where("name LIKE ? OR course LIKE ?", like, like)
		}
		if err := query.Find(&teachers).Error; err != nil {
			return nil, governanceErr(CodeTeacherNotFound, "读取教师失败", err)
		}
		for _, t := range teachers {
			out = append(out, AliasTargetView{ID: t.ID, Name: t.Name, SubjectID: derefUint(t.CourseSubjectID), Verified: t.Verified})
		}
	default:
		return nil, governanceErr(CodeTeacherGovernanceInvalidInput, "未知的目标类型", nil)
	}
	return out, nil
}

func teacherViewOf(db *gorm.DB, t models.Teacher) (GovernanceTeacherView, error) {
	var ratingCount, pendingCount, aliasCount int64
	if err := db.Model(&models.TeacherRating{}).Where("teacher_id = ? AND status = ?", t.ID, "normal").Count(&ratingCount).Error; err != nil {
		return GovernanceTeacherView{}, govSnapshotReadError(govSnapStageRatings, err)
	}
	if err := db.Model(&models.CourseEvaluationSubmission{}).Where("teacher_id = ? AND status = ?", t.ID, models.CourseEvaluationStatusPending).Count(&pendingCount).Error; err != nil {
		return GovernanceTeacherView{}, govSnapshotReadError(govSnapStageSubmissions, err)
	}
	var cs models.CourseSubject
	if derefUint(t.CourseSubjectID) != 0 {
		if err := db.Select("name", "verified").First(&cs, *t.CourseSubjectID).Error; err != nil {
			return GovernanceTeacherView{}, govSnapshotReadError(govSnapStageSubjects, err)
		}
		if err := db.Model(&models.TeacherAlias{}).Where("teacher_id = ? AND course_subject_id = ?", t.ID, *t.CourseSubjectID).Count(&aliasCount).Error; err != nil {
			return GovernanceTeacherView{}, govSnapshotReadError(govSnapStageTeacherAliases, err)
		}
	}
	return GovernanceTeacherView{
		ID:                     t.ID,
		Name:                   t.Name,
		Course:                 t.Course,
		SubjectID:              t.CourseSubjectID,
		SubjectName:            cs.Name,
		SubjectNameCompat:      cs.Name,
		SubjectVerified:        cs.Verified,
		SubjectVerifiedCompat:  cs.Verified,
		AliasCount:             int(aliasCount),
		Verified:               t.Verified,
		CanonicalSource:        t.CanonicalSource,
		RatingCount:            int(ratingCount),
		PendingSubmissionCount: int(pendingCount),
		PendingCount:           int(pendingCount),
		CreatedAt:              t.CreatedAt,
		MergedIntoID:           t.MergedIntoID,
		IsMerged:               t.MergedIntoID != nil,
	}, nil
}
