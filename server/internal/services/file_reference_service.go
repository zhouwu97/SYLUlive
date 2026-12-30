package services

import (
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"

	"shenliyuan/internal/models"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

var ErrInvalidImageFileReference = errors.New("invalid image file reference")

// ErrFileBeingDeleted 表示业务引用与后台清理任务发生竞争。
// 调用方应回滚当前业务事务并让客户端稍后重试，不能把 deleting 文件重新复活。
var ErrFileBeingDeleted = fmt.Errorf("%w: file is being deleted", ErrInvalidImageFileReference)

// ParseImageFileIDs 严格解析客户端提交的图片 ID，不接受部分成功。
func ParseImageFileIDs(raw string) ([]uint, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return []uint{}, nil
	}
	parts := strings.Split(raw, ",")
	ids := make([]uint, 0, len(parts))
	for _, part := range parts {
		value, err := strconv.ParseUint(strings.TrimSpace(part), 10, strconv.IntSize)
		if err != nil || value == 0 {
			return nil, fmt.Errorf("%w: 图片 ID 格式错误", ErrInvalidImageFileReference)
		}
		ids = append(ids, uint(value))
	}
	return ids, nil
}

// ValidateImageFileIDs 校验图片记录与磁盘文件完整性，并保持调用方给定的顺序。
func ValidateImageFileIDs(tx *gorm.DB, fileIDs []uint, maxCount int, ownerIDs ...uint) ([]models.File, error) {
	if maxCount <= 0 || len(fileIDs) > maxCount {
		return nil, fmt.Errorf("%w: 图片数量不能超过 %d 张", ErrInvalidImageFileReference, maxCount)
	}
	if len(fileIDs) == 0 {
		return []models.File{}, nil
	}

	seen := make(map[uint]struct{}, len(fileIDs))
	for _, id := range fileIDs {
		if id == 0 {
			return nil, fmt.Errorf("%w: 图片 ID 不能为 0", ErrInvalidImageFileReference)
		}
		if _, exists := seen[id]; exists {
			return nil, fmt.Errorf("%w: 图片 ID %d 重复", ErrInvalidImageFileReference, id)
		}
		seen[id] = struct{}{}
	}

	var files []models.File
	lockIDs := uniqueFileIDs(fileIDs)
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id IN ?", lockIDs).Order("id ASC").Find(&files).Error; err != nil {
		return nil, err
	}
	if len(files) != len(fileIDs) {
		return nil, fmt.Errorf("%w: 图片记录不存在", ErrInvalidImageFileReference)
	}
	byID := make(map[uint]models.File, len(files))
	for _, file := range files {
		byID[file.ID] = file
	}

	ordered := make([]models.File, 0, len(fileIDs))
	for _, id := range fileIDs {
		file := byID[id]
		if file.Status == models.FileStatusDeleting {
			return nil, fmt.Errorf("%w: 文件 %d 正在清理", ErrFileBeingDeleted, id)
		}
		if len(ownerIDs) > 0 && ownerIDs[0] != 0 &&
			file.AccessScope != models.FileAccessPublic && file.UploaderID != ownerIDs[0] {
			var grants int64
			if err := tx.Model(&models.FileUploadGrant{}).Where("file_id = ? AND user_id = ?", id, ownerIDs[0]).Count(&grants).Error; err != nil {
				return nil, err
			}
			if grants == 0 {
				return nil, fmt.Errorf("%w: 无权引用文件 %d", ErrInvalidImageFileReference, id)
			}
		}
		if !strings.HasPrefix(strings.ToLower(file.MimeType), "image/") {
			return nil, fmt.Errorf("%w: 文件 %d 不是图片", ErrInvalidImageFileReference, id)
		}
		path, err := imageDiskPath(file.Path)
		if err != nil {
			return nil, fmt.Errorf("%w: 文件 %d 路径非法", ErrInvalidImageFileReference, id)
		}
		info, err := os.Stat(path)
		if err != nil || info.IsDir() {
			return nil, fmt.Errorf("%w: 文件 %d 不存在", ErrInvalidImageFileReference, id)
		}
		ordered = append(ordered, file)
	}
	return ordered, nil
}

// ClaimPublicImageFiles 在公开业务建立图片引用后，将文件升级为公开可读。
// 这一步必须由业务事务显式调用，不能由 ValidateImageFileIDs 的纯校验动作隐式完成。
func ClaimPublicImageFiles(tx *gorm.DB, fileIDs []uint) error {
	return claimPublicFiles(tx, fileIDs)
}

