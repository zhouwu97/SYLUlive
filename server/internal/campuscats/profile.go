package campuscats

import (
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
)

type catProfileInput struct {
	Name     string `json:"name"`
	Aliases  string `json:"aliases"`
	Coat     string `json:"coat"`
	Area     string `json:"area"`
	Neutered string `json:"neutered"`
	Summary  string `json:"summary"`
	Note     string `json:"note"`
}

func sanitizeProfileInput(raw catProfileInput, allowEmptyNeutered bool) (catProfileInput, bool) {
	out := catProfileInput{
		Name:     strings.TrimSpace(raw.Name),
		Aliases:  strings.TrimSpace(raw.Aliases),
		Coat:     strings.TrimSpace(raw.Coat),
		Area:     strings.TrimSpace(raw.Area),
		Neutered: strings.TrimSpace(raw.Neutered),
		Summary:  strings.TrimSpace(raw.Summary),
		Note:     strings.TrimSpace(raw.Note),
	}
	if utf8.RuneCountInString(out.Name) > 40 ||
		utf8.RuneCountInString(out.Aliases) > 120 ||
		utf8.RuneCountInString(out.Coat) > 40 ||
		utf8.RuneCountInString(out.Area) > 80 ||
		utf8.RuneCountInString(out.Summary) > 300 ||
		utf8.RuneCountInString(out.Note) > 200 {
		return out, false
	}
	switch out.Neutered {
	case "unknown", "yes", "no":
	case "":
		if !allowEmptyNeutered {
			out.Neutered = "unknown"
		}
	default:
		return out, false
	}
	return out, true
}

func (s *Service) createSuggestion(c *gin.Context) {
	catID, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	var raw catProfileInput
	if err := c.ShouldBindJSON(&raw); err != nil {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_suggestion", "请检查提交的猫咪资料格式。")
		return
	}
	input, valid := sanitizeProfileInput(raw, true)
	if !valid || (input.Name == "" && input.Aliases == "" && input.Coat == "" &&
		input.Area == "" && input.Neutered == "" && input.Summary == "") {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_suggestion", "请至少填写一项有效的命名或特征资料，并控制字数在限制内。")
		return
	}
	userID := c.GetUint("user_id")
	var created models.CampusCatProfileSuggestion
	err := s.db.WithContext(c.Request.Context()).Transaction(func(tx *gorm.DB) error {
		if err := checkAccount(tx, userID, true); err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errAccountUnavailable
			}
			return err
		}
		var visible int64
		if err := tx.Model(&models.CampusCatSighting{}).
			Where("campus_verified AND cat_id = ? AND status = ?", catID, confirmed).Count(&visible).Error; err != nil {
			return err
		}
		if visible == 0 {
			return gorm.ErrRecordNotFound
		}
		var existingPending int64
		if err := tx.Model(&models.CampusCatProfileSuggestion{}).
			Where("owner_id = ? AND cat_id = ? AND status = ?", userID, catID, suggestionPending).
			Count(&existingPending).Error; err != nil {
			return err
		}
		if existingPending > 0 {
			return errPendingSuggestionExists
		}
		created = models.CampusCatProfileSuggestion{
			CatID:            catID,
			OwnerID:          userID,
			ProposedName:     input.Name,
			ProposedAliases:  input.Aliases,
			ProposedCoat:     input.Coat,
			ProposedArea:     input.Area,
			ProposedNeutered: input.Neutered,
			ProposedSummary:  input.Summary,
			Note:             input.Note,
			Status:           suggestionPending,
		}
		return tx.Create(&created).Error
	})
	if err != nil {
		writeDBError(c, err)
		return
	}
	c.JSON(http.StatusCreated, gin.H{"id": created.ID, "status": created.Status})
}

