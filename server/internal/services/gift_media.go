package services

import (
	"archive/zip"
	"bytes"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"image"
	_ "image/gif"
	_ "image/png"
	"io"
	"mime/multipart"
	"os"
	"path"
	"path/filepath"
	"strings"
	"unicode/utf8"

	"github.com/google/uuid"
	"golang.org/x/image/riff"
	"golang.org/x/image/webp"
	"gorm.io/gorm"

	"shenliyuan/internal/models"
)

const (
	GiftSkinMaxBytes      = 12 << 20
	GiftAnimationMaxBytes = 2_000_000
	giftPrizeMaxBytes     = 260_000
	giftUploadPrefix      = "/uploads/gifts/"
)

var giftSkinSizes = map[string]image.Point{
	"closed.webp": {1024, 1390}, "back.webp": {1024, 1390}, "gift-mask.webp": {1024, 1390},
	"r.webp": {4096, 2816}, "l.webp": {3840, 2336}, "bare.webp": {960, 528}, "env.webp": {1800, 1692},
	"day.webp": {780, 1688}, "dusk.webp": {780, 1688}, "night.webp": {780, 1688}, "lit.webp": {780, 860},
}

func ListGiftSkins(db *gorm.DB) ([]models.GiftSkin, error) {
	var skins []models.GiftSkin
	err := db.Order("id DESC").Find(&skins).Error
	return skins, err
}

func UploadGiftSkin(db *gorm.DB, adminID uint, name string, file *multipart.FileHeader) (models.GiftSkin, error) {
	skin := models.GiftSkin{Name: strings.TrimSpace(name), Files: make(map[string]string)}
	if skin.Name == "" || utf8.RuneCountInString(skin.Name) > 80 {
		return skin, giftInvalid("皮肤名称应为 1–80 字")
	}
	src, err := file.Open()
	if err != nil {
		return skin, err
	}
	defer src.Close()
	data, err := readGiftSkin(src, file.Size)
	if err != nil {
		return skin, err
	}

	var written giftWrittenFiles
	err = db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Create(&skin).Error; err != nil {
			return err
		}
		files := make([]models.File, 0, len(data))
		for filename := range data {
			url := fmt.Sprintf("%sskins/%d/%s", giftUploadPrefix, skin.ID, filename)
			skin.Files[filename] = url
			size := giftSkinSizes[filename]
			mime := "image/webp"
			if filename == "frames.json" {
				mime = "application/json"
			}
			files = append(files, models.File{Path: url, MimeType: mime, Width: size.X, Height: size.Y})
		}
		if err := tx.Model(&skin).Select("Files").Updates(&skin).Error; err != nil {
			return err
		}
		if err := written.publish(tx, adminID, files, data); err != nil {
			return err
		}
		return giftLog(tx, adminID, "gift_skin_upload", skin.ID, skin.Name)
	})
	if err != nil {
		written.remove()
	}
	return skin, err
}

func readGiftSkin(src io.ReaderAt, size int64) (map[string][]byte, error) {
	if size > GiftSkinMaxBytes {
		return nil, giftInvalid("皮肤 ZIP 不能超过 12 MB")
	}
	z, err := zip.NewReader(src, size)
	if err != nil || len(z.File) != len(giftSkinSizes)+1 {
		return nil, giftInvalid("请上传根目录仅含 11 张 WebP 和 frames.json 的 ZIP")
	}
	data := make(map[string][]byte, len(z.File))
	remaining := int64(2 * GiftSkinMaxBytes)
	for _, file := range z.File {
		name := file.Name
		want, isWebP := giftSkinSizes[name]
		if (!isWebP && name != "frames.json") || data[name] != nil || !file.Mode().IsRegular() {
			return nil, giftInvalid("皮肤包文件名无效或重复")
		}
		if file.UncompressedSize64 > uint64(remaining) || !isWebP && file.UncompressedSize64 > 64<<10 {
			return nil, giftInvalid("皮肤解压后不得超过 24 MB，帧表不得超过 64 KB")
		}
		r, err := file.Open()
		if err != nil {
			return nil, giftInvalid("无法解压 " + name)
		}
		raw, err := io.ReadAll(io.LimitReader(r, remaining+1))
		r.Close()
		remaining -= int64(len(raw))
		if err != nil || remaining < 0 {
			return nil, giftInvalid("皮肤文件损坏或过大 " + name)
		}
		if isWebP {
			cfg, err := webp.DecodeConfig(bytes.NewReader(raw))
			if err != nil || cfg.Width != want.X || cfg.Height != want.Y {
				return nil, giftInvalid(fmt.Sprintf("%s 应为 %d×%d 的 WebP", name, want.X, want.Y))
			}
			if _, err = webp.Decode(bytes.NewReader(raw)); err != nil {
				return nil, giftInvalid("无法解码 " + name)
			}
		} else if !validGiftFrames(raw) {
			return nil, giftInvalid("frames.json 帧数或裁切坐标无效")
		}
		data[name] = raw
	}
	return data, nil
}

