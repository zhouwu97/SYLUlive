package middleware

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime"
	"mime/multipart"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"shenliyuan/internal/models"
)

const (
	idempotencyMaxKeyLength    = 200
	idempotencyMaxBodySize     = 1 << 20
	idempotencyWaitTimeout     = 30 * time.Second
	idempotencyFinalizeTimeout = 3 * time.Second
	idempotencyInitialPoll     = 100 * time.Millisecond
	idempotencyMaxPoll         = time.Second
	// idempotencyMaxResponseSize 是成功响应体的缓存上限。中间件自己也要有界：
	// 没有上限时，一个返回大 JSON 的写接口能把内存和 bytea 一起撑起来。
	idempotencyMaxResponseSize = 256 << 10
	// 各登录账号分别限额，匿名请求共用未过期记录上限，避免持续生成唯一键把
	// 响应缓存表撑大。重复提交已有键仍允许走重放，不会误伤正常重试。
	idempotencyMaxActiveRecordsPerScope = 1000
)

// 幂等结论的三态由 handler 显式声明，中间件只在缺省时兜底：
//
//   - 已提交（[MarkIdempotentCommitted]）：无论状态码是多少都缓存响应，原键重放同一结果；
//   - 明确未提交（[MarkIdempotentSafeToRetry]）：释放记录，原键可以重新执行业务；
//   - 结果未知（两者都没标）：4xx 视为未提交可重试，5xx 保留 failed 占位拒绝原键重放。
//
// 缺省值刻意保守：5xx 可能是「库已经写完、随后的推送失败」，这时允许原键重放
// 就会在同一次用户操作里造出第二条业务记录。
const (
	idempotencyCtxSafeToRetry = "idempotency_safe_to_retry"
	idempotencyCtxCommitted   = "idempotency_committed"
)

// MarkIdempotentCommitted 声明本次写入已经提交，即使最终不是 2xx 也应当被原键重放。
// 只适用于「业务已落库、但收尾失败并返回错误码」的路径。
func MarkIdempotentCommitted(c *gin.Context) {
	if c != nil {
		c.Set(idempotencyCtxCommitted, true)
	}
}

// MarkIdempotentSafeToRetry 声明本次失败确定没有产生副作用，原键可以直接重试。
// 只有能证明「什么都没写」的失败路径才可以调用；拿不准就不要标。
func MarkIdempotentSafeToRetry(c *gin.Context) {
	if c != nil {
		c.Set(idempotencyCtxSafeToRetry, true)
	}
}

// idempotencyOutcome 是一次写请求的幂等结论。
type idempotencyOutcome int

const (
	// idempotencyOutcomeCompleted：结果已知，缓存响应供原键重放。
	idempotencyOutcomeCompleted idempotencyOutcome = iota
	// idempotencyOutcomeRetryable：确定没有副作用，释放记录让原键重试。
	idempotencyOutcomeRetryable
	// idempotencyOutcomeUnknown：无法证明是否已提交，保留占位拒绝原键重放。
	idempotencyOutcomeUnknown
)

// classifyIdempotentOutcome 把状态码与 handler 声明合成三态结论。
// handler 的显式声明优先于状态码：状态码只能表达「这次响应长什么样」，
// 说不出「业务事务到底生效没有」。
func classifyIdempotentOutcome(status int, committed, safeToRetry bool) idempotencyOutcome {
	if committed {
		return idempotencyOutcomeCompleted
	}
	if status >= 200 && status < 300 {
		return idempotencyOutcomeCompleted
	}
	if safeToRetry || status < 500 {
		return idempotencyOutcomeRetryable
	}
	return idempotencyOutcomeUnknown
}

// IdempotencyMiddleware 为显式携带 Idempotency-Key 的写请求提供服务端去重。
//
// 这里只处理 POST/PUT/PATCH/DELETE；GET/HEAD 不建立记录，也不会被这个中间件
// 自动重放。没有键的旧客户端继续走原有业务路径，由业务接口自己的约束兜底。
func IdempotencyMiddleware(db *gorm.DB) gin.HandlerFunc {
	return idempotencyMiddleware(db, idempotencyPolicy{storeBody: true})
}

// IdempotencyMiddlewareWithJWT 放在路由权限门禁之后。缺少资源复核时只保留状态，要求调用方回查。
func IdempotencyMiddlewareWithJWT(db *gorm.DB, secret string) gin.HandlerFunc {
	return idempotencyMiddleware(db, idempotencyPolicy{secret: secret})
}