func (s *Service) ownSuggestions(c *gin.Context) {
	after, ok := cursor(c)
	if !ok {
		return
	}
	type row struct {
		ID               uint       `json:"id"`
		CatID            uint       `json:"cat_id"`
		CatName          string     `json:"cat_name"`
		ProposedName     string     `json:"proposed_name,omitempty"`
		ProposedAliases  string     `json:"proposed_aliases,omitempty"`
		ProposedCoat     string     `json:"proposed_coat,omitempty"`
		ProposedArea     string     `json:"proposed_area,omitempty"`
		ProposedNeutered string     `json:"proposed_neutered,omitempty"`
		ProposedSummary  string     `json:"proposed_summary,omitempty"`
		Note             string     `json:"note,omitempty"`
		Status           string     `json:"status"`
		ReviewReason     string     `json:"review_reason,omitempty"`
		CreatedAt        time.Time  `json:"created_at"`
		ReviewedAt       *time.Time `json:"reviewed_at,omitempty"`
	}
	items := make([]row, 0)
	query := s.db.WithContext(c.Request.Context()).Table("campus_cat_profile_suggestions AS sug").
		Select("sug.id, sug.cat_id, COALESCE(cat.name, '') AS cat_name, sug.proposed_name, sug.proposed_aliases, sug.proposed_coat, sug.proposed_area, sug.proposed_neutered, sug.proposed_summary, sug.note, sug.status, sug.review_reason, sug.created_at, sug.reviewed_at").
		Joins("LEFT JOIN campus_cats AS cat ON cat.id = sug.cat_id").
		Where("sug.owner_id = ?", c.GetUint("user_id"))
	if after != 0 {
		query = query.Where("sug.id < ?", after)
	}
	if err := query.Order("sug.id DESC").Limit(pageSize + 1).Scan(&items).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	if len(items) > pageSize {
		items = items[:pageSize]
		next = items[len(items)-1].ID
	}
	c.JSON(http.StatusOK, gin.H{"suggestions": items, "next_after_id": next})
}

func (s *Service) adminSuggestions(c *gin.Context) {
	after, ok := cursor(c)
	if !ok {
		return
	}
	type row struct {
		ID               uint      `json:"id"`
		CatID            uint      `json:"cat_id"`
		CurrentName      string    `json:"current_name"`
		CurrentAliases   string    `json:"current_aliases"`
		CurrentCoat      string    `json:"current_coat"`
		CurrentArea      string    `json:"current_area"`
		CurrentNeutered  string    `json:"current_neutered"`
		CurrentSummary   string    `json:"current_summary"`
		ProposedName     string    `json:"proposed_name,omitempty"`
		ProposedAliases  string    `json:"proposed_aliases,omitempty"`
		ProposedCoat     string    `json:"proposed_coat,omitempty"`
		ProposedArea     string    `json:"proposed_area,omitempty"`
		ProposedNeutered string    `json:"proposed_neutered,omitempty"`
		ProposedSummary  string    `json:"proposed_summary,omitempty"`
		Note             string    `json:"note,omitempty"`
		OwnerNickname    string    `json:"owner_nickname"`
		CreatedAt        time.Time `json:"created_at"`
		ThumbnailURL     string    `json:"thumbnail_url,omitempty" gorm:"-"`
	}
	db := s.db.WithContext(c.Request.Context())
	items := make([]row, 0)
	if err := db.Table("campus_cat_profile_suggestions AS sug").
		Select("sug.id, sug.cat_id, cat.name AS current_name, cat.aliases AS current_aliases, cat.coat AS current_coat, cat.area AS current_area, cat.neutered AS current_neutered, cat.summary AS current_summary, sug.proposed_name, sug.proposed_aliases, sug.proposed_coat, sug.proposed_area, sug.proposed_neutered, sug.proposed_summary, sug.note, COALESCE(usr.nickname, '') AS owner_nickname, sug.created_at").
		Joins("JOIN campus_cats AS cat ON cat.id = sug.cat_id").
		Joins("LEFT JOIN users AS usr ON usr.id = sug.owner_id").
		Where("sug.status = ? AND sug.id > ?", suggestionPending, after).
		Order("sug.id").Limit(pageSize + 1).Scan(&items).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	if len(items) > pageSize {
		items = items[:pageSize]
		next = items[len(items)-1].ID
	}
	if len(items) > 0 {
		catIDs := make([]uint, 0, len(items))
		for _, item := range items {
			catIDs = append(catIDs, item.CatID)
		}
		var covers []catCard
		if err := overview(db).Select("cat.id, last.sighting_id").Where("cat.id IN ?", catIDs).Scan(&covers).Error; err == nil {
			thumbByCat := make(map[uint]string, len(covers))
			for _, cover := range covers {
				thumbByCat[cover.ID] = mediaURL("thumb", cover.SightingID)
			}
			for i := range items {
				items[i].ThumbnailURL = thumbByCat[items[i].CatID]
			}
		}
	}
	c.JSON(http.StatusOK, gin.H{"items": items, "next_after_id": next})
}