func validGiftFrames(data []byte) bool {
	var atlas map[string][][][]int
	if json.Unmarshal(data, &atlas) != nil || len(atlas) != 2 || len(atlas["r"]) != 20 || len(atlas["l"]) != 13 {
		return false
	}
	for key, frames := range atlas {
		size := giftSkinSizes[key+".webp"]
		for _, frame := range frames {
			if len(frame) == 0 {
				return false
			}
			for _, box := range frame {
				if len(box) != 6 {
					return false
				}
				x, y, w, h, dx, dy := box[0], box[1], box[2], box[3], box[4], box[5]
				if w <= 0 || h <= 0 || x < 0 || y < 0 || x > size.X-w || y > size.Y-h ||
					!image.Pt(dx, dy).In(image.Rect(0, 0, 1024, 1390)) {
					return false
				}
			}
		}
	}
	return true
}

func UploadGiftMedia(db *gorm.DB, adminID uint, kind string, file *multipart.FileHeader) (string, error) {
	switch kind {
	case "prize":
		if file.Size > giftPrizeMaxBytes {
			return "", giftInvalid("奖品图片不能超过 260000 字节")
		}
	case "animation":
		if file.Size > GiftAnimationMaxBytes {
			return "", giftInvalid("动图不能超过 2 MB")
		}
	default:
		return "", giftInvalid("图片用途无效")
	}
	src, err := file.Open()
	if err != nil {
		return "", err
	}
	defer src.Close()
	data, err := io.ReadAll(src)
	if err != nil {
		return "", err
	}
	cfg, format, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil || (format != "png" && format != "webp" && format != "gif") ||
		cfg.Width <= 0 || cfg.Height <= 0 || cfg.Width > ImageMaxDimension || cfg.Height > ImageMaxDimension ||
		cfg.Width*cfg.Height > ImageMaxPixels {
		return "", giftInvalid("请上传有效的 PNG、WebP 或 GIF 图片")
	}
	animatedWebP := format == "webp" && len(data) >= 30 && string(data[12:16]) == "VP8X" && data[20]&2 != 0
	if kind == "prize" && (cfg.Width != 720 || cfg.Height != 720 || format == "gif" || animatedWebP ||
		format == "png" && hasPNGAnimationControl(data)) {
		return "", giftInvalid("奖品图片应为 720×720 的透明 PNG 或 WebP 静图")
	}
	var decoded image.Image
	if animatedWebP {
		decoded, err = giftWebPFirstFrame(data, cfg)
	} else {
		decoded, _, err = image.Decode(bytes.NewReader(data))
	}
	if err != nil {
		return "", giftInvalid("图片解码失败")
	}
	if kind == "prize" && !giftPrizeVisible(decoded) {
		return "", giftInvalid("奖品图片需要同时包含可见内容和透明边缘")
	}

	name := uuid.NewString() + "." + format
	url := giftUploadPrefix + kind + "/" + name
	files := []models.File{{Path: url, MimeType: "image/" + format, Width: cfg.Width, Height: cfg.Height}}
	var written giftWrittenFiles
	err = db.Transaction(func(tx *gorm.DB) error {
		if err := written.publish(tx, adminID, files, map[string][]byte{name: data}); err != nil {
			return err
		}
		return giftLog(tx, adminID, "gift_media_upload", files[0].ID, kind)
	})
	if err != nil {
		written.remove()
		return "", err
	}
	return url, nil
}

