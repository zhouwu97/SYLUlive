package ai

import (
	"bufio"
	"bytes"
	"embed"
	"encoding/json"
	"math"
	"regexp"
	"slices"
	"strings"
	"unicode"
	"unicode/utf8"
)

// 已审核的政策全文，与 knowledge-base 中同版本导入包逐字节一致。
//
//go:embed policies/*.jsonl
var policyFiles embed.FS

// PolicySection 是政策文件中的一章或相邻几节。
type PolicySection struct {
	Title         string `json:"title"`
	EffectiveFrom string `json:"effective_from,omitempty"`
	Text          string `json:"text"`

	weight float64
	pairs  map[string]bool
}

var (
	policyMetadata = regexp.MustCompile(`(?s)^\[知识库元数据\].*?\[/知识库元数据\]\s*`)
	policyHeading  = regexp.MustCompile(`(?m)^(?:#{1,4} |第[一二三四五六七八九十]+章|[一二三四五六七八九十]+、)`)
	policySections = loadPolicySections()
	policyRarity   = policyPairRarity()
)

func loadPolicySections() []PolicySection {
	var sections []PolicySection
	files, _ := policyFiles.ReadDir("policies")
	for _, file := range files {
		raw, _ := policyFiles.ReadFile("policies/" + file.Name())
		lines := bufio.NewScanner(bytes.NewReader(raw))
		lines.Buffer(nil, 1<<20)
		for lines.Scan() {
			var doc struct {
				Title         string `json:"title"`
				Type          string `json:"document_type"`
				EffectiveFrom string `json:"effective_from"`
				Content       string `json:"content"`
			}
			if err := json.Unmarshal(lines.Bytes(), &doc); err != nil {
				panic(err)
			}
			weight := 1.0
			switch {
			case doc.Type == "official_major_profile" || doc.Type == "school_competition_grade_reward_forms":
				continue // 专业介绍和空白表格不是规定
			case strings.HasPrefix(doc.Type, "national_") || strings.HasPrefix(doc.Type, "historical_"):
				weight = 0.6 // 现行校内规定优先
			}
			text := policyMetadata.ReplaceAllString(doc.Content, "")
			starts := policyHeading.FindAllStringIndex(text, -1)
			begin := 0
			for i := range starts {
				end := len(text)
				if i+1 < len(starts) {
					end = starts[i+1][0]
				}
				// 太短的相邻章节合在一起，避免答案缺少前后条件。
				if end < len(text) && utf8.RuneCountInString(text[begin:end]) < 400 {
					continue
				}
				body := strings.TrimSpace(text[begin:end])
				begin = end
				sections = append(sections, PolicySection{doc.Title, doc.EffectiveFrom, body, weight, policyPairs(doc.Title + "\n" + body)})
			}
		}
	}
	return sections
}

// policyPairs 取相邻两字，标点和空白隔开。
func policyPairs(text string) map[string]bool {
	pairs := map[string]bool{}
	for _, word := range strings.FieldsFunc(strings.ToLower(text), func(r rune) bool { return !unicode.IsLetter(r) && !unicode.IsNumber(r) }) {
		runes := []rune(word)
		for i := 0; i+1 < len(runes); i++ {
			pairs[string(runes[i:i+2])] = true
		}
	}
	return pairs
}

func policyPairRarity() map[string]float64 {
	counts := map[string]float64{}
	for _, section := range policySections {
		for pair := range section.pairs {
			counts[pair]++
		}
	}
	for pair, count := range counts {
		counts[pair] = math.Log(1 + float64(len(policySections))/count)
	}
	return counts
}

// SearchPolicies 按相邻两字的重合程度查找，少见的字词权重更高，最多返回四段。
func SearchPolicies(query string) []PolicySection {
	type match struct {
		PolicySection
		score float64
	}
	var matches []match
	pairs := policyPairs(query)
	for _, section := range policySections {
		score := 0.0
		for pair := range pairs {
			if section.pairs[pair] {
				score += policyRarity[pair]
			}
		}
		if score > 0 {
			matches = append(matches, match{section, score * section.weight})
		}
	}
	slices.SortStableFunc(matches, func(a, b match) int {
		switch {
		case a.score > b.score:
			return -1
		case a.score < b.score:
			return 1
		}
		return 0
	})
	result := []PolicySection{}
	for _, m := range matches[:min(4, len(matches))] {
		if m.score*2 >= matches[0].score {
			result = append(result, m.PolicySection)
		}
	}
	return result
}
