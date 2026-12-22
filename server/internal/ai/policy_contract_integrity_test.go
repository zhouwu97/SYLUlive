package ai

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestV08KnowledgeContractMatchesEmbeddedContract(t *testing.T) {
	path := filepath.Join("..", "..", "..", "knowledge-base", "sylu-academic-policy", "v0.8", "policy_query_contract_v0.8.json")
	raw, err := os.ReadFile(path)
	require.NoError(t, err)
	require.True(t, bytes.Equal(policyQueryContractBytes, raw), "知识库契约与 Go 嵌入契约必须字节一致")
}

func TestPolicyTextsMatchKnowledgeBase(t *testing.T) {
	for embedded, source := range map[string]string{
		"v0.6": "SYLUlive_AI官方全文导入包_v0.6.jsonl",
		"v0.8": "sylulive-policy-bundle-v0.8.jsonl",
	} {
		want, err := os.ReadFile(filepath.Join("..", "..", "..", "knowledge-base", "sylu-academic-policy", embedded, source))
		require.NoError(t, err)
		got, err := policyFiles.ReadFile("policies/" + embedded + ".jsonl")
		require.NoError(t, err)
		require.True(t, bytes.Equal(want, got), "%s 政策原文与知识库必须字节一致", embedded)
	}
}

func TestSearchPolicies(t *testing.T) {
	for query, want := range map[string]string{
		"学位绩点要求":    "达到 **2.0（含）以上**",
		"考试违纪 学位":   "槛值增加 0.2（即 2.2）",
		"重修成绩记载":    "以该课程考核所得最高分记载",
		"补考成绩 绩点":   "绩点1.0",
		"转专业条件":     "不予转专业情形",
		"带手机进考场":    "具有通讯功能的工具",
		"助学贷款 额度":   "国家助学贷款",
		"校长奖学金":     "综合表现优秀",
		"竞赛获奖 成绩奖励": "奖励流程",
		"食堂几点开门":    "",
	} {
		t.Run(query, func(t *testing.T) {
			var found string
			for _, section := range SearchPolicies(query) {
				found += section.Text
			}
			if want == "" {
				require.Empty(t, found)
			}
			require.Contains(t, found, want)
		})
	}
}
