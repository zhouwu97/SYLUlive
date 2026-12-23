package canteen

import (
	"fmt"
	"strings"
	"time"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
	"shenliyuan/internal/utils"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// 创建、编辑都已锁住食堂。按批读取菜名、别名和目标菜，保留旧输入字段的优先级。
func resolveReviewDishInputs(tx *gorm.DB, canteenID, userID uint, ids []uint, names []string, legacyReviews, dishes []reviewDishInput) ([]reviewDishInput, []uint, error) {
	var inputs []reviewDishInput
	for _, id := range ids {
		inputs = append(inputs, reviewDishInput{DishID: id})
	}
	inputs = append(inputs, legacyReviews...)
	inputs = append(inputs, dishes...)
	for _, name := range names {
		inputs = append(inputs, reviewDishInput{DishName: name})
	}
	var dishIDs []uint
	var normalized []string
	for _, input := range inputs {
		if input.DishID != 0 {
			dishIDs = append(dishIDs, input.DishID)
		} else if strings.TrimSpace(input.DishName) != "" {
			normalized = append(normalized, utils.NormalizeDishName(input.DishName))
		}
	}
	if len(normalized)+len(dishIDs) == 0 {
		return nil, nil, nil
	}
	aliases := map[string]uint{}
	if len(normalized) > 0 {
		var rows []models.CanteenDishAlias
		if err := tx.Where("canteen_id = ? AND normalized_alias IN ?", canteenID, normalized).Find(&rows).Error; err != nil {
			return nil, nil, err
		}
		for _, alias := range rows {
			aliases[alias.NormalizedAlias] = alias.DishID
			dishIDs = append(dishIDs, alias.DishID)
		}
	}
	var rows []models.CanteenDish
	if err := tx.Where("canteen_id = ? AND (id IN ? OR normalized_name IN ?)", canteenID, dishIDs, normalized).Find(&rows).Error; err != nil {
		return nil, nil, err
	}
	byID := map[uint]models.CanteenDish{}
	byName := map[string]models.CanteenDish{}
	for _, dish := range rows {
		byID[dish.ID] = dish
		byName[dish.NormalizedName] = dish
	}
	// 同名菜也能由其他投稿入口创建，冲突后统一读取实际关联的记录。
	var additions []models.CanteenDish
	newNames := map[string]bool{}
	for _, input := range inputs {
		name := strings.TrimSpace(input.DishName)
		if input.DishID != 0 || name == "" {
			continue
		}
		key := utils.NormalizeDishName(name)
		if byName[key].ID != 0 || aliases[key] != 0 || newNames[key] {
			continue
		}
		additions = append(additions, models.CanteenDish{CanteenID: canteenID, Name: name, NormalizedName: key, Status: models.DishStatusActive, CreatedBy: userID})
		newNames[key] = true
	}
	if len(additions) > 0 {
		if err := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&additions).Error; err != nil {
			return nil, nil, err
		}
		var created []models.CanteenDish
		if err := tx.Where("canteen_id = ? AND normalized_name IN ?", canteenID, normalized).Find(&created).Error; err != nil {
			return nil, nil, err
		}
		for _, dish := range created {
			byName[dish.NormalizedName] = dish
		}
	}
	var resolved []reviewDishInput
	for _, input := range inputs {
		dish := byID[input.DishID]
		if input.DishID != 0 {
			if dish.ID == 0 {
				return nil, nil, fmt.Errorf("%w: 菜品不存在", ErrReviewDishInvalid)
			}
			if dish.Status == models.DishStatusHidden || dish.Status == models.DishStatusMerged {
				return nil, nil, fmt.Errorf("%w: 菜品已下架或合并，请刷新后重新选择", ErrReviewDishConflict)
			}
		} else {
			name := strings.TrimSpace(input.DishName)
			if name == "" {
				continue
			}
			key := utils.NormalizeDishName(name)
			dish = byName[key]
			target, alias := aliases[key]
			switch {
			case dish.Status == models.DishStatusMerged:
				if !alias {
					return nil, nil, fmt.Errorf("%w: 菜品已合并，请刷新后重新选择", ErrReviewDishConflict)
				}
				dish = byID[target]
				if dish.Status != models.DishStatusActive {
					return nil, nil, fmt.Errorf("%w: 菜品合并目标已变化，请刷新后重新选择", ErrReviewDishConflict)
				}
			case dish.ID == 0 && alias:
				dish = byID[target]
				if dish.Status != models.DishStatusActive {
					return nil, nil, fmt.Errorf("%w: 该菜名对应的菜品已下架，请重新选择", ErrReviewDishConflict)
				}
			case dish.Status == models.DishStatusHidden:
				return nil, nil, fmt.Errorf("%w: 同名菜品已下架或合并，请刷新后重新选择", ErrReviewDishConflict)
			}
		}
		switch dish.Status {
		case models.DishStatusActive, models.DishStatusPending, models.DishStatusRejected, models.DishStatusArchived:
		default:
			return nil, nil, fmt.Errorf("%w: 菜品不存在或已下架", ErrReviewDishInvalid)
		}
		input.DishID, input.DishName = dish.ID, dish.Name
		resolved = append(resolved, input)
	}
	resolved = dedupeReviewDishInputs(resolved)
	if len(resolved) > MaxReviewDishes {
		return nil, nil, fmt.Errorf("%w: 每条评价最多选择3道菜品", ErrReviewDishInvalid)
	}
	selected := make([]uint, len(resolved))
	for i, input := range resolved {
		selected[i] = input.DishID
	}
	return resolved, selected, nil
}

