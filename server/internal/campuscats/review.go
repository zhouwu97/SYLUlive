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
	type rawRow struct {
		ID          uint
		ObservedAt  time.Time
		CreatedAt   time.Time
		Observation string
		ReviewData  []byte
	}
	type reviewRow struct {
		Observation       string      `json:"observation,omitempty"`
		ID                uint        `json:"id"`
		ObservedAt        time.Time   `json:"observed_at"`
		CreatedAt         time.Time   `json:"created_at"`
		Candidates        []candidate `json:"candidates"`
		NewScore          float64     `json:"new_score"`
		ReferenceComplete bool        `json:"reference_complete"`
		SuggestedOutcome  string      `json:"suggested_outcome"`
		SuggestedCatID    *uint       `json:"suggested_cat_id,omitempty"`
		SuggestedCatName  string      `json:"suggested_cat_name,omitempty"`
	}
	db := s.db.WithContext(c.Request.Context())
	rawRows := make([]rawRow, 0)
	if err := db.Model(&models.CampusCatSighting{}).
		Select("id, "+observedTime+" AS observed_at, created_at, review_data, observation").
		Where("status = ? AND id > ?", awaitingReview, after).
		Order("id").Limit(pageSize + 1).Scan(&rawRows).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	if len(rawRows) > pageSize {
		rawRows = rawRows[:pageSize]
		next = rawRows[len(rawRows)-1].ID
	}

	evidences := make([]reviewEvidence, len(rawRows))
	catIDSet := make(map[uint]bool)
	for i, row := range rawRows {
		if len(row.ReviewData) > 0 {
			_ = json.Unmarshal(row.ReviewData, &evidences[i])
			for _, cand := range evidences[i].Candidates {
				catIDSet[cand.ID] = true
			}
		}
	}
	catInfo := make(map[uint]catCard, len(catIDSet))
	if len(catIDSet) > 0 {
		ids := make([]uint, 0, len(catIDSet))
		for id := range catIDSet {
			ids = append(ids, id)
		}
		var covers []catCard
		if err := overview(db).Select("cat.id, cat.name, last.sighting_id").Where("cat.id IN ?", ids).Scan(&covers).Error; err == nil {
			for _, cover := range covers {
				cover.setMedia()
				catInfo[cover.ID] = cover
			}
		}
	}

	items := make([]reviewRow, 0, len(rawRows))
	for i, row := range rawRows {
		ev := evidences[i]
		cands := make([]candidate, 0, len(ev.Candidates))
		for _, cand := range ev.Candidates {
			if info, exists := catInfo[cand.ID]; exists {
				cand.Name = info.Name
				cand.ThumbnailURL = info.ThumbnailURL
			}
			cands = append(cands, cand)
		}
		outcome := "ballot"
		var suggestedCatID *uint
		var suggestedCatName string
		switch {
		case len(cands) > 0 && cands[0].Score >= 0.70 && cands[0].Score >= ev.NewScore:
			outcome = "confirm_existing"
			id := cands[0].ID
			suggestedCatID = &id
			suggestedCatName = cands[0].Name
		case ev.ReferenceComplete && ev.NewScore >= 0.80 && (len(cands) == 0 || ev.NewScore > cands[0].Score):
			outcome = "create_new"
		}
		items = append(items, reviewRow{
			Observation:       row.Observation,
			ID:                row.ID,
			ObservedAt:        row.ObservedAt,
			CreatedAt:         row.CreatedAt,
			Candidates:        cands,
			NewScore:          ev.NewScore,
			ReferenceComplete: ev.ReferenceComplete,
			SuggestedOutcome:  outcome,
			SuggestedCatID:    suggestedCatID,
			SuggestedCatName:  suggestedCatName,
		})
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
		Action       string `json:"action"`
		Reason       string `json:"reason"`
		OverrideMode string `json:"override_mode"`
		CatID        *uint  `json:"cat_id"`
	}
	err := c.ShouldBindJSON(&input)
	reason := strings.TrimSpace(input.Reason)
	mode := strings.TrimSpace(input.OverrideMode)
	validMode := mode == "" || mode == "assign" || mode == "new_cat" || mode == "ballot"
	if err != nil || utf8.RuneCountInString(reason) > 300 ||
		(input.Action != "approve" && (input.Action != "reject" || reason == "")) ||
		(input.Action == "approve" && (!validMode || (mode == "assign" && (input.CatID == nil || *input.CatID == 0)))) {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_review", "请选择有效的审核操作，驳回需填写原因（最多 300 字）。")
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
	var assignedCatID *uint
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
		detail := reason
		if input.Action == "approve" {
			action = "通过校园猫投稿"
			if err := acceptSighting(tx, &item, mode, input.CatID); err != nil {
				return err
			}
			status = item.Status
			assignedCatID = item.CatID
			switch status {
			case confirmed:
				var cat models.CampusCat
				catName := fmt.Sprintf("校园猫 #%d", *item.CatID)
				if err := tx.Select("name").Take(&cat, *item.CatID).Error; err == nil && cat.Name != "" {
					catName = cat.Name
				}
				if detail == "" {
					detail = fmt.Sprintf("归入档案 %s (#%d)", catName, *item.CatID)
				}
				if err := notifyCatOwner(tx, item.OwnerID, item.ID, fmt.Sprintf("cat:review:%d:approved", item.ID),
					fmt.Sprintf("你的校园猫投稿已通过审核，并归入档案「%s」", catName)); err != nil {
					return err
				}
			case pending:
				if detail == "" {
					detail = "进入待辨认投票"
				}
				if err := notifyCatOwner(tx, item.OwnerID, item.ID, fmt.Sprintf("cat:review:%d:ballot", item.ID),
					"你的校园猫投稿已通过审核，正在开放社区投票辨认"); err != nil {
					return err
				}
			}
		} else {
			if err := tx.Model(&item).Updates(map[string]any{
				"status": rejected, "review_reason": reason, "review_data": nil, "observation": "", "crop": nil, "thumb": nil,
			}).Error; err != nil {
				return err
			}
			if err := notifyCatOwner(tx, item.OwnerID, item.ID, fmt.Sprintf("cat:review:%d:rejected", item.ID),
				"你的校园猫投稿未通过审核："+reason); err != nil {
				return err
			}
		}
		return tx.Create(&models.AdminLog{
			AdminID: adminID, AdminName: admin.Nickname, Action: action,
			Target: fmt.Sprintf("校园猫投稿 #%d", id), Detail: detail,
		}).Error
	})
	if err != nil {
		writeDBError(c, err)
		return
	}
	reply := gin.H{"status": status}
	if assignedCatID != nil {
		reply["cat_id"] = *assignedCatID
	}
	c.JSON(http.StatusOK, reply)
}

func acceptSighting(tx *gorm.DB, item *models.CampusCatSighting, overrideMode string, overrideCatID *uint) error {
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
	switch overrideMode {
	case "assign":
		catID := *overrideCatID
		var target models.CampusCat
		if err := tx.Select("id").Take(&target, catID).Error; err != nil {
			return err
		}
		if used[catID] {
			return errCatMergeConflict
		}
		item.CatID = &catID
	case "new_cat":
		catID, err := createCat(tx)
		if err != nil {
			return err
		}
		item.CatID = &catID
	case "ballot":
		expires := time.Now().UTC().Add(ballotLifetime)
		item.Status, item.ExpiresAt = pending, &expires
	default:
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
