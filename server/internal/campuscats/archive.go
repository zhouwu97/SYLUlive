package campuscats

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

type stagedSighting struct {
	Index int
	Model region
	Crop  []byte
	Thumb []byte
}

func (s *Service) archive(ctx context.Context, key taskKey, photos []stagedSighting, result *recognitionResult) error {
	return s.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		// 归档、结算和注销共用提交账号的行锁，使同一张照片的猫档案分配串行。
		if err := checkAccount(tx, key.owner, true); err != nil {
			return err
		}
		var existing []models.CampusCatSighting
		if err := tx.Select("id", "region", "cat_id", "status").
			Where("owner_id = ? AND recognition = ?", key.owner, key.id).Find(&existing).Error; err != nil {
			return err
		}
		if len(existing) > 0 {
			for _, row := range existing {
				if row.Region >= len(result.Cats) {
					continue
				}
				item := &result.Cats[row.Region]
				item.SightingID, item.CatID, item.Decision = row.ID, row.CatID, row.Status
			}
			return nil
		}

		used := make(map[uint]bool, len(photos))
		for _, photo := range photos {
			sighting := models.CampusCatSighting{
				OwnerID: key.owner, Recognition: key.id, Region: photo.Index,
				Status: confirmed, Crop: photo.Crop, Thumb: photo.Thumb,
			}
			options := availableCandidates(photo.Model.Candidates, used)
			newScore := *photo.Model.NewScore
			decision := "ballot"
			switch {
			case len(options) > 0 && len(photo.Model.Candidates) > 0 &&
				options[0].ID == photo.Model.Candidates[0].ID && options[0].Score >= 0.70 && options[0].Score >= newScore:
				sighting.CatID = &options[0].ID
				decision = "attach"
			case result.ReferenceComplete && newScore >= 0.80 &&
				(len(photo.Model.Candidates) == 0 || newScore > photo.Model.Candidates[0].Score):
				catID, err := createCat(tx)
				if err != nil {
					return err
				}
				sighting.CatID = &catID
				decision = "new"
			default:
				expires := time.Now().UTC().Add(ballotLifetime)
				sighting.Status, sighting.ExpiresAt = pending, &expires
			}
			if err := tx.Create(&sighting).Error; err != nil {
				return err
			}
			if sighting.Status == pending {
				scored := make([]models.CampusCatOption, 0, len(options)+1)
				for _, option := range options {
					scored = append(scored, models.CampusCatOption{SightingID: sighting.ID, CatID: &option.ID, Score: option.Score})
				}
				scored = append(scored, models.CampusCatOption{SightingID: sighting.ID, Score: newScore})
				if err := tx.Create(&scored).Error; err != nil {
					return err
				}
			} else {
				used[*sighting.CatID] = true
			}
			item := &result.Cats[photo.Index]
			item.Decision, item.SightingID, item.CatID = decision, sighting.ID, sighting.CatID
		}
		return nil
	})
}

func availableCandidates(candidates []candidate, used map[uint]bool) []candidate {
	options := make([]candidate, 0, len(candidates))
	for _, option := range candidates {
		if !used[option.ID] {
			options = append(options, option)
		}
	}
	return options
}

func createCat(tx *gorm.DB) (uint, error) {
	cat := models.CampusCat{Name: "校园猫"}
	if err := tx.Create(&cat).Error; err != nil {
		return 0, err
	}
	return cat.ID, tx.Model(&cat).Update("name", fmt.Sprintf("校园猫 #%d", cat.ID)).Error
}

func (s *Service) ownSightings(c *gin.Context) {
	after, ok := cursor(c)
	if !ok {
		return
	}
	type receipt struct {
		ID        uint      `json:"id"`
		CatID     *uint     `json:"cat_id"`
		Status    string    `json:"status"`
		CreatedAt time.Time `json:"created_at"`
	}
	items := make([]receipt, 0)
	if err := s.db.WithContext(c.Request.Context()).Model(&models.CampusCatSighting{}).
		Select("id", "cat_id", "status", "created_at").
		Where("owner_id = ? AND id > ?", c.GetUint("user_id"), after).Order("id").
		Limit(pageSize + 1).Scan(&items).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	if len(items) > pageSize {
		items = items[:pageSize]
		next = items[len(items)-1].ID
	}
	c.JSON(http.StatusOK, gin.H{"sightings": items, "next_after_id": next})
}

func (s *Service) withdraw(c *gin.Context) {
	id, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	userID := c.GetUint("user_id")
	err := s.db.WithContext(c.Request.Context()).Transaction(func(tx *gorm.DB) error {
		if err := checkAccount(tx, userID, true); err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errAccountUnavailable
			}
			return err
		}
		deleted := tx.Where("owner_id = ? AND id = ?", userID, id).Delete(&models.CampusCatSighting{})
		if deleted.Error == nil && deleted.RowsAffected == 0 {
			return gorm.ErrRecordNotFound
		}
		return deleted.Error
	})
	if err != nil {
		writeDBError(c, err)
		return
	}
	c.Status(http.StatusNoContent)
}
