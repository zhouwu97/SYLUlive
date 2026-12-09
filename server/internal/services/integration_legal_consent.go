package services

import (
	"context"
	"crypto/subtle"
	"errors"
	"strings"
	"time"

	"gorm.io/gorm"
	"shenliyuan/internal/models"
)

type IntegrationLegalConsent struct {
	OwnerID      uint   `json:"-"`
	Version      string `json:"version"`
	Nonce        string `json:"nonce,omitempty"`
	ExpiresIn    int    `json:"expires_in"`
	BaseRequired bool   `json:"base_required"`
	EduRequired  bool   `json:"edu_required"`
}

// 已过期的 access 不妨碍本人确认；这里只接受当前未使用且仍有效的 refresh，不轮换凭据。
func (s *IntegrationAuthService) legalConsentTx(ctx context.Context, raw string, fn func(*gorm.DB, models.IntegrationBinding, models.User) error) error {
	if !strings.HasPrefix(raw, "sr_") || len(raw) > 128 {
		return integrationError("invalid_grant", 400)
	}
	var snapshot models.IntegrationCredential
	if err := s.DB.WithContext(ctx).Where("token_hash = ? AND kind = ?", IntegrationSecretHash(raw), "refresh").First(&snapshot).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return integrationError("invalid_grant", 400)
		}
		return err
	}
	var binding models.IntegrationBinding
	if err := s.DB.WithContext(ctx).First(&binding, "id = ?", snapshot.BindingID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return integrationError("invalid_grant", 400)
		}
		return err
	}
	return s.ownerTx(ctx, binding.OwnerID, func(tx *gorm.DB, user models.User) error {
		var credential models.IntegrationCredential
		if err := tx.First(&credential, "id = ?", snapshot.ID).Error; err != nil {
			return err
		}
		if err := tx.First(&binding, "id = ?", snapshot.BindingID).Error; err != nil {
			return err
		}
		if binding.Epoch != credential.Epoch || credential.UsedAt != nil || !credential.ExpiresAt.After(s.Now()) || !credential.AbsoluteExpiresAt.After(s.Now()) {
			return integrationError("invalid_grant", 400)
		}
		if err := s.bindingValid(tx, binding, user); err != nil {
			var problem *IntegrationError
			if !errors.As(err, &problem) || problem.Code != "legal_consent_required" {
				return err
			}
		}
		return fn(tx, binding, user)
	})
}

func integrationLegalRequirements(tx *gorm.DB, user models.User) (IntegrationLegalConsent, error) {
	result := IntegrationLegalConsent{OwnerID: user.ID, Version: models.LegalDocumentVersion}
	var documents []string
	if err := tx.Model(&models.UserLegalConsent{}).Where("user_id = ? AND version = ? AND revoked_at IS NULL", user.ID, models.LegalDocumentVersion).Distinct("document").Pluck("document", &documents).Error; err != nil {
		return result, err
	}
	accepted := map[string]bool{}
	for _, document := range documents {
		accepted[document] = true
	}
	result.BaseRequired = !accepted[models.LegalDocumentUserAgreement] || !accepted[models.LegalDocumentPrivacyPolicy]
	result.EduRequired = user.IsEduAuthorized() && !accepted[models.LegalDocumentEduDataConsent]
	return result, nil
}

func (s *IntegrationAuthService) LegalConsentChallenge(ctx context.Context, raw string) (IntegrationLegalConsent, error) {
	var result IntegrationLegalConsent
	err := s.legalConsentTx(ctx, raw, func(tx *gorm.DB, binding models.IntegrationBinding, user models.User) error {
		var err error
		result, err = integrationLegalRequirements(tx, user)
		if err != nil || (!result.BaseRequired && !result.EduRequired) {
			return err
		}
		result.Nonce, err = integrationSecret("lc_")
		if err != nil {
			return err
		}
		result.ExpiresIn = 600
		agreementType := "base"
		if !result.BaseRequired {
			agreementType = "education"
		}
		return tx.Model(&binding).Updates(map[string]interface{}{
			"legal_consent_nonce_hash": IntegrationSecretHash(result.Nonce),
			"legal_consent_version":    result.Version, "legal_consent_type": agreementType,
			"legal_consent_expires_at": s.Now().Add(10 * time.Minute),
		}).Error
	})
	return result, err
}

func (s *IntegrationAuthService) AcceptLegalConsent(ctx context.Context, raw, nonce, version, agreementType string) (IntegrationLegalConsent, error) {
	var result IntegrationLegalConsent
	if (agreementType != "base" && agreementType != "education") || !strings.HasPrefix(nonce, "lc_") || len(nonce) > 128 || len(version) > 32 {
		return result, integrationError("invalid_request", 400)
	}
	err := s.legalConsentTx(ctx, raw, func(tx *gorm.DB, binding models.IntegrationBinding, user models.User) error {
		if version != models.LegalDocumentVersion || version != binding.LegalConsentVersion {
			return integrationError("legal_consent_changed", 409)
		}
		if binding.LegalConsentExpiresAt == nil || !binding.LegalConsentExpiresAt.After(s.Now()) {
			return integrationError("legal_consent_expired", 409)
		}
		if subtle.ConstantTimeCompare([]byte(binding.LegalConsentNonceHash), []byte(IntegrationSecretHash(nonce))) != 1 {
			return integrationError("confirmation_required", 403)
		}
		if agreementType != binding.LegalConsentType {
			return integrationError("confirmation_required", 403)
		}
		required, err := integrationLegalRequirements(tx, user)
		if err != nil {
			return err
		}
		documents := models.RequiredLegalDocuments(false)
		if agreementType == "education" {
			if !required.EduRequired {
				return integrationError("invalid_request", 400)
			}
			documents = []string{models.LegalDocumentEduDataConsent}
		} else if !required.BaseRequired {
			return integrationError("invalid_request", 400)
		}
		if err := models.RecordLegalDocuments(tx, user.ID, documents, "astrbot", s.Now()); err != nil {
			return err
		}
		if err := tx.Model(&binding).Updates(map[string]interface{}{"legal_consent_nonce_hash": "", "legal_consent_version": "", "legal_consent_type": "", "legal_consent_expires_at": nil}).Error; err != nil {
			return err
		}
		if err := tx.Create(&models.IntegrationAudit{OwnerID: user.ID, BindingID: binding.ID, Event: "legal_consent_accepted", CreatedAt: s.Now()}).Error; err != nil {
			return err
		}
		result, err = integrationLegalRequirements(tx, user)
		return err
	})
	return result, err
}