func (s *Service) reviewSuggestion(c *gin.Context) {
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
	adminID := c.GetUint("user_id")
	status := suggestionRejected
	now := time.Now().UTC()
	err = s.db.WithContext(c.Request.Context()).Transaction(func(tx *gorm.DB) error {
		var admin models.User
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Select("id", "role", "nickname").
			Where("id = ? AND role IN ? AND (account_status = 'active' OR account_status = '') AND legal_consent_revoked_at IS NULL",
				adminID, []models.Role{models.RoleAdmin, models.RoleSuperAdmin}).Take(&admin).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errAccountUnavailable
			}
			return err
		}
		var sug models.CampusCatProfileSuggestion
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Take(&sug, id).Error; err != nil {
			return err
		}
		if sug.Status != suggestionPending {
			return errSuggestionClosed
		}
		var cat models.CampusCat
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Take(&cat, sug.CatID).Error; err != nil {
			return err
		}
		action := "驳回校园猫资料建议"
		detail := reason
		if input.Action == "approve" {
			action = "通过校园猫资料建议"
			status = suggestionApproved
			updates := map[string]any{"updated_at": now}
			if sug.ProposedName != "" {
				updates["name"] = sug.ProposedName
				cat.Name = sug.ProposedName
			}
			if sug.ProposedAliases != "" {
				updates["aliases"] = sug.ProposedAliases
			}
			if sug.ProposedCoat != "" {
				updates["coat"] = sug.ProposedCoat
			}
			if sug.ProposedArea != "" {
				updates["area"] = sug.ProposedArea
			}
			if sug.ProposedNeutered != "" {
				updates["neutered"] = sug.ProposedNeutered
			}
			if sug.ProposedSummary != "" {
				updates["summary"] = sug.ProposedSummary
			}
			if err := tx.Model(&cat).Updates(updates).Error; err != nil {
				return err
			}
			if detail == "" {
				detail = fmt.Sprintf("更新档案 #%d (%s)", cat.ID, cat.Name)
			}
			if err := notifyCatOwner(tx, sug.OwnerID, sug.CatID, fmt.Sprintf("cat:suggestion:%d:approved", sug.ID),
				fmt.Sprintf("你为「%s」提交的命名/资料建议已通过审核并生效", cat.Name)); err != nil {
				return err
			}
		} else {
			if err := notifyCatOwner(tx, sug.OwnerID, sug.CatID, fmt.Sprintf("cat:suggestion:%d:rejected", sug.ID),
				fmt.Sprintf("你为「%s」提交的命名/资料建议未通过审核：%s", cat.Name, reason)); err != nil {
				return err
			}
		}
		if err := tx.Model(&sug).Updates(map[string]any{
			"status": status, "review_reason": reason, "reviewed_by": &adminID, "reviewed_at": &now,
		}).Error; err != nil {
			return err
		}
		return tx.Create(&models.AdminLog{
			AdminID: adminID, AdminName: admin.Nickname, Action: action,
			Target: fmt.Sprintf("校园猫资料建议 #%d", sug.ID), Detail: detail,
		}).Error
	})
	if err != nil {
		writeDBError(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"status": status})
}

func (s *Service) adminCats(c *gin.Context) {
	after, ok := cursor(c)
	if !ok {
		return
	}
	db := s.db.WithContext(c.Request.Context())
	query := overview(db)
	if term := strings.TrimSpace(c.Query("q")); term != "" {
		number := strings.TrimPrefix(term, "#")
		if id, err := strconv.ParseUint(number, 10, 63); err == nil && id != 0 {
			query = query.Where("cat.id = ?", id)
		} else {
			query = query.Where(
				"strpos(lower(cat.name), lower(?)) > 0 OR strpos(lower(cat.aliases), lower(?)) > 0 OR strpos(lower(cat.coat), lower(?)) > 0 OR strpos(lower(cat.area), lower(?)) > 0",
				term, term, term, term,
			)
		}
	}
	cats := make([]catCard, 0)
	if err := query.Where("cat.id > ?", after).Order("cat.id").Limit(pageSize + 1).Scan(&cats).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	if len(cats) > pageSize {
		cats = cats[:pageSize]
		next = cats[len(cats)-1].ID
	}
	for i := range cats {
		cats[i].setMedia()
	}
	c.JSON(http.StatusOK, gin.H{"cats": cats, "next_after_id": next})
}