func claimPublicFiles(tx *gorm.DB, fileIDs []uint) error {
	if len(fileIDs) == 0 {
		return nil
	}
	return tx.Transaction(func(claimTx *gorm.DB) error {
		if _, err := lockClaimableFiles(claimTx, fileIDs); err != nil {
			return err
		}
		now := time.Now()
		if err := claimTx.Model(&models.File{}).Where("id IN ? AND status <> ?", fileIDs, models.FileStatusDeleting).Updates(map[string]interface{}{
			"status":       "active",
			"claimed_at":   &now,
			"access_scope": models.FileAccessPublic,
		}).Error; err != nil {
			return err
		}
		return CreatePublicImageVariantTasks(claimTx, fileIDs)
	})
}

// lockClaimableFiles 在业务事务内锁定文件行，确保 janitor 标记 deleting 后，
// 任何新的业务引用都会等待并在文件已删除时整体回滚。
func lockClaimableFiles(tx *gorm.DB, fileIDs []uint) ([]models.File, error) {
	ids := uniqueFileIDs(fileIDs)
	if len(ids) == 0 {
		return nil, nil
	}
	var files []models.File
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id IN ?", ids).Order("id ASC").Find(&files).Error; err != nil {
		return nil, err
	}
	if len(files) != len(ids) {
		return nil, fmt.Errorf("%w: 文件记录不存在", ErrInvalidImageFileReference)
	}
	for _, file := range files {
		if file.Status == models.FileStatusDeleting {
			return nil, fmt.Errorf("%w: 文件 %d 正在清理", ErrFileBeingDeleted, file.ID)
		}
	}
	return files, nil
}

func uniqueFileIDs(fileIDs []uint) []uint {
	seen := make(map[uint]struct{}, len(fileIDs))
	ids := make([]uint, 0, len(fileIDs))
	for _, id := range fileIDs {
		if id == 0 {
			continue
		}
		if _, ok := seen[id]; ok {
			continue
		}
		seen[id] = struct{}{}
		ids = append(ids, id)
	}
	sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
	return ids
}

// ClaimPublicImagePaths 将直接保存 URL 的公开图片引用升级为 public。
// 兼容 /uploads、uploads 和历史 /api/uploads 三种路径形态，并忽略 URL 查询串。
// 外部图片 URL 不属于 files 表，保持 no-op。
func ClaimPublicImagePaths(tx *gorm.DB, publicPaths ...string) error {
	return claimPublicImagePathCandidates(tx, uploadReferenceCandidates(publicPaths...))
}

// ClaimPublicImagePathsForUser 仅允许文件上传者、被授权用户或已经公开的文件
// 升级为公开引用，避免任意用户提交已知路径把他人的私信附件公开化。
func ClaimPublicImagePathsForUser(tx *gorm.DB, userID uint, publicPaths ...string) error {
	paths := uploadReferenceCandidates(publicPaths...)
	if len(paths) == 0 {
		return nil
	}
	var files []models.File
	if err := tx.Where("path IN ?", paths).Find(&files).Error; err != nil {
		return err
	}
	ids := make([]uint, 0, len(files))
	for _, file := range files {
		if file.AccessScope != models.FileAccessPublic && file.UploaderID != userID {
			var grants int64
			if err := tx.Model(&models.FileUploadGrant{}).
				Where("file_id = ? AND user_id = ?", file.ID, userID).
				Count(&grants).Error; err != nil {
				return err
			}
			if grants == 0 {
				return fmt.Errorf("%w: 无权引用文件 %d", ErrInvalidImageFileReference, file.ID)
			}
		}
		ids = append(ids, file.ID)
	}
	return claimPublicFiles(tx, ids)
}

// FileIDsByPublicPaths 返回上传文件路径对应的 file_id，供编辑/审核删除旧引用时
// 做精确的权限回收。外部图片和无法解析的路径会被忽略。
func FileIDsByPublicPaths(tx *gorm.DB, publicPaths ...string) ([]uint, error) {
	paths := uploadReferenceCandidates(publicPaths...)
	if len(paths) == 0 {
		return []uint{}, nil
	}
	var files []models.File
	if err := tx.Select("id").Where("path IN ?", paths).Find(&files).Error; err != nil {
		return nil, err
	}
	ids := make([]uint, 0, len(files))
	for _, file := range files {
		ids = append(ids, file.ID)
	}
	return ids, nil
}

func claimPublicImagePathCandidates(tx *gorm.DB, paths []string) error {
	if len(paths) == 0 {
		return nil
	}
	var files []models.File
	if err := tx.Select("id").Where("path IN ?", paths).Find(&files).Error; err != nil {
		return err
	}
	ids := make([]uint, 0, len(files))
	for _, file := range files {
		ids = append(ids, file.ID)
	}
	return claimPublicFiles(tx, ids)
}

