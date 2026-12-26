package handlers

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/glebarez/sqlite"
	"github.com/stretchr/testify/require"
	"golang.org/x/crypto/bcrypt"
	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

func newPrivacyTestHandler(t *testing.T) (*PrivacyHandler, *gorm.DB, models.User) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	if err != nil {
		t.Fatalf("open database: %v", err)
	}
	if err := db.AutoMigrate(&models.User{}, &models.RefreshToken{}, &models.UserFollow{}, &models.UserLegalConsent{}, &models.EmailVerificationChallenge{}, &models.PersonalDataRequest{}, &models.EduCredentialCleanupJob{}, &models.AdminActionLog{}, &models.PushDevice{}); err != nil {
		t.Fatalf("migrate database: %v", err)
	}
	passwordHash, err := bcrypt.GenerateFromPassword([]byte("password123"), bcrypt.MinCost)
	if err != nil {
		t.Fatalf("hash password: %v", err)
	}
	user := models.User{
		StudentID: "2026000001", PasswordHash: string(passwordHash), Nickname: "测试用户",
		QQ: "12345678", DeviceToken: "device-token", EduStudentID: "2026000001",
		EduPassword: "", EduCookie: "cookie", EduBound: false, EduCollege: "测试学院",
	}
	if err := db.Create(&user).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}
	return NewPrivacyHandler(db), db, user
}

func privacyContext(method, target, body string, userID uint) (*gin.Context, *httptest.ResponseRecorder) {
	recorder := httptest.NewRecorder()
	context, _ := gin.CreateTestContext(recorder)
	context.Request = httptest.NewRequest(method, target, strings.NewReader(body))
	context.Request.Header.Set("Content-Type", "application/json")
	context.Set("user_id", userID)
	return context, recorder
}

func TestPrivacyRequestLifecycle(t *testing.T) {
	handler, db, user := newPrivacyTestHandler(t)
	createContext, createRecorder := privacyContext(http.MethodPost, "/api/user/privacy/requests", `{"request_type":"correction","detail":"请更正账户资料"}`, user.ID)
	handler.CreateRequest(createContext)
	if createRecorder.Code != http.StatusCreated {
		t.Fatalf("create status=%d body=%s", createRecorder.Code, createRecorder.Body.String())
	}
	var request models.PersonalDataRequest
	if err := db.First(&request).Error; err != nil {
		t.Fatalf("load request: %v", err)
	}

	admin := models.User{StudentID: "admin", PasswordHash: "hash", Nickname: "管理员", Role: models.RoleAdmin}
	if err := db.Create(&admin).Error; err != nil {
		t.Fatalf("create admin: %v", err)
	}
	handleContext, handleRecorder := privacyContext(http.MethodPut, "/api/admin/privacy/requests/1", `{"status":"completed","result":"导出文件已生成"}`, admin.ID)
	handleContext.Params = gin.Params{{Key: "id", Value: "1"}}
	handler.HandleRequest(handleContext)
	if handleRecorder.Code != http.StatusOK {
		t.Fatalf("handle status=%d body=%s", handleRecorder.Code, handleRecorder.Body.String())
	}

	listContext, listRecorder := privacyContext(http.MethodGet, "/api/user/privacy/requests", "", user.ID)
	handler.ListMyRequests(listContext)
	if listRecorder.Code != http.StatusOK || !strings.Contains(listRecorder.Body.String(), `"completed"`) {
		t.Fatalf("list status=%d body=%s", listRecorder.Code, listRecorder.Body.String())
	}
}

func TestPrivacyRequestsRejectDirectActions(t *testing.T) {
	handler, _, user := newPrivacyTestHandler(t)
	context, recorder := privacyContext(http.MethodPost, "/api/user/privacy/requests", `{"request_type":"access"}`, user.ID)
	handler.CreateRequest(context)
	if recorder.Code != http.StatusBadRequest {
		t.Fatalf("status=%d body=%s", recorder.Code, recorder.Body.String())
	}
}

