package services

import (
	"fmt"
	"sort"
	"strings"
	"unicode/utf8"

	"shenliyuan/internal/models"
)

// 疑似重复分组的种类。
const (
	DuplicateGroupNameVariant = "name_variant"           // 张三 / 张三老师（高置信）
	DuplicateGroupSimilarName = "similar_name"           // 张三 / 张山（同姓氏一字之差，仅疑似提示）
	DuplicateGroupCrossCourse = "cross_course_same_name" // 跨课程同名（仅提示，不可直接合并）
)

// TeacherAliasSuggestion 建议登记的教师别名。
type TeacherAliasSuggestion struct {
	Alias            string `json:"alias"`
	TargetID         uint   `json:"target_teacher_id"`
	TargetIDCompat   uint   `json:"target_id,omitempty"`
	TargetName       string `json:"target_teacher_name"`
	TargetNameCompat string `json:"target_name,omitempty"`
}

// CourseAliasSuggestion 建议登记的课程别名。
type CourseAliasSuggestion struct {
	Alias            string `json:"alias"`
	TargetID         uint   `json:"target_subject_id"`
	TargetIDCompat   uint   `json:"target_id,omitempty"`
	TargetName       string `json:"target_subject_name"`
	TargetNameCompat string `json:"target_name,omitempty"`
}

// DuplicateTeacherGroup 一组疑似重复教师。
type DuplicateTeacherGroup struct {
	Key             string                   `json:"key"`
	ID              string                   `json:"id"`
	Kind            string                   `json:"kind"`
	Confidence      string                   `json:"confidence"` // high | suspected | hint
	Mergeable       bool                     `json:"mergeable"`
	MergeAllowed    bool                     `json:"merge_allowed"`
	Note            string                   `json:"note,omitempty"`
	Reasons         []string                 `json:"reasons,omitempty"`
	SuggestedKeeper *uint                    `json:"suggested_keeper_id,omitempty"`
	TeacherAliases  []TeacherAliasSuggestion `json:"teacher_aliases,omitempty"`
	CourseAliases   []CourseAliasSuggestion  `json:"course_aliases,omitempty"`
	Teachers        []GovernanceTeacherView  `json:"teachers"`
}

// teacherVariantKey 去掉常见称谓后缀后的变体键。
func teacherVariantKey(name string) string {
	normalized := models.NormalizeTeacherName(name)
	for _, suffix := range []string{"副教授", "教授", "讲师", "助教", "老师", "教师", "博士"} {
		if strings.HasSuffix(normalized, suffix) {
			trimmed := strings.TrimSuffix(normalized, suffix)
			if utf8.RuneCountInString(trimmed) >= 2 {
				return trimmed
			}
		}
	}
	return normalized
}

func runeLevenshtein(a, b []rune) int {
	la, lb := len(a), len(b)
	if la == 0 {
		return lb
	}
	if lb == 0 {
		return la
	}
	dp := make([][]int, la+1)
	for i := range dp {
		dp[i] = make([]int, lb+1)
		dp[i][0] = i
	}
	for j := 0; j <= lb; j++ {
		dp[0][j] = j
	}
	for i := 1; i <= la; i++ {
		for j := 1; j <= lb; j++ {
			cost := 0
			if a[i-1] != b[j-1] {
				cost = 1
			}
			c1 := dp[i-1][j] + 1
			c2 := dp[i][j-1] + 1
			c3 := dp[i-1][j-1] + cost
			m := c1
			if c2 < m {
				m = c2
			}
			if c3 < m {
				m = c3
			}
			dp[i][j] = m
		}
	}
	return dp[la][lb]
}

// similarTeacherNames 判断两个规范化教师名是否同姓氏且 Levenshtein 距离 <= 1。
func similarTeacherNames(a, b string) bool {
	ra := []rune(models.NormalizeTeacherName(a))
	rb := []rune(models.NormalizeTeacherName(b))
	if len(ra) < 2 || len(rb) < 2 {
		return false
	}
	if ra[0] != rb[0] {
		return false
	}
	return runeLevenshtein(ra, rb) <= 1
}