func (s *Service) adminCatSightings(c *gin.Context) {
	catID, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	type row struct {
		ID           uint      `json:"id"`
		ObservedAt   time.Time `json:"observed_at"`
		CreatedAt    time.Time `json:"created_at"`
		PhotoURL     string    `json:"photo_url" gorm:"-"`
		ThumbnailURL string    `json:"thumbnail_url" gorm:"-"`
	}
	items := make([]row, 0)
	after, ok := cursor(c)
	if !ok {
		return
	}
	q := s.db.WithContext(c.Request.Context()).Model(&models.CampusCatSighting{}).
		Select("id, "+observedTime+" AS observed_at, created_at").
		Where("campus_verified AND cat_id = ? AND status = ?", catID, confirmed)
	q, ok = orderSightings(c, q, true, after, observedTime, "id")
	if !ok {
		return
	}
	if err := q.Limit(pageSize + 1).Scan(&items).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	var seen *time.Time
	if len(items) > pageSize {
		items = items[:pageSize]
		last := items[len(items)-1]
		next = last.ID
		seen = &last.ObservedAt
	}
	for i := range items {
		items[i].PhotoURL = mediaURL("crop", items[i].ID)
		items[i].ThumbnailURL = mediaURL("thumb", items[i].ID)
	}
	c.JSON(http.StatusOK, gin.H{"items": items, "next_after_id": next, "next_after_seen": seen})
}

func (s *Service) adminUpdateCat(c *gin.Context) {
	id, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	var raw catProfileInput
	if err := c.ShouldBindJSON(&raw); err != nil {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_profile", "档案资料格式无效。")
		return
	}
	input, valid := sanitizeProfileInput(raw, false)
	if !valid || input.Name == "" {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_profile", "猫咪名称不能为空，且各字段须在字数限制内。")
		return
	}
	adminID := c.GetUint("user_id")
	var updated models.CampusCat
	err := s.db.WithContext(c.Request.Context()).Transaction(func(tx *gorm.DB) error {
		var admin models.User
		if err := tx.Select("id", "role", "nickname").
			Where("id = ? AND role IN ? AND (account_status = 'active' OR account_status = '') AND legal_consent_revoked_at IS NULL",
				adminID, []models.Role{models.RoleAdmin, models.RoleSuperAdmin}).Take(&admin).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errAccountUnavailable
			}
			return err
		}
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Take(&updated, id).Error; err != nil {
			return err
		}
		updated.Name = input.Name
		updated.Aliases = input.Aliases
		updated.Coat = input.Coat
		updated.Area = input.Area
		updated.Neutered = input.Neutered
		updated.Summary = input.Summary
		updated.UpdatedAt = time.Now().UTC()
		if err := tx.Model(&updated).Updates(map[string]any{
			"name": updated.Name, "aliases": updated.Aliases, "coat": updated.Coat,
			"area": updated.Area, "neutered": updated.Neutered, "summary": updated.Summary,
			"updated_at": updated.UpdatedAt,
		}).Error; err != nil {
			return err
		}
		return tx.Create(&models.AdminLog{
			AdminID: adminID, AdminName: admin.Nickname, Action: "编辑校园猫档案",
			Target: fmt.Sprintf("校园猫 #%d", updated.ID), Detail: updated.Name,
		}).Error
	})
	if err != nil {
		writeDBError(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{
		"id": updated.ID, "name": updated.Name, "aliases": updated.Aliases,
		"coat": updated.Coat, "area": updated.Area, "neutered": updated.Neutered, "summary": updated.Summary,
	})
}

