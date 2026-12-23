package config

import (
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
)

func TestValidateExternalMCPConfigAcceptsBareIPv6AndRejectsUnsafeValues(t *testing.T) {
	keyPath := filepath.Join(os.TempDir(), "mcp_ed25519")
	knownHostsPath := filepath.Join(os.TempDir(), "mcp_known_hosts")
	require.NoError(t, validateExternalMCPConfig(
		true, "ssh_stdio", "", 90, 1,
		"2001:db8::8", 22, "mcp-runner", keyPath, knownHostsPath,
	))
	require.Error(t, validateExternalMCPConfig(
		true, "ssh_stdio", "", 90, 1,
		"mcp-runner@example.com", 22, "mcp-runner", keyPath, knownHostsPath,
	))
	require.Error(t, validateExternalMCPConfig(
		true, "local_stdio", "/opt/mcp\n--unsafe", 90, 1,
		"", 0, "", "", "",
	))
}

func TestLoadExamPaperDirDefaultsByEnvironmentAndAllowsOverride(t *testing.T) {
	t.Setenv("JWT_SECRET", "test-secret-0123456789-abcdefghij")
	t.Setenv("SECURITY_EVENT_HMAC_SECRET", "security-test-secret-01234567890")
	t.Setenv("TRUSTED_PROXY_CIDRS", "127.0.0.1/32")
	t.Setenv("SECURITY_BLOCK_ENABLED", "false")
	t.Setenv("SECURITY_SOURCE_ATTRIBUTION_VALID_FROM", "2026-01-01T00:00:00Z")
	t.Setenv("SUPER_ADMIN_ID", "root-admin")
	t.Setenv("SUPER_ADMIN_PASSWORD", "test-password")
	t.Setenv("EDU_SERVICE_TOKEN", "test-service-token")
	t.Setenv("GIN_MODE", "release")
	t.Setenv("IMAGE_VARIANT_WORKER_ENABLED", "false")
	t.Setenv("UPLOAD_USE_ACCEL_REDIRECT", "false")
	t.Setenv("ANDROID_SIGNING_CERT_SHA256", "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
	t.Setenv("SCHOOL_AUTHORITY_RETIRED", "true")
	t.Setenv("SCHOOL_DEVICE_CAPABILITY_CUT", "true")
	t.Setenv("SCHOOL_ACADEMIC_ROUTES_RETIRED", "true")
	t.Setenv("EXAM_PAPER_DIR", "")
	production := Load()
	if production.ExamPaperDir != "/opt/shenliyuan/private/exam-papers" {
		t.Fatalf("生产默认私有目录错误: %q", production.ExamPaperDir)
	}

	t.Setenv("EXAM_PAPER_DIR", "/srv/private/papers")
	overridden := Load()
	if overridden.ExamPaperDir != "/srv/private/papers" {
		t.Fatalf("EXAM_PAPER_DIR 覆盖失败: %q", overridden.ExamPaperDir)
	}
}

func TestLoadCompetitionAwardEvidenceDirDefaultsByEnvironmentAndAllowsOverride(t *testing.T) {
	setBaseConfigEnv(t, "release")
	t.Setenv("COMPETITION_AWARD_EVIDENCE_DIR", "")
	production := Load()
	require.Equal(t, "/opt/shenliyuan/private/competition-award-evidence", production.CompetitionAwardEvidenceDir)

	t.Setenv("COMPETITION_AWARD_EVIDENCE_DIR", "/srv/private/competition-evidence")
	overridden := Load()
	require.Equal(t, "/srv/private/competition-evidence", overridden.CompetitionAwardEvidenceDir)
}

func TestLoadImageVariantWorkerIsDisabledByDefaultAndCanBeEnabled(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("IMAGE_VARIANT_WORKER_ENABLED", "")
	require.False(t, Load().ImageVariantWorkerEnabled)

	t.Setenv("IMAGE_VARIANT_WORKER_ENABLED", "true")
	require.True(t, Load().ImageVariantWorkerEnabled)
}

func TestLoadCampusCatVisionCredentialsAreIndependent(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_API_KEY", "chat-fixture")
	t.Setenv("AI_VISION_MODEL", "gpt-6.2-sol")
	t.Setenv("AI_VISION_BASE_URL", "")
	t.Setenv("AI_VISION_API_KEY", "")
	cfg := Load()
	require.Empty(t, cfg.AIVisionAPIKey)
	require.Empty(t, cfg.AIVisionBaseURL)
	t.Setenv("AI_VISION_BASE_URL", "https://vision.test/v1")
	t.Setenv("AI_VISION_API_KEY", "vision-fixture")
	cfg = Load()
	require.False(t, cfg.AIEnabled)
	require.False(t, cfg.AIPolicyRAGEnabled)
	require.Equal(t, "vision-fixture", cfg.AIVisionAPIKey)
	require.Equal(t, "https://vision.test/v1", cfg.AIVisionBaseURL)
	require.Equal(t, "gpt-6.2-sol", cfg.AIVisionModel)
}

func TestLoadCompetitionCandidateFeaturesDefaultClosed(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("COMPETITION_CANDIDATE_ENGINE_V2_ENABLED", "")
	t.Setenv("COMPETITION_RANK_TRACE_SAMPLE_PERCENT", "")
	cfg := Load()
	require.False(t, cfg.CompetitionCandidateEngineV2Enabled)
	require.Zero(t, cfg.CompetitionRankTraceSamplePercent)

	t.Setenv("COMPETITION_CANDIDATE_ENGINE_V2_ENABLED", "true")
	t.Setenv("COMPETITION_RANK_TRACE_SAMPLE_PERCENT", "5")
	cfg = Load()
	require.True(t, cfg.CompetitionCandidateEngineV2Enabled)
	require.Equal(t, 5, cfg.CompetitionRankTraceSamplePercent)
}

func TestLoadUploadProtectionDefaultsAndOverrides(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	cfg := Load()
	require.Equal(t, 30, cfg.UploadPerMinuteCountLimit)
	require.Equal(t, int64(100*1024*1024), cfg.UploadHourlyBytesLimit)
	require.Equal(t, 6*time.Hour, cfg.UploadTemporaryTTL)
	require.True(t, cfg.UploadTemporaryCleanupNotBefore.IsZero())
	require.Equal(t, 70, cfg.UploadDiskWarnPercent)
	require.Equal(t, 90, cfg.UploadDiskCriticalPercent)

	t.Setenv("UPLOAD_PER_MINUTE_COUNT_LIMIT", "7")
	t.Setenv("UPLOAD_HOURLY_BYTES_LIMIT", "12345")
	t.Setenv("UPLOAD_TEMPORARY_TTL_HOURS", "12")
	t.Setenv("UPLOAD_TEMPORARY_CLEANUP_NOT_BEFORE", "2026-09-20T12:30:00+08:00")
	t.Setenv("UPLOAD_DISK_WARN_PERCENT", "60")
	t.Setenv("UPLOAD_DISK_SEVERE_PERCENT", "75")
	t.Setenv("UPLOAD_DISK_CRITICAL_PERCENT", "85")
	custom := Load()
	require.Equal(t, 7, custom.UploadPerMinuteCountLimit)
	require.Equal(t, int64(12345), custom.UploadHourlyBytesLimit)
	require.Equal(t, 12*time.Hour, custom.UploadTemporaryTTL)
	require.Equal(t, time.Date(2026, 9, 20, 12, 30, 0, 0, time.FixedZone("UTC+8", 8*60*60)).Unix(), custom.UploadTemporaryCleanupNotBefore.Unix())
	require.Equal(t, 60, custom.UploadDiskWarnPercent)
	require.Equal(t, 85, custom.UploadDiskCriticalPercent)
}

func TestLoadRejectsInvalidUploadCleanupBoundary(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("UPLOAD_TEMPORARY_CLEANUP_NOT_BEFORE", "2026-09-20 12:30:00")
	require.Panics(t, func() { _ = Load() })
}

func TestLoadRejectsInvalidUploadDiskWatermarkOrder(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("UPLOAD_DISK_WARN_PERCENT", "90")
	t.Setenv("UPLOAD_DISK_SEVERE_PERCENT", "80")
	require.Panics(t, func() { _ = Load() })
}

func TestLoadReleaseRequiresExplicitImagePipelineSwitches(t *testing.T) {
	setBaseConfigEnv(t, "release")
	t.Setenv("IMAGE_VARIANT_WORKER_ENABLED", "true")
	t.Setenv("UPLOAD_USE_ACCEL_REDIRECT", "true")
	require.NotPanics(t, func() { _ = Load() })

	// 空值视同缺失：envBool 对空串静默回退，release 下会形成假显式配置。
	os.Setenv("IMAGE_VARIANT_WORKER_ENABLED", "")
	assertLoadPanics(t)

	os.Setenv("IMAGE_VARIANT_WORKER_ENABLED", "true")
	os.Unsetenv("UPLOAD_USE_ACCEL_REDIRECT")
	assertLoadPanics(t)
}

func TestLoadReleaseRequiresExplicitSchoolRetirementSwitches(t *testing.T) {
	setBaseConfigEnv(t, "release")
	t.Setenv("SCHOOL_ACADEMIC_ROUTES_RETIRED", "")

	require.PanicsWithError(
		t,
		"release 模式必须显式设置 SCHOOL_ACADEMIC_ROUTES_RETIRED=true 或 false",
		func() { _ = Load() },
	)

	t.Setenv("SCHOOL_ACADEMIC_ROUTES_RETIRED", "false")
	require.NotPanics(t, func() { _ = Load() })
	t.Setenv("SCHOOL_ACADEMIC_ROUTES_RETIRED", "invalid")
	require.PanicsWithError(t, "release 模式 SCHOOL_ACADEMIC_ROUTES_RETIRED 必须为 true 或 false", func() { _ = Load() })
}

func TestLoadSchoolCapabilityDefaultsClosed(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("SCHOOL_AUTHORITY_RETIRED", "")
	t.Setenv("SCHOOL_DEVICE_CAPABILITY_CUT", "")
	t.Setenv("SCHOOL_ACADEMIC_ROUTES_RETIRED", "")

	cfg := Load()
	require.False(t, cfg.SchoolAuthorityRetired)
	require.False(t, cfg.SchoolAcademicRoutesRetired)
	require.False(t, cfg.SchoolDeviceCapabilityCut)
}

func TestLoadReleaseRejectsPlaceholderSecrets(t *testing.T) {
	t.Setenv("GIN_MODE", "release")
	t.Setenv("JWT_SECRET", "your-super-secret-jwt-key-change-this")
	t.Setenv("SUPER_ADMIN_ID", "admin")
	t.Setenv("SUPER_ADMIN_PASSWORD", "change_me_in_env")

	assertLoadPanics(t)
}

func TestLoadReleaseRejectsExamPaperDirInsidePublicUploads(t *testing.T) {
	t.Setenv("GIN_MODE", "release")
	t.Setenv("JWT_SECRET", "realistic-release-secret-0123456789")
	t.Setenv("SECURITY_EVENT_HMAC_SECRET", "security-release-secret-0123456789")
	t.Setenv("TRUSTED_PROXY_CIDRS", "127.0.0.1/32")
	t.Setenv("SECURITY_BLOCK_ENABLED", "false")
	t.Setenv("SECURITY_SOURCE_ATTRIBUTION_VALID_FROM", "2026-01-01T00:00:00Z")
	t.Setenv("SUPER_ADMIN_ID", "admin")
	t.Setenv("SUPER_ADMIN_PASSWORD", "realistic-admin-password")
	t.Setenv("UPLOAD_DIR", "/opt/shenliyuan/uploads")
	t.Setenv("EXAM_PAPER_DIR", "/opt/shenliyuan/uploads/exam-papers")

	assertLoadPanics(t)
}

func TestLoadReleaseRejectsCompetitionEvidenceDirInsidePublicUploads(t *testing.T) {
	setBaseConfigEnv(t, "release")
	t.Setenv("COMPETITION_AWARD_EVIDENCE_DIR", "/opt/shenliyuan/uploads/competition-evidence")

	assertLoadPanics(t)
}

func TestLoadReadsRemoteExamPaperStorageConfig(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("EXAM_PAPER_STORAGE_MODE", "remote")
	t.Setenv("EXAM_PAPER_STORAGE_BASE_URL", "https://paper.example.com")
	t.Setenv("EXAM_PAPER_STORAGE_SIGNING_SECRET", "signing-secret")
	t.Setenv("EXAM_PAPER_STORAGE_RECEIPT_SECRET", "receipt-secret")

	cfg := Load()
	require.Equal(t, "remote", cfg.ExamPaperStorageMode)
	require.Equal(t, "https://paper.example.com", cfg.ExamPaperStorageBaseURL)
	require.Equal(t, "https://paper.example.com", cfg.ExamPaperStoragePublicURL)
	require.Equal(t, "https://paper.example.com", cfg.ExamPaperStorageInternalURL)
	require.Equal(t, "signing-secret", cfg.ExamPaperStorageSigningSecret)
	require.Equal(t, "receipt-secret", cfg.ExamPaperStorageReceiptSecret)
}

func TestLoadReadsSplitExamPaperStorageEndpoints(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("EXAM_PAPER_STORAGE_MODE", "remote")
	t.Setenv("EXAM_PAPER_STORAGE_PUBLIC_URL", "https://paper.sylulive.online")
	t.Setenv("EXAM_PAPER_STORAGE_INTERNAL_URL", "http://127.0.0.1:8081")

	cfg := Load()
	require.Equal(t, "https://paper.sylulive.online", cfg.ExamPaperStoragePublicURL)
	require.Equal(t, "http://127.0.0.1:8081", cfg.ExamPaperStorageInternalURL)
	require.Equal(t, cfg.ExamPaperStoragePublicURL, cfg.ExamPaperStorageBaseURL)
}

func TestLoadReadsReadonlyRemoteExamPaperStorageConfig(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("EXAM_PAPER_STORAGE_MODE", "readonly-remote")
	t.Setenv("EXAM_PAPER_STORAGE_BASE_URL", "https://paper.example.com")
	t.Setenv("EXAM_PAPER_STORAGE_SIGNING_SECRET", "signing-secret")
	t.Setenv("EXAM_PAPER_STORAGE_RECEIPT_SECRET", "receipt-secret")

	cfg := Load()
	require.Equal(t, "readonly-remote", cfg.ExamPaperStorageMode)
}

func TestLoadRejectsInvalidExamPaperStorageMode(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("EXAM_PAPER_STORAGE_MODE", "hybrid")

	require.Panics(t, func() { Load() })
}

func TestLoadReleaseRejectsIncompleteOrInsecureRemoteStorageConfig(t *testing.T) {
	tests := []struct {
		name          string
		mode          string
		baseURL       string
		signingSecret string
		receiptSecret string
	}{
		{
			name:          "缺少签名密钥",
			mode:          "remote",
			baseURL:       "https://139.196.148.174",
			receiptSecret: "receipt-secret",
		},
		{
			name:          "缺少回执密钥",
			mode:          "readonly-remote",
			baseURL:       "https://139.196.148.174",
			signingSecret: "signing-secret",
		},
		{
			name:          "远端地址不是固定文件服务器IP",
			mode:          "remote",
			baseURL:       "https://paper.example.com",
			signingSecret: "signing-secret",
			receiptSecret: "receipt-secret",
		},
		{
			name:          "远端地址不是HTTPS",
			mode:          "remote",
			baseURL:       "http://paper.example.com",
			signingSecret: "signing-secret",
			receiptSecret: "receipt-secret",
		},
		{
			name:          "远端地址缺少主机名",
			mode:          "remote",
			baseURL:       "https://@",
			signingSecret: "signing-secret",
			receiptSecret: "receipt-secret",
		},
		{
			name:          "远端地址包含用户信息",
			mode:          "remote",
			baseURL:       "https://user:password@paper.example.com",
			signingSecret: "signing-secret",
			receiptSecret: "receipt-secret",
		},
		{
			name:          "远端地址包含fragment",
			mode:          "readonly-remote",
			baseURL:       "https://paper.example.com/download#private",
			signingSecret: "signing-secret",
			receiptSecret: "receipt-secret",
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			setBaseConfigEnv(t, "release")
			t.Setenv("EXAM_PAPER_STORAGE_MODE", tt.mode)
			t.Setenv("EXAM_PAPER_STORAGE_BASE_URL", tt.baseURL)
			t.Setenv("EXAM_PAPER_STORAGE_SIGNING_SECRET", tt.signingSecret)
			t.Setenv("EXAM_PAPER_STORAGE_RECEIPT_SECRET", tt.receiptSecret)

			require.Panics(t, func() { Load() })
		})
	}
}

