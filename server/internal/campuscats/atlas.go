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
const observedTime = "COALESCE(observed_at, created_at)"

type catCard struct {
	ID           uint      `json:"id"`
	Name         string    `json:"name"`
	Aliases      string    `json:"aliases,omitempty"`
	Coat         string    `json:"coat,omitempty"`
	Area         string    `json:"area,omitempty"`
	Neutered     string    `json:"neutered,omitempty"`
	Summary      string    `json:"summary,omitempty"`
	LastSeen     time.Time `json:"last_seen"`
	Sightings    int       `json:"sightings"`
	SightingID   uint      `json:"-"`
	PhotoURL     string    `json:"photo_url"`
	ThumbnailURL string    `json:"thumbnail_url"`
}

type publicSighting struct {
	LatitudeE3  *int      `json:"lat_e3,omitempty"`
	LongitudeE3 *int      `json:"lon_e3,omitempty"`
	CatID       uint      `json:"cat_id,omitempty"`
	CatName     string    `json:"cat_name,omitempty"`
	Observation string    `json:"observation,omitempty"`
	ID          uint      `json:"id"`
	ObservedAt  time.Time `json:"observed_at"`
	PhotoURL    string    `json:"photo_url"`
	ThumbURL    string    `json:"thumbnail_url"`
}

func overview(db *gorm.DB) *gorm.DB {
	// 同一个窗口查询选封面和总数，避免序列化时逐档案查库。
	rows := db.Table("campus_cat_sightings").
		Select("cat_id, id AS sighting_id, "+observedTime+" AS last_seen, COUNT(*) OVER (PARTITION BY cat_id) AS sightings, ROW_NUMBER() OVER (PARTITION BY cat_id ORDER BY "+observedTime+" DESC, id DESC) AS rank").
		Where("campus_verified AND status = ?", confirmed)
	return db.Table("(?) AS last", rows).
		Select("cat.id, cat.name, cat.aliases, cat.coat, cat.area, cat.neutered, cat.summary, last.last_seen, last.sightings, last.sighting_id").
		Joins("JOIN campus_cats AS cat ON cat.id = last.cat_id").Where("last.rank = 1")
}

