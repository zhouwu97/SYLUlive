package models

import (
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"unicode/utf8"
)

const (
	ArticleContentVersion  = 1
	ArticleMaxTitleRunes   = 60
	ArticleMaxBlocks       = 80
	ArticleMaxImages       = 20
	ArticleMaxTextRunes    = 10000
	ArticleMaxHeadingRunes = 80
	ArticleMaxCaptionRunes = 80
)

// ErrInvalidArticleBlocks 表示文章内容块不符合协议约束。
var ErrInvalidArticleBlocks = errors.New("文章内容格式无效")

// ArticleBlockType 文章内容块白名单类型。
type ArticleBlockType string

const (
	ArticleBlockParagraph ArticleBlockType = "paragraph"
	ArticleBlockHeading   ArticleBlockType = "heading"
	ArticleBlockImage     ArticleBlockType = "image"
	ArticleBlockDivider   ArticleBlockType = "divider"
)

// ArticleContentBlocks 图文混排文章的结构化正文，作为文章正文的唯一权威来源。
type ArticleContentBlocks struct {
	Version int            `json:"version"`
	Blocks  []ArticleBlock `json:"blocks"`
}

// ArticleBlock 单个文章内容块，id 在单篇文章内唯一且稳定。
type ArticleBlock struct {
	ID      string           `json:"id"`
	Type    ArticleBlockType `json:"type"`
	Level   int              `json:"level,omitempty"`
	Text    string           `json:"text,omitempty"`
	FileID  uint             `json:"file_id,omitempty"`
	Caption string           `json:"caption,omitempty"`
}

// ParsedArticle 保存校验规范化后的文章结果及派生的兼容字段。
type ParsedArticle struct {
	NormalizedJSON string
	Document       ArticleContentBlocks
	DerivedContent string
	ImageFileIDs   []uint
}

func isValidArticleBlockID(id string) bool {
	if len(id) == 0 || len(id) > 40 {
		return false
	}
	for i := 0; i < len(id); i++ {
		c := id[i]
		if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-' {
			continue
		}
		return false
	}
	return true
}