func TestPrivacyDataIsDirectAndRedacted(t *testing.T) {
	handler, db, user := newPrivacyTestHandler(t)
	if err := db.Model(&models.User{}).Where("id = ?", user.ID).Updates(map[string]interface{}{
		"avatar":     "https://example.test/private-avatar.png",
		"background": "https://example.test/private-background.png",
	}).Error; err != nil {
		t.Fatalf("update user: %v", err)
	}
	context, recorder := privacyContext(http.MethodGet, "/api/user/privacy/data", "", user.ID)
	handler.GetMyData(context)
	if recorder.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", recorder.Code, recorder.Body.String())
	}
	body := recorder.Body.String()
	if strings.Contains(body, "private-avatar.png") || strings.Contains(body, "private-background.png") {
		t.Fatalf("direct data leaked internal image URL: %s", body)
	}
	if !strings.Contains(body, `"avatar_set":true`) || !strings.Contains(body, `"background_set":true`) {
		t.Fatalf("direct data omitted asset state: %s", body)
	}
}

func TestWithdrawConsentClearsDependentCredentials(t *testing.T) {
	handler, db, user := newPrivacyTestHandler(t)
	now := time.Now().Add(-time.Minute)
	if err := db.Create(&models.UserLegalConsent{
		UserID: user.ID, Document: models.LegalDocumentPrivacyPolicy, Version: models.LegalDocumentVersion, AcceptedAt: now,
	}).Error; err != nil {
		t.Fatalf("create consent: %v", err)
	}
	context, recorder := privacyContext(http.MethodDelete, "/api/user/privacy/consents", `{"password":"password123","confirmed":true}`, user.ID)
	handler.WithdrawConsent(context)
	if recorder.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", recorder.Code, recorder.Body.String())
	}
	var updated models.User
	if err := db.First(&updated, user.ID).Error; err != nil {
		t.Fatalf("load user: %v", err)
	}
	if updated.LegalConsentRevokedAt == nil || updated.DeviceToken != "" || updated.EduCookie != "" || updated.EduBound {
		t.Fatalf("withdraw did not clear restricted state: %#v", updated)
	}
	var consent models.UserLegalConsent
	if err := db.Where("user_id = ?", user.ID).First(&consent).Error; err != nil {
		t.Fatalf("load consent: %v", err)
	}
	if consent.RevokedAt == nil {
		t.Fatalf("consent was not revoked")
	}
}

func TestWithdrawConsentQueuesEduCredentialCleanupWithoutWaitingForRemoteService(t *testing.T) {
	handler, db, user := newPrivacyTestHandler(t)
	if err := db.Model(&models.User{}).Where("id = ?", user.ID).Updates(map[string]interface{}{
		"edu_bound":                    true,
		"edu_authorized":               true,
		"edu_session_state":            "active",
		"edu_authorization_generation": 1,
		"edu_student_id":               "2026000001",
		"edu_cookie":                   "cookie",
	}).Error; err != nil {
		t.Fatalf("set edu binding: %v", err)
	}
	context, recorder := privacyContext(http.MethodDelete, "/api/user/privacy/consents", `{"password":"password123","confirmed":true}`, user.ID)
	handler.WithdrawConsent(context)
	if recorder.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", recorder.Code, recorder.Body.String())
	}

	var updated models.User
	if err := db.First(&updated, user.ID).Error; err != nil {
		t.Fatalf("load user: %v", err)
	}
	if updated.LegalConsentRevokedAt == nil || updated.EduBound || updated.EduAuthorized ||
		updated.EduSessionState != "revoked" || updated.EduCookie != "" || updated.EduPassword != "" ||
		updated.StudentID != "2026000001" || updated.EduStudentID != "2026000001" || updated.EduCollege != "测试学院" {
		t.Fatalf("local revoke was not committed: %#v", updated)
	}
	var job models.EduCredentialCleanupJob
	if err := db.Where("user_id = ?", user.ID).First(&job).Error; err != nil {
		t.Fatalf("load cleanup job: %v", err)
	}
	if job.CompletedAt != nil || job.Attempts != 0 || job.NextAttemptAt.IsZero() {
		t.Fatalf("unexpected cleanup job: %#v", job)
	}
}

