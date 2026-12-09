package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
)

func TestIntegrationHTTPRefreshRequestRecoversSameResult(t *testing.T) {
	f, h := integrationAuthFlowFixture(t)
	now := time.Now()
	h.auth.Now = func() time.Time { return now }
	device, err := h.auth.RequestDevice(context.Background(), uuid.NewString(), "合成恢复测试", "profile:read_minimal community:read")
	require.NoError(t, err)
	consent, err := h.auth.LookupConsent(context.Background(), f.user.ID, device.UserCode)
	require.NoError(t, err)
	_, err = h.auth.DecideConsent(context.Background(), f.user.ID, consent.ID, fixtureIntegrationFeatures, services.IntegrationConsentDecision{Allow: true, Scopes: consent.RequestedScopes, Nonce: consent.Nonce})
	require.NoError(t, err)
	now = now.Add(6 * time.Second)
	original, err := h.auth.ExchangeDevice(context.Background(), device.DeviceCode)
	require.NoError(t, err)
	form := url.Values{"client_id": {services.IntegrationClientID}, "grant_type": {"refresh_token"}, "refresh_token": {original.RefreshToken}, "refresh_request_id": {uuid.NewString()}}
	send := func() services.IntegrationTokenResponse {
		req := httptest.NewRequest("POST", "/api/oauth/token", strings.NewReader(form.Encode()))
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
		w := httptest.NewRecorder()
		f.r.ServeHTTP(w, req)
		require.Equal(t, 200, w.Code)
		require.Equal(t, "no-store", w.Header().Get("Cache-Control"))
		var tokens services.IntegrationTokenResponse
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &tokens))
		return tokens
	}
	first := send()
	second := send()
	require.Equal(t, first.AccessToken, second.AccessToken)
	require.Equal(t, first.RefreshToken, second.RefreshToken)
}

func integrationLegalChatFixture(t *testing.T) (reauthenticationFixture, *IntegrationHandler, services.IntegrationTokenResponse, models.IntegrationBinding) {
	t.Helper()
	f, h := integrationAuthFlowFixture(t)
	now := time.Now()
	h.auth.Now = func() time.Time { return now }
	ctx := context.Background()
	device, err := h.auth.RequestDevice(ctx, uuid.NewString(), "合成聊天协议确认", "profile:read_minimal community:read")
	require.NoError(t, err)
	consent, err := h.auth.LookupConsent(ctx, f.user.ID, device.UserCode)
	require.NoError(t, err)
	binding, err := h.auth.DecideConsent(ctx, f.user.ID, consent.ID, fixtureIntegrationFeatures, services.IntegrationConsentDecision{Allow: true, Scopes: consent.RequestedScopes, Nonce: consent.Nonce})
	require.NoError(t, err)
	now = now.Add(6 * time.Second)
	tokens, err := h.auth.ExchangeDevice(ctx, device.DeviceCode)
	require.NoError(t, err)
	now = now.Add(11 * time.Minute)
	require.NoError(t, f.db.Model(&models.UserLegalConsent{}).Where("user_id = ?", f.user.ID).Update("version", "synthetic-previous-version").Error)
	return f, h, tokens, binding
}

func integrationLegalChatRequest(t *testing.T, f reauthenticationFixture, path string, form url.Values) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest("POST", "/api/oauth/legal-consent/"+path, strings.NewReader(form.Encode()))
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	w := httptest.NewRecorder()
	f.r.ServeHTTP(w, req)
	require.Equal(t, "no-store", w.Header().Get("Cache-Control"))
	return w
}

func integrationLegalChatChallenge(t *testing.T, f reauthenticationFixture, tokens services.IntegrationTokenResponse) services.IntegrationLegalConsent {
	t.Helper()
	w := integrationLegalChatRequest(t, f, "challenge", url.Values{"client_id": {services.IntegrationClientID}, "refresh_token": {tokens.RefreshToken}})
	require.Equal(t, 200, w.Code, w.Body.String())
	require.NotContains(t, w.Body.String(), "owner_id")
	require.NotContains(t, w.Body.String(), tokens.RefreshToken)
	var challenge services.IntegrationLegalConsent
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &challenge))
	return challenge
}

func integrationLegalDecisionForm(tokens services.IntegrationTokenResponse, challenge services.IntegrationLegalConsent, agreementType string) url.Values {
	return url.Values{"client_id": {services.IntegrationClientID}, "refresh_token": {tokens.RefreshToken},
		"nonce": {challenge.Nonce}, "version": {challenge.Version}, "agreement_type": {agreementType}, "accepted": {"true"}}
}

