package campuscats

import (
	"context"
	"errors"
	"log"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"shenliyuan/internal/models"
)

type ballotCard struct {
	ID        uint           `json:"id"`
	ExpiresAt time.Time      `json:"expires_at"`
	Observed  time.Time      `json:"observed_at"`
	MyVote    *uint          `json:"my_vote"`
	Options   []ballotOption `json:"options" gorm:"-"`
}

type ballotOption struct {
	ID           uint    `json:"id"`
	SightingID   uint    `json:"-"`
	CatID        *uint   `json:"cat_id"`
	Name         string  `json:"name"`
	Score        float64 `json:"score"`
	Votes        int     `json:"votes"`
	ThumbnailURL string  `json:"thumbnail_url,omitempty" gorm:"-"`
}

func ballotOptions(db *gorm.DB) *gorm.DB {
	return db.Table("campus_cat_options AS opt").
		Select("opt.id, opt.sighting_id, opt.cat_id, COALESCE(cat.name, '新建档案') AS name, opt.score, COUNT(vote.user_id) AS votes").
		Joins("LEFT JOIN campus_cats AS cat ON cat.id = opt.cat_id").
		Joins("LEFT JOIN campus_cat_votes AS vote ON vote.option_id = opt.id").
		Group("opt.id, cat.name")
}

func (s *Service) ballots(c *gin.Context) {
	after, ok := cursor(c)
	if !ok {
		return
	}
	db := s.db.WithContext(c.Request.Context())
	cards := make([]ballotCard, 0)
	query := db.Table("campus_cat_sightings AS item").
		Select("item.id, item.expires_at, COALESCE(item.observed_at, item.created_at) AS observed, vote.option_id AS my_vote").
		Joins("LEFT JOIN campus_cat_votes AS vote ON vote.sighting_id = item.id AND vote.user_id = ?", c.GetUint("user_id")).
		Where("item.status = ? AND item.expires_at > ? AND item.id > ?", pending, time.Now(), after)
	if raw := c.Query("id"); raw != "" {
		id, ok := pathID(c, raw)
		if !ok {
			return
		}
		query = query.Where("item.id = ?", id)
	}
	if err := query.Order("item.id").Limit(pageSize + 1).Scan(&cards).Error; err != nil {
		writeDBError(c, err)
		return
	}
	var next uint
	if len(cards) > pageSize {
		cards = cards[:pageSize]
		next = cards[len(cards)-1].ID
	}
	if len(cards) != 0 {
		ids := make([]uint, 0, len(cards))
		for _, item := range cards {
			ids = append(ids, item.ID)
		}
		var options []ballotOption
		if err := ballotOptions(db).Where("opt.sighting_id IN ?", ids).Order("opt.id").Scan(&options).Error; err != nil {
			writeDBError(c, err)
			return
		}
		catIDs := make([]uint, 0, len(options))
		for _, option := range options {
			if option.CatID != nil {
				catIDs = append(catIDs, *option.CatID)
			}
		}
		var covers []catCard
		if len(catIDs) > 0 {
			if err := overview(db).Select("cat.id, last.sighting_id").Where("cat.id IN ?", catIDs).Scan(&covers).Error; err != nil {
				writeDBError(c, err)
				return
			}
		}
		catPhotos := make(map[uint]string, len(covers))
		for _, cover := range covers {
			catPhotos[cover.ID] = mediaURL("thumb", cover.SightingID)
		}
		byID := make(map[uint][]ballotOption, len(cards))
		for _, option := range options {
			if option.CatID != nil {
				option.ThumbnailURL = catPhotos[*option.CatID]
			}
			byID[option.SightingID] = append(byID[option.SightingID], option)
		}
		visible := cards[:0]
		for _, item := range cards {
			if options := byID[item.ID]; len(options) > 0 {
				item.Options = options
				visible = append(visible, item)
			}
		}
		cards = visible
	}
	c.JSON(http.StatusOK, gin.H{"ballots": cards, "next_after_id": next})
}

func (s *Service) ballotPhoto(c *gin.Context) {
	id, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	var sighting models.CampusCatSighting
	if err := s.db.WithContext(c.Request.Context()).Select("crop").
		Where("id = ? AND status = ? AND expires_at > ?", id, pending, time.Now()).Take(&sighting).Error; err != nil {
		writeDBError(c, err)
		return
	}
	writeJPEG(c, sighting.Crop)
}