func TestLoadReleaseRejectsSharedExamPaperStorageSecret(t *testing.T) {
	setBaseConfigEnv(t, "release")
	t.Setenv("EXAM_PAPER_STORAGE_MODE", "remote")
	t.Setenv("EXAM_PAPER_STORAGE_BASE_URL", "https://139.196.148.174")
	t.Setenv("EXAM_PAPER_STORAGE_SIGNING_SECRET", "  shared-storage-secret  ")
	t.Setenv("EXAM_PAPER_STORAGE_RECEIPT_SECRET", "shared-storage-secret")

	require.PanicsWithError(
		t,
		"EXAM_PAPER_STORAGE_SIGNING_SECRET 与 EXAM_PAPER_STORAGE_RECEIPT_SECRET 不能相同",
		func() { Load() },
	)
}

func TestLoadReleaseAcceptsDistinctExamPaperStorageSecrets(t *testing.T) {
	setBaseConfigEnv(t, "release")
	t.Setenv("EXAM_PAPER_STORAGE_MODE", "remote")
	t.Setenv("EXAM_PAPER_STORAGE_BASE_URL", "https://139.196.148.174")
	t.Setenv("EXAM_PAPER_STORAGE_SIGNING_SECRET", "signing-secret-0123456789abcdef")
	t.Setenv("EXAM_PAPER_STORAGE_RECEIPT_SECRET", "receipt-secret-fedcba9876543210")

	cfg := Load()
	require.Equal(t, "signing-secret-0123456789abcdef", cfg.ExamPaperStorageSigningSecret)
	require.Equal(t, "receipt-secret-fedcba9876543210", cfg.ExamPaperStorageReceiptSecret)
}