// ListDuplicateGroups 构建疑似重复教师分组。
func (s *TeacherGovernanceService) ListDuplicateGroups() ([]DuplicateTeacherGroup, error) {
	if s == nil || s.db == nil {
		return nil, governanceErr(CodeTeacherNotFound, "治理服务不可用", nil)
	}
	rows, _, _, maps, err := loadGovernanceTeacherRows(s.db, "", 0, 0, false, nil)
	if err != nil {
		return nil, governanceErr(CodeTeacherNotFound, "读取教师列表失败", err)
	}

	// 1. 同学科按称谓变体分组（高置信）
	type subjectVariantKey struct {
		subjectID  uint
		variantKey string
	}
	byVariant := map[subjectVariantKey][]governanceTeacherRow{}
	for _, row := range rows {
		if row.SubjectID == nil || *row.SubjectID == 0 {
			continue
		}
		key := subjectVariantKey{
			subjectID:  *row.SubjectID,
			variantKey: teacherVariantKey(row.Name),
		}
		byVariant[key] = append(byVariant[key], row)
	}

	usedInVariant := map[uint]bool{}
	groups := []DuplicateTeacherGroup{}

	for key, groupRows := range byVariant {
		if len(groupRows) < 2 {
			continue
		}
		distinctNames := map[string]bool{}
		for _, r := range groupRows {
			distinctNames[models.NormalizeTeacherName(r.Name)] = true
		}
		if len(distinctNames) < 2 {
			continue
		}
		for _, r := range groupRows {
			usedInVariant[r.ID] = true
		}
		keeper := pickSuggestedKeeper(groupRows)
		teacherViews := make([]GovernanceTeacherView, 0, len(groupRows))
		aliasSuggestions := []TeacherAliasSuggestion{}
		for _, r := range groupRows {
			teacherViews = append(teacherViews, maps.view(r))
			if r.ID != keeper.ID && models.NormalizeTeacherName(r.Name) != models.NormalizeTeacherName(keeper.Name) {
				aliasSuggestions = append(aliasSuggestions, TeacherAliasSuggestion{
					Alias:            r.Name,
					TargetID:         keeper.ID,
					TargetIDCompat:   keeper.ID,
					TargetName:       keeper.Name,
					TargetNameCompat: keeper.Name,
				})
			}
		}
		note := "称谓变体，高置信重复"
		keyStr := fmt.Sprintf("variant-%d-%s", key.subjectID, key.variantKey)
		groups = append(groups, DuplicateTeacherGroup{
			Key:             keyStr,
			ID:              keyStr,
			Kind:            DuplicateGroupNameVariant,
			Confidence:      "high",
			Mergeable:       true,
			MergeAllowed:    true,
			Note:            note,
			Reasons:         []string{note},
			SuggestedKeeper: &keeper.ID,
			TeacherAliases:  aliasSuggestions,
			Teachers:        teacherViews,
		})
	}

	// 2. 同学科同姓氏近似名（疑似提示，Levenshtein <= 1）
	bySubject := map[uint][]governanceTeacherRow{}
	for _, row := range rows {
		if row.SubjectID != nil && *row.SubjectID != 0 && !usedInVariant[row.ID] {
			bySubject[*row.SubjectID] = append(bySubject[*row.SubjectID], row)
		}
	}
	for subjID, subjRows := range bySubject {
		if len(subjRows) < 2 {
			continue
		}
		matchedInSubject := map[uint]bool{}
		for i := 0; i < len(subjRows); i++ {
			if matchedInSubject[subjRows[i].ID] {
				continue
			}
			cluster := []governanceTeacherRow{subjRows[i]}
			for j := i + 1; j < len(subjRows); j++ {
				if matchedInSubject[subjRows[j].ID] {
					continue
				}
				if similarTeacherNames(subjRows[i].Name, subjRows[j].Name) {
					cluster = append(cluster, subjRows[j])
					matchedInSubject[subjRows[j].ID] = true
				}
			}
			if len(cluster) >= 2 {
				matchedInSubject[subjRows[i].ID] = true
				keeper := pickSuggestedKeeper(cluster)
				tViews := make([]GovernanceTeacherView, 0, len(cluster))
				for _, r := range cluster {
					tViews = append(tViews, maps.view(r))
				}
				note := "名称相近，请人工确认是否为同一教师"
				keyStr := fmt.Sprintf("similar-%d-%d", subjID, cluster[0].ID)
				groups = append(groups, DuplicateTeacherGroup{
					Key:             keyStr,
					ID:              keyStr,
					Kind:            DuplicateGroupSimilarName,
					Confidence:      "suspected",
					Mergeable:       true,
					MergeAllowed:    true,
					Note:            note,
					Reasons:         []string{note},
					SuggestedKeeper: &keeper.ID,
					Teachers:        tViews,
				})
			}
		}
	}

	// 3. 跨课程同名（仅提示，不可直接合并）
	byNormalizedName := map[string][]governanceTeacherRow{}
	for _, row := range rows {
		normalized := models.NormalizeTeacherName(row.Name)
		if normalized == "" {
			continue
		}
		byNormalizedName[normalized] = append(byNormalizedName[normalized], row)
	}
	for normName, normRows := range byNormalizedName {
		if len(normRows) < 2 {
			continue
		}
		distinctSubjects := map[uint]bool{}
		for _, r := range normRows {
			if r.SubjectID != nil && *r.SubjectID != 0 {
				distinctSubjects[*r.SubjectID] = true
			}
		}
		if len(distinctSubjects) < 2 {
			continue
		}
		tViews := make([]GovernanceTeacherView, 0, len(normRows))
		for _, r := range normRows {
			tViews = append(tViews, maps.view(r))
		}
		note := "跨课程同名教师。当前教师属于“课程下教师”实体，默认视为不同教师，不支持直接合并。"
		keyStr := fmt.Sprintf("cross-%s", normName)
		groups = append(groups, DuplicateTeacherGroup{
			Key:          keyStr,
			ID:           keyStr,
			Kind:         DuplicateGroupCrossCourse,
			Confidence:   "hint",
			Mergeable:    false,
			MergeAllowed: false,
			Note:         note,
			Reasons:      []string{note},
			Teachers:     tViews,
		})
	}

	return groups, nil
}

func pickSuggestedKeeper(rows []governanceTeacherRow) governanceTeacherRow {
	if len(rows) == 0 {
		return governanceTeacherRow{}
	}
	sorted := make([]governanceTeacherRow, len(rows))
	copy(sorted, rows)
	sort.Slice(sorted, func(i, j int) bool {
		a, b := sorted[i], sorted[j]
		if a.Verified != b.Verified {
			return a.Verified
		}
		sourceRank := func(s string) int {
			switch s {
			case models.TeacherSourceEduSchedule:
				return 3
			case models.TeacherSourceAdmin:
				return 2
			case models.TeacherSourceLegacy:
				return 1
			default:
				return 0
			}
		}
		if sourceRank(a.CanonicalSource) != sourceRank(b.CanonicalSource) {
			return sourceRank(a.CanonicalSource) > sourceRank(b.CanonicalSource)
		}
		if a.RatingCount != b.RatingCount {
			return a.RatingCount > b.RatingCount
		}
		if !a.CreatedAt.Equal(b.CreatedAt) {
			return a.CreatedAt.Before(b.CreatedAt)
		}
		return a.ID < b.ID
	})
	return sorted[0]
}
