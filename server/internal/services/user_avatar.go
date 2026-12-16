package services

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"image"
	"image/gif"
	"io"
	"net/http"
	"net/url"
	"os"
	"path"
	"strconv"
	"strings"
	"time"

	"shenliyuan/internal/models"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

const (
	AvatarAnimationMinLevel = 6
	avatarGIFMaxBytes       = 3 * 1024 * 1024
	avatarGIFMaxEdge        = 512
	avatarGIFMaxFrames      = 60
)

var (
	ErrAvatarAnimationLevel = errors.New("达到全站 Lv.6 后可使用动态头像")
	ErrAvatarGIFLimits      = errors.New("GIF 头像须在 3 MiB、最长边 512 像素、60 帧以内，且文件完整")
	ErrAvatarFormat         = errors.New("头像只支持静态 JPG、PNG 或 GIF")
	ErrAvatarAccount        = errors.New("账号当前不可用")
)

type AvatarURLs struct {
	Avatar    string `json:"avatar"`
	Animation string `json:"avatar_animation_url"`
}

func PublicAvatarAnimation(user models.User) string {
	if user.Avatar == "" || CalculateUserLevel(user.Exp) < AvatarAnimationMinLevel ||
		(user.AccountStatus != "" && user.AccountStatus != "active") {
		return ""
	}
	return user.AvatarAnimationURL
}

// AvatarGIFReference 返回当前头像所使用的 GIF 原文件，包含只展示派生封面的历史头像。
func AvatarGIFReference(user models.User) string {
	if user.AvatarAnimationURL != "" {
		return user.AvatarAnimationURL
	}
	if !strings.HasPrefix(user.Avatar, "/uploads/") {
		return ""
	}
	cover, _ := normalizeUploadReference(user.Avatar)
	suffix := fmt.Sprintf("_v%d_%s.png", models.ImageVariantGIFRecipeVersion, ImageVariantThumb)
	if strings.HasSuffix(cover, suffix) {
		return strings.TrimSuffix(cover, suffix) + ".gif"
	}
	return ""
}

// SaveUserAvatar 在同一事务内锁定资格和文件引用，避免经验变动或文件清理与换头像交错。
func SaveUserAvatar(tx *gorm.DB, uploadDir string, userID uint, avatar string) (AvatarURLs, error) {
	var empty AvatarURLs
	var user models.User
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
		Select("id", "exp", "account_status", "avatar", "avatar_animation_url").First(&user, userID).Error; err != nil {
		return empty, err
	}
	if user.AccountStatus != "" && user.AccountStatus != "active" {
		return empty, ErrAvatarAccount
	}
	file, previousIDs, err := lockAvatarFiles(tx, avatar, AvatarGIFReference(user))
	if err != nil {
		return empty, err
	}
	if file.UploaderID != user.ID {
		var grants int64
		if err := tx.Model(&models.FileUploadGrant{}).Where("file_id = ? AND user_id = ?", file.ID, user.ID).Count(&grants).Error; err != nil {
			return empty, err
		}
		if grants == 0 {
			return empty, ErrInvalidImageFileReference
		}
	}
	if file.MimeType == "image/gif" && CalculateUserLevel(user.Exp) < AvatarAnimationMinLevel {
		return empty, ErrAvatarAnimationLevel
	}
	urls, err := avatarImagePaths(tx, uploadDir, file)
	if err != nil {
		return empty, err
	}
	urls, err = bindAvatar(tx, &user, file.ID, urls, "")
	if err != nil {
		return empty, err
	}
	return urls, ReconcileFilePublicAccess(tx, previousIDs...)
}

func lockAvatarFiles(tx *gorm.DB, avatar, previousAnimation string) (models.File, []uint, error) {
	var file models.File
	parsed, err := url.Parse(strings.TrimSpace(avatar))
	if err != nil || parsed.IsAbs() || parsed.Host != "" || strings.Contains(parsed.Path, "\\") ||
		strings.Contains(parsed.Path, "..") {
		return file, nil, ErrInvalidImageFileReference
	}
	sourcePath, valid := normalizeUploadReference(parsed.Path)
	if !valid {
		return file, nil, ErrInvalidImageFileReference
	}
	previousPath, _ := normalizeUploadReference(previousAnimation)
	var files []models.File
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
		Where("path IN ?", uploadReferenceCandidates(sourcePath, previousPath)).
		Order("id ASC").Find(&files).Error; err != nil {
		return file, nil, err
	}
	var previousIDs []uint
	for _, candidate := range files {
		normalized, _ := normalizeUploadReference(candidate.Path)
		if normalized == sourcePath {
			file = candidate
		} else if normalized == previousPath {
			previousIDs = append(previousIDs, candidate.ID)
		}
	}
	if file.ID == 0 {
		return file, nil, ErrInvalidImageFileReference
	}
	if file.Status == models.FileStatusDeleting {
		return file, nil, ErrFileBeingDeleted
	}
	return file, previousIDs, nil
}