// 上传请求在角色校验后使用与路由一致的 multipart 上限。
func IdempotencyForUpload(db *gorm.DB, secret string, limit int64) gin.HandlerFunc {
	return idempotencyMiddleware(db, idempotencyPolicy{secret: secret, bodyLimit: limit, storeBody: true})
}

// IdempotencyForReceipt 仅用于不含凭证、个人数据或按资源授权字段的操作回执。
func IdempotencyForReceipt(db *gorm.DB, secret string) gin.HandlerFunc {
	return idempotencyMiddleware(db, idempotencyPolicy{secret: secret, storeBody: true})
}

// IdempotencyForOptionalAuth 仅用于旧版反馈的固定确认消息，匿名请求共用总额。
func IdempotencyForOptionalAuth(db *gorm.DB, secret string) gin.HandlerFunc {
	return idempotencyMiddleware(db, idempotencyPolicy{secret: secret, allowAnonymous: true, storeBody: true})
}

// ReplayCheck 根据已提交的资源 ID 验证当前读权限，不能再次执行业务写入。
type ReplayCheck func(*gin.Context, uint) (bool, error)

func IdempotencyWithReplayCheck(db *gorm.DB, secret, field string, check ReplayCheck) gin.HandlerFunc {
	return idempotencyMiddleware(db, idempotencyPolicy{secret: secret, field: field, check: check, storeBody: check != nil})
}

type idempotencyPolicy struct {
	bodyLimit      int64
	secret         string
	field          string
	check          ReplayCheck
	storeBody      bool
	allowAnonymous bool
}

func idempotencyMiddleware(db *gorm.DB, policy idempotencyPolicy) gin.HandlerFunc {
	if policy.bodyLimit == 0 {
		policy.bodyLimit = idempotencyMaxBodySize
	}
	return func(c *gin.Context) {
		// 教务配置、集成草稿和表情投稿由业务事务持久化幂等结果。
		// 授权接口不能缓存凭证或确认 nonce；表情 multipart 使用独立上传上限。
		if models.IsCredentialEndpoint(c.Request.URL.Path) || strings.HasPrefix(c.Request.URL.Path, "/api/academic-account-configs/") ||
			c.Request.URL.Path == "/api/ai/schedule-import" ||
			c.Request.URL.Path == "/api/ai/exam-import" ||
			(c.Request.Method == http.MethodPut && strings.HasPrefix(c.Request.URL.Path, "/api/campus-cats/recognitions/")) ||
			(c.Request.Method == http.MethodPost && c.Request.URL.Path == "/api/emoji/submissions") ||
			(c.Request.Method == http.MethodPost && c.Request.URL.Path == "/api/themes/submissions") {
			c.Next()
			return
		}
		if db == nil || !isIdempotentWriteMethod(c.Request.Method) {
			c.Next()
			return
		}

		key := strings.TrimSpace(c.GetHeader("Idempotency-Key"))
		if key == "" {
			c.Next()
			return
		}
		if len(key) > idempotencyMaxKeyLength || strings.ContainsAny(key, "\r\n") {
			c.AbortWithStatusJSON(http.StatusBadRequest, gin.H{
				"code":    "invalid_idempotency_key",
				"message": "Idempotency-Key 无效",
			})
			return
		}
		if policy.secret != "" && !policy.allowAnonymous && (c.GetUint("user_id") == 0 || c.GetString("role") == "") {
			// 即使路由误把幂等放到认证之前，也不能自行解析令牌并跳过后面的权限门禁。
			writeAPIError(c, http.StatusUnauthorized, "invalid_token", "请先登录")
			c.Abort()
			return
		}
		scope := idempotencyPrincipal(c)

		// 评论的文字和已上传附件 ID 也使用 multipart；沿用大小上限，不能按格式一律拒绝。
		if c.Request.ContentLength > policy.bodyLimit {
			c.AbortWithStatusJSON(http.StatusRequestEntityTooLarge, gin.H{
				"code":    "idempotency_body_too_large",
				"message": "幂等请求体超过大小限制",
			})
			return
		}
		var body []byte
		var err error
		if c.Request.Body != nil {
			body, err = io.ReadAll(io.LimitReader(c.Request.Body, policy.bodyLimit+1))
		}
		if err != nil {
			c.AbortWithStatusJSON(http.StatusBadRequest, gin.H{
				"code":    "idempotency_body_unreadable",
				"message": "请求体无法读取",
			})
			return
		}
		if int64(len(body)) > policy.bodyLimit {
			c.AbortWithStatusJSON(http.StatusRequestEntityTooLarge, gin.H{
				"code":    "idempotency_body_too_large",
				"message": "幂等请求体超过大小限制",
			})
			return
		}
		c.Request.Body = io.NopCloser(bytes.NewReader(body))

		method := strings.ToUpper(c.Request.Method)
		path := c.Request.URL.RequestURI()
		// 主体由 scope 隔离。角色由当前路由和资源复核决定，不参与操作身份。
		identity := method + "\n" + path + "\n" + string(canonicalIdempotencyBody(c.GetHeader("Content-Type"), body))
		sum := sha256.Sum256([]byte(identity))
		// 自带版本且不超过旧表 64 字符，旧实例不会在路由鉴权前重放新版回执。
		requestHash := "v2." + base64.RawURLEncoding.EncodeToString(sum[:])
		expiresAt := time.Now().UTC().Add(24 * time.Hour)
		record := models.IdempotencyRecord{
			Scope: scope, Key: key, Method: method, Path: path,
			RequestHash: requestHash, State: models.IdempotencyStateProcessing,
			ExpiresAt: expiresAt,
		}

		if !claimIdempotentWrite(c, db, &record, policy, identity) {
			return
		}

		capture := &idempotencyResponseWriter{ResponseWriter: c.Writer, omitBody: !policy.storeBody}
		c.Writer = capture
		defer func() {
			c.Writer = capture.ResponseWriter
			if recovered := recover(); recovered != nil {
				failedDB, cancel := idempotencyFinalizer(c.Request.Context(), db)
				defer cancel()
				markIdempotencyFailed(failedDB, record.ID)
				panic(recovered)
			}
		}()

		c.Next()
		finalDB, cancel := idempotencyFinalizer(c.Request.Context(), db)
		defer cancel()
		status := capture.Status()
		if status <= 0 {
			status = http.StatusOK
		}
		switch classifyIdempotentOutcome(status,
			c.GetBool(idempotencyCtxCommitted), c.GetBool(idempotencyCtxSafeToRetry)) {
		case idempotencyOutcomeRetryable:
			releaseIdempotency(finalDB, record.ID)
			return
		case idempotencyOutcomeUnknown:
			markIdempotencyFailed(finalDB, record.ID)
			return
		}

		contentType := capture.Header().Get("Content-Type")
		if capture.omitBody {
			contentType = ""
		}
		omitted := capture.omitBody && capture.Size() > 0
		completeIdempotency(finalDB, record.ID, status, contentType, capture.storedBody(), omitted)
	}
}