func dedupeReviewDishInputs(inputs []reviewDishInput) []reviewDishInput {
	byDish := make(map[uint]reviewDishInput, len(inputs))
	order := make([]uint, 0, len(inputs))
	for _, input := range inputs {
		if input.DishID == 0 {
			continue
		}
		if _, exists := byDish[input.DishID]; !exists {
			order = append(order, input.DishID)
		}
		current := byDish[input.DishID]
		current.DishID = input.DishID
		if input.TasteScore != 0 || input.ValueScore != 0 || input.PortionScore != 0 || input.Comment != "" {
			current.TasteScore, current.ValueScore, current.PortionScore, current.Comment = input.TasteScore, input.ValueScore, input.PortionScore, input.Comment
		}
		if len(input.PhotoFileIDs) > 0 {
			current.PhotoFileIDs = append(current.PhotoFileIDs, input.PhotoFileIDs...)
		}
		if current.DishName == "" {
			current.DishName = input.DishName
		}
		byDish[input.DishID] = current
	}
	result := make([]reviewDishInput, 0, len(order))
	for _, id := range order {
		input := byDish[id]
		seen := map[uint]struct{}{}
		files := input.PhotoFileIDs[:0]
		for _, fileID := range input.PhotoFileIDs {
			if fileID == 0 {
				continue
			}
			if _, exists := seen[fileID]; exists {
				continue
			}
			seen[fileID] = struct{}{}
			files = append(files, fileID)
		}
		input.PhotoFileIDs = files
		result = append(result, input)
	}
	return result
}

// syncDishReviews 同步一条到店评价的菜品关联关系。
func syncDishReviews(tx *gorm.DB, userID, reviewEventID uint, selectedIDs []uint, inputs []reviewDishInput) error {
	selected := make(map[uint]struct{}, len(selectedIDs))
	for _, id := range selectedIDs {
		selected[id] = struct{}{}
	}

	var oldRelations []models.CanteenReviewEventDish
	if err := tx.Where("review_event_id = ?", reviewEventID).Find(&oldRelations).Error; err != nil {
		return err
	}
	affected := make(map[uint]struct{}, len(oldRelations)+len(selected))
	var removed []uint
	for _, relation := range oldRelations {
		affected[relation.DishID] = struct{}{}
		if _, keep := selected[relation.DishID]; !keep {
			removed = append(removed, relation.ID)
		}
	}
	if len(removed) > 0 {
		if err := tx.Delete(&models.CanteenReviewEventDish{}, removed).Error; err != nil {
			return err
		}
	}
	var added []models.CanteenReviewEventDish
	for id := range selected {
		if _, exists := affected[id]; !exists {
			added = append(added, models.CanteenReviewEventDish{ReviewEventID: reviewEventID, DishID: id, Relation: models.DishReviewRelationAte})
		}
		affected[id] = struct{}{}
	}
	if len(added) > 0 {
		if err := tx.Create(&added).Error; err != nil {
			return err
		}
	}

	byDish := make(map[uint]reviewDishInput, len(inputs))
	for _, input := range inputs {
		if input.DishID == 0 {
			continue
		}
		if _, ok := selected[input.DishID]; !ok {
			return fmt.Errorf("%w: 菜品必须属于已选择的菜品", ErrReviewDishInvalid)
		}
		allEmpty := input.TasteScore == 0 && input.ValueScore == 0 && input.PortionScore == 0
		if allEmpty {
			continue
		}
		if !services.ValidateDishScores(services.DishScores{Taste: input.TasteScore, Value: input.ValueScore, Portion: input.PortionScore}) {
			return fmt.Errorf("%w: 菜品评分需完整填写1到5分，或全部留空", ErrReviewDishInvalid)
		}
		if len([]rune(input.Comment)) > 500 {
			return fmt.Errorf("%w: 菜品评价文字不能超过500字", ErrReviewDishInvalid)
		}
		byDish[input.DishID] = input
	}

	var existing []models.CanteenDishReviewEvent
	if err := tx.Where("canteen_review_event_id = ?", reviewEventID).Find(&existing).Error; err != nil {
		return err
	}
	existingByDish := make(map[uint]models.CanteenDishReviewEvent, len(existing))
	for _, event := range existing {
		existingByDish[event.DishID] = event
		affected[event.DishID] = struct{}{}
	}
	for dishID, input := range byDish {
		if event, ok := existingByDish[dishID]; ok {
			event.TasteScore, event.ValueScore, event.PortionScore = input.TasteScore, input.ValueScore, input.PortionScore
			event.OverallScore = services.ComputeDishOverall(services.DishScores{Taste: input.TasteScore, Value: input.ValueScore, Portion: input.PortionScore})
			event.Comment, event.Status, event.UpdatedAt = input.Comment, models.ReviewEventStatusActive, time.Now()
			if err := tx.Save(&event).Error; err != nil {
				return err
			}
			continue
		}
		event := models.CanteenDishReviewEvent{
			DishID: dishID, UserID: userID, TasteScore: input.TasteScore, ValueScore: input.ValueScore, PortionScore: input.PortionScore,
			OverallScore: services.ComputeDishOverall(services.DishScores{Taste: input.TasteScore, Value: input.ValueScore, Portion: input.PortionScore}),
			Comment:      input.Comment, Status: models.ReviewEventStatusActive, ScoreVersion: 1, CanteenReviewEventID: &reviewEventID,
		}
		if err := tx.Create(&event).Error; err != nil {
			return err
		}
	}
	var hidden []uint
	for _, event := range existing {
		if _, keep := byDish[event.DishID]; !keep && event.Status == models.ReviewEventStatusActive {
			hidden = append(hidden, event.ID)
		}
	}
	if len(hidden) > 0 {
		if err := tx.Model(&models.CanteenDishReviewEvent{}).Where("id IN ?", hidden).Update("status", models.ReviewEventStatusHidden).Error; err != nil {
			return err
		}
	}
	authors := make([]DishAuthor, 0, len(affected))
	for dishID := range affected {
		authors = append(authors, DishAuthor{dishID, userID})
	}
	return RecomputeDishSummaries(tx, authors)
}

