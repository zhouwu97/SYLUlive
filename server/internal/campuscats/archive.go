package campuscats

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

type stagedSighting struct {
	LatitudeE3, LongitudeE3 *int
	Observation             string
	Index                   int
	Model                   region
	Crop                    []byte
	Thumb                   []byte
}

func (s *Service) archive(ctx context.Context, key taskKey, photos []stagedSighting, result *recognitionResult, observedAt *time.Time) error {
	return s.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		// 审核、投稿、结算和注销共用投稿人的行锁。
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

		for _, photo := range photos {
			payload, err := json.Marshal(reviewEvidence{
				Candidates: photo.Model.Candidates, NewScore: *photo.Model.NewScore,
				ReferenceComplete: result.ReferenceComplete,
			})
			if err != nil {
				return err
			}
			sighting := models.CampusCatSighting{
				OwnerID: key.owner, Recognition: key.id, Region: photo.Index,
				Status: awaitingReview, Crop: photo.Crop, Thumb: photo.Thumb,
				CampusVerified: true, LatitudeE3: photo.LatitudeE3, LongitudeE3: photo.LongitudeE3,
				Observation: photo.Observation, ObservedAt: observedAt, ReviewData: payload,
			}
			if err := tx.Create(&sighting).Error; err != nil {
				return err
			}
			item := &result.Cats[photo.Index]
			item.Decision, item.SightingID = sighting.Status, sighting.ID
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
		ID           uint       `json:"id"`
		CatID        *uint      `json:"cat_id"`
		CatName      string     `json:"cat_name,omitempty"`
		Status       string     `json:"status"`
		CreatedAt    time.Time  `json:"created_at"`
		ObservedAt   time.Time  `json:"observed_at"`
		ExpiresAt    *time.Time `json:"expires_at,omitempty"`
		Reason       string     `json:"review_reason,omitempty"`
		HasThumb     bool       `json:"-"`
		ThumbnailURL string     `json:"thumbnail_url,omitempty" gorm:"-"`
	}
	items := make([]receipt, 0)
	query := s.db.WithContext(c.Request.Context()).Table("campus_cat_sightings AS item").
		Select("item.id, item.cat_id, COALESCE(cat.name, '') AS cat_name, item.status, item.created_at, COALESCE(item.observed_at, item.created_at) AS observed_at, item.expires_at, item.review_reason AS reason, (item.thumb IS NOT NULL AND octet_length(item.thumb) > 0) AS has_thumb").
		Joins("LEFT JOIN campus_cats AS cat ON cat.id = item.cat_id").
		Where("item.owner_id = ?", c.GetUint("user_id"))
	if status := c.Query("status"); status != "" {
		if status != awaitingReview && status != pending && status != confirmed && status != rejected && status != unresolved {
			writeError(c, http.StatusBadRequest, "campus_cat_invalid_status", "投稿状态无效。")
			return
		}
		query = query.Where("item.status = ?", status)
	}
	if c.Query("sort") == "recent" {
		if after != 0 {
			query = query.Where("item.id < ?", after)
		}
		query = query.Order("item.id DESC")
	} else {
		query = query.Where("item.id > ?", after).Order("item.id")
	}
	if err := query.Limit(pageSize + 1).Scan(&items).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	if len(items) > pageSize {
		items = items[:pageSize]
		next = items[len(items)-1].ID
	}
	for i := range items {
		if items[i].Status == confirmed && items[i].HasThumb {
			items[i].ThumbnailURL = mediaURL("thumb", items[i].ID)
		} else if items[i].HasThumb && (items[i].Status == awaitingReview || items[i].Status == pending) {
			items[i].ThumbnailURL = fmt.Sprintf("/api/campus-cats/sightings/%d/thumb", items[i].ID)
		}
	}
	c.JSON(http.StatusOK, gin.H{"sightings": items, "next_after_id": next})
}

func (s *Service) ownSightingThumb(c *gin.Context) {
	id, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	var sighting models.CampusCatSighting
	if err := s.db.WithContext(c.Request.Context()).Select("thumb").
		Where("id = ? AND owner_id = ? AND status IN ?", id, c.GetUint("user_id"), []string{awaitingReview, pending, confirmed}).
		Take(&sighting).Error; err != nil {
		writeDBError(c, err)
		return
	}
	if len(sighting.Thumb) == 0 {
		writeDBError(c, gorm.ErrRecordNotFound)
		return
	}
	writeJPEG(c, sighting.Thumb)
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