func TestPrivacyExportExcludesCredentials(t *testing.T) {
	handler, db, user := newPrivacyTestHandler(t)
	require.NoError(t, db.AutoMigrate(&models.ThemePurchase{}))
	require.NoError(t, db.Create(&[]models.ThemePurchase{{UserID: user.ID, FamilyID: "own-theme"}, {UserID: user.ID + 1, FamilyID: "other-theme"}}).Error)
	context, recorder := privacyContext(http.MethodGet, "/api/user/privacy/export", "", user.ID)
	handler.ExportMyData(context)
	if recorder.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", recorder.Code, recorder.Body.String())
	}
	body := recorder.Body.String()
	for _, forbidden := range []string{"password_hash", "edu_password", "edu_cookie", "cookie"} {
		if strings.Contains(body, forbidden) {
			t.Fatalf("export leaked %q: %s", forbidden, body)
		}
	}
	var payload map[string]any
	if err := json.Unmarshal(recorder.Body.Bytes(), &payload); err != nil {
		t.Fatalf("decode export: %v", err)
	}
	require.Contains(t, body, "own-theme")
	require.NotContains(t, body, "other-theme")
	if payload["account"] == nil {
		t.Fatalf("missing account export: %s", body)
	}
}

func TestCancelAccountAnonymizesIdentityAndInvalidatesSession(t *testing.T) {
	handler, db, user := newPrivacyTestHandler(t)
	require.NoError(t, models.MigrateLaundry(db))
	require.NoError(t, db.Create(&models.DormBinding{UserID: user.ID, BuildingID: 1}).Error)
	const code = "123456789012345678"
	require.NoError(t, db.Create(&models.SharedWasher{Code: code, RegistrarID: &user.ID, BuildingID: 1, Floor: 1, Position: 2}).Error)
	require.NoError(t, db.Create(&models.WasherCorrection{Code: "223456789012345678", UserID: user.ID}).Error)
	require.NoError(t, db.Create(&models.WasherRegistration{Code: "323456789012345678", RegistrarID: user.ID, BuildingID: 1, Floor: 1, Position: 3}).Error)
	require.NoError(t, db.Create(&models.DormDevice{Brand: "weimaqi", Code: "4GF03692", Device: "washer", BuildingID: 1, Floor: 2, Position: 1, RegistrarID: &user.ID}).Error)
	require.NoError(t, db.Create(&models.DormDevice{Brand: "weimaqi", Code: "4GF03693", Device: "washer", BuildingID: 1, Floor: 2, Position: 2, Approved: true, RegistrarID: &user.ID}).Error)
	const provider = models.AcademicProviderUndergraduate
	require.NoError(t, db.AutoMigrate(&models.AcademicIdentityBinding{}, &models.AcademicAccountConfig{}, &models.AcademicConfigReceipt{}, &models.ThemePurchase{}))
	require.NoError(t, db.Create(&models.ThemePurchase{UserID: user.ID, FamilyID: "own-theme"}).Error)
	bind := func(owner uint) error {
		return persistAcademicIdentityBinding(db, owner, provider, user.StudentID, time.Now(), models.AcademicVerificationMethodSchoolProfile, "v1")
	}
	require.NoError(t, bind(user.ID))
	require.NoError(t, db.Create(&models.AcademicAccountConfig{UserID: user.ID, ProviderID: provider, StudentID: user.StudentID, State: "active"}).Error)
	require.NoError(t, db.Create(&models.AcademicConfigReceipt{UserID: user.ID, OperationID: "save", Result: user.StudentID}).Error)
	other := models.User{PasswordHash: "fixture"}
	require.NoError(t, db.Create(&other).Error)
	require.ErrorIs(t, bind(other.ID), errAcademicIdentityAlreadyBound)
	if err := db.AutoMigrate(&models.AccountLoginAlias{}); err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.AccountLoginAlias{UserID: user.ID, Value: "ORIGINAL", Source: "test"}).Error; err != nil {
		t.Fatal(err)
	}
	context, recorder := privacyContext(http.MethodDelete, "/api/user/account", `{"password":"password123","confirmed":true}`, user.ID)
	handler.CancelAccount(context)
	if recorder.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", recorder.Code, recorder.Body.String())
	}
	var cancelled models.User
	if err := db.First(&cancelled, user.ID).Error; err != nil {
		t.Fatalf("load cancelled user: %v", err)
	}
	if cancelled.StudentID == user.StudentID || cancelled.QQ != "" || cancelled.DeviceToken != "" || cancelled.EduBound || cancelled.EduCookie != "" || cancelled.EduStudentID != "" {
		t.Fatalf("user was not fully anonymized: %#v", cancelled)
	}
	if cancelled.TokenVersion != user.TokenVersion+1 {
		t.Fatalf("token version=%d want %d", cancelled.TokenVersion, user.TokenVersion+1)
	}
	require.NoError(t, bind(other.ID))
	var shared models.SharedWasher
	require.NoError(t, db.Where("code = ?", code).Take(&shared).Error)
	require.Nil(t, shared.RegistrarID)
	var pendingDorm int64
	require.NoError(t, db.Model(&models.DormDevice{}).Where("approved = ?", false).Count(&pendingDorm).Error)
	require.Zero(t, pendingDorm)
	var kept models.DormDevice
	require.NoError(t, db.Where("code = ?", "4GF03693").Take(&kept).Error)
	require.Nil(t, kept.RegistrarID)
	var pending int64
	require.NoError(t, db.Model(&models.WasherRegistration{}).Count(&pending).Error)
	require.Zero(t, pending)
	for _, model := range []any{&models.AcademicIdentityBinding{}, &models.AcademicAccountConfig{}, &models.AcademicConfigReceipt{}, &models.ThemePurchase{}, &models.DormBinding{}, &models.WasherCorrection{}} {
		var count int64
		require.NoError(t, db.Model(model).Where("user_id = ?", user.ID).Count(&count).Error)
		require.Zero(t, count)
	}
	var aliasCount int64
	if err := db.Model(&models.AccountLoginAlias{}).Where("user_id = ?", user.ID).Count(&aliasCount).Error; err != nil || aliasCount != 0 {
		t.Fatalf("login aliases not removed: count=%d err=%v", aliasCount, err)
	}
	var request models.PersonalDataRequest
	if err := db.Where("user_id = ? AND request_type = ?", user.ID, models.PersonalDataRequestAccountCancelled).First(&request).Error; err != nil {
		t.Fatalf("missing cancellation audit: %v", err)
	}
}