func isIdempotentWriteMethod(method string) bool {
	switch strings.ToUpper(method) {
	case http.MethodPost, http.MethodPut, http.MethodPatch, http.MethodDelete:
		return true
	default:
		return false
	}
}

func idempotencyPrincipal(c *gin.Context) string {
	if userID, ok := c.Get("user_id"); ok {
		return fmt.Sprintf("user:%v", userID)
	}
	// 可选认证已把无效凭据降为匿名。客户端自报的凭据和 UA 不能决定新配额。
	return "credential:" + sha256Hex([]byte("anonymous:"+c.ClientIP()))
}

// 仅识别升级前未过期的匿名操作，不使用旧身份重放正文。
func legacyAnonymousScope(c *gin.Context) string {
	credential := strings.TrimSpace(c.GetHeader("Authorization"))
	if credential == "" {
		if cookie, err := c.Request.Cookie("jwt"); err == nil {
			credential = cookie.Value
		}
	}
	if credential == "" {
		credential = c.ClientIP() + "\n" + c.GetHeader("User-Agent")
	}
	return "credential:" + sha256Hex([]byte(credential))
}

func abortIdempotencyWait(c *gin.Context) {
	if errors.Is(c.Request.Context().Err(), context.Canceled) {
		c.Abort()
		return
	}
	c.AbortWithStatusJSON(http.StatusConflict, gin.H{
		"code":    "idempotency_request_in_progress",
		"message": "请求确认超时，请稍后使用原请求重试",
	})
}

func abortIdempotencyStoreError(c *gin.Context) {
	if c.Request.Context().Err() != nil {
		abortIdempotencyWait(c)
		return
	}
	c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{
		"code":    "idempotency_store_unavailable",
		"message": "请求幂等状态暂不可用",
	})
}