func setBaseConfigEnv(t *testing.T, ginMode string) {
	t.Setenv("INTEGRATIONS_ENABLED", "false")
	t.Setenv("INTEGRATION_PROPOSALS_ENABLED", "false")
	t.Setenv("INTEGRATION_OWNER_PUBLISH_ENABLED", "false")
	t.Helper()
	t.Setenv("GIN_MODE", ginMode)
	t.Setenv("JWT_SECRET", "realistic-release-secret-0123456789")
	t.Setenv("SECURITY_EVENT_HMAC_SECRET", "security-release-secret-0123456789")
	t.Setenv("TRUSTED_PROXY_CIDRS", "127.0.0.1/32")
	t.Setenv("SECURITY_BLOCK_ENABLED", "false")
	t.Setenv("SECURITY_SOURCE_ATTRIBUTION_VALID_FROM", "2026-01-01T00:00:00Z")
	t.Setenv("SUPER_ADMIN_ID", "admin")
	t.Setenv("SUPER_ADMIN_PASSWORD", "realistic-admin-password")
	t.Setenv("EDU_SERVICE_TOKEN", "test-service-token")
	t.Setenv("UPLOAD_DIR", "/opt/shenliyuan/uploads")
	t.Setenv("EXAM_PAPER_DIR", "/opt/shenliyuan/private/exam-papers")
	t.Setenv("COMPETITION_AWARD_EVIDENCE_DIR", "/opt/shenliyuan/private/competition-award-evidence")
	t.Setenv("IMAGE_VARIANT_WORKER_ENABLED", "false")
	t.Setenv("UPLOAD_USE_ACCEL_REDIRECT", "false")
	t.Setenv("SCHOOL_AUTHORITY_RETIRED", "true")
	t.Setenv("SCHOOL_DEVICE_CAPABILITY_CUT", "true")
	t.Setenv("SCHOOL_ACADEMIC_ROUTES_RETIRED", "true")
	t.Setenv("ANDROID_SIGNING_CERT_SHA256", "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
	t.Setenv("EXAM_PAPER_STORAGE_MODE", "")
	t.Setenv("EXAM_PAPER_STORAGE_BASE_URL", "")
	t.Setenv("EXAM_PAPER_STORAGE_PUBLIC_URL", "")
	t.Setenv("EXAM_PAPER_STORAGE_INTERNAL_URL", "")
	t.Setenv("EXAM_PAPER_STORAGE_SIGNING_SECRET", "")
	t.Setenv("EXAM_PAPER_STORAGE_RECEIPT_SECRET", "")
	t.Setenv("AI_ENABLED", "false")
	t.Setenv("AI_COMMUNITY_READ_ENABLED", "")
	t.Setenv("AI_PROVIDER", "openai-compatible")
	t.Setenv("AI_API_KEY", "")
	t.Setenv("AI_BASE_URL", "https://api.openai.com/v1")
	t.Setenv("AI_CHAT_MODEL", "")
	t.Setenv("DEEPSEEK_API_KEY", "")
	t.Setenv("DEEPSEEK_BASE_URL", "")
	t.Setenv("DEEPSEEK_CHAT_MODEL", "")
	t.Setenv("AI_POLICY_RAG_ENABLED", "false")
	t.Setenv("AI_LANGCHAIN_RAG_ENABLED", "false")
	t.Setenv("AI_LANGCHAIN_RAG_ROLLOUT_PERCENT", "")
	t.Setenv("AI_LEGACY_RAG_ENABLED", "")
	t.Setenv("RAG_SERVICE_TOKEN", "")
}

func TestDeviceAgentIndependentGateway(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "false")
	t.Setenv("AI_AGENT_ENABLED", "false")
	t.Setenv("AI_AGENT_DEVICE_ENABLED", "true")
	t.Setenv("AI_API_KEY", "device-test")
	t.Setenv("AI_BASE_URL", "https://gateway.example.test/v1")
	t.Setenv("AI_CHAT_MODEL", "gpt-6.2-sol")
	cfg := Load()
	require.False(t, cfg.AIEnabled)
	require.False(t, cfg.AIAgentEnabled)
	require.True(t, cfg.AIAgentDeviceEnabled)
	require.Equal(t, "https://gateway.example.test/v1", cfg.AIBaseURL)
	require.Equal(t, "device-test", cfg.AIAPIKey)
	require.Equal(t, "gpt-6.2-sol", cfg.AIChatModel)
}