func TestIntegrationHTTPChatLegalConsentRestoresSameConnection(t *testing.T) {
	f, h, tokens, binding := integrationLegalChatFixture(t)
	challenge := integrationLegalChatChallenge(t, f, tokens)
	require.True(t, challenge.BaseRequired)
	var accepted int64
	require.NoError(t, f.db.Model(&models.UserLegalConsent{}).Where("user_id = ? AND scene = ?", f.user.ID, "astrbot").Count(&accepted).Error)
	require.Zero(t, accepted, "展示链接不能记录同意")
	form := integrationLegalDecisionForm(tokens, challenge, "base")
	w := integrationLegalChatRequest(t, f, "decision", form)
	require.Equal(t, 200, w.Code, w.Body.String())
	require.Contains(t, w.Body.String(), `"base_required":false`)
	require.NoError(t, f.db.Model(&models.UserLegalConsent{}).Where("user_id = ? AND scene = ?", f.user.ID, "astrbot").Count(&accepted).Error)
	require.EqualValues(t, 2, accepted)
	replayed := integrationLegalChatRequest(t, f, "decision", form)
	require.Equal(t, 409, replayed.Code)
	renewed, err := h.auth.RefreshWithRequest(context.Background(), tokens.RefreshToken, uuid.NewString())
	require.NoError(t, err)
	actual, err := h.auth.Authenticate(context.Background(), renewed.AccessToken)
	require.NoError(t, err)
	require.Equal(t, binding.ID, actual.ID)
	require.Equal(t, tokens.Scope, renewed.Scope)
}

func TestIntegrationHTTPChatLegalConsentIsSingleUseUnderConcurrency(t *testing.T) {
	f, _, tokens, _ := integrationLegalChatFixture(t)
	challenge := integrationLegalChatChallenge(t, f, tokens)
	body := integrationLegalDecisionForm(tokens, challenge, "base").Encode()
	statuses := make(chan int, 2)
	var workers sync.WaitGroup
	for range 2 {
		workers.Add(1)
		go func() {
			defer workers.Done()
			req := httptest.NewRequest("POST", "/api/oauth/legal-consent/decision", strings.NewReader(body))
			req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
			w := httptest.NewRecorder()
			f.r.ServeHTTP(w, req)
			statuses <- w.Code
		}()
	}
	workers.Wait()
	close(statuses)
	codes := []int{}
	for code := range statuses {
		codes = append(codes, code)
	}
	require.ElementsMatch(t, []int{200, 409}, codes)
	var audits int64
	require.NoError(t, f.db.Model(&models.IntegrationAudit{}).Where("event = ?", "legal_consent_accepted").Count(&audits).Error)
	require.EqualValues(t, 1, audits)
}

func TestIntegrationHTTPChatLegalConsentRejectsStaleOrUnconfirmedRequests(t *testing.T) {
	for _, scenario := range []string{"nonce", "version", "document", "expired", "revoked", "password", "used_refresh", "missing_acceptance", "supplied_owner", "other_binding", "audit_failure"} {
		t.Run(scenario, func(t *testing.T) {
			f, h, tokens, binding := integrationLegalChatFixture(t)
			challenge := integrationLegalChatChallenge(t, f, tokens)
			form := integrationLegalDecisionForm(tokens, challenge, "base")
			expected := 400
			switch scenario {
			case "nonce":
				form.Set("nonce", "lc_wrong")
				expected = 403
			case "version":
				form.Set("version", "synthetic-other-version")
				expected = 409
			case "document":
				form.Set("agreement_type", "education")
				expected = 403
			case "expired":
				now := h.auth.Now().Add(601 * time.Second)
				h.auth.Now = func() time.Time { return now }
				expected = 409
			case "revoked":
				require.NoError(t, f.db.Model(&binding).Update("state", "revoked").Error)
				expected = 401
			case "password":
				require.NoError(t, f.db.Model(&models.User{}).Where("id = ?", f.user.ID).Update("token_version", f.user.TokenVersion+1).Error)
				expected = 401
			case "used_refresh":
				require.NoError(t, f.db.Model(&models.IntegrationCredential{}).Where("token_hash = ?", services.IntegrationSecretHash(tokens.RefreshToken)).Update("used_at", h.auth.Now()).Error)
			case "missing_acceptance":
				form.Del("accepted")
			case "supplied_owner":
				form.Set("owner_id", "999")
			case "other_binding":
				otherID := f.user.ID + 1
				require.NoError(t, f.db.Create(&models.User{ID: otherID, PasswordHash: "synthetic", AccountStatus: "active"}).Error)
				other := models.IntegrationBinding{ID: uuid.NewString(), OwnerID: otherID, InstallationID: uuid.NewString(), State: "active", Epoch: 1}
				require.NoError(t, f.db.Create(&other).Error)
				raw := "sr_synthetic_other_user"
				require.NoError(t, f.db.Create(&models.IntegrationCredential{ID: uuid.NewString(), BindingID: other.ID, TokenHash: services.IntegrationSecretHash(raw), Kind: "refresh", Epoch: 1, ExpiresAt: h.auth.Now().Add(time.Hour), AbsoluteExpiresAt: h.auth.Now().Add(time.Hour)}).Error)
				form.Set("refresh_token", raw)
				expected = 409
			case "audit_failure":
				require.NoError(t, f.db.Callback().Create().Before("gorm:create").Register("synthetic_fail_legal_audit", func(tx *gorm.DB) {
					if tx.Statement.Table == "integration_audits" {
						tx.AddError(errors.New("synthetic audit failure"))
					}
				}))
				expected = 503
			}
			w := integrationLegalChatRequest(t, f, "decision", form)
			require.Equal(t, expected, w.Code, w.Body.String())
			var accepted int64
			require.NoError(t, f.db.Model(&models.UserLegalConsent{}).Where("scene = ?", "astrbot").Count(&accepted).Error)
			require.Zero(t, accepted)
		})
	}
}