func avatarImagePaths(tx *gorm.DB, uploadDir string, file models.File) (AvatarURLs, error) {
	var empty AvatarURLs
	origin, _ := normalizeUploadReference(file.Path)
	filename, err := ResolveUploadPath(uploadDir, origin)
	if err != nil {
		return empty, ErrInvalidImageFileReference
	}
	source, err := os.Open(filename)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return empty, ErrInvalidImageFileReference
		}
		return empty, err
	}
	defer source.Close()
	var header [512]byte
	n, err := source.ReadAt(header[:], 0)
	if err != nil && !errors.Is(err, io.EOF) {
		return empty, err
	}
	mimeType := http.DetectContentType(header[:n])
	if mimeType != file.MimeType {
		return empty, ErrAvatarFormat
	}
	switch mimeType {
	case "image/jpeg":
		return AvatarURLs{Avatar: origin}, nil
	case "image/png":
		if !isStaticAvatarPNG(source) {
			return empty, ErrAvatarFormat
		}
		return AvatarURLs{Avatar: origin}, nil
	case "image/gif":
		if path.Ext(origin) != ".gif" {
			return empty, ErrAvatarFormat
		}
		animation, err := readAvatarGIF(source)
		if err != nil {
			return empty, err
		}
		cover, err := storeAvatarThumbnail(tx, uploadDir, file, animation.Config, selectGIFCover(animation))
		return AvatarURLs{Avatar: cover, Animation: origin}, err
	default:
		return empty, ErrAvatarFormat
	}
}

func isStaticAvatarPNG(source io.ReadSeeker) bool {
	// APNG 的 acTL 位于首个 IDAT 之前，静图入口只读取区块头。
	if _, err := source.Seek(8, io.SeekStart); err != nil {
		return false
	}
	var chunk [8]byte
	for {
		if _, err := io.ReadFull(source, chunk[:]); err != nil {
			return false
		}
		switch string(chunk[4:]) {
		case "acTL":
			return false
		case "IDAT":
			return true
		}
		length := int64(binary.BigEndian.Uint32(chunk[:4]))
		if _, err := source.Seek(length+4, io.SeekCurrent); err != nil {
			return false
		}
	}
}

func readAvatarGIF(source io.Reader) (*gif.GIF, error) {
	data, err := io.ReadAll(io.LimitReader(source, avatarGIFMaxBytes+1))
	if err != nil {
		return nil, err
	}
	if len(data) > avatarGIFMaxBytes {
		return nil, ErrAvatarGIFLimits
	}
	config, err := gif.DecodeConfig(bytes.NewReader(data))
	if err != nil || config.Width < 1 || config.Height < 1 ||
		max(config.Width, config.Height) > avatarGIFMaxEdge ||
		!gifWithinBudget(data, config.Width, config.Height, avatarGIFMaxFrames) {
		return nil, ErrAvatarGIFLimits
	}
	animation, err := gif.DecodeAll(bytes.NewReader(data))
	if err != nil {
		return nil, ErrAvatarGIFLimits
	}
	return animation, nil
}

func storeAvatarThumbnail(tx *gorm.DB, uploadDir string, file models.File, config image.Config, frame image.Image) (string, error) {
	// 与异步 worker 使用同一配方。即使 worker 已领取这张图，两个写入也生成相同内容。
	coverPath, _ := ImageVariantPath(file.Path, file.MimeType, ImageVariantThumb)
	record := models.ImageVariant{
		FileID: file.ID, Variant: ImageVariantThumb, RecipeVersion: models.ImageVariantGIFRecipeVersion,
		Status: models.ImageVariantStatusReady, Path: coverPath, MimeType: "image/png",
	}
	canvas := image.Rect(0, 0, config.Width, config.Height)
	cover := resizeImageVariant(frame, canvas, ImageVariantThumbMaxDimension, ImageVariantThumb)
	metadata, err := writeImageVariant(uploadDir, record.Path, record.MimeType, cover, 0)
	if err != nil {
		return "", err
	}
	record.Width, record.Height, record.Size = metadata.Width, metadata.Height, metadata.Size
	if err := tx.Clauses(clause.OnConflict{
		Columns:   []clause.Column{{Name: "file_id"}, {Name: "variant"}, {Name: "recipe_version"}},
		DoUpdates: clause.AssignmentColumns([]string{"status", "path", "mime_type", "width", "height", "size", "next_attempt_at", "started_at", "last_error", "updated_at"}),
	}).Create(&record).Error; err != nil {
		return "", err
	}
	coverPath, _ = normalizeUploadReference(coverPath)
	return coverPath, nil
}

func bindAvatar(tx *gorm.DB, user *models.User, fileID uint, urls AvatarURLs, legacyURL string) (AvatarURLs, error) {
	// 同一时钟刻度内重复保存也要让缓存失效。调用方持有用户行锁。
	_, rawVersion, _ := strings.Cut(user.Avatar, "?v=")
	previous, _ := strconv.ParseInt(rawVersion, 10, 64)
	version := "?v=" + strconv.FormatInt(max(time.Now().UnixNano(), previous+1), 10)
	if urls.Avatar != "" {
		urls.Avatar += version
	}
	if urls.Animation != "" {
		urls.Animation += version
	}
	if err := tx.Model(&models.User{}).Where("id = ?", user.ID).Updates(map[string]interface{}{
		"avatar": urls.Avatar, "avatar_animation_url": urls.Animation, "avatar_legacy_url": legacyURL,
	}).Error; err != nil {
		return AvatarURLs{}, err
	}
	if fileID == 0 {
		return urls, nil
	}
	return urls, ClaimPublicImageFiles(tx, []uint{fileID})
}