func TestLoadAIConfigDefaultsDisabled(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	cfg := Load()
	require.False(t, cfg.AIEnabled)
	require.False(t, cfg.AICommunityReadEnabled)
	require.Empty(t, cfg.AIAPIKey)
	require.Equal(t, "gpt-5.4", cfg.AIChatModel)
	require.Equal(t, "openai-compatible", cfg.AIProvider)
	require.False(t, cfg.AILangChainRAGEnabled)
}

func TestLoadCommunityReadRequiresExplicitOptIn(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_COMMUNITY_READ_ENABLED", "true")
	require.True(t, Load().AICommunityReadEnabled)
}

func TestLoadAgentDefaultsDisabledWhenLegacyAIIsEnabled(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "true")
	t.Setenv("AI_API_KEY", "server-only-key")

	cfg := Load()

	require.True(t, cfg.AIEnabled)
	require.False(t, cfg.AIAgentEnabled)
	require.Equal(t, 0, cfg.AIAgentRolloutPercent)
}

func TestLoadAIGenericConfigOverridesLegacyProviderVariables(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "true")
	t.Setenv("AI_API_KEY", "generic-key")
	t.Setenv("AI_BASE_URL", "https://gateway.example.test/v1")
	t.Setenv("AI_CHAT_MODEL", "gpt-5.4")
	t.Setenv("DEEPSEEK_API_KEY", "legacy-key")
	t.Setenv("DEEPSEEK_BASE_URL", "https://legacy.example.test")
	t.Setenv("DEEPSEEK_CHAT_MODEL", "legacy-model")

	cfg := Load()
	require.Equal(t, "openai-compatible", cfg.AIProvider)
	require.Equal(t, "generic-key", cfg.AIAPIKey)
	require.Equal(t, "https://gateway.example.test/v1", cfg.AIBaseURL)
	require.Equal(t, "gpt-5.4", cfg.AIChatModel)
}