func TestIntegrationHTTPChatLegalConsentSeparatesEducation(t *testing.T) {
	f, h, tokens, _ := integrationLegalChatFixture(t)
	require.NoError(t, f.db.Model(&models.User{}).Where("id = ?", f.user.ID).Update("edu_authorized", true).Error)
	challenge := integrationLegalChatChallenge(t, f, tokens)
	require.True(t, challenge.EduRequired)
	w := integrationLegalChatRequest(t, f, "decision", integrationLegalDecisionForm(tokens, challenge, "base"))
	require.Equal(t, 200, w.Code, w.Body.String())
	require.Contains(t, w.Body.String(), `"edu_required":true`)
	_, err := h.auth.Refresh(context.Background(), tokens.RefreshToken)
	require.EqualError(t, err, "legal_consent_required")
	challenge = integrationLegalChatChallenge(t, f, tokens)
	require.False(t, challenge.BaseRequired)
	w = integrationLegalChatRequest(t, f, "decision", integrationLegalDecisionForm(tokens, challenge, "education"))
	require.Equal(t, 200, w.Code, w.Body.String())
	_, err = h.auth.Refresh(context.Background(), tokens.RefreshToken)
	require.NoError(t, err)
	var edu models.UserLegalConsent
	require.NoError(t, f.db.Where("user_id = ? AND document = ? AND scene = ?", f.user.ID, models.LegalDocumentEduDataConsent, "astrbot").First(&edu).Error)
	require.Equal(t, "separate_consent", edu.AcknowledgementType)
}

func TestIntegrationHTTPRefreshWaitsForUpdatedLegalConsent(t *testing.T) {
	for _, requestID := range []string{"", uuid.NewString()} {
		t.Run("request_id="+requestID, func(t *testing.T) {
			f, h := integrationAuthFlowFixture(t)
			ctx := context.Background()
			now := time.Now()
			h.auth.Now = func() time.Time { return now }
			device, err := h.auth.RequestDevice(ctx, uuid.NewString(), "合成协议更新恢复", "profile:read_minimal community:read")
			require.NoError(t, err)
			consent, err := h.auth.LookupConsent(ctx, f.user.ID, device.UserCode)
			require.NoError(t, err)
			binding, err := h.auth.DecideConsent(ctx, f.user.ID, consent.ID, fixtureIntegrationFeatures, services.IntegrationConsentDecision{Allow: true, Scopes: consent.RequestedScopes, Nonce: consent.Nonce})
			require.NoError(t, err)
			now = now.Add(6 * time.Second)
			original, err := h.auth.ExchangeDevice(ctx, device.DeviceCode)
			require.NoError(t, err)
			now = now.Add(11 * time.Minute)
			require.NoError(t, f.db.Model(&models.UserLegalConsent{}).Where("user_id = ?", f.user.ID).Update("version", "synthetic-previous-version").Error)
			form := url.Values{"client_id": {services.IntegrationClientID}, "grant_type": {"refresh_token"}, "refresh_token": {original.RefreshToken}}
			if requestID != "" {
				form.Set("refresh_request_id", requestID)
			}
			send := func() *httptest.ResponseRecorder {
				req := httptest.NewRequest("POST", "/api/oauth/token", strings.NewReader(form.Encode()))
				req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
				w := httptest.NewRecorder()
				f.r.ServeHTTP(w, req)
				require.Equal(t, "no-store", w.Header().Get("Cache-Control"))
				return w
			}
			for range 2 {
				w := send()
				require.Equal(t, 403, w.Code, w.Body.String())
				require.JSONEq(t, `{"error":"legal_consent_required"}`, w.Body.String())
			}
			var credential models.IntegrationCredential
			require.NoError(t, f.db.Where("token_hash = ?", services.IntegrationSecretHash(original.RefreshToken)).First(&credential).Error)
			require.Nil(t, credential.UsedAt, "未确认新版协议时不轮换凭据")
			for _, document := range models.RequiredLegalDocuments(f.user.IsEduAuthorized()) {
				require.NoError(t, f.db.Create(&models.UserLegalConsent{UserID: f.user.ID, Document: document, Version: models.LegalDocumentVersion, AcceptedAt: now}).Error)
			}
			w := send()
			require.Equal(t, 200, w.Code, w.Body.String())
			var renewed services.IntegrationTokenResponse
			require.NoError(t, json.Unmarshal(w.Body.Bytes(), &renewed))
			current, err := h.auth.Authenticate(ctx, renewed.AccessToken)
			require.NoError(t, err)
			require.Equal(t, binding.ID, current.ID)
			require.Equal(t, original.Scope, renewed.Scope)
		})
	}
}