func uploadReferenceCandidates(publicPaths ...string) []string {
	pathSet := make(map[string]struct{}, len(publicPaths)*2)
	for _, raw := range publicPaths {
		path, ok := normalizeUploadReference(raw)
		if !ok {
			continue
		}
		pathSet[path] = struct{}{}
		if strings.HasPrefix(path, "/uploads/") {
			pathSet[strings.TrimPrefix(path, "/")] = struct{}{}
		} else {
			pathSet["/"+path] = struct{}{}
		}
	}
	if len(pathSet) == 0 {
		return nil
	}
	paths := make([]string, 0, len(pathSet))
	for path := range pathSet {
		paths = append(paths, path)
	}
	return paths
}

// ClaimPrivateFiles 在私有业务（如反馈附件）引用文件后激活文件，
// 但保持 access_scope=private，避免反馈截图暴露到公开 /uploads。
func ClaimPrivateFiles(tx *gorm.DB, fileIDs []uint) error {
	if len(fileIDs) == 0 {
		return nil
	}
	return tx.Transaction(func(claimTx *gorm.DB) error {
		if _, err := lockClaimableFiles(claimTx, fileIDs); err != nil {
			return err
		}
		now := time.Now()
		return claimTx.Model(&models.File{}).Where("id IN ? AND status <> ?", fileIDs, models.FileStatusDeleting).Updates(map[string]interface{}{
			"status":     "active",
			"claimed_at": &now,
		}).Error
	})
}

// ClaimPrivateMessageFile 在私信引用附件后激活文件，但保持 private 访问范围。
func ClaimPrivateMessageFile(tx *gorm.DB, fileID uint) error {
	if fileID == 0 {
		return fmt.Errorf("%w: 文件 ID 不能为 0", ErrInvalidImageFileReference)
	}
	return tx.Transaction(func(claimTx *gorm.DB) error {
		if _, err := lockClaimableFiles(claimTx, []uint{fileID}); err != nil {
			return err
		}
		now := time.Now()
		result := claimTx.Model(&models.File{}).Where("id = ? AND status <> ?", fileID, models.FileStatusDeleting).Updates(map[string]interface{}{
			"status":     "active",
			"claimed_at": &now,
		})
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected != 1 {
			return fmt.Errorf("%w: 文件记录不存在", ErrInvalidImageFileReference)
		}
		return nil
	})
}

// ResolveUploadPath 将 /uploads/ 下的数据库路径解析为磁盘路径，并拒绝路径穿越。
func ResolveUploadPath(uploadDir, publicPath string) (string, error) {
	clean := filepath.ToSlash(filepath.Clean(strings.TrimSpace(publicPath)))
	if !strings.HasPrefix(clean, "/uploads/") && !strings.HasPrefix(clean, "uploads/") {
		return "", ErrInvalidImageFileReference
	}
	relative := strings.TrimPrefix(strings.TrimPrefix(clean, "/"), "uploads/")
	if relative == "" || relative == "." || strings.HasPrefix(relative, "../") {
		return "", ErrInvalidImageFileReference
	}
	root := strings.TrimSpace(uploadDir)
	if root == "" {
		root = strings.TrimSpace(os.Getenv("UPLOAD_DIR"))
	}
	if root == "" {
		root = "uploads"
	}
	rootAbs, err := filepath.Abs(filepath.Clean(root))
	if err != nil {
		return "", err
	}
	fullAbs, err := filepath.Abs(filepath.Join(rootAbs, filepath.FromSlash(relative)))
	if err != nil {
		return "", err
	}
	rel, err := filepath.Rel(rootAbs, fullAbs)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) || filepath.IsAbs(rel) {
		return "", ErrInvalidImageFileReference
	}
	return fullAbs, nil
}

func normalizeUploadReference(raw string) (string, bool) {
	parsed, err := url.Parse(strings.TrimSpace(raw))
	if err != nil {
		return "", false
	}
	path := filepath.ToSlash(filepath.Clean(parsed.Path))
	path = strings.TrimPrefix(path, "/api")
	if !strings.HasPrefix(path, "/uploads/") && !strings.HasPrefix(path, "uploads/") {
		return "", false
	}
	if strings.HasPrefix(path, "uploads/") {
		path = "/" + path
	}
	return path, true
}

func imageDiskPath(publicPath string) (string, error) {
	return ResolveUploadPath("", publicPath)
}

// HasActivePublicReferences 检查指定 fileID 是否仍存在有效公开业务引用。
func HasActivePublicReferences(tx *gorm.DB, fileID uint, filePath string) (bool, error) {
	return newPublicReferenceChecker(tx).hasActivePublicReferences(fileID, filePath)
}