// ParseArticleBlocks 校验并规范化文章内容块，同时派生旧端兼容纯文本和有序图片 ID。
func ParseArticleBlocks(raw string) (*ParsedArticle, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return nil, fmt.Errorf("%w: 缺少文章内容块", ErrInvalidArticleBlocks)
	}
	var doc ArticleContentBlocks
	if err := json.Unmarshal([]byte(raw), &doc); err != nil {
		return nil, fmt.Errorf("%w: JSON 解析失败", ErrInvalidArticleBlocks)
	}
	if doc.Version != ArticleContentVersion {
		return nil, fmt.Errorf("%w: 不支持的文章协议版本 %d", ErrInvalidArticleBlocks, doc.Version)
	}
	if len(doc.Blocks) == 0 || len(doc.Blocks) > ArticleMaxBlocks {
		return nil, fmt.Errorf("%w: 内容块数量需在 1 至 %d 之间", ErrInvalidArticleBlocks, ArticleMaxBlocks)
	}

	normalized := make([]ArticleBlock, 0, len(doc.Blocks))
	seenBlockIDs := make(map[string]struct{}, len(doc.Blocks))
	seenFileIDs := make(map[uint]struct{}, ArticleMaxImages)
	imageFileIDs := make([]uint, 0, ArticleMaxImages)
	imageBlockCount := 0
	textParts := make([]string, 0, len(doc.Blocks))
	totalTextRunes := 0
	hasMeaningfulContent := false

	for _, blk := range doc.Blocks {
		id := strings.TrimSpace(blk.ID)
		if !isValidArticleBlockID(id) {
			return nil, fmt.Errorf("%w: 块标识无效", ErrInvalidArticleBlocks)
		}
		if _, dup := seenBlockIDs[id]; dup {
			return nil, fmt.Errorf("%w: 块标识 %s 重复", ErrInvalidArticleBlocks, id)
		}
		seenBlockIDs[id] = struct{}{}

		switch blk.Type {
		case ArticleBlockParagraph:
			text := strings.TrimSpace(blk.Text)
			if text == "" {
				continue
			}
			totalTextRunes += utf8.RuneCountInString(text)
			if totalTextRunes > ArticleMaxTextRunes {
				return nil, fmt.Errorf("%w: 文章正文总字数不能超过 %d 字", ErrInvalidArticleBlocks, ArticleMaxTextRunes)
			}
			normalized = append(normalized, ArticleBlock{
				ID:   id,
				Type: ArticleBlockParagraph,
				Text: text,
			})
			textParts = append(textParts, text)
			hasMeaningfulContent = true

		case ArticleBlockHeading:
			text := strings.TrimSpace(blk.Text)
			if text == "" {
				continue
			}
			level := blk.Level
			if level == 0 {
				level = 2
			}
			if level != 2 {
				return nil, fmt.Errorf("%w: 仅支持二级小标题", ErrInvalidArticleBlocks)
			}
			runes := utf8.RuneCountInString(text)
			if runes > ArticleMaxHeadingRunes {
				return nil, fmt.Errorf("%w: 小标题不能超过 %d 字", ErrInvalidArticleBlocks, ArticleMaxHeadingRunes)
			}
			totalTextRunes += runes
			if totalTextRunes > ArticleMaxTextRunes {
				return nil, fmt.Errorf("%w: 文章正文总字数不能超过 %d 字", ErrInvalidArticleBlocks, ArticleMaxTextRunes)
			}
			normalized = append(normalized, ArticleBlock{
				ID:    id,
				Type:  ArticleBlockHeading,
				Level: 2,
				Text:  text,
			})
			textParts = append(textParts, text)
			hasMeaningfulContent = true

		case ArticleBlockImage:
			if blk.FileID == 0 {
				return nil, fmt.Errorf("%w: 图片块缺少有效的 file_id", ErrInvalidArticleBlocks)
			}
			imageBlockCount++
			if imageBlockCount > ArticleMaxImages {
				return nil, fmt.Errorf("%w: 文章图片数量不能超过 %d 张", ErrInvalidArticleBlocks, ArticleMaxImages)
			}
			caption := strings.TrimSpace(blk.Caption)
			captionRunes := utf8.RuneCountInString(caption)
			if captionRunes > ArticleMaxCaptionRunes {
				return nil, fmt.Errorf("%w: 图片描述不能超过 %d 字", ErrInvalidArticleBlocks, ArticleMaxCaptionRunes)
			}
			if caption != "" {
				totalTextRunes += captionRunes
				if totalTextRunes > ArticleMaxTextRunes {
					return nil, fmt.Errorf("%w: 文章正文总字数不能超过 %d 字", ErrInvalidArticleBlocks, ArticleMaxTextRunes)
				}
				// 图注并入兼容纯文本，使全文搜索、文本治理与旧端降级阅读均可覆盖图注。
				textParts = append(textParts, caption)
			}
			if _, exists := seenFileIDs[blk.FileID]; !exists {
				seenFileIDs[blk.FileID] = struct{}{}
				imageFileIDs = append(imageFileIDs, blk.FileID)
			}
			normalized = append(normalized, ArticleBlock{
				ID:      id,
				Type:    ArticleBlockImage,
				FileID:  blk.FileID,
				Caption: caption,
			})
			hasMeaningfulContent = true

		case ArticleBlockDivider:
			// 规范化时跳过开头和连续重复的分割线。
			if len(normalized) == 0 || normalized[len(normalized)-1].Type == ArticleBlockDivider {
				continue
			}
			normalized = append(normalized, ArticleBlock{
				ID:   id,
				Type: ArticleBlockDivider,
			})

		default:
			return nil, fmt.Errorf("%w: 不支持的块类型 %s", ErrInvalidArticleBlocks, blk.Type)
		}
	}

	// 去掉末尾多余的分割线。
	for len(normalized) > 0 && normalized[len(normalized)-1].Type == ArticleBlockDivider {
		normalized = normalized[:len(normalized)-1]
	}
	if !hasMeaningfulContent || len(normalized) == 0 {
		return nil, fmt.Errorf("%w: 文章至少需要包含一段文字或一张图片", ErrInvalidArticleBlocks)
	}

	cleanDoc := ArticleContentBlocks{
		Version: ArticleContentVersion,
		Blocks:  normalized,
	}
	encoded, err := json.Marshal(cleanDoc)
	if err != nil {
		return nil, err
	}
	return &ParsedArticle{
		NormalizedJSON: string(encoded),
		Document:       cleanDoc,
		DerivedContent: strings.Join(textParts, "\n\n"),
		ImageFileIDs:   imageFileIDs,
	}, nil
}

// InspectStoredArticleVersion 检查已存储文章的协议版本，避免旧协议覆盖更高版本或损坏数据。
func InspectStoredArticleVersion(raw string) (int, bool) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return 0, false
	}
	var head struct {
		Version int `json:"version"`
	}
	if err := json.Unmarshal([]byte(raw), &head); err != nil {
		return 0, false
	}
	return head.Version, head.Version == ArticleContentVersion
}

// HydrateArticleBlocks 为详情/编辑响应解析文章块，列表接口不调用以控制信息流载荷。
func (p *Post) HydrateArticleBlocks() {
	if p.ContentKind != PostContentKindArticle || strings.TrimSpace(p.ContentBlocks) == "" {
		p.ArticleBlocks = nil
		return
	}
	var doc ArticleContentBlocks
	if err := json.Unmarshal([]byte(p.ContentBlocks), &doc); err != nil {
		p.ArticleBlocks = nil
		return
	}
	p.ArticleBlocks = &doc
}
