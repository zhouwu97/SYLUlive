package campuscats

import (
	"context"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
)

const pageSize = 40

type catCard struct {
	ID           uint      `json:"id"`
	Name         string    `json:"name"`
	LastSeen     time.Time `json:"last_seen"`
	Sightings    int       `json:"sightings"`
	SightingID   uint      `json:"-"`
	PhotoURL     string    `json:"photo_url"`
	ThumbnailURL string    `json:"thumbnail_url"`
}

type publicSighting struct {
	ID         uint      `json:"id"`
	ObservedAt time.Time `json:"observed_at"`
	PhotoURL   string    `json:"photo_url"`
	ThumbURL   string    `json:"thumbnail_url"`
}

func overview(db *gorm.DB) *gorm.DB {
	// 同一个窗口查询选封面和总数，避免序列化时逐档案查库。
	rows := db.Table("campus_cat_sightings").
		Select("cat_id, id AS sighting_id, created_at AS last_seen, COUNT(*) OVER (PARTITION BY cat_id) AS sightings, ROW_NUMBER() OVER (PARTITION BY cat_id ORDER BY created_at DESC, id DESC) AS rank").
		Where("status = ?", confirmed)
	return db.Table("(?) AS last", rows).
		Select("cat.id, cat.name, last.last_seen, last.sightings, last.sighting_id").
		Joins("JOIN campus_cats AS cat ON cat.id = last.cat_id").Where("last.rank = 1")
}

func (s *Service) references(ctx context.Context) ([]reference, bool, error) {
	db := s.db.WithContext(ctx)
	last := overview(db).Select("cat.id, cat.name, last.sighting_id, last.last_seen").
		Order("last.last_seen DESC, cat.id DESC").Limit(maxReferences + 1)
	var refs []reference
	err := db.Table("(?) AS ref", last).Select("ref.id, ref.name, media.thumb").
		Joins("JOIN campus_cat_sightings AS media ON media.id = ref.sighting_id").
		Order("ref.last_seen DESC, ref.id DESC").Scan(&refs).Error
	if len(refs) > maxReferences {
		return refs[:maxReferences], false, err
	}
	return refs, true, err
}

func (s *Service) home(c *gin.Context) {
	after, ok := cursor(c)
	if !ok {
		return
	}
	db := s.db.WithContext(c.Request.Context())
	cats := make([]catCard, 0)
	if err := overview(db).Where("cat.id > ?", after).Order("cat.id").
		Limit(pageSize + 1).Scan(&cats).Error; err != nil {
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

	var catCount, activityCount, pendingCount int64
	if err := db.Model(&models.CampusCatSighting{}).Where("status = ?", confirmed).
		Distinct("cat_id").Count(&catCount).Error; err != nil {
		writeDBError(c, err)
		return
	}
	if err := db.Model(&models.CampusCatSighting{}).Where("status = ? AND created_at > ?", confirmed, time.Now().Add(-30*24*time.Hour)).
		Distinct("cat_id").Count(&activityCount).Error; err != nil {
		writeDBError(c, err)
		return
	}
	if err := db.Model(&models.CampusCatSighting{}).Where("status = ? AND expires_at > ?", pending, time.Now()).
		Count(&pendingCount).Error; err != nil {
		writeDBError(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{
		"cats": cats, "next_after_id": next,
		"stats": gin.H{"cats": catCount, "active": activityCount, "pending": pendingCount},
	})
}

func (s *Service) detail(c *gin.Context) {
	id, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	after, ok := cursor(c)
	if !ok {
		return
	}
	db := s.db.WithContext(c.Request.Context())
	var cat catCard
	if err := overview(db).Where("cat.id = ?", id).Take(&cat).Error; err != nil {
		writeDBError(c, err)
		return
	}
	cat.setMedia()
	sightings := make([]publicSighting, 0)
	if err := db.Model(&models.CampusCatSighting{}).
		Select("id, created_at AS observed_at").Where("cat_id = ? AND status = ? AND id > ?", id, confirmed, after).
		Order("id").Limit(pageSize + 1).Scan(&sightings).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	if len(sightings) > pageSize {
		sightings = sightings[:pageSize]
		next = sightings[len(sightings)-1].ID
	}
	for i := range sightings {
		sightings[i].PhotoURL = mediaURL("crop", sightings[i].ID)
		sightings[i].ThumbURL = mediaURL("thumb", sightings[i].ID)
	}
	c.JSON(http.StatusOK, gin.H{"cat": cat, "sightings": sightings, "next_after_id": next})
}

func (card *catCard) setMedia() {
	card.PhotoURL = mediaURL("crop", card.SightingID)
	card.ThumbnailURL = mediaURL("thumb", card.SightingID)
}

func mediaURL(kind string, id uint) string {
	return fmt.Sprintf("/cats/media/%s/%d.jpg", kind, id)
}

func (s *Service) publicPhoto(c *gin.Context) {
	file := c.Param("file")
	kind := c.Param("kind")
	if !strings.HasSuffix(file, ".jpg") || (kind != "crop" && kind != "thumb") {
		c.Status(http.StatusNotFound)
		return
	}
	id, ok := pathID(c, strings.TrimSuffix(file, ".jpg"))
	if !ok {
		return
	}
	var sighting models.CampusCatSighting
	if err := s.db.WithContext(c.Request.Context()).Select(kind).
		Where("id = ? AND status = ?", id, confirmed).Take(&sighting).Error; err != nil {
		writeDBError(c, err)
		return
	}
	c.Header("Cache-Control", "no-store")
	if kind == "thumb" {
		writeJPEG(c, sighting.Thumb)
		return
	}
	writeJPEG(c, sighting.Crop)
}

func writeJPEG(c *gin.Context, data []byte) {
	c.Header("X-Content-Type-Options", "nosniff")
	if c.Request.Method == http.MethodHead {
		c.Header("Content-Type", "image/jpeg")
		c.Header("Content-Length", strconv.Itoa(len(data)))
		c.Status(http.StatusOK)
		return
	}
	c.Data(http.StatusOK, "image/jpeg", data)
}

func pathID(c *gin.Context, raw string) (uint, bool) {
	id, err := strconv.ParseUint(raw, 10, 63)
	if err != nil || id == 0 {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_id", "编号无效。")
		return 0, false
	}
	return uint(id), true
}

func cursor(c *gin.Context) (uint, bool) {
	if raw := c.Query("after_id"); raw != "" && raw != "0" {
		return pathID(c, raw)
	}
	return 0, true
}

func checkAccount(db *gorm.DB, id uint, lock bool) error {
	if lock {
		db = db.Clauses(clause.Locking{Strength: "UPDATE"})
	}
	var user models.User
	return db.Select("id").Where("id = ? AND (account_status = 'active' OR account_status = '') AND legal_consent_revoked_at IS NULL", id).
		Take(&user).Error
}