func TestLoadAIAllowsApprovedChatModels(t *testing.T) {
	for _, model := range []string{"gpt-5.4", "gpt-5.4-mini", "gpt-5.6-luna", "gpt-5.6-terra", "gpt-6-luna", "gpt-6.1-sol", "gpt-6.2-sol"} {
		setBaseConfigEnv(t, "debug")
		t.Setenv("AI_ENABLED", "true")
		t.Setenv("AI_API_KEY", "server-only-key")
		t.Setenv("AI_CHAT_MODEL", model)
		require.Equal(t, model, Load().AIChatModel)
	}
}

func TestLoadAIRejectsUnapprovedChatModel(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "true")
	t.Setenv("AI_API_KEY", "server-only-key")
	t.Setenv("AI_CHAT_MODEL", "deepseek-chat")
	require.Panics(t, func() { Load() })
}

func TestLoadAIFallbackChatModel(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	for _, model := range []string{"", "gpt-5.6-luna", "gpt-5.6-terra"} {
		t.Setenv("AI_FALLBACK_CHAT_MODEL", " "+model+" ")
		require.Equal(t, model, Load().AIFallbackChatModel)
	}
	t.Setenv("AI_FALLBACK_CHAT_MODEL", "unreviewed-model")
	require.Panics(t, func() { Load() })
}

