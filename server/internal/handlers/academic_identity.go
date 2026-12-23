package handlers

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"time"

	"shenliyuan/internal/models"
	"shenliyuan/internal/utils"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

const (
	academicChallengeTTL        = 90 * time.Second
	academicChallengeRateWindow = 10 * time.Minute
	academicChallengeUserLimit  = 5
	academicChallengeIPLimit    = 20
)

var (
	// ErrAcademicProviderUnavailable 表示真实学校协议尚未接入或学校当前不可用。
	ErrAcademicProviderUnavailable = errors.New("教务 Provider 暂不可用")
	// ErrAcademicCredentialRejected 只表示学校明确返回密码错误，不能由模糊登录失败推导。
	ErrAcademicCredentialRejected = errors.New("教务密码被学校拒绝")
	// ErrAcademicChallengeRejected 表示学校拒绝验证码或挑战上下文。
	ErrAcademicChallengeRejected = errors.New("教务挑战未通过")
	// ErrAcademicAuthRejectedAmbiguous 表示学校没有提供足以区分密码和验证码的错误语义。
	ErrAcademicAuthRejectedAmbiguous = errors.New("教务认证结果无法确定")
	// ErrAcademicAccountRejected 与 ErrAcademicAccountRestricted 保留账号状态领域区别。
	ErrAcademicAccountRejected   = errors.New("教务账号不存在")
	ErrAcademicAccountRestricted = errors.New("教务账号受限")
	ErrAcademicRateLimited       = errors.New("教务请求过于频繁")
	// ErrAcademicIdentityMismatch 表示学校返回的身份与请求身份不一致。
	ErrAcademicIdentityMismatch = errors.New("学校返回的学生身份与请求不一致")
	// ErrAcademicIdentityUnverified 表示旧 Provider 没有返回独立学校学号字段。
	ErrAcademicIdentityUnverified = errors.New("学校没有返回可独立核验的学生身份")
)

// ClassifyAcademicIdentityFailure 只将学校协议中已确认的精确 code/message 映射为明确类别，
// 其余认证失败一律保留 ambiguous，避免把“账号、密码或验证码错误”误判成密码失效。
func ClassifyAcademicIdentityFailure(statusCode int, code, message string) error {
	code = strings.ToUpper(strings.TrimSpace(code))
	message = strings.TrimSpace(message)
	switch code {
	case "REMOTE_SYSTEM_UNAVAILABLE":
		return ErrAcademicProviderUnavailable
	case "EDU_IDENTITY_UNVERIFIED", "ACADEMIC_IDENTITY_UNVERIFIED":
		return ErrAcademicIdentityUnverified
	case "EDU_IDENTITY_MISMATCH", "ACADEMIC_IDENTITY_MISMATCH":
		return ErrAcademicIdentityMismatch
	case "CAPTCHA_INVALID", "INVALID_CAPTCHA", "CAPTCHA_ERROR", "VERIFICATION_CODE_INVALID", "VERIFICATION_CODE_ERROR":
		return ErrAcademicChallengeRejected
	case "PASSWORD_INVALID", "INVALID_PASSWORD", "PASSWORD_INCORRECT", "PASSWORD_ERROR":
		return ErrAcademicCredentialRejected
	case "ACCOUNT_NOT_FOUND", "ACCOUNT_UNKNOWN", "USER_NOT_FOUND":
		return ErrAcademicAccountRejected
	case "ACCOUNT_LOCKED", "ACCOUNT_DISABLED", "ACCOUNT_RESTRICTED", "NOT_ENROLLED":
		return ErrAcademicAccountRestricted
	case "RATE_LIMITED", "TOO_MANY_REQUESTS":
		return ErrAcademicRateLimited
	}
	switch message {
	case "验证码错误", "验证码不正确", "图形验证码错误":
		return ErrAcademicChallengeRejected
	case "密码错误", "密码不正确", "密码无效":
		return ErrAcademicCredentialRejected
	case "账号不存在", "用户不存在", "账号未注册":
		return ErrAcademicAccountRejected
	case "账号已冻结", "账号已锁定", "账号未开通":
		return ErrAcademicAccountRestricted
	}
	if statusCode == http.StatusTooManyRequests {
		return ErrAcademicRateLimited
	}
	if statusCode >= 500 || statusCode == 0 {
		return ErrAcademicProviderUnavailable
	}
	return ErrAcademicAuthRejectedAmbiguous
}

