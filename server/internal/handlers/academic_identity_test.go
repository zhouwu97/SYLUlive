package handlers

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"shenliyuan/internal/models"

	"github.com/gin-gonic/gin"
	"github.com/glebarez/sqlite"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

func newAcademicIdentityTestHandler(t *testing.T) (*AcademicIdentityHandler, *gorm.DB, models.User) {
	t.Helper()
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.AcademicIdentityBinding{}, &models.AcademicIdentityChallenge{}))
	user := models.User{PasswordHash: "hash", AccountStatus: "active"}
	require.NoError(t, db.Create(&user).Error)
	handler, err := NewAcademicIdentityHandler(db, "test-academic-challenge-key")
	require.NoError(t, err)
	return handler, db, user
}

func academicIdentityRouter(handler *AcademicIdentityHandler, userID uint) *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.GET("/identities", func(c *gin.Context) { c.Set("user_id", userID) }, handler.List)
	router.DELETE("/identities", func(c *gin.Context) { c.Set("user_id", userID) }, handler.Unbind)
	return router
}

func TestAcademicIdentityUnbindRemovesLegacyProjectionAndIsIdempotent(t *testing.T) {
	h, db, user := newAcademicIdentityTestHandler(t)
	now := time.Now()
	require.NoError(t, persistAcademicIdentityBinding(db, user.ID, models.AcademicProviderUndergraduate, "old-student", now, "school_profile", "v1"))
	require.NoError(t, db.Model(&user).Updates(map[string]interface{}{"student_id": "old-student", "student_verified_at": now}).Error)
	router := academicIdentityRouter(h, user.ID)
	for i := 0; i < 2; i++ {
		req := httptest.NewRequest(http.MethodDelete, "/identities", bytes.NewBufferString(`{"provider_id":"sylu_undergraduate","student_id":"old-student"}`))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, 200, w.Code, w.Body.String())
	}
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/identities", nil))
	require.JSONEq(t, `{"identities":[]}`, w.Body.String())
	require.NoError(t, persistAcademicIdentityBinding(db, user.ID, models.AcademicProviderGraduate, "new-student", now, "school_profile", "v1"))
}

// 解绑必须按 user_id + provider + student 精确撤销，重复调用幂等成功，
// 且在没有配置任何学校 Provider 的退役部署下仍然可用——解绑不访问学校，
// 不能被学校退役/冻结开关挡住，否则用户无法撤销服务端可信身份。
func TestAcademicIdentityUnbindScopedIdempotentWithoutProvider(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.AcademicIdentityBinding{}, &models.AcademicIdentityChallenge{}))
	users := []models.User{{ID: 1, PasswordHash: "x"}, {ID: 2, PasswordHash: "x"}}
	require.NoError(t, db.Create(&users).Error)
	// 刻意不调用 SetProvider：模拟学校服务退役、没有任何学校凭据配置的部署。
	h, err := NewAcademicIdentityHandler(db, "test-academic-challenge-key")
	require.NoError(t, err)
	now := time.Now()
	// 用户1同时持有本科与研究生绑定；用户2持有自己的本科绑定。
	// 学号在可信绑定表里跨账号唯一，用户2使用不同学号。
	require.NoError(t, persistAcademicIdentityBinding(db, 1, models.AcademicProviderUndergraduate, "S1", now, "school_profile", "v1"))
	require.NoError(t, persistAcademicIdentityBinding(db, 1, models.AcademicProviderGraduate, "G1", now, "school_profile", "v1"))
	require.NoError(t, persistAcademicIdentityBinding(db, 2, models.AcademicProviderUndergraduate, "S2", now, "school_profile", "v1"))
	require.NoError(t, db.Create(&models.AcademicIdentityChallenge{
		UserID: 1, ProviderID: string(models.AcademicProviderUndergraduate), StudentID: "S1",
		NonceHash: "nonce-unbind-1", Fingerprint: "fp", ExpiresAt: now.Add(time.Hour),
	}).Error)
	require.NoError(t, db.Create(&models.AcademicIdentityChallenge{
		UserID: 1, ProviderID: string(models.AcademicProviderGraduate), StudentID: "G1",
		NonceHash: "nonce-unbind-g1", Fingerprint: "fp", ExpiresAt: now.Add(time.Hour),
	}).Error)

	call := func(userID uint, body string) (int, string) {
		w := httptest.NewRecorder()
		router := academicIdentityRouter(h, userID)
		router.ServeHTTP(w, httptest.NewRequest(http.MethodDelete, "/identities", bytes.NewBufferString(body)))
		return w.Code, w.Body.String()
	}
	status, body := call(1, `{"provider_id":"sylu_undergraduate","student_id":"S1"}`)
	require.Equal(t, 200, status, body)
	require.Contains(t, body, `"unbound":true`)

	count := func(userID uint, provider models.AcademicProviderID, student string) int64 {
		var n int64
		require.NoError(t, db.Model(&models.AcademicIdentityBinding{}).
			Where("user_id = ? AND provider_id = ? AND student_id = ?", userID, provider, student).Count(&n).Error)
		return n
	}
	require.EqualValues(t, 0, count(1, models.AcademicProviderUndergraduate, "S1"), "目标绑定必须被删除")
	require.EqualValues(t, 1, count(1, models.AcademicProviderGraduate, "G1"), "同用户其他 Provider 不得连带删除")
	require.EqualValues(t, 1, count(2, models.AcademicProviderUndergraduate, "S2"), "其他用户绑定不得连带删除")

	// 未消费的挑战随解绑一起失效，解绑前的验证码不能再次绑定回来。
	var challenge models.AcademicIdentityChallenge
	require.NoError(t, db.Where("user_id = ?", 1).First(&challenge).Error)
	require.NotNil(t, challenge.ConsumedAt)
	var graduateChallenge models.AcademicIdentityChallenge
	require.NoError(t, db.Where("user_id = ? AND provider_id = ? AND student_id = ?", 1, models.AcademicProviderGraduate, "G1").First(&graduateChallenge).Error)
	require.Nil(t, graduateChallenge.ConsumedAt, "解绑本科身份不能使研究生 challenge 失效")

	// 本机声明场景没有服务端绑定：重复 DELETE 仍返回幂等成功。
	status, body = call(1, `{"provider_id":"sylu_undergraduate","student_id":"S1"}`)
	require.Equal(t, 200, status, body)
	require.Contains(t, body, `"unbound":true`)
}

