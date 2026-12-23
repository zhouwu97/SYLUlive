package handlers

import (
	"shenliyuan/internal/models"
)

type undergraduateAcademicIdentityProvider struct{}

type undergraduateSessionResponse struct {
	Success                 bool   `json:"success"`
	Message                 string `json:"message"`
	Code                    string `json:"code"`
	SchoolVerifiedStudentID string `json:"school_verified_student_id"`
}

func (undergraduateAcademicIdentityProvider) ProviderID() models.AcademicProviderID {
	return models.AcademicProviderUndergraduate
}