// classifyAcademicIdentityFailure 保留 handler 包内测试与旧调用方的简短函数名。
func classifyAcademicIdentityFailure(statusCode int, code, message string) error {
	return ClassifyAcademicIdentityFailure(statusCode, code, message)
}

// AcademicIdentityProvider 是 provider-specific 学校协议的最小服务端边界。
// Provider 可以持有一次请求内的临时状态，但不得把密码或学校 Session 写入本服务数据库。
type AcademicIdentityProvider interface {
	ProviderID() models.AcademicProviderID
	VerifySchoolSession(context.Context, string, academicSessionProof) (AcademicVerifiedProfile, error)
}

// AcademicVerifiedProfile 必须由学校响应解析得到，不能由客户端请求直接填充。
type AcademicVerifiedProfile struct {
	ProviderID string
	StudentID  string
	Name       string
}

// AcademicIdentityHandler 提供 provider-aware 学生身份核验和绑定接口。
type AcademicIdentityHandler struct {
	db        *gorm.DB
	ipHashKey []byte
	providers map[string]AcademicIdentityProvider
	mu        sync.RWMutex
	now       func() time.Time
}

// NewAcademicIdentityHandler 使用 ACADEMIC_CHALLENGE_KEY 派生会话核验限流的 IP 摘要密钥。
func NewAcademicIdentityHandler(db *gorm.DB, rawKey string) (*AcademicIdentityHandler, error) {
	key, err := academicChallengeKey(rawKey)
	if err != nil {
		return nil, err
	}
	return &AcademicIdentityHandler{
		db: db,
		ipHashKey: func() []byte {
			mac := hmac.New(sha256.New, key)
			mac.Write([]byte("academic-challenge-ip-key:v1"))
			return mac.Sum(nil)
		}(),
		providers: map[string]AcademicIdentityProvider{
			models.AcademicProviderUndergraduate: undergraduateAcademicIdentityProvider{},
		},
		now: time.Now,
	}, nil
}

func academicChallengeKey(raw string) ([]byte, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		key := make([]byte, 32)
		if _, err := rand.Read(key); err != nil {
			return nil, fmt.Errorf("生成临时教务 challenge 密钥失败: %w", err)
		}
		return key, nil
	}
	if decoded, err := hex.DecodeString(raw); err == nil && len(decoded) == 32 {
		return decoded, nil
	}
	if decoded, err := base64.RawURLEncoding.DecodeString(raw); err == nil && len(decoded) == 32 {
		return decoded, nil
	}
	// 兼容部署系统以普通环境变量传入随机密钥；沿用原来的固定长度密钥派生方式。
	digest := sha256.Sum256([]byte(raw))
	return digest[:], nil
}