func TestAcademicIdentityUnbindRejectsChangedAppUserBeforeMutation(t *testing.T) {
	h, db, user := newAcademicIdentityTestHandler(t)
	now := time.Now()
	require.NoError(t, persistAcademicIdentityBinding(db, user.ID, models.AcademicProviderGraduate, "G20260001", now, "school_profile", "v1"))
	require.NoError(t, db.Create(&models.AcademicIdentityChallenge{
		UserID: user.ID, ProviderID: string(models.AcademicProviderGraduate), StudentID: "G20260001",
		NonceHash: "nonce-unchanged", Fingerprint: "fp", ExpiresAt: now.Add(time.Hour),
	}).Error)
	router := academicIdentityRouter(h, user.ID)
	req := httptest.NewRequest(http.MethodDelete, "/identities", bytes.NewBufferString(`{"provider_id":"sylu_graduate","student_id":"G20260001"}`))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Expected-App-User", "999")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusConflict, w.Code)
	require.Contains(t, w.Body.String(), "APP_USER_CHANGED")
	var count int64
	require.NoError(t, db.Model(&models.AcademicIdentityBinding{}).Where("user_id = ?", user.ID).Count(&count).Error)
	require.EqualValues(t, 1, count)
	var challenge models.AcademicIdentityChallenge
	require.NoError(t, db.Where("nonce_hash = ?", "nonce-unchanged").First(&challenge).Error)
	require.Nil(t, challenge.ConsumedAt)
}

func TestAcademicIdentityReverifyPreservesBindingVersionAndChangeTime(t *testing.T) {
	_, db, _, user, request := sessionFixture(t)
	changed := time.Now().UTC().Add(-time.Hour).Truncate(time.Second)
	binding := models.AcademicIdentityBinding{UserID: user.ID, ProviderID: models.AcademicProviderGraduate,
		StudentID: "G20260001", BindingVersion: 4, ChangedAt: &changed, VerifiedAt: changed,
		VerificationMethod: models.AcademicVerificationMethodSchoolProfile, VerificationVersion: "v1"}
	require.NoError(t, db.Create(&binding).Error)
	response := request(sessionBody, "")
	require.Equal(t, http.StatusOK, response.Code, response.Body.String())
	var result map[string]interface{}
	require.NoError(t, json.Unmarshal(response.Body.Bytes(), &result))
	require.Equal(t, float64(4), result["binding_version"])
	require.Equal(t, changed.Format(time.RFC3339), result["changed_at"])
	require.NoError(t, db.First(&binding, binding.ID).Error)
	require.True(t, binding.VerifiedAt.After(changed))
	require.Equal(t, changed, *binding.ChangedAt)
}