// 等待者在前一个请求释放占位后，仍须重新取得名额。
func claimIdempotentWrite(c *gin.Context, db *gorm.DB, pending *models.IdempotencyRecord, policy idempotencyPolicy, identity string) bool {
	original := c.Request
	ctx, cancel := context.WithTimeout(original.Context(), idempotencyWaitTimeout)
	defer cancel()
	// 复核函数也从请求上下文派生查询。业务 handler 仍使用原请求的生命周期。
	c.Request = original.WithContext(ctx)
	defer func() { c.Request = original }()
	db = db.WithContext(ctx)
	if policy.allowAnonymous && strings.HasPrefix(pending.Scope, "credential:") {
		var count int64
		if err := matchingIdempotency(db, legacyAnonymousScope(c), pending).Count(&count).Error; err != nil {
			abortIdempotencyStoreError(c)
			return false
		}
		if count != 0 {
			abortLegacyIdempotency(c)
			return false
		}
	}
	pollInterval := idempotencyInitialPoll
	var roleHash string
	for ctx.Err() == nil {
		var record models.IdempotencyRecord
		result := matchingIdempotency(db, pending.Scope, pending).Limit(1).Find(&record)
		if result.Error != nil {
			abortIdempotencyStoreError(c)
			return false
		}
		if result.RowsAffected == 0 {
			created, err := reserveIdempotency(db, pending)
			if errors.Is(err, errIdempotencyQuota) {
				c.Header("Retry-After", "3600")
				c.AbortWithStatusJSON(http.StatusTooManyRequests, gin.H{"code": "idempotency_scope_limit", "message": "幂等请求过于频繁，请稍后再试"})
				return false
			}
			if err != nil {
				abortIdempotencyStoreError(c)
				return false
			}
			if created {
				if !recheckWriteIdentity(c, db, policy.secret, pending.Scope) {
					releaseDB, cancel := idempotencyFinalizer(c.Request.Context(), db)
					defer cancel()
					releaseIdempotency(releaseDB, pending.ID)
					return false
				}
				return true
			}
			continue
		}
		if record.State == models.IdempotencyStateCompleted && !recheckWriteIdentity(c, db, policy.secret, pending.Scope) {
			return false
		}
		expected := pending.RequestHash
		if record.RoleBound {
			// 仅上一版的记录包含当时角色。角色变更与内容变更无法区分时需要先核对结果。
			if roleHash == "" {
				roleHash = sha256Hex([]byte(c.GetString("role") + "\n" + identity))
			}
			expected = roleHash
		}
		if respondToIdempotencyRecord(c, db, &record, expected, policy) {
			return false
		}
		timer := time.NewTimer(pollInterval)
		select {
		case <-ctx.Done():
			timer.Stop()
			abortIdempotencyWait(c)
			return false
		case <-timer.C:
		}
		if pollInterval < idempotencyMaxPoll {
			pollInterval *= 2
			if pollInterval > idempotencyMaxPoll {
				pollInterval = idempotencyMaxPoll
			}
		}
	}
	abortIdempotencyWait(c)
	return false
}

func abortLegacyIdempotency(c *gin.Context) {
	c.AbortWithStatusJSON(http.StatusConflict, gin.H{
		"code":    "idempotency_legacy_conflict",
		"message": "原请求使用旧版校验方式，请刷新核对处理结果，勿重复提交",
	})
}

func abortIdempotencyReadback(c *gin.Context) {
	c.AbortWithStatusJSON(http.StatusConflict, gin.H{"code": "idempotency_result_unavailable", "message": "写入已完成，请刷新查看结果"})
}

func respondToIdempotencyRecord(c *gin.Context, db *gorm.DB, record *models.IdempotencyRecord, requestHash string, policy idempotencyPolicy) bool {
	if record.RequestHash != requestHash {
		if !strings.HasPrefix(record.RequestHash, "v2.") {
			abortLegacyIdempotency(c)
			return true
		}
		c.AbortWithStatusJSON(http.StatusConflict, gin.H{
			"code":    "idempotency_key_reused",
			"message": "Idempotency-Key 已用于不同请求",
		})
		return true
	}
	switch record.State {
	case models.IdempotencyStateCompleted:
		if record.ResponseCode != http.StatusNoContent && (record.ResponseBodyOmitted || (!policy.storeBody && len(record.ResponseBody) > 0)) {
			abortIdempotencyReadback(c)
			return true
		}
		if policy.check != nil && record.ResponseCode != http.StatusNoContent {
			id := policy.resourceID(c, record.ResponseBody)
			if id == 0 {
				abortIdempotencyReadback(c)
				return true
			}
			allowed, err := policy.check(c, id)
			if err != nil {
				abortIdempotencyStoreError(c)
				return true
			}
			if !allowed {
				c.AbortWithStatusJSON(http.StatusForbidden, gin.H{"code": "idempotency_replay_forbidden", "message": "当前无权查看原结果"})
				return true
			}
		}
		if record.ContentType != "" {
			c.Header("Content-Type", record.ContentType)
		}
		c.Header("Idempotency-Replay", "true")
		c.AbortWithStatus(record.ResponseCode)
		if len(record.ResponseBody) > 0 {
			_, _ = c.Writer.Write(record.ResponseBody)
		}
		return true
	case models.IdempotencyStateFailed:
		c.AbortWithStatusJSON(http.StatusConflict, gin.H{
			"code":    "idempotency_request_failed",
			"message": "上一次请求结果未知，请刷新核对处理结果，勿重复提交",
		})
		return true
	case models.IdempotencyStateProcessing:
		if !record.ExpiresAt.IsZero() && time.Now().After(record.ExpiresAt) {
			markIdempotencyFailed(db, record.ID)
			c.AbortWithStatusJSON(http.StatusConflict, gin.H{
				"code":    "idempotency_request_expired",
				"message": "上一次请求超时，请刷新核对处理结果，勿重复提交",
			})
			return true
		}
	}
	return false
}