// SetProvider 仅用于注册真实 provider 或隔离测试 fixture；同一 Provider 不应持有跨用户会话。
func (h *AcademicIdentityHandler) SetProvider(provider AcademicIdentityProvider) error {
	if h == nil || provider == nil {
		return errors.New("academic provider 不能为空")
	}
	id := strings.TrimSpace(string(provider.ProviderID()))
	if id != models.AcademicProviderUndergraduate && id != models.AcademicProviderGraduate {
		return errors.New("不支持的 academic provider")
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	h.providers[id] = provider
	return nil
}

func (h *AcademicIdentityHandler) provider(id string) (AcademicIdentityProvider, bool) {
	h.mu.RLock()
	defer h.mu.RUnlock()
	provider, ok := h.providers[id]
	return provider, ok
}

func (h *AcademicIdentityHandler) writeVerifiedBinding(c *gin.Context, userID uint, providerID, studentID string) {
	var binding models.AcademicIdentityBinding
	if err := h.db.Where("user_id = ? AND provider_id = ? AND student_id = ?", userID, providerID, studentID).First(&binding).Error; err != nil {
		c.JSON(http.StatusConflict, gin.H{"code": "ACADEMIC_BINDING_CHANGED", "error": "教务认证状态已变化，请刷新后重试"})
		return
	}
	c.JSON(http.StatusOK, academicBindingPayload(binding))
}

func writeAcademicVerificationError(c *gin.Context, err error) {
	var graduateStageErr *graduateProviderStageError
	if errors.As(err, &graduateStageErr) {
		// 只记录固定协议阶段和 HTTP 状态，禁止把学校 URL、响应体、Cookie、密码或验证码写入日志。
		slog.Warn("研究生教务 Provider 不可用", "stage", graduateStageErr.Stage, "status", graduateStageErr.Status)
	}
	switch {
	case errors.Is(err, ErrAcademicProviderUnavailable):
		c.JSON(http.StatusServiceUnavailable, gin.H{"code": "ACADEMIC_PROVIDER_UNAVAILABLE", "error": "教务 Provider 暂不可用"})
	case errors.Is(err, ErrAcademicChallengeRejected):
		c.JSON(http.StatusUnauthorized, gin.H{"code": "ACADEMIC_CHALLENGE_REJECTED", "error": "教务验证码或挑战无效"})
	case errors.Is(err, ErrAcademicCredentialRejected):
		c.JSON(http.StatusUnauthorized, gin.H{"code": "ACADEMIC_CREDENTIAL_REJECTED", "error": "教务密码需要更新"})
	case errors.Is(err, ErrAcademicAccountRejected):
		c.JSON(http.StatusUnauthorized, gin.H{"code": "ACADEMIC_ACCOUNT_REJECTED", "error": "教务账号无法识别"})
	case errors.Is(err, ErrAcademicAccountRestricted):
		c.JSON(http.StatusForbidden, gin.H{"code": "ACADEMIC_ACCOUNT_RESTRICTED", "error": "教务账号当前受限"})
	case errors.Is(err, ErrAcademicAuthRejectedAmbiguous):
		c.JSON(http.StatusUnauthorized, gin.H{"code": "ACADEMIC_AUTH_REJECTED_AMBIGUOUS", "error": "教务认证未通过，无法确定失败原因"})
	case errors.Is(err, ErrAcademicRateLimited):
		c.JSON(http.StatusTooManyRequests, gin.H{"code": "ACADEMIC_RATE_LIMITED", "error": "教务请求过于频繁，请稍后再试"})
	case errors.Is(err, ErrAcademicIdentityMismatch):
		c.JSON(http.StatusUnauthorized, gin.H{"code": "ACADEMIC_IDENTITY_MISMATCH", "error": "学校返回的学生身份与请求不一致"})
	case errors.Is(err, ErrAcademicIdentityUnverified):
		c.JSON(http.StatusUnprocessableEntity, gin.H{"code": "ACADEMIC_IDENTITY_UNVERIFIED", "error": "学校未返回可独立核验的学生学号"})
	default:
		c.JSON(http.StatusBadGateway, gin.H{"code": "ACADEMIC_VERIFY_FAILED", "error": "教务身份验证失败"})
	}
}

// List 只返回身份表事实；旧认证由启动迁移回填，不在读取时重新生成。
func (h *AcademicIdentityHandler) List(c *gin.Context) {
	userID := c.GetUint("user_id")
	if userID == 0 {
		c.JSON(http.StatusUnauthorized, gin.H{"code": "authentication_required", "error": "未登录"})
		return
	}
	var bindings []models.AcademicIdentityBinding
	if err := h.db.Where("user_id = ?", userID).Order("provider_id ASC, student_id ASC").Find(&bindings).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": "ACADEMIC_IDENTITY_READ_FAILED", "error": "读取教务认证失败"})
		return
	}
	response := make([]gin.H, 0, len(bindings)+1)
	for _, binding := range bindings {
		response = append(response, academicBindingPayload(binding))
	}
	c.JSON(http.StatusOK, gin.H{"identities": response})
}

func academicBindingPayload(binding models.AcademicIdentityBinding) gin.H {
	payload := gin.H{
		"provider_id":          binding.ProviderID,
		"student_id":           binding.StudentID,
		"verified":             models.IsTrustedAcademicVerificationMethod(binding.VerificationMethod),
		"assurance_level":      models.AcademicAssuranceLevel(binding.VerificationMethod),
		"verification_method":  binding.VerificationMethod,
		"verification_version": binding.VerificationVersion,
		"binding_version":      binding.BindingVersion,
		"changed_at":           binding.ChangedAt,
	}
	if payload["verified"] == true {
		payload["verified_at"] = binding.VerifiedAt.UTC().Format(time.RFC3339)
	}
	return payload
}

func validAcademicProvider(id string) bool {
	return id == models.AcademicProviderUndergraduate || id == models.AcademicProviderGraduate
}

