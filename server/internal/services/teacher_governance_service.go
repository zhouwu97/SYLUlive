package services

import (
	"database/sql"
	"errors"
	"fmt"
	"sort"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
)

// 教师与课程数据治理的稳定业务错误码（符合完整实施计划 §22 规范）。
const (
	CodeTeacherNotFound                          = "TEACHER_NOT_FOUND"
	CodeTeacherAlreadyMerged                     = "TEACHER_ALREADY_MERGED"
	CodeCrossSubjectMergeRequiresSubjectDecision = "CROSS_SUBJECT_MERGE_REQUIRES_SUBJECT_DECISION"
	CodeSubjectNotEmpty                          = "SUBJECT_NOT_EMPTY"
	CodeAliasTargetConflict                      = "ALIAS_TARGET_CONFLICT"
	CodeCanonicalNameConflict                    = "CANONICAL_NAME_CONFLICT"
	CodeGovernanceSnapshotRequired               = "GOVERNANCE_SNAPSHOT_REQUIRED"
	CodeGovernanceSnapshotStale                  = "GOVERNANCE_SNAPSHOT_STALE"
	CodeMergeRatingConflict                      = "MERGE_RATING_CONFLICT"
	CodeInvalidGovernanceDecision                = "INVALID_GOVERNANCE_DECISION"
	CodeUseGovernanceMerge                       = "USE_GOVERNANCE_MERGE"
	CodeTeacherGovernanceForbidden               = "TEACHER_GOVERNANCE_FORBIDDEN"
	CodeTeacherGovernanceInvalidInput            = "INVALID_TEACHER_GOVERNANCE_INPUT"
	CodeTeacherGovernanceStateConflict           = "TEACHER_GOVERNANCE_STATE_CONFLICT"
	CodeTeacherGovernanceInternalError           = "TEACHER_GOVERNANCE_INTERNAL_ERROR"
)

// TeacherGovernanceError 承载治理业务的稳定错误码。
type TeacherGovernanceError struct {
	Code    string                 `json:"code"`
	Message string                 `json:"error"`
	Err     error                  `json:"-"`
	Details map[string]interface{} `json:"details,omitempty"`
}

func (e *TeacherGovernanceError) Error() string {
	if e.Err != nil {
		return fmt.Sprintf("%s: %v", e.Message, e.Err)
	}
	return e.Message
}

func (e *TeacherGovernanceError) Unwrap() error { return e.Err }

// TeacherGovernanceHTTPStatus 把业务码映射为 HTTP 状态码。
func TeacherGovernanceHTTPStatus(code string) int {
	switch code {
	case CodeTeacherGovernanceInvalidInput, CodeInvalidGovernanceDecision, CodeGovernanceSnapshotRequired:
		return 400
	case CodeTeacherGovernanceForbidden:
		return 403
	case CodeTeacherNotFound:
		return 404
	case CodeTeacherAlreadyMerged, CodeCrossSubjectMergeRequiresSubjectDecision, CodeSubjectNotEmpty,
		CodeAliasTargetConflict, CodeCanonicalNameConflict, CodeGovernanceSnapshotStale,
		CodeMergeRatingConflict, CodeUseGovernanceMerge, CodeTeacherGovernanceStateConflict:
		return 409
	default:
		return 500
	}
}

func governanceErr(code, message string, err error) *TeacherGovernanceError {
	return &TeacherGovernanceError{Code: code, Message: message, Err: err}
}

func governanceErrWithDetails(code, message string, details map[string]interface{}) *TeacherGovernanceError {
	return &TeacherGovernanceError{Code: code, Message: message, Details: details}
}

// TeacherGovernanceService 教师与课程数据治理服务。
type TeacherGovernanceService struct {
	db *gorm.DB
}

func NewTeacherGovernanceService(db *gorm.DB) *TeacherGovernanceService {
	return &TeacherGovernanceService{db: db}
}

// PreviewMerge 执行合并预览，纯只读计算，绝不写数据库。
func (s *TeacherGovernanceService) PreviewMerge(input MergeInput) (*MergePlan, error) {
	if s == nil || s.db == nil {
		return nil, governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	return readGovernancePlan(s.db, input, s.buildMergePlan)
}

// PreviewCourseMerge 独立课程合并预览
func (s *TeacherGovernanceService) PreviewCourseMerge(input CourseMergeInput) (*CourseMergePreviewResult, error) {
	if s == nil || s.db == nil {
		return nil, governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	return readGovernancePlan(s.db, input, s.buildCourseMergePlan)
}

func derefUint(v *uint) uint {
	if v == nil {
		return 0
	}
	return *v
}

func teacherActiveScope(db *gorm.DB) *gorm.DB {
	return models.ScopeActiveTeachers(db)
}

// 教师合并和课程合并都先按主键顺序持有教师行锁，再在同一事务内复核预览。
func lockGovernanceTeachers(tx *gorm.DB, ids []uint) (map[uint]models.Teacher, error) {
	sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
	locked := make(map[uint]models.Teacher, len(ids))
	for _, id := range ids {
		if _, ok := locked[id]; ok {
			continue
		}
		var teacher models.Teacher
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&teacher, id).Error; err != nil {
			return nil, governanceErr(CodeTeacherNotFound, fmt.Sprintf("锁定教师 #%d 失败", id), err)
		}
		locked[id] = teacher
	}
	return locked, nil
}

func governanceAdminName(db *gorm.DB, adminID uint) string {
	var admin models.User
	if err := db.Select("nickname").First(&admin, adminID).Error; err != nil {
		return ""
	}
	return admin.Nickname
}

// 预览的统计和确认凭证必须来自同一数据库快照。
func readGovernancePlan[I, P any](db *gorm.DB, input I, build func(*gorm.DB, I) (*P, error)) (*P, error) {
	var plan *P
	err := db.Transaction(func(tx *gorm.DB) error {
		var err error
		plan, err = build(tx, input)
		return err
	}, &sql.TxOptions{Isolation: sql.LevelRepeatableRead, ReadOnly: true})
	if err != nil {
		return nil, err
	}
	return plan, nil
}

// 两种合并先按课程 ID、再按教师 ID 加锁。评价编辑可先占用投稿行，子记录遇到竞争时中止本次合并。
func lockGovernanceSubjects(tx *gorm.DB, ids []uint) (map[uint]models.CourseSubject, error) {
	ids = govSortedUniqueIDs(ids, 0)
	locked := make(map[uint]models.CourseSubject, len(ids))
	for _, id := range ids {
		var subject models.CourseSubject
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&subject, id).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return nil, governanceErr(CodeTeacherNotFound, fmt.Sprintf("课程 #%d 不存在", id), err)
			}
			return nil, govSnapshotReadError(govSnapStageSubjects, err)
		}
		locked[id] = subject
	}
	return locked, nil
}

func lockedSnapshot(tx *gorm.DB) *gorm.DB {
	return tx.Clauses(clause.Locking{Strength: "UPDATE", Options: "NOWAIT"}).Session(&gorm.Session{})
}