func TestLoadAIReasoningEffort(t *testing.T) {
	for _, effort := range []string{"", "none", "low", "medium", "high", "xhigh", "max"} {
		t.Run(effort, func(t *testing.T) {
			setBaseConfigEnv(t, "debug")
			t.Setenv("AI_REASONING_EFFORT", effort)
			require.Equal(t, effort, Load().AIReasoningEffort)
		})
	}
	t.Run("normalize", func(t *testing.T) {
		setBaseConfigEnv(t, "debug")
		t.Setenv("AI_REASONING_EFFORT", " MEDIUM ")
		require.Equal(t, "medium", Load().AIReasoningEffort)
	})
	t.Run("reject_invalid", func(t *testing.T) {
		setBaseConfigEnv(t, "debug")
		t.Setenv("AI_REASONING_EFFORT", "ultra")
		require.Panics(t, func() { Load() })
	})
}

func TestLoadIgnoresRetiredAIUserAccessVariables(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "true")
	t.Setenv("AI_INTERNAL_TEST_ONLY", "true")
	t.Setenv("AI_TEST_USER_IDS", "")
	t.Setenv("AI_API_KEY", "server-only-key")

	cfg := Load()

	require.True(t, cfg.AIEnabled)
}

func TestLoadAIUnlimitedStudentIDsDefaultsToEmptyAndNormalizesConfiguredValues(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_UNLIMITED_STUDENT_IDS", "")
	require.Empty(t, Load().AIUnlimitedStudentIDs)

	t.Setenv("AI_UNLIMITED_STUDENT_IDS", " student-a,student-b,student-a ")
	require.Equal(t, []string{"student-a", "student-b"}, Load().AIUnlimitedStudentIDs)
}

