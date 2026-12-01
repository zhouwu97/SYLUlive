package campuscats

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
)

type reviewEvidence struct {
	Candidates        []candidate
	NewScore          float64
	ReferenceComplete bool
}

func (s *Service) reviews(c *gin.Context) {
	after, ok := cursor(c)
	if !ok {
		return
	}
	type row struct {
		ID         uint      `json:"id"`
		ObservedAt time.Time `json:"observed_at"`
		CreatedAt  time.Time `json:"created_at"`
	}
	items := make([]row, 0)
	if err := s.db.WithContext(c.Request.Context()).Model(&models.CampusCatSighting{}).
		Select("id, "+observedTime+" AS observed_at, created_at").
		Where("status = ? AND id > ?", awaitingReview, after).
		Order("id").Limit(pageSize + 1).Scan(&items).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	if len(items) > pageSize {
		items = items[:pageSize]
		next = items[len(items)-1].ID
	}
	c.JSON(http.StatusOK, gin.H{"items": items, "next_after_id": next})
}

func (s *Service) reviewPhoto(c *gin.Context) {
	id, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	var item models.CampusCatSighting
	if err := s.db.WithContext(c.Request.Context()).Select("crop").
		Where("status = ?", awaitingReview).Take(&item, id).Error; err != nil {
		writeDBError(c, err)
		return
	}
	writeJPEG(c, item.Crop)
}

func (s *Service) review(c *gin.Context) {
	id, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	var input struct {
		Action string `json:"action"`
		Reason string `json:"reason"`
	}
	err := c.ShouldBindJSON(&input)
	reason := strings.TrimSpace(input.Reason)
	if err != nil || utf8.RuneCountInString(reason) > 300 ||
		(input.Action != "approve" && (input.Action != "reject" || reason == "")) {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_review", "请选择审核操作，驳回需填写原因（最多 300 字）。")
		return
	}
	db := s.db.WithContext(c.Request.Context())
	var row models.CampusCatSighting
	if err := db.Select("owner_id").Take(&row, id).Error; err != nil {
		writeDBError(c, err)
		return
	}
	adminID := c.GetUint("user_id")
	status := rejected
	err = db.Transaction(func(tx *gorm.DB) error {
		// 固定账号锁顺序，兼容两个管理员同时审核对方的投稿。
		var users []models.User
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Select("id", "role", "nickname").
			Where("id IN ? AND (account_status = 'active' OR account_status = '') AND legal_consent_revoked_at IS NULL",
				[]uint{adminID, row.OwnerID}).Order("id").Find(&users).Error; err != nil {
			return err
		}
		var admin *models.User
		ownerAvailable := false
		for i := range users {
			if users[i].ID == adminID && (users[i].Role == models.RoleAdmin || users[i].Role == models.RoleSuperAdmin) {
				admin = &users[i]
			}
			ownerAvailable = ownerAvailable || users[i].ID == row.OwnerID
		}
		if admin == nil || (input.Action == "approve" && !ownerAvailable) {
			return errAccountUnavailable
		}
		var item models.CampusCatSighting
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Select("id", "owner_id", "recognition", "status", "review_data").Take(&item, id).Error; err != nil {
			return err
		}
		if item.Status != awaitingReview {
			return errReviewClosed
		}
		action := "驳回校园猫投稿"
		if input.Action == "approve" {
			action = "通过校园猫投稿"
			if err := acceptSighting(tx, &item); err != nil {
				return err
			}
			status = item.Status
		} else if err := tx.Model(&item).Updates(map[string]any{
			"status": rejected, "review_reason": reason, "review_data": nil, "crop": nil, "thumb": nil,
		}).Error; err != nil {
			return err
		}
		return tx.Create(&models.AdminLog{
			AdminID: adminID, AdminName: admin.Nickname, Action: action,
			Target: fmt.Sprintf("校园猫投稿 #%d", id), Detail: reason,
		}).Error
	})
	if err != nil {
		writeDBError(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"status": status})
}

func acceptSighting(tx *gorm.DB, item *models.CampusCatSighting) error {
	var evidence reviewEvidence
	if err := json.Unmarshal(item.ReviewData, &evidence); err != nil {
		return err
	}
	var assigned []uint
	if err := tx.Model(&models.CampusCatSighting{}).
		Where("owner_id = ? AND recognition = ? AND cat_id IS NOT NULL", item.OwnerID, item.Recognition).
		Pluck("cat_id", &assigned).Error; err != nil {
		return err
	}
	used := make(map[uint]bool, len(assigned))
	for _, id := range assigned {
		used[id] = true
	}
	options := availableCandidates(evidence.Candidates, used)
	item.Status = confirmed
	switch {
	case len(options) > 0 && options[0].ID == evidence.Candidates[0].ID &&
		options[0].Score >= 0.70 && options[0].Score >= evidence.NewScore:
		item.CatID = &options[0].ID
	case evidence.ReferenceComplete && evidence.NewScore >= 0.80 &&
		(len(evidence.Candidates) == 0 || evidence.NewScore > evidence.Candidates[0].Score):
		catID, err := createCat(tx)
		if err != nil {
			return err
		}
		item.CatID = &catID
	default:
		expires := time.Now().UTC().Add(ballotLifetime)
		item.Status, item.ExpiresAt = pending, &expires
	}
	if err := tx.Model(item).Updates(map[string]any{
		"status": item.Status, "cat_id": item.CatID, "expires_at": item.ExpiresAt, "review_data": nil,
	}).Error; err != nil {
		return err
	}
	if item.Status != pending {
		return nil
	}
	scored := make([]models.CampusCatOption, 0, len(options)+1)
	for _, option := range options {
		scored = append(scored, models.CampusCatOption{SightingID: item.ID, CatID: &option.ID, Score: option.Score})
	}
	return tx.Create(append(scored, models.CampusCatOption{SightingID: item.ID, Score: evidence.NewScore})).Error
}