func sha256Hex(value []byte) string {
	sum := sha256.Sum256(value)
	return hex.EncodeToString(sum[:])
}

// canonicalIdempotencyBody 按字段和附件内容校验 multipart，忽略传输 boundary，
// 不替换正文中的同名字节，避免不同内容被错误地视作同一请求。
func canonicalIdempotencyBody(contentType string, body []byte) []byte {
	mediaType, params, err := mime.ParseMediaType(contentType)
	if err == nil {
		lowerMediaType := strings.ToLower(mediaType)
		if lowerMediaType == "application/json" || strings.HasSuffix(lowerMediaType, "+json") {
			var value interface{}
			decoder := json.NewDecoder(bytes.NewReader(body))
			decoder.UseNumber()
			if err := decoder.Decode(&value); err == nil {
				var trailing interface{}
				if err := decoder.Decode(&trailing); err == io.EOF {
					if canonical, err := json.Marshal(value); err == nil {
						return canonical
					}
				}
			}
		}
	}
	if err != nil || !strings.HasPrefix(strings.ToLower(mediaType), "multipart/") {
		return body
	}
	boundary := params["boundary"]
	if boundary == "" {
		return body
	}
	type canonicalPart struct {
		Header map[string][]string
		Body   []byte
	}
	var parts []canonicalPart
	reader := multipart.NewReader(bytes.NewReader(body), boundary)
	for {
		part, err := reader.NextRawPart()
		if err == io.EOF {
			break
		}
		if err != nil {
			return body
		}
		data, err := io.ReadAll(part)
		if err != nil {
			return body
		}
		parts = append(parts, canonicalPart{Header: part.Header, Body: data})
	}
	canonical, err := json.Marshal(parts)
	if err != nil {
		return body
	}
	return canonical
}

type idempotencyResponseWriter struct {
	gin.ResponseWriter
	body bytes.Buffer
	// 无复核策略的路由从首字节起直接透传。响应超过上限时也不保存部分正文。
	omitBody bool
}

func (w *idempotencyResponseWriter) storedBody() []byte {
	if w.omitBody {
		return nil
	}
	return w.body.Bytes()
}

func (w *idempotencyResponseWriter) Write(data []byte) (int, error) {
	if !w.omitBody {
		if len(data) > idempotencyMaxResponseSize-w.body.Len() {
			w.omitBody = true
		} else {
			_, _ = w.body.Write(data)
		}
	}
	return w.ResponseWriter.Write(data)
}

func (w *idempotencyResponseWriter) WriteString(value string) (int, error) {
	return w.Write([]byte(value))
}

// 读取请求体、分配名额和同键等待都能跨越撤权时刻。只在真正获得执行或重放权时复核。
func recheckWriteIdentity(c *gin.Context, db *gorm.DB, secret, scope string) bool {
	if secret == "" || !strings.HasPrefix(scope, "user:") {
		return true
	}
	auth := authenticate(c, db, secret)
	if auth.claims == nil {
		writeAPIError(c, auth.status, auth.code, auth.message)
		c.Abort()
		return false
	}
	return !c.GetBool("community_rules_checked") || checkCommunityRules(c, db)
}

func (p idempotencyPolicy) resourceID(c *gin.Context, body []byte) uint {
	// 标记已读、参与抽奖的回执不含资源 ID，使用与写入相同的路由参数。
	if strings.HasPrefix(p.field, ":") {
		id, err := strconv.ParseUint(c.Param(p.field[1:]), 10, strconv.IntSize)
		if err != nil {
			return 0
		}
		return uint(id)
	}
	if p.field != "" {
		var envelope map[string]json.RawMessage
		if json.Unmarshal(body, &envelope) != nil {
			return 0
		}
		body = envelope[p.field]
	}
	var result struct{ ID uint }
	if json.Unmarshal(body, &result) != nil {
		return 0
	}
	return result.ID
}