func TestLoadLangChainRAGDoesNotRequireGoProviderKey(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "true")
	t.Setenv("AI_POLICY_RAG_ENABLED", "true")
	t.Setenv("AI_LANGCHAIN_RAG_ENABLED", "true")
	t.Setenv("AI_LEGACY_RAG_ENABLED", "false")
	t.Setenv("RAG_SERVICE_URL", "http://127.0.0.1:18001")
	t.Setenv("RAG_SERVICE_TOKEN", "internal-rag-token")
	cfg := Load()
	require.True(t, cfg.AILangChainRAGEnabled)
	require.Equal(t, 100, cfg.AILangChainRAGRolloutPercent)
	require.False(t, cfg.AILegacyRAGEnabled)
	require.Empty(t, cfg.AIAPIKey)
}

func TestLoadLangChainRAGDefaultsToLegacyRollbackPath(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "true")
	t.Setenv("AI_POLICY_RAG_ENABLED", "true")
	t.Setenv("AI_LANGCHAIN_RAG_ENABLED", "true")
	t.Setenv("AI_API_KEY", "legacy-rollback-key")
	t.Setenv("RAG_SERVICE_URL", "http://127.0.0.1:18001")
	t.Setenv("RAG_SERVICE_TOKEN", "internal-rag-token")

	cfg := Load()

	require.True(t, cfg.AILegacyRAGEnabled)
}