func (s *Service) references(ctx context.Context, preferred uint) ([]reference, bool, error) {
	db := s.db.WithContext(ctx)
	order := func(id, seen string) clause.OrderBy {
		return clause.OrderBy{Expression: clause.Expr{
			SQL:  "CASE WHEN " + id + " = ? THEN 0 ELSE 1 END, " + seen + " DESC, " + id + " DESC",
			Vars: []any{preferred},
		}}
	}
	last := overview(db).Select("cat.id, cat.name, last.sighting_id, last.last_seen").
		Clauses(order("cat.id", "last.last_seen")).
		Limit(maxReferences + 1)
	var refs []reference
	err := db.Table("(?) AS ref", last).Select("ref.id, ref.name, ref.sighting_id, media.thumb").
		Joins("JOIN campus_cat_sightings AS media ON media.id = ref.sighting_id").
		Clauses(order("ref.id", "ref.last_seen")).
		Scan(&refs).Error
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
	if coat := strings.TrimSpace(c.Query("coat")); coat != "" {
		query = query.Where("cat.coat = ?", coat)
	}
	if raw := c.Query("ids"); raw != "" {
		values := strings.Split(raw, ",")
		if len(values) > 200 {
			writeError(c, http.StatusBadRequest, "campus_cat_invalid_id", "请分批读取收藏档案。")
			return
		}
		ids := make([]uint, 0, len(values))
		for _, value := range values {
			id, valid := pathID(c, value)
			if !valid {
				return
			}
			ids = append(ids, id)
		}
		query = query.Where("cat.id IN ?", ids)
	}
	recent := c.Query("sort") == "recent"
	query, ok = orderSightings(c, query, recent, after, "last.last_seen", "cat.id")
	if !ok {
		return
	}
	cats := make([]catCard, 0)
	if err := query.Limit(pageSize + 1).Scan(&cats).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	var nextSeen *time.Time
	if len(cats) > pageSize {
		cats = cats[:pageSize]
		next = cats[len(cats)-1].ID
		if recent {
			nextSeen = &cats[len(cats)-1].LastSeen
		}
	}
	for i := range cats {
		cats[i].setMedia()
	}

	var catCount, activityCount, pendingCount int64
	if err := db.Model(&models.CampusCatSighting{}).Where("campus_verified AND status = ?", confirmed).
		Distinct("cat_id").Count(&catCount).Error; err != nil {
		writeDBError(c, err)
		return
	}
	if err := db.Model(&models.CampusCatSighting{}).Where("campus_verified AND status = ? AND "+observedTime+" > ?", confirmed, time.Now().Add(-30*24*time.Hour)).
		Distinct("cat_id").Count(&activityCount).Error; err != nil {
		writeDBError(c, err)
		return
	}
	if err := db.Model(&models.CampusCatSighting{}).Where("campus_verified AND status = ? AND expires_at > ?", pending, time.Now()).
		Count(&pendingCount).Error; err != nil {
		writeDBError(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{
		"cats": cats, "next_after_id": next, "next_after_seen": nextSeen,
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
	recent := c.Query("sort") == "recent"
	query := db.Model(&models.CampusCatSighting{}).Select("id, observation, "+observedTime+" AS observed_at").
		Where("campus_verified AND cat_id = ? AND status = ?", id, confirmed)
	query, ok = orderSightings(c, query, recent, after, observedTime, "id")
	if !ok {
		return
	}
	writeSightings(c, query, recent, gin.H{"cat": cat})
}

func (s *Service) feed(c *gin.Context) {
	after, ok := cursor(c)
	if !ok {
		return
	}
	const seen = "COALESCE(item.observed_at, item.created_at)"
	query := s.db.WithContext(c.Request.Context()).Table("campus_cat_sightings AS item").
		Select("item.id, item.cat_id, cat.name AS cat_name, item.observation, "+seen+" AS observed_at").
		Joins("JOIN campus_cats AS cat ON cat.id = item.cat_id").
		Where("item.campus_verified AND item.status = ?", confirmed)
	if c.Query("located") == "1" {
		query = query.Select("item.id, item.cat_id, cat.name AS cat_name, item.observation, item.latitude_e3, item.longitude_e3, " + seen + " AS observed_at").
			Where("item.latitude_e3 IS NOT NULL AND item.longitude_e3 IS NOT NULL")
		c.Header("Cache-Control", "no-store")
	}
	query, ok = orderSightings(c, query, true, after, seen, "item.id")
	if ok {
		writeSightings(c, query, true, gin.H{})
	}
}

func writeSightings(c *gin.Context, query *gorm.DB, recent bool, body gin.H) {
	sightings := make([]publicSighting, 0)
	if err := query.Limit(pageSize + 1).Scan(&sightings).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	var nextSeen *time.Time
	if len(sightings) > pageSize {
		sightings = sightings[:pageSize]
		next = sightings[len(sightings)-1].ID
		if recent {
			nextSeen = &sightings[len(sightings)-1].ObservedAt
		}
	}
	for i := range sightings {
		sightings[i].PhotoURL = mediaURL("crop", sightings[i].ID)
		sightings[i].ThumbURL = mediaURL("thumb", sightings[i].ID)
	}
	body["sightings"], body["next_after_id"], body["next_after_seen"] = sightings, next, nextSeen
	c.JSON(http.StatusOK, body)
}

// 最近目击用时间与编号共同分页，兼容等时记录和旧版的按编号分页。
func orderSightings(c *gin.Context, db *gorm.DB, recent bool, after uint, timeColumn, idColumn string) (*gorm.DB, bool) {
	if !recent {
		return db.Where(idColumn+" > ?", after).Order(idColumn), true
	}
	if after != 0 || c.Query("after_seen") != "" {
		seen, err := time.Parse(time.RFC3339Nano, c.Query("after_seen"))
		if err != nil || after == 0 {
			writeError(c, http.StatusBadRequest, "campus_cat_invalid_cursor", "分页位置已失效，请重新加载。")
			return nil, false
		}
		db = db.Where("("+timeColumn+", "+idColumn+") < (?, ?)", seen, after)
	}
	return db.Order(timeColumn + " DESC, " + idColumn + " DESC"), true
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
	db := s.db.WithContext(c.Request.Context())
	// 归档照片不可变；先按字节长度校验 ETag，撤回/下架会立刻返回 404，未变更时走 304 省去重复读大字段。
	var meta struct {
		Size int
	}
	if err := db.Model(&models.CampusCatSighting{}).
		Select("COALESCE(octet_length("+kind+"), 0) AS size").
		Where("campus_verified AND id = ? AND status = ?", id, confirmed).Take(&meta).Error; err != nil {
		writeDBError(c, err)
		return
	}
	if meta.Size <= 0 {
		writeDBError(c, gorm.ErrRecordNotFound)
		return
	}
	etag := fmt.Sprintf(`"cat-%s-%d-%d"`, kind, id, meta.Size)
	c.Header("Cache-Control", "public, max-age=0, must-revalidate")
	c.Header("ETag", etag)
	if match := strings.TrimSpace(c.GetHeader("If-None-Match")); match == etag {
		c.Status(http.StatusNotModified)
		return
	}
	if c.Request.Method == http.MethodHead {
		c.Header("X-Content-Type-Options", "nosniff")
		c.Header("Content-Type", "image/jpeg")
		c.Header("Content-Length", strconv.Itoa(meta.Size))
		c.Status(http.StatusOK)
		return
	}
	var sighting models.CampusCatSighting
	if err := db.Select(kind).
		Where("campus_verified AND id = ? AND status = ?", id, confirmed).Take(&sighting).Error; err != nil {
		writeDBError(c, err)
		return
	}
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