func (checker *publicReferenceChecker) hasActivePublicReferences(fileID uint, filePath string) (bool, error) {
	tx := checker.db
	if fileID == 0 {
		return false, nil
	}
	// 礼盒目录只存超管发布的不可变素材。历史开奖结果仍引用旧路径。
	if strings.HasPrefix(filePath, giftUploadPrefix) {
		return true, nil
	}
	// 实拍审核、所属菜品和食堂都允许公开时，才构成公开引用。
	if checker.hasTable("canteen_dish_photos") {
		var dishPhotoCount int64
		if err := tx.Table("canteen_dish_photos AS photo").
			Joins("JOIN canteen_dishes dish ON dish.id = photo.dish_id").
			Joins("JOIN canteens canteen ON canteen.id = dish.canteen_id").
			Where("photo.file_id = ? AND photo.status = ? AND dish.status = ? AND canteen.verified = ?",
				fileID, models.DishPhotoStatusApproved, models.DishStatusActive, true).
			Count(&dishPhotoCount).Error; err != nil {
			return false, err
		}
		if dishPhotoCount > 0 {
			return true, nil
		}
	}

	// 2. 帖子图片 (post_images join posts 有效状态)
	if checker.hasTable("post_images") && checker.hasTable("posts") {
		var postImageCount int64
		if err := tx.Table("post_images AS pi").
			Joins("JOIN posts p ON p.id = pi.post_id").
			Where("pi.file_id = ? AND p.status IN ?", fileID,
				[]models.PostStatus{
					models.PostStatusNormal,
					models.PostStatusSold,
					models.PostStatusClosed,
				}).
			Count(&postImageCount).Error; err != nil {
			return false, err
		}
		if postImageCount > 0 {
			return true, nil
		}
	}

	// 2b. 回复图片 (reply_images join replies 有效状态)
	if checker.hasTable("reply_images") && checker.hasTable("replies") {
		var replyImageCount int64
		if err := tx.Table("reply_images AS ri").
			Joins("JOIN replies r ON r.id = ri.reply_id").
			Where("ri.file_id = ? AND r.status = ?", fileID, models.ReplyStatusNormal).
			Count(&replyImageCount).Error; err != nil {
			return false, err
		}
		if replyImageCount > 0 {
			return true, nil
		}
	}

	// 收藏和私信只保证资源仍被使用，不构成公开发布授权。

	return checker.hasPublicPathReference(filePath)
}

// ReconcileFilePublicAccess 按当前全部公开引用双向更新权限，与业务状态同事务执行。
// 恢复公开引用不复活已经删除的文件；其他公开引用仍在时也不能误降权。
func ReconcileFilePublicAccess(tx *gorm.DB, fileIDs ...uint) error {
	if len(fileIDs) == 0 {
		return nil
	}
	ids := append([]uint(nil), fileIDs...)
	sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
	for _, id := range ids {
		if id == 0 {
			continue
		}
		var file models.File
		// 多个业务事务共享文件时先串行锁定，再读取最新公开引用。
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Select("id", "path", "status", "access_scope").First(&file, id).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				continue
			}
			return err
		}
		if file.Status == models.FileStatusDeleting {
			continue
		}
		hasPublic, err := HasActivePublicReferences(tx, file.ID, file.Path)
		if err != nil {
			return err
		}
		scope := models.FileAccessPrivate
		if hasPublic && (file.Status == "active" || file.Status == "temporary") {
			scope = models.FileAccessPublic
		}
		updates := map[string]interface{}{}
		if scope != file.AccessScope {
			updates["access_scope"] = scope
		}
		if scope == models.FileAccessPublic && file.Status == "temporary" {
			updates["status"] = "active"
			updates["claimed_at"] = gorm.Expr("COALESCE(claimed_at, CURRENT_TIMESTAMP)")
		}
		if len(updates) > 0 {
			if err := tx.Model(&models.File{}).Where("id = ?", file.ID).Updates(updates).Error; err != nil {
				return err
			}
		}
	}
	return nil
}

// ReconcileDishPhotoPublicAccess 保留实拍审核状态，只同步指定菜品关联文件的公开权限。
func ReconcileDishPhotoPublicAccess(tx *gorm.DB, dishIDs ...uint) error {
	if len(dishIDs) == 0 {
		return nil
	}
	var ids []uint
	if err := tx.Model(&models.CanteenDishPhoto{}).Where("dish_id IN ?", dishIDs).
		Distinct("file_id").Order("file_id").Pluck("file_id", &ids).Error; err != nil {
		return err
	}
	return ReconcileFilePublicAccess(tx, ids...)
}