func hashString(value string) string {
	digest := sha256.Sum256([]byte(value))
	return hex.EncodeToString(digest[:])
}

func (h *AcademicIdentityHandler) hashRequestIP(ip string) string {
	mac := hmac.New(sha256.New, h.ipHashKey)
	mac.Write([]byte("academic-challenge-ip:" + strings.TrimSpace(ip)))
	return hex.EncodeToString(mac.Sum(nil))
}

func academicChallengeRateLimited(db *gorm.DB, userID uint, ipHash string, now time.Time) (bool, error) {
	cutoff := now.Add(-academicChallengeRateWindow)
	var userCount, ipCount int64
	if err := db.Model(&models.AcademicIdentityChallenge{}).Where("user_id = ? AND created_at >= ?", userID, cutoff).Count(&userCount).Error; err != nil {
		return false, err
	}
	if userCount >= academicChallengeUserLimit {
		return true, nil
	}
	if err := db.Model(&models.AcademicIdentityChallenge{}).Where("request_ip_hash = ? AND created_at >= ?", ipHash, cutoff).Count(&ipCount).Error; err != nil {
		return false, err
	}
	return ipCount >= academicChallengeIPLimit, nil
}

var (
	errAcademicBindingChanged       = errors.New("原学生身份版本已变化")
	errAcademicLegalConsentRequired = errors.New("基础协议未确认或授权已撤销")
	errAcademicIdentityAlreadyBound = errors.New("academic identity already bound")
	errAcademicIdentityImmutable    = errors.New("academic identity immutable")
)

// persistAcademicIdentityBinding 在既有教务绑定事务内复用，避免旧本科接口只更新 User 而遗漏新身份表。
// 旧版测试库或尚未执行迁移时保留旧 API 行为；正式启动入口会通过 AutoMigrate 创建该表。
func persistAcademicIdentityBinding(db *gorm.DB, userID uint, providerID, studentID string, verifiedAt time.Time, method, version string) error {
	if db == nil || !db.Migrator().HasTable(&models.AcademicIdentityBinding{}) {
		return nil
	}
	return db.Transaction(func(tx *gorm.DB) error {
		var integrationOwner models.User
		if err := tx.Clauses(clause.Locking{Strength: "NO KEY UPDATE"}).Where("account_status <> ?", "cancelled").Select("id").First(&integrationOwner, userID).Error; err != nil {
			return err
		}

		var conflict models.AcademicIdentityBinding
		err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("provider_id = ? AND student_id = ?", providerID, studentID).First(&conflict).Error
		if err == nil && conflict.UserID != userID {
			if conflict.VerificationMethod == models.AcademicVerificationMethodLocalDeclaration {
				// 旧版本曾把设备声明落入全局唯一表；可信绑定到来时先清掉该低保证记录，
				// 不能让未验证声明永久阻断真实用户。
				if err := tx.Delete(&conflict).Error; err != nil {
					return err
				}
			} else {
				return errAcademicIdentityAlreadyBound
			}
		}
		if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
			return err
		}
		var current models.AcademicIdentityBinding
		err = tx.Where("user_id = ? AND provider_id = ?", userID, providerID).First(&current).Error
		if err == nil {
			if current.StudentID != studentID {
				return errAcademicIdentityImmutable
			}
			return tx.Model(&current).Updates(map[string]interface{}{
				"verified_at": verifiedAt, "verification_method": method, "verification_version": version,
			}).Error
		}
		if !errors.Is(err, gorm.ErrRecordNotFound) {
			return err
		}
		binding := models.AcademicIdentityBinding{
			UserID: userID, ProviderID: providerID, StudentID: studentID,
			VerifiedAt: verifiedAt, VerificationMethod: method, VerificationVersion: version,
		}
		if err := tx.Create(&binding).Error; err != nil {
			if utils.IsPostgresUniqueViolation(err) || strings.Contains(strings.ToLower(err.Error()), "unique") {
				return errAcademicIdentityAlreadyBound
			}
			return err
		}
		// 旧用户字段只承担本科兼容职责，研究生身份不写入旧 student_id，避免误走本科路由。
		if providerID == models.AcademicProviderUndergraduate {
			if err := tx.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
				"academic_provider_id":         providerID,
				"student_verification_method":  method,
				"student_verification_version": version,
			}).Error; err != nil {
				return err
			}
		}
		return nil
	})
}