func (s *Service) vote(c *gin.Context) {
	id, ok := pathID(c, c.Param("id"))
	if !ok {
		return
	}
	var input struct {
		OptionID uint `json:"option_id"`
	}
	if err := c.ShouldBindJSON(&input); err != nil || input.OptionID == 0 {
		writeDBError(c, errInvalidOption)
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
		var ballot models.CampusCatSighting
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Select("status", "expires_at").
			Take(&ballot, id).Error; err != nil {
			return err
		}
		if ballot.Status != pending || !time.Now().Before(*ballot.ExpiresAt) {
			return errBallotClosed
		}
		var option models.CampusCatOption
		if err := tx.Select("id").Where("id = ? AND sighting_id = ?", input.OptionID, id).Take(&option).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errInvalidOption
			}
			return err
		}
		return tx.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "sighting_id"}, {Name: "user_id"}},
			DoUpdates: clause.AssignmentColumns([]string{"option_id"}),
		}).Create(&models.CampusCatVote{SightingID: id, UserID: userID, OptionID: option.ID}).Error
	})
	if err != nil {
		writeDBError(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"my_vote": input.OptionID})
}

func (s *Service) maintain(ctx context.Context) {
	ticker := time.NewTicker(time.Minute)
	defer ticker.Stop()
	for ctx.Err() == nil {
		now := time.Now()
		s.mu.Lock()
		for key, job := range s.jobs {
			if now.Sub(job.created) >= recognitionLifetime {
				s.removeTask(key, job)
			}
		}
		s.mu.Unlock()
		s.settleDue(ctx, now)
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

func (s *Service) settleDue(ctx context.Context, now time.Time) {
	var expired []models.CampusCatSighting
	if err := s.db.WithContext(ctx).Select("id", "owner_id").
		Where("status = ? AND expires_at <= ?", pending, now).
		Order("expires_at, id").Limit(50).Find(&expired).Error; err != nil {
		if ctx.Err() == nil {
			log.Print("校园猫投票：读取待结算记录失败")
		}
		return
	}
	for _, item := range expired {
		if err := s.settle(ctx, item.ID, item.OwnerID, now); err != nil && ctx.Err() == nil {
			log.Printf("校园猫投票：结算失败，编号 %d", item.ID)
		}
	}
}

func (s *Service) settle(ctx context.Context, id, owner uint, now time.Time) error {
	return s.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var user models.User
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Select("id").Take(&user, owner).Error; err != nil {
			return ignoreMissing(err)
		}
		var sighting models.CampusCatSighting
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Select("id", "owner_id", "recognition").
			Where("id = ? AND status = ? AND expires_at <= ?", id, pending, now).Take(&sighting).Error; err != nil {
			return ignoreMissing(err)
		}
		used := tx.Model(&models.CampusCatSighting{}).Select("cat_id").Where(
			"owner_id = ? AND recognition = ? AND cat_id IS NOT NULL", owner, sighting.Recognition)
		var winner ballotOption
		// 同照片中已分配的档案不再参与。零票或只给不可用档案的票不能发布。
		err := ballotOptions(tx).Where("opt.sighting_id = ? AND (opt.cat_id IS NULL OR opt.cat_id NOT IN (?))", id, used).
			Having("COUNT(vote.user_id) > 0").Order("votes DESC, opt.score DESC, opt.id").
			Take(&winner).Error
		switch {
		case errors.Is(err, gorm.ErrRecordNotFound):
			if err := tx.Model(&sighting).Updates(map[string]any{
				"status": unresolved, "crop": nil, "thumb": nil,
			}).Error; err != nil {
				return err
			}
		case err != nil:
			return err
		default:
			if winner.CatID == nil {
				catID, err := createCat(tx)
				if err != nil {
					return err
				}
				winner.CatID = &catID
			}
			if err := tx.Model(&sighting).Updates(map[string]any{"status": confirmed, "cat_id": *winner.CatID}).Error; err != nil {
				return err
			}
		}
		// 结算后移除投票选项与个人票，归档只保留决定结果。
		return tx.Where("sighting_id = ?", id).Delete(&models.CampusCatOption{}).Error
	})
}

func ignoreMissing(err error) error {
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil
	}
	return err
}