// syncDishPhotos 将评价编辑器中上传的关联菜品图片直接保存为 approved，
// 并自动将对应 File 设为 public。
func syncDishPhotos(tx *gorm.DB, userID, reviewEventID uint, inputs []reviewDishInput) error {
	wanted := make(map[uint]uint)
	allFileIDs := make([]uint, 0)
	for _, input := range inputs {
		if len(input.PhotoFileIDs) > 3 {
			return fmt.Errorf("%w: 每道菜最多提交3张实拍", ErrReviewDishInvalid)
		}
		for _, fileID := range input.PhotoFileIDs {
			if fileID == 0 {
				continue
			}
			wanted[fileID] = input.DishID
			allFileIDs = append(allFileIDs, fileID)
		}
	}
	if len(allFileIDs) > 0 {
		if _, err := services.ValidateImageFileIDs(tx, allFileIDs, len(allFileIDs), userID); err != nil {
			return err
		}
	}

	var existing []models.CanteenDishPhoto
	if err := tx.Where("review_event_id = ? OR file_id IN ?", reviewEventID, allFileIDs).Find(&existing).Error; err != nil {
		return err
	}
	for _, photo := range existing {
		if photo.ReviewEventID == nil || *photo.ReviewEventID != reviewEventID {
			return fmt.Errorf("%w: 图片已绑定到其他菜品", ErrReviewDishInvalid)
		}
		dishID, keep := wanted[photo.FileID]
		delete(wanted, photo.FileID)
		// 移除绑定时保留社区实拍，同一评价内换菜时只更新它的菜品。
		if !keep {
			if err := tx.Model(&photo).Update("review_event_id", nil).Error; err != nil {
				return err
			}
		} else if dishID != photo.DishID {
			if err := tx.Model(&photo).Update("dish_id", dishID).Error; err != nil {
				return err
			}
		}
	}
	var newFileIDs []uint
	var photos []models.CanteenDishPhoto
	for fileID, dishID := range wanted {
		photos = append(photos, models.CanteenDishPhoto{DishID: dishID, FileID: fileID, UserID: userID, Status: models.DishPhotoStatusApproved, ReviewEventID: &reviewEventID})
		newFileIDs = append(newFileIDs, fileID)
	}
	if len(newFileIDs) > 0 {
		if err := tx.Create(&photos).Error; err != nil {
			return err
		}
		if err := services.ClaimPublicImageFiles(tx, newFileIDs); err != nil {
			return err
		}
	}
	return nil
}
