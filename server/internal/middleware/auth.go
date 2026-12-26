package middleware

import (
	"errors"
	"log"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/golang-jwt/jwt/v5"
	"gorm.io/gorm"
	"shenliyuan/internal/models"
)

const (
	LegalConsentEnforcementOff  = "off"
	LegalConsentEnforcementSoft = "soft"
	LegalConsentEnforcementHard = "hard"
)

var legalConsentEnforcement = LegalConsentEnforcementSoft

var jwtValidMethods = jwt.WithValidMethods([]string{jwt.SigningMethodHS256.Alg()})

// SetLegalConsentEnforcement 配置授权门禁模式；release 配置会强制使用 hard。
func SetLegalConsentEnforcement(mode string) {
	switch mode {
	case LegalConsentEnforcementOff, LegalConsentEnforcementSoft, LegalConsentEnforcementHard:
		legalConsentEnforcement = mode
	default:
		legalConsentEnforcement = LegalConsentEnforcementSoft
	}
}

// Claims JWT声明
type Claims struct {
	UserID       uint   `json:"user_id"`
	Role         string `json:"role"`
	TokenVersion int    `json:"token_version"`
	SessionID    string `json:"session_id,omitempty"`
	jwt.RegisteredClaims
}

// 路由鉴权先于幂等检查。授权结论仅在这次请求内共享，重放前重新核验。
type requestAuth struct {
	claims  *Claims
	status  int
	code    string
	message string
}

func denied(status int, code, message string) requestAuth {
	return requestAuth{status: status, code: code, message: message}
}

func authenticate(c *gin.Context, db *gorm.DB, secret string) requestAuth {
	return authenticateWithConsent(c, db, secret, legalConsentEnforcement)
}

func authenticateWithConsent(c *gin.Context, db *gorm.DB, secret, mode string) requestAuth {
	raw := tokenFromRequest(c)
	if raw == "" {
		return denied(http.StatusUnauthorized, "authentication_required", "未登录")
	}
	claims := &Claims{}
	token, err := jwt.ParseWithClaims(raw, claims, func(token *jwt.Token) (any, error) {
		if token.Method != jwt.SigningMethodHS256 {
			return nil, errors.New("unexpected JWT signing method")
		}
		return []byte(secret), nil
	}, jwtValidMethods)
	if err != nil || !token.Valid || claims.UserID == 0 {
		return denied(http.StatusUnauthorized, "invalid_token", "无效的令牌")
	}

	db = db.WithContext(c.Request.Context())
	now := time.Now()
	// 与账号状态一起读取会话族，只查鉴权所需字段，跳过公开资料的 AfterFind 关联查询。
	var state struct {
		models.User
		SessionActive bool
		AcceptedCount int64
	}
	columns := "id, token_version, role, account_status, banned_until, banned_permanently, legal_consent_revoked_at, edu_authorized"
	var args []any
	if claims.SessionID != "" {
		columns += `, EXISTS (SELECT 1 FROM refresh_tokens
			WHERE user_id = users.id AND token_family = ? AND revoked_at IS NULL AND expires_at > ?) AS session_active`
		args = append(args, claims.SessionID, now)
	}
	checkConsent := mode != LegalConsentEnforcementOff && !isLegalConsentExemptRequest(c)
	if checkConsent {
		// 用同一行的教务状态过滤签署记录，避免为两套文档分别构造子查询。
		consents := models.RequiredConsentCount(db, claims.UserID, true).
			Where("users.edu_authorized OR document <> ?", models.LegalDocumentEduDataConsent)
		columns += ", (?) AS accepted_count"
		args = append(args, consents)
	}
	query := db.Session(&gorm.Session{SkipHooks: true}).Model(&models.User{}).Select(columns, args...)
	if err := query.Where("id = ?", claims.UserID).Take(&state).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return denied(http.StatusUnauthorized, "authentication_required", "用户不存在")
		}
		return denied(http.StatusServiceUnavailable, "auth_service_unavailable", "认证服务暂时不可用")
	}
	if message := state.AccountBanMessage(now); message != "" {
		return denied(http.StatusForbidden, "account_banned", message)
	}
	if state.TokenVersion != claims.TokenVersion {
		return denied(http.StatusUnauthorized, "token_version_expired", "账号状态已更新，请重新登录")
	}
	if state.Role != models.Role(claims.Role) {
		return denied(http.StatusUnauthorized, "role_changed", "账号权限已更新，请重新登录")
	}
	if state.AccountStatus != "" && state.AccountStatus != "active" {
		return denied(http.StatusUnauthorized, "account_unavailable", "账号当前不可用")
	}
	if claims.SessionID != "" && !state.SessionActive {
		return denied(http.StatusUnauthorized, "session_revoked", "当前设备登录已退出")
	}
	if checkConsent {
		consent := state.User.ConsentState(state.AcceptedCount)
		if consent != models.LegalConsentStateActive {
			if mode == LegalConsentEnforcementHard {
				if consent == models.LegalConsentStateRequired {
					return denied(http.StatusForbidden, "legal_consent_required", "请先确认最新协议与隐私政策")
				}
				return denied(http.StatusForbidden, "legal_consent_withdrawn", "授权已撤销，当前功能不可用")
			}
			log.Printf("[LEGAL_CONSENT_SOFT] user_id=%d method=%s route=%s state=%s client_version=%q", claims.UserID, c.Request.Method, c.Request.URL.Path, consent, clientVersion(c))
		}
	}
	return requestAuth{claims: claims}
}