func TestPrivacyRevocationInvalidatesPendingEduBinding(t *testing.T) {
	for _, action := range []string{"withdraw", "cancel", "unbind"} {
		t.Run(action, func(t *testing.T) {
			handler, db, user := newPrivacyTestHandler(t)
			const studentID = "2026000088"
			require.NoError(t, db.Model(&user).Updates(map[string]any{
				"student_id": "", "edu_student_id": "", "edu_cookie": "",
				"edu_authorization_generation": 1, "edu_binding_state": "pending",
				"edu_binding_pending_generation": 2, "edu_binding_pending_student_id": studentID,
				"edu_binding_started_at": time.Now().Add(-time.Hour),
			}).Error)
			c, response := privacyContext(http.MethodDelete, "/", `{"password":"password123","confirmed":true}`, user.ID)
			switch action {
			case "withdraw":
				handler.WithdrawConsent(c)
			case "cancel":
				handler.CancelAccount(c)
			case "unbind":
				handler.UnbindEdu(c)
			}
			require.Equal(t, http.StatusOK, response.Code)
			require.Error(t, updateUserEduBinding(db, user.ID, studentID, &eduBindResult{StudentID: studentID}, 2, true))
			var stored models.User
			require.NoError(t, db.First(&stored, user.ID).Error)
			require.Empty(t, stored.StudentID)
			require.False(t, stored.EduAuthorized)
			require.False(t, stored.EduAutoRelogin)
			require.Zero(t, stored.EduBindingPendingGeneration)
			require.Empty(t, stored.EduBindingPendingStudentID)
			var job models.EduCredentialCleanupJob
			require.NoError(t, db.Where("user_id = ?", user.ID).First(&job).Error)
			require.Equal(t, uint(2), job.ExpectedGeneration)
			require.Equal(t, action == "cancel", job.DeleteIdentity)
		})
	}
}

