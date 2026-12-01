package ai

import (
	"context"
	"strings"
)

// ReviewImages 通过统一 OpenAI 兼容网关提交带文字标记的图像序列。
func (p *OpenAICompatibleProvider) ReviewImages(ctx context.Context, instruction string, images []LabeledImage) (string, error) {
	parts := make([]map[string]any, 0, 2*len(images))
	for _, image := range images {
		parts = append(parts,
			map[string]any{"type": "text", "text": image.Label},
			map[string]any{"type": "image_url", "image_url": map[string]string{"url": image.DataURL}},
		)
	}
	reply, err := p.postChat(ctx, map[string]any{
		"model": p.model, "store": false, "max_completion_tokens": 1024,
		"response_format": map[string]string{"type": "json_object"},
		"messages": []map[string]any{
			{"role": "system", "content": instruction},
			{"role": "user", "content": parts},
		},
	})
	return strings.TrimSpace(reply.Content), err
}

type LabeledImage struct {
	Label   string
	DataURL string
}