func AuthMiddleware(db *gorm.DB, jwtSecret string) gin.HandlerFunc {
	return withIdentity(db, jwtSecret, true, false)
}

// 新增个人数据功能即使在协议灰度期也必须取得有效确认。
func ConsentedAuth(db *gorm.DB, jwtSecret string) gin.HandlerFunc {
	return withIdentity(db, jwtSecret, true, true)
}

// OptionalAuthMiddleware 公开路由对无效、撤销或未通过协议门禁的身份按匿名处理。
func OptionalAuthMiddleware(db *gorm.DB, jwtSecret string) gin.HandlerFunc {
	return withIdentity(db, jwtSecret, false, false)
}

func withIdentity(db *gorm.DB, jwtSecret string, required, strict bool) gin.HandlerFunc {
	return func(c *gin.Context) {
		mode := legalConsentEnforcement
		if strict {
			mode = LegalConsentEnforcementHard
		}
		auth := authenticateWithConsent(c, db, jwtSecret, mode)
		if auth.claims != nil {
			c.Set("user_id", auth.claims.UserID)
			c.Set("role", auth.claims.Role)
			c.Set("session_id", auth.claims.SessionID)
		} else if required {
			writeAPIError(c, auth.status, auth.code, auth.message)
			c.Abort()
			return
		}
		c.Next()
	}
}

// isLegalConsentExemptRequest 使用精确的 Method + Path 白名单，受限账号仅可办理隐私权利和退出操作。
func isLegalConsentExemptRequest(c *gin.Context) bool {
	method, path := c.Request.Method, c.Request.URL.Path
	switch {
	case method == http.MethodGet && path == "/api/user/profile":
		return true
	case method == http.MethodGet && path == "/api/user/privacy/data":
		return true
	case method == http.MethodGet && path == "/api/user/privacy/export":
		return true
	case method == http.MethodGet && path == "/api/user/privacy/requests":
		return true
	case method == http.MethodPost && path == "/api/user/privacy/requests":
		return true
	case method == http.MethodPost && path == "/api/user/legal-consents":
		return true
	case method == http.MethodDelete && path == "/api/user/privacy/consents":
		return true
	case method == http.MethodDelete && path == "/api/user/account":
		return true
	case method == http.MethodDelete && path == "/api/user/edu-binding":
		return true
	case method == http.MethodPut && path == "/api/user/push-settings":
		return true
	case method == http.MethodPost && path == "/api/logout":
		return true
	default:
		return false
	}
}

func clientVersion(c *gin.Context) string {
	if version := strings.TrimSpace(c.GetHeader("X-App-Version")); version != "" {
		return version
	}
	return strings.TrimSpace(c.GetHeader("User-Agent"))
}

func tokenFromRequest(c *gin.Context) string {
	authHeader := c.GetHeader("Authorization")
	if authHeader != "" {
		token := strings.TrimSpace(strings.TrimPrefix(authHeader, "Bearer "))
		if token != "" {
			return token
		}
	}

	if cookieToken, err := c.Cookie("jwt"); err == nil {
		return strings.TrimSpace(cookieToken)
	}
	return ""
}

// AdminMiddleware 管理员权限中间件
func AdminMiddleware() gin.HandlerFunc {
	return func(c *gin.Context) {
		role, _ := c.Get("role")
		if role != "admin" && role != "super_admin" {
			writeAPIError(c, http.StatusForbidden, "admin_required", "需要管理员权限")
			c.Abort()
			return
		}
		c.Next()
	}
}

// SuperAdminMiddleware 超级管理员权限中间件
func SuperAdminMiddleware() gin.HandlerFunc {
	return func(c *gin.Context) {
		role, _ := c.Get("role")
		if role != "super_admin" {
			writeAPIError(c, http.StatusForbidden, "super_admin_required", "需要超级管理员权限")
			c.Abort()
			return
		}
		c.Next()
	}
}

func writeAPIError(c *gin.Context, status int, code, message string) {
	WriteAPIError(c, status, code, message, nil)
}

// GenerateToken 生成JWT令牌
func GenerateToken(userID uint, role string, tokenVersion int, jwtSecret string, sessionID ...string) (string, error) {
	// 访问令牌短期有效，长期会话由 Refresh Token 续期。
	ttl := 30 * time.Minute
	if raw := strings.TrimSpace(os.Getenv("ACCESS_TOKEN_TTL")); raw != "" {
		if parsed, err := time.ParseDuration(raw); err == nil && parsed > 0 {
			ttl = parsed
		}
	}
	claims := &Claims{
		UserID:       userID,
		Role:         role,
		TokenVersion: tokenVersion,
		RegisteredClaims: jwt.RegisteredClaims{
			ExpiresAt: jwt.NewNumericDate(time.Now().Add(ttl)),
			IssuedAt:  jwt.NewNumericDate(time.Now()),
		},
	}
	if len(sessionID) > 0 {
		claims.SessionID = strings.TrimSpace(sessionID[0])
	}

	token := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	return token.SignedString([]byte(jwtSecret))
}