func TestAcademicIdentityGraduateDoesNotOverwriteLegacyUndergraduateFields(t *testing.T) {
	_, db, user := newAcademicIdentityTestHandler(t)
	now := time.Now()
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", user.ID).Updates(map[string]interface{}{
		"student_id": "2026000001", "student_verified_at": now, "academic_provider_id": models.AcademicProviderUndergraduate,
	}).Error)
	require.NoError(t, persistAcademicIdentityBinding(db, user.ID, models.AcademicProviderGraduate, "G20260001", now, "fixture", "v1"))
	var stored models.User
	require.NoError(t, db.First(&stored, user.ID).Error)
	require.Equal(t, "2026000001", stored.StudentID)
	require.Equal(t, models.AcademicProviderID(models.AcademicProviderUndergraduate), stored.AcademicProviderID)
}

func TestLegacyUndergraduateBindProjectsProviderIdentity(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.AcademicIdentityBinding{}, &models.EduCredentialCleanupJob{}))
	now := time.Now()
	user := models.User{PasswordHash: "hash", AccountStatus: "active", EduBindingState: "pending", EduBindingPendingGeneration: 1, EduBindingPendingStudentID: "2026000001", EduAuthorizationGeneration: 0}
	require.NoError(t, db.Create(&user).Error)
	result := &eduBindResult{Success: true, StudentID: "2026000001", Grade: "2026", College: "计算机学院", Major: "软件工程"}
	require.NoError(t, updateUserEduBinding(db, user.ID, "2026000001", result, 1, false))
	var binding models.AcademicIdentityBinding
	require.NoError(t, db.Where("user_id = ?", user.ID).First(&binding).Error)
	require.Equal(t, models.AcademicProviderUndergraduate, binding.ProviderID)
	require.Equal(t, "2026000001", binding.StudentID)
	var stored models.User
	require.NoError(t, db.First(&stored, user.ID).Error)
	require.Equal(t, models.AcademicProviderID(models.AcademicProviderUndergraduate), stored.AcademicProviderID)
	require.WithinDuration(t, now, binding.VerifiedAt, 2*time.Second)
}

func TestLegacyUndergraduateBindRejectsMismatchedSchoolProfile(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.AcademicIdentityBinding{}, &models.EduCredentialCleanupJob{}))
	user := models.User{PasswordHash: "hash", AccountStatus: "active", EduBindingState: "pending", EduBindingPendingGeneration: 1, EduBindingPendingStudentID: "2026000001"}
	require.NoError(t, db.Create(&user).Error)
	err = updateUserEduBinding(db, user.ID, "2026000001", &eduBindResult{Success: true, StudentID: "2026000002"}, 1, false)
	require.ErrorIs(t, err, errEduStudentProfileMismatch)
	var bindingCount int64
	require.NoError(t, db.Model(&models.AcademicIdentityBinding{}).Count(&bindingCount).Error)
	require.Zero(t, bindingCount)
}

func TestGraduateProviderCannotUseLegacyUndergraduateBindRoute(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}))
	user := models.User{PasswordHash: "hash", AccountStatus: "active"}
	require.NoError(t, db.Create(&user).Error)
	handler := NewEduHandler(db)
	router := gin.New()
	router.POST("/bind", func(c *gin.Context) { c.Set("user_id", user.ID) }, handler.BindEdu)
	body := []byte(`{"provider_id":"sylu_graduate","student_id":"2026000001","password":"never-forwarded","edu_data_consent_accepted":true}`)
	recorder := httptest.NewRecorder()
	router.ServeHTTP(recorder, httptest.NewRequest(http.MethodPost, "/bind", bytes.NewReader(body)))
	require.Equal(t, http.StatusBadRequest, recorder.Code)
	require.Contains(t, recorder.Body.String(), "ACADEMIC_PROVIDER_ROUTE_UNSUPPORTED")
}

func TestLegacyUndergraduateBindKeepsMissingProviderIDCompatible(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	require.NoError(t, db.AutoMigrate(&models.User{}))
	user := models.User{PasswordHash: "hash", AccountStatus: "active"}
	require.NoError(t, db.Create(&user).Error)
	handler := NewEduHandler(db)
	router := gin.New()
	router.POST("/bind", func(c *gin.Context) { c.Set("user_id", user.ID) }, handler.BindEdu)
	// 旧客户端不发送 provider_id；请求应进入原有授权门禁，而不是被新 Provider 路由规则拒绝。
	body := []byte(`{"student_id":"2026000001","password":"legacy-password"}`)
	recorder := httptest.NewRecorder()
	router.ServeHTTP(recorder, httptest.NewRequest(http.MethodPost, "/bind", bytes.NewReader(body)))
	require.Equal(t, http.StatusBadRequest, recorder.Code)
	require.Contains(t, recorder.Body.String(), "EDU_DATA_CONSENT_REQUIRED")
	require.NotContains(t, recorder.Body.String(), "ACADEMIC_PROVIDER_ROUTE_UNSUPPORTED")
}
