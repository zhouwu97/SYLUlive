package campuscats

import (
	"context"
	"errors"
	"fmt"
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
	IsOwn     bool           `json:"is_own,omitempty"`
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
	PhotoURL     string  `json:"photo_url,omitempty" gorm:"-"`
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
	userID := c.GetUint("user_id")
	db := s.db.WithContext(c.Request.Context())
	cards := make([]ballotCard, 0)
	query := db.Table("campus_cat_sightings AS item").
		Select("item.id, item.expires_at, COALESCE(item.observed_at, item.created_at) AS observed, vote.option_id AS my_vote, (item.owner_id = ?) AS is_own", userID).
		Joins("LEFT JOIN campus_cat_votes AS vote ON vote.sighting_id = item.id AND vote.user_id = ?", userID).
		Where("item.campus_verified AND item.status = ? AND item.expires_at > ? AND item.id > ?", pending, time.Now(), after)
	if raw := c.Query("id"); raw != "" {
		id, ok := pathID(c, raw)
		if !ok {
			return
		}
		query = query.Where("item.id = ?", id)
	} else {
		// 公共待辨认队列过滤掉本人投稿，避免排队时遇到不可自投的卡片；从“我的投稿”按 id 进入仍可查看进度。
		query = query.Where("item.owner_id <> ?", userID)
		if c.Query("filter") == "unvoted" {
			query = query.Where("vote.option_id IS NULL")
		}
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
		catMedia := make(map[uint]uint, len(covers))
		for _, cover := range covers {
			catMedia[cover.ID] = cover.SightingID
		}
		byID := make(map[uint][]ballotOption, len(cards))
		for _, option := range options {
			if option.CatID != nil {
				if sightingID := catMedia[*option.CatID]; sightingID != 0 {
					option.ThumbnailURL = mediaURL("thumb", sightingID)
					option.PhotoURL = mediaURL("crop", sightingID)
				}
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
		// 单页内把尚未投票的卡片排在前面，同时不影响跨页的 id 游标单调性。
		if next == 0 && after == 0 && c.Query("id") == "" {
			reordered := make([]ballotCard, 0, len(cards))
			for _, item := range cards {
				if item.MyVote == nil {
					reordered = append(reordered, item)
				}
			}
			for _, item := range cards {
				if item.MyVote != nil {
					reordered = append(reordered, item)
				}
			}
			cards = reordered
		}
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
		Where("campus_verified AND id = ? AND status = ? AND expires_at > ?", id, pending, time.Now()).Take(&sighting).Error; err != nil {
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
		OptionID uint  `json:"option_id"`
		CatID    *uint `json:"cat_id"`
	}
	if err := c.ShouldBindJSON(&input); err != nil || (input.OptionID == 0 && (input.CatID == nil || *input.CatID == 0)) ||
		(input.OptionID != 0 && input.CatID != nil && *input.CatID != 0) {
		writeDBError(c, errInvalidOption)
		return
	}
	userID := c.GetUint("user_id")
	var chosenOptionID uint
	err := s.db.WithContext(c.Request.Context()).Transaction(func(tx *gorm.DB) error {
		if err := lockCatIdentities(tx, false); err != nil {
			return err
		}
		if err := checkAccount(tx, userID, true); err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errAccountUnavailable
			}
			return err
		}
		var ballot models.CampusCatSighting
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Select("owner_id", "recognition", "status", "expires_at", "campus_verified").
			Take(&ballot, id).Error; err != nil {
			return err
		}
		if ballot.OwnerID == userID {
			return errSelfVoteForbidden
		}
		if !ballot.CampusVerified || ballot.Status != pending || ballot.ExpiresAt == nil || !time.Now().Before(*ballot.ExpiresAt) {
			return errBallotClosed
		}
		if input.OptionID != 0 {
			var option models.CampusCatOption
			if err := tx.Select("id").Where("id = ? AND sighting_id = ?", input.OptionID, id).Take(&option).Error; err != nil {
				if errors.Is(err, gorm.ErrRecordNotFound) {
					return errInvalidOption
				}
				return err
			}
			chosenOptionID = option.ID
		} else {
			catID := *input.CatID
			// 仅允许补充当前仍在公开图鉴中的档案，且不能与同照片其他已定案区域重复。
			var exists int64
			if err := tx.Model(&models.CampusCatSighting{}).
				Where("campus_verified AND cat_id = ? AND status = ?", catID, confirmed).Count(&exists).Error; err != nil {
				return err
			}
			if exists == 0 {
				return errInvalidOption
			}
			var conflict int64
			if err := tx.Model(&models.CampusCatSighting{}).
				Where("owner_id = ? AND recognition = ? AND cat_id = ?", ballot.OwnerID, ballot.Recognition, catID).
				Count(&conflict).Error; err != nil {
				return err
			}
			if conflict > 0 {
				return errInvalidOption
			}
			var option models.CampusCatOption
			err := tx.Where("sighting_id = ? AND cat_id = ?", id, catID).Take(&option).Error
			if errors.Is(err, gorm.ErrRecordNotFound) {
				option = models.CampusCatOption{SightingID: id, CatID: &catID, Score: 0}
				if err := tx.Create(&option).Error; err != nil {
					return err
				}
			} else if err != nil {
				return err
			}
			chosenOptionID = option.ID
		}
		return tx.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "sighting_id"}, {Name: "user_id"}},
			DoUpdates: clause.AssignmentColumns([]string{"option_id"}),
		}).Create(&models.CampusCatVote{SightingID: id, UserID: userID, OptionID: chosenOptionID}).Error
	})
	if err != nil {
		writeDBError(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"my_vote": chosenOptionID})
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
		Where("campus_verified AND status = ? AND expires_at <= ?", pending, now).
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
		if err := lockCatIdentities(tx, false); err != nil {
			return err
		}
		var user models.User
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Select("id").Take(&user, owner).Error; err != nil {
			return ignoreMissing(err)
		}
		var sighting models.CampusCatSighting
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Select("id", "owner_id", "recognition").
			Where("campus_verified AND id = ? AND status = ? AND expires_at <= ?", id, pending, now).Take(&sighting).Error; err != nil {
			return ignoreMissing(err)
		}
		used := tx.Model(&models.CampusCatSighting{}).Select("cat_id").Where(
			"owner_id = ? AND recognition = ? AND cat_id IS NOT NULL", owner, sighting.Recognition)
		var top []ballotOption
		// 同照片中已分配的档案不再参与；生效需达到最低有效票数且最高票唯一（无平票）。
		if err := ballotOptions(tx).Where("opt.sighting_id = ? AND (opt.cat_id IS NULL OR opt.cat_id NOT IN (?))", id, used).
			Having("COUNT(vote.user_id) > 0").Order("votes DESC, opt.score DESC, opt.id").
			Limit(2).Scan(&top).Error; err != nil {
			return err
		}
		var unresolvedReason string
		switch {
		case len(top) == 0:
			unresolvedReason = "投票截止，暂无有效票数"
		case top[0].Votes < minBallotVotes:
			unresolvedReason = fmt.Sprintf("投票截止，最高票不足 %d 票，未自动归档", minBallotVotes)
		case len(top) >= 2 && top[0].Votes == top[1].Votes:
			unresolvedReason = "投票截止，最高票出现平票，未自动归档"
		}
		if unresolvedReason != "" {
			if err := tx.Model(&sighting).Updates(map[string]any{
				"status": unresolved, "review_reason": unresolvedReason, "observation": "", "latitude_e3": nil, "longitude_e3": nil, "crop": nil, "thumb": nil,
			}).Error; err != nil {
				return err
			}
			if err := notifyCatOwner(tx, owner, sighting.ID, fmt.Sprintf("cat:ballot:%d:unresolved", sighting.ID),
				"校园猫投票已结束："+unresolvedReason); err != nil {
				return err
			}
		} else {
			winner := top[0]
			if winner.CatID == nil {
				catID, err := createCat(tx)
				if err != nil {
					return err
				}
				winner.CatID = &catID
				winner.Name = fmt.Sprintf("校园猫 #%d", catID)
			}
			if err := tx.Model(&sighting).Updates(map[string]any{"status": confirmed, "cat_id": *winner.CatID}).Error; err != nil {
				return err
			}
			if err := notifyCatOwner(tx, owner, sighting.ID, fmt.Sprintf("cat:ballot:%d:confirmed", sighting.ID),
				fmt.Sprintf("你的校园猫投稿已完成投票辨认，归入档案「%s」", winner.Name)); err != nil {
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