func (s *Service) adminMergeCat(c *gin.Context) {
	sourceID, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	var input struct {
		TargetCatID uint `json:"target_cat_id"`
	}
	if err := c.ShouldBindJSON(&input); err != nil || input.TargetCatID == 0 || input.TargetCatID == sourceID {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_merge", "请选择不同的目标档案编号。")
		return
	}
	adminID := c.GetUint("user_id")
	err := s.db.WithContext(c.Request.Context()).Transaction(func(tx *gorm.DB) error {
		if err := lockCatIdentities(tx, true); err != nil {
			return err
		}
		var admin models.User
		if err := tx.Select("id", "role", "nickname").
			Where("id = ? AND role IN ? AND (account_status = 'active' OR account_status = '') AND legal_consent_revoked_at IS NULL",
				adminID, []models.Role{models.RoleAdmin, models.RoleSuperAdmin}).Take(&admin).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errAccountUnavailable
			}
			return err
		}
		// 固定主键顺序加锁，防止并发互合并死锁。
		var cats []models.CampusCat
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Where("id IN ?", []uint{sourceID, input.TargetCatID}).Order("id").Find(&cats).Error; err != nil {
			return err
		}
		if len(cats) != 2 {
			return gorm.ErrRecordNotFound
		}
		// 同一张照片不能有两个区域归属同一档案（uq_campus_cat_identity）。
		var conflicts int64
		if err := tx.Table("campus_cat_sightings AS src").
			Joins("JOIN campus_cat_sightings AS dst ON dst.owner_id = src.owner_id AND dst.recognition = src.recognition AND dst.cat_id = ?", input.TargetCatID).
			Where("src.cat_id = ?", sourceID).Count(&conflicts).Error; err != nil {
			return err
		}
		if conflicts > 0 {
			return errCatMergeConflict
		}
		if err := tx.Model(&models.CampusCatSighting{}).Where("cat_id = ?", sourceID).
			Update("cat_id", input.TargetCatID).Error; err != nil {
			return err
		}
		// 一人一票的主键不变，先迁移选票再删重复选项，避免外键级联丢票。
		if err := tx.Exec(`UPDATE campus_cat_votes AS v SET option_id=dst.id
            FROM campus_cat_options AS src JOIN campus_cat_options AS dst ON dst.sighting_id=src.sighting_id
            WHERE v.option_id=src.id AND src.cat_id=? AND dst.cat_id=?`, sourceID, input.TargetCatID).Error; err != nil {
			return err
		}
		if err := tx.Exec(`DELETE FROM campus_cat_options AS src USING campus_cat_options AS dst
            WHERE src.sighting_id=dst.sighting_id AND src.cat_id=? AND dst.cat_id=?`, sourceID, input.TargetCatID).Error; err != nil {
			return err
		}
		if err := tx.Model(&models.CampusCatOption{}).Where("cat_id = ?", sourceID).
			Update("cat_id", input.TargetCatID).Error; err != nil {
			return err
		}
		if err := tx.Model(&models.CampusCatProfileSuggestion{}).Where("cat_id = ?", sourceID).
			Update("cat_id", input.TargetCatID).Error; err != nil {
			return err
		}
		if err := tx.Model(&models.CampusCatMerge{}).Where("target_id = ?", sourceID).Update("target_id", input.TargetCatID).Error; err != nil {
			return err
		}
		if err := tx.Create(&models.CampusCatMerge{SourceID: sourceID, TargetID: input.TargetCatID}).Error; err != nil {
			return err
		}
		if err := tx.Delete(&models.CampusCat{}, sourceID).Error; err != nil {
			return err
		}
		return tx.Create(&models.AdminLog{
			AdminID: adminID, AdminName: admin.Nickname, Action: "合并校园猫档案",
			Target: fmt.Sprintf("校园猫 #%d -> #%d", sourceID, input.TargetCatID),
		}).Error
	})
	if err != nil {
		writeDBError(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"merged_into": input.TargetCatID})
}

func (s *Service) adminDeleteSighting(c *gin.Context) {
	id, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	var input struct {
		Reason string `json:"reason"`
	}
	_ = c.ShouldBindJSON(&input)
	reason := strings.TrimSpace(input.Reason)
	if utf8.RuneCountInString(reason) > 300 {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_review", "下架原因最多 300 字。")
		return
	}
	if reason == "" {
		reason = "管理员下架公开目击"
	}
	adminID := c.GetUint("user_id")
	err := s.db.WithContext(c.Request.Context()).Transaction(func(tx *gorm.DB) error {
		var admin models.User
		if err := tx.Select("id", "role", "nickname").
			Where("id = ? AND role IN ? AND (account_status = 'active' OR account_status = '') AND legal_consent_revoked_at IS NULL",
				adminID, []models.Role{models.RoleAdmin, models.RoleSuperAdmin}).Take(&admin).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errAccountUnavailable
			}
			return err
		}
		var item models.CampusCatSighting
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Select("id", "owner_id", "status", "cat_id").Take(&item, id).Error; err != nil {
			return err
		}
		if item.Status != confirmed && item.Status != pending {
			return errReviewClosed
		}
		if err := tx.Model(&item).Updates(map[string]any{
			"status": rejected, "cat_id": nil, "expires_at": nil,
			"review_reason": reason, "review_data": nil, "observation": "", "latitude_e3": nil, "longitude_e3": nil, "crop": nil, "thumb": nil,
		}).Error; err != nil {
			return err
		}
		if err := tx.Where("sighting_id = ?", item.ID).Delete(&models.CampusCatOption{}).Error; err != nil {
			return err
		}
		if err := notifyCatOwner(tx, item.OwnerID, item.ID, fmt.Sprintf("cat:takedown:%d", item.ID),
			"你的校园猫公开目击已被管理员下架："+reason); err != nil {
			return err
		}
		return tx.Create(&models.AdminLog{
			AdminID: adminID, AdminName: admin.Nickname, Action: "下架校园猫目击",
			Target: fmt.Sprintf("校园猫目击 #%d", item.ID), Detail: reason,
		}).Error
	})
	if err != nil {
		writeDBError(c, err)
		return
	}
	c.Status(http.StatusNoContent)
}