func TestLoadPublicLangChainCanaryRequiresLegacyRollbackPath(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "true")
	t.Setenv("AI_POLICY_RAG_ENABLED", "true")
	t.Setenv("AI_LANGCHAIN_RAG_ENABLED", "true")
	t.Setenv("AI_LANGCHAIN_RAG_ROLLOUT_PERCENT", "5")
	t.Setenv("AI_LEGACY_RAG_ENABLED", "false")
	t.Setenv("RAG_SERVICE_URL", "http://127.0.0.1:18001")
	t.Setenv("RAG_SERVICE_TOKEN", "internal-rag-token")
	require.Panics(t, func() { Load() })

	t.Setenv("AI_LEGACY_RAG_ENABLED", "true")
	t.Setenv("AI_API_KEY", "legacy-rollback-key")
	cfg := Load()
	require.Equal(t, 5, cfg.AILangChainRAGRolloutPercent)
	require.True(t, cfg.AILegacyRAGEnabled)
}

func TestLoadRejectsCanaryPercentageWhenLangChainIsDisabled(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "true")
	t.Setenv("AI_API_KEY", "legacy-key")
	t.Setenv("AI_POLICY_RAG_ENABLED", "true")
	t.Setenv("AI_LANGCHAIN_RAG_ROLLOUT_PERCENT", "5")
	t.Setenv("RAG_SERVICE_TOKEN", "internal-rag-token")
	require.Panics(t, func() { Load() })
}

func TestLoadLangChainRAGRequiresPolicyCapability(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "true")
	t.Setenv("AI_LANGCHAIN_RAG_ENABLED", "true")
	require.Panics(t, func() { Load() })
}

func TestLoadAIConfigRequiresServerKey(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "true")
	require.Panics(t, func() { Load() })

	t.Setenv("AI_API_KEY", "server-only-key")
	cfg := Load()
	require.Equal(t, "server-only-key", cfg.AIAPIKey)
}

func TestLoadPolicyRAGRequiresInternalServiceToken(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_ENABLED", "true")
	t.Setenv("AI_API_KEY", "server-only-key")
	t.Setenv("AI_POLICY_RAG_ENABLED", "true")
	t.Setenv("RAG_SERVICE_URL", "http://127.0.0.1:18001")
	t.Setenv("RAG_SERVICE_TOKEN", "")
	require.Panics(t, func() { Load() })
	t.Setenv("RAG_SERVICE_TOKEN", "internal-rag-token")
	cfg := Load()
	require.True(t, cfg.AIPolicyRAGEnabled)
	require.Equal(t, "internal-rag-token", cfg.RAGServiceToken)
}

func TestLoadAIRejectsUnsafeLimits(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_MAX_MESSAGE_CHARS", "0")
	require.Panics(t, func() { Load() })
	t.Setenv("AI_MAX_MESSAGE_CHARS", "501")
	require.Panics(t, func() { Load() })
}

func TestLoadAIMessageLimitDefaultsTo500AndAllowsConfiguredRange(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_MAX_MESSAGE_CHARS", "")
	require.Equal(t, 500, Load().AIMaxMessageChars)

	t.Setenv("AI_MAX_MESSAGE_CHARS", "1")
	require.Equal(t, 1, Load().AIMaxMessageChars)
	t.Setenv("AI_MAX_MESSAGE_CHARS", "500")
	require.Equal(t, 500, Load().AIMaxMessageChars)
}

func TestLoadAILegacyOutputLimitDefaultsTo4096AndAllowsConfiguredRange(t *testing.T) {
	setBaseConfigEnv(t, "debug")
	t.Setenv("AI_LEGACY_MAX_OUTPUT_TOKENS", "")
	require.Equal(t, 4096, Load().AILegacyMaxOutputTokens)

	t.Setenv("AI_LEGACY_MAX_OUTPUT_TOKENS", "2048")
	require.Equal(t, 2048, Load().AILegacyMaxOutputTokens)
}

func assertLoadPanics(t *testing.T) {
	t.Helper()
	defer func() {
		if recover() == nil {
			t.Fatal("Load() 应该拒绝不安全的生产配置")
		}
	}()
	_ = Load()
}