func TestRetireSuperAdminRequiresSeedHandoffAndRevokesSessions(t *testing.T) {
	handler, db, target := newPrivacyTestHandler(t)
	require.NoError(t, db.AutoMigrate(&models.AdminLog{}, &models.RefreshToken{}))
	require.NoError(t, db.Model(&target).Update("role", models.RoleSuperAdmin).Error)
	token := models.RefreshToken{UserID: target.ID, TokenHash: "handoff-test-refresh", TokenFamily: "handoff-fixture", ExpiresAt: time.Now().Add(time.Hour)}
	require.NoError(t, db.Create(&token).Error)
	now := time.Now()
	keeper := models.User{
		StudentID: "seed-fixture-keeper", StudentVerifiedAt: &now, Role: models.RoleSuperAdmin,
		AccountStatus: "active", PasswordHash: "fixture", Nickname: "保留超管",
	}
	require.NoError(t, db.Create(&keeper).Error)

	c, rec := privacyContext(http.MethodDelete, "/api/user/account", `{"password":"password123","confirmed":true}`, target.ID)
	handler.CancelAccount(c)
	require.Equal(t, http.StatusForbidden, rec.Code)
	_, err := handler.RetireSuperAdmin(context.Background(), keeper.ID, target.ID, target.StudentID)
	require.ErrorContains(t, err, "当前生产种子超管")
	var unchanged models.User
	require.NoError(t, db.First(&unchanged, target.ID).Error)
	require.Equal(t, models.RoleSuperAdmin, unchanged.Role)
	require.Equal(t, "active", unchanged.AccountStatus)

	require.NoError(t, db.Exec(`CREATE TRIGGER require_handoff_audit BEFORE INSERT ON admin_logs BEGIN SELECT RAISE(ABORT, 'audit unavailable'); END`).Error)
	_, err = handler.RetireSuperAdmin(context.Background(), keeper.ID, target.ID, keeper.StudentID)
	require.ErrorContains(t, err, "audit unavailable")
	require.NoError(t, db.First(&unchanged, target.ID).Error)
	require.Equal(t, models.RoleSuperAdmin, unchanged.Role)
	require.Equal(t, "active", unchanged.AccountStatus)
	require.NoError(t, db.First(&token, token.ID).Error)
	require.Nil(t, token.RevokedAt)
	require.NoError(t, db.Exec("DROP TRIGGER require_handoff_audit").Error)

	pending, err := handler.RetireSuperAdmin(context.Background(), keeper.ID, target.ID, keeper.StudentID)
	require.NoError(t, err)
	require.True(t, pending)
	var cancelled models.User
	require.NoError(t, db.First(&cancelled, target.ID).Error)
	require.Equal(t, "cancelled", cancelled.AccountStatus)
	require.Equal(t, models.RoleUser, cancelled.Role)
	require.Empty(t, cancelled.StudentID)
	require.Empty(t, cancelled.EduCookie)
	require.Equal(t, target.TokenVersion+1, cancelled.TokenVersion)
	require.NoError(t, db.First(&token, token.ID).Error)
	require.NotNil(t, token.RevokedAt)
	require.NoError(t, db.First(&keeper, keeper.ID).Error)
	require.Equal(t, models.RoleSuperAdmin, keeper.Role)
	require.Equal(t, "active", keeper.AccountStatus)
	var audit models.AdminLog
	require.NoError(t, db.Take(&audit).Error)
	require.Equal(t, keeper.ID, audit.AdminID)
	require.Equal(t, "超级管理员交接并注销原账号", audit.Action)
	var job models.EduCredentialCleanupJob
	require.NoError(t, db.Where("user_id = ?", target.ID).First(&job).Error)
}