type LegacyGIFAvatarMigration struct {
	AnimationReady int
	CoverOnly      int
	DefaultAvatar  int
}

// MigrateLegacyGIFAvatars 保留原始地址，只有符合现行限制的历史 GIF 才能播放。
func MigrateLegacyGIFAvatars(db *gorm.DB, uploadDir string) (LegacyGIFAvatarMigration, error) {
	var result LegacyGIFAvatarMigration
	var users []models.User
	err := db.Select("id", "avatar").
		Where("LOWER(avatar) LIKE ?", "%.gif%").
		Where("account_status IN ? OR account_status IS NULL", []string{"", "active"}).
		FindInBatches(&users, 100, func(_ *gorm.DB, _ int) error {
			for _, user := range users {
				parsed, err := url.Parse(user.Avatar)
				if err != nil || !strings.EqualFold(path.Ext(parsed.Path), ".gif") {
					continue
				}
				urls, migrated, err := migrateLegacyGIFAvatar(db, uploadDir, user, parsed)
				if err != nil {
					return fmt.Errorf("转换历史 GIF 头像 %d: %w", user.ID, err)
				}
				if !migrated {
					continue
				}
				switch {
				case urls.Animation != "":
					result.AnimationReady++
				case urls.Avatar != "":
					result.CoverOnly++
				default:
					result.DefaultAvatar++
				}
			}
			return nil
		}).Error
	return result, err
}

func migrateLegacyGIFAvatar(db *gorm.DB, uploadDir string, snapshot models.User, original *url.URL) (AvatarURLs, bool, error) {
	var urls AvatarURLs
	var migrated bool
	err := db.Transaction(func(tx *gorm.DB) error {
		var user models.User
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Select("id", "avatar", "account_status").First(&user, snapshot.ID).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return nil
			}
			return err
		}
		if user.Avatar != snapshot.Avatar || (user.AccountStatus != "" && user.AccountStatus != "active") {
			return nil
		}
		var fileID uint
		local := original.Scheme == "" && original.Host == ""
		sameSite := (original.Scheme == "https" || original.Scheme == "http") &&
			strings.EqualFold(original.Hostname(), "sylulive.online") && original.User == nil
		if local || sameSite {
			file, _, err := lockAvatarFiles(tx, original.Path, "")
			if err != nil && !errors.Is(err, ErrInvalidImageFileReference) {
				return err
			}
			if err == nil && file.MimeType == "image/gif" && file.AccessScope == models.FileAccessPublic {
				urls, err = avatarImagePaths(tx, uploadDir, file)
				if errors.Is(err, ErrAvatarGIFLimits) || errors.Is(err, ErrInvalidImageFileReference) {
					urls.Avatar, err = legacyGIFCover(tx, uploadDir, file)
				}
				if err != nil && !errors.Is(err, ErrAvatarFormat) {
					return err
				}
				if urls.Avatar != "" {
					fileID = file.ID
				}
			}
		}
		var err error
		urls, err = bindAvatar(tx, &user, fileID, urls, user.Avatar)
		migrated = err == nil
		return err
	})
	return urls, migrated, err
}

func legacyGIFCover(tx *gorm.DB, uploadDir string, file models.File) (string, error) {
	path, ready, err := ReadyPublicImageVariantPath(tx, file.Path, ImageVariantThumb)
	if err != nil {
		return "", err
	}
	if ready {
		name, err := ResolveUploadPath(uploadDir, path)
		if err != nil {
			return "", err
		}
		info, err := os.Stat(name)
		if err != nil && !errors.Is(err, os.ErrNotExist) {
			return "", err
		}
		if err == nil && info.Mode().IsRegular() && info.Size() > 0 {
			path, _ = normalizeUploadReference(path)
			return path, nil
		}
	}

	name, err := ResolveUploadPath(uploadDir, file.Path)
	if err != nil {
		return "", err
	}
	source, err := os.Open(name)
	if errors.Is(err, os.ErrNotExist) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	defer source.Close()
	config, err := gif.DecodeConfig(source)
	if err != nil || config.Width < 1 || config.Height < 1 ||
		max(config.Width, config.Height) > ImageMaxDimension ||
		int64(config.Width)*int64(config.Height) > ImageMaxPixels {
		return "", nil
	}
	if _, err := source.Seek(0, io.SeekStart); err != nil {
		return "", err
	}
	first, err := gif.Decode(source)
	if err != nil {
		return "", nil
	}
	frame := representativeGIFFrame(source, first, config.Width, config.Height)
	return storeAvatarThumbnail(tx, uploadDir, file, config, frame)
}
