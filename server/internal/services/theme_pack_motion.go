package services

import (
	"net/http"
	"strings"

	"shenliyuan/internal/models"
)

const themeMotionMinimum = "1.7.23"

func motionPeriod(data map[string]any, field string) (int, error) {
	ms, ok := parseJSONInt(data["periodMs"])
	if !ok || ms < 2000 || ms > 8000 {
		return 0, themeFieldError(field + ".periodMs")
	}
	return ms, nil
}

func parseStickerMotion(raw any, field string) (map[string]any, error) {
	data, err := parseJSONObject(raw, field)
	if err != nil {
		return nil, err
	}
	kind, err := parseJSONChoice(data["type"], field+".type", []string{"float", "breathe", "swing"})
	if err != nil {
		return nil, err
	}
	key := map[string]string{"float": "amplitudeDp", "breathe": "scalePercent", "swing": "angleDeg"}[kind]
	value, err := parseJSONNumber(data[key], field+"."+key, 1, 8)
	if err != nil {
		return nil, err
	}
	period, err := motionPeriod(data, field)
	if err != nil {
		return nil, err
	}
	out := map[string]any{"type": kind, key: value, "periodMs": period}
	if data["delayMs"] != nil {
		delay, ok := parseJSONInt(data["delayMs"])
		if !ok || delay < 0 || delay >= period {
			return nil, themeFieldError(field + ".delayMs")
		}
		out["delayMs"] = delay
	}
	return out, nil
}

func parseThemeAmbient(raw any, field string) (map[string]any, error) {
	data, err := parseJSONObject(raw, field)
	if err != nil {
		return nil, err
	}
	kind, err := parseJSONChoice(data["type"], field+".type", []string{"leaves", "snow", "fireflies", "glow"})
	if err != nil {
		return nil, err
	}
	period, err := motionPeriod(data, field)
	if err != nil {
		return nil, err
	}
	count, ok := parseJSONInt(data["count"])
	if !ok || count < 3 || count > 24 {
		return nil, themeFieldError(field + ".count")
	}
	allowed := []string{"home", "market", "schedule", "campus", "me", "secondary"}
	rawPages, err := parseJSONList(data["pages"], field+".pages", 1, len(allowed))
	if err != nil {
		return nil, err
	}
	pages := make([]string, 0, len(rawPages))
	seen := map[string]bool{}
	for _, item := range rawPages {
		page, err := parseJSONChoice(item, field+".pages", allowed)
		if err != nil || seen[page] {
			return nil, themeFieldError(field + ".pages")
		}
		seen[page] = true
		pages = append(pages, page)
	}
	return map[string]any{"type": kind, "periodMs": period, "count": count, "pages": pages}, nil
}

// 只从规范清单提取摘要，目录不读取私有资源，也不采信作者标签。
func themeMotionSummary(manifest map[string]any) *models.ThemeMotionInfo {
	info := &models.ThemeMotionInfo{}
	previews, _ := manifest["motionPreview"].(map[string]any)
	nav, _ := manifest["bottomNav"].(map[string]any)
	seen := map[string]bool{"nav": nav["feedback"] != nil}
	for _, mode := range []string{"light", "dark"} {
		if previews[mode] != nil {
			info.Modes = append(info.Modes, mode)
		}
		v := manifest[mode].(map[string]any)
		if v["ambient"] != nil {
			seen["ambient"] = true
		}
		art, _ := v["illustrations"].(map[string]any)
		if art["loading"] != nil {
			seen["loading"] = true
		}
		if art["emptyFrames"] != nil || art["errorFrames"] != nil {
			seen["states"] = true
		}
		ornaments, _ := v["ornaments"].(map[string]any)
		fab, _ := ornaments["fab"].(map[string]any)
		if fab["feedback"] != nil {
			seen["fab"] = true
		}
		headers, _ := v["decorations"].(map[string]any)
		for _, header := range headers {
			h, _ := header.(map[string]any)
			stickers, _ := h["stickers"].([]map[string]any)
			for _, sticker := range stickers {
				if sticker["motion"] != nil {
					seen["sticker"] = true
				}
			}
		}
	}
	for _, kind := range []string{"ambient", "sticker", "loading", "states", "nav", "fab"} {
		if seen[kind] {
			info.Effects = append(info.Effects, kind)
		}
	}
	if len(info.Effects) == 0 {
		return nil
	}
	return info
}

func parseMotionPreviews(raw any, manifest map[string]any, addRef func(string, themeAssetKind) string) error {
	if raw == nil {
		return nil
	}
	frames, err := parseJSONObject(raw, "motionPreview")
	if err != nil {
		return err
	}
	paths := map[string]any{}
	for _, mode := range []string{"light", "dark"} {
		if frames[mode] == nil {
			continue
		}
		key := "motionPreview." + mode
		file, err := parseAssetPath(frames[mode], key, "preview", false)
		if err != nil || !strings.HasSuffix(file, ".jpg") {
			return themeFieldError(key)
		}
		paths[mode] = addRef(file, themeAssetMotionPreview)
	}
	if len(paths) == 0 {
		return newThemeError(http.StatusBadRequest, ThemeCodeFieldInvalid, "motionPreview", "请选择演示的明暗模式")
	}
	manifest["motionPreview"] = paths
	return nil
}