func giftPrizeVisible(img image.Image) bool {
	bounds := img.Bounds()
	visible, clearEdge := false, false
	for y := bounds.Min.Y; y < bounds.Max.Y; y++ {
		for x := bounds.Min.X; x < bounds.Max.X; x++ {
			_, _, _, a := img.At(x, y).RGBA()
			if a != 0 {
				visible = true
			} else if x == bounds.Min.X || x == bounds.Max.X-1 || y == bounds.Min.Y || y == bounds.Max.Y-1 {
				clearEdge = true
			}
			if visible && clearEdge {
				return true
			}
		}
	}
	return false
}

// x/image/webp 只解静图。把首个 ANMF 的像素块封装成静图，与 GIF 一样验首帧，落盘仍用原件。
func giftWebPFirstFrame(data []byte, canvas image.Config) (image.Image, error) {
	_, chunks, err := riff.NewReader(bytes.NewReader(data))
	if err != nil {
		return nil, err
	}
	anim := false
	for {
		id, n, r, err := chunks.Next()
		if err != nil {
			return nil, err
		}
		if string(id[:]) == "ANIM" {
			anim = n == 6
		}
		if string(id[:]) != "ANMF" {
			continue
		}
		frame, err := io.ReadAll(r)
		if !anim || err != nil || len(frame) < 24 || len(frame) != int(n) {
			return nil, io.ErrUnexpectedEOF
		}
		// ANMF 的宽高和 VP8X 一样，以 24 位小端存实际尺寸减一。
		buf := append(bytes.Clone(data[:30]), frame[16:]...)
		binary.LittleEndian.PutUint32(buf[4:], uint32(len(buf)-8))
		copy(buf[24:30], frame[6:12])
		buf[20] = 0
		if string(frame[16:20]) == "ALPH" {
			buf[20] = 0x10
		}
		cfg, err := webp.DecodeConfig(bytes.NewReader(buf))
		if err != nil || cfg.Width > canvas.Width || cfg.Height > canvas.Height {
			return nil, image.ErrFormat
		}
		return webp.Decode(bytes.NewReader(buf))
	}
}

func validGiftMediaURL(kind, url string) bool {
	name, ok := strings.CutPrefix(url, giftUploadPrefix+kind+"/")
	ext := path.Ext(name)
	if !ok || (ext != ".png" && ext != ".webp" && !(kind == "animation" && ext == ".gif")) ||
		uuid.Validate(strings.TrimSuffix(name, ext)) != nil {
		return false
	}
	filename, err := imageDiskPath(url)
	if err != nil {
		return false
	}
	_, err = os.Stat(filename)
	return err == nil
}

type giftWrittenFiles []string

func (written *giftWrittenFiles) publish(tx *gorm.DB, adminID uint, files []models.File, data map[string][]byte) error {
	for i := range files {
		file := &files[i]
		// 每套皮肤都要保留独立 URL。用带目录的唯一键隔离普通上传去重，避免相同内容改变私有文件权限。
		file.Hash = strings.TrimPrefix(file.Path, "/uploads/")
		file.UploaderID = adminID
		file.Size = int64(len(data[path.Base(file.Path)]))
	}
	if err := tx.Create(&files).Error; err != nil {
		return err
	}
	ids := make([]uint, 0, len(files))
	for _, file := range files {
		filename, err := imageDiskPath(file.Path)
		if err != nil {
			return err
		}
		if err := os.MkdirAll(filepath.Dir(filename), 0755); err != nil {
			return err
		}
		f, err := os.OpenFile(filename, os.O_CREATE|os.O_WRONLY|os.O_EXCL, 0644)
		if err != nil {
			return err
		}
		*written = append(*written, filename)
		_, err = f.Write(data[path.Base(file.Path)])
		closeErr := f.Close()
		if err != nil {
			return err
		}
		if closeErr != nil {
			return closeErr
		}
		ids = append(ids, file.ID)
	}
	return claimPublicFiles(tx, ids)
}

func (written giftWrittenFiles) remove() {
	for _, filename := range written {
		_ = os.Remove(filename)
	}
}
