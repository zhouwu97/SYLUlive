package services

import (
	"errors"
	"image"
	"image/jpeg"
	"os"
	"path/filepath"

	xdraw "golang.org/x/image/draw"
)

// 商城卡片只展示约 150–180 CSS 像素宽的手机截图，360 宽足够覆盖 2x 屏。
const themePreviewThumbWidth = 360

// ThemePreviewFile 返回主题预览图路径。thumb 档首次请求时由原图生成并缓存在包目录；
// 预览随包不可变，缓存无需失效。mode 已由调用方限定为 light/dark。
func (s *ThemePackService) ThemePreviewFile(packID, mode string, thumb bool) (string, error) {
	dir := s.PackDir(packID)
	original := filepath.Join(dir, "preview_"+mode+".jpg")
	if !thumb {
		return original, nil
	}
	cached := filepath.Join(dir, "preview_"+mode+"_thumb.jpg")
	if _, err := os.Stat(cached); err == nil {
		return cached, nil
	} else if !errors.Is(err, os.ErrNotExist) {
		return "", err
	}
	source, err := os.Open(original)
	if err != nil {
		return "", err
	}
	defer source.Close()
	decoded, _, err := image.Decode(source)
	if err != nil {
		return "", err
	}
	bounds := decoded.Bounds()
	if bounds.Dx() <= themePreviewThumbWidth {
		return original, nil
	}
	height := max(1, bounds.Dy()*themePreviewThumbWidth/bounds.Dx())
	resized := image.NewRGBA(image.Rect(0, 0, themePreviewThumbWidth, height))
	xdraw.CatmullRom.Scale(resized, resized.Bounds(), decoded, bounds, xdraw.Src, nil)

	// 先写临时文件再改名，并发请求最多重复生成一次，不会读到半个文件。
	temp, err := os.CreateTemp(dir, ".preview-thumb-*")
	if err != nil {
		return "", err
	}
	defer os.Remove(temp.Name())
	if err := jpeg.Encode(temp, resized, &jpeg.Options{Quality: 82}); err != nil {
		temp.Close()
		return "", err
	}
	if err := temp.Close(); err != nil {
		return "", err
	}
	if err := os.Rename(temp.Name(), cached); err != nil {
		return "", err
	}
	return cached, nil
}
