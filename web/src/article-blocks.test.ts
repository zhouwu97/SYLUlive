import {describe, expect, it} from 'vitest';
import {
  articleDraftFromPost,
  createArticleBlockId,
  hasSupportedArticleBlocks,
  serializeArticleDraft,
  type WebArticleDraftBlock,
} from './article-blocks';

describe('article-blocks', () => {
  it('validates supported content_blocks protocol versions', () => {
    expect(hasSupportedArticleBlocks({version: 1, blocks: [{id: 'b1', type: 'paragraph', text: 'hi'}]})).toBe(true);
    expect(hasSupportedArticleBlocks({version: 2, blocks: [{id: 'b1', type: 'paragraph', text: 'future'}]})).toBe(false);
    expect(hasSupportedArticleBlocks({version: 1, blocks: []})).toBe(false);
    expect(hasSupportedArticleBlocks(null)).toBe(false);
  });

  it('normalizes dividers, trims captions, and skips empty text blocks when serializing', () => {
    const blocks: WebArticleDraftBlock[] = [
      {id: 'd0', type: 'divider', text: '', caption: ''},
      {id: 'h1', type: 'heading', level: 2, text: '  章节一  ', caption: ''},
      {id: 'p0', type: 'paragraph', text: '   ', caption: ''},
      {id: 'i1', type: 'image', text: '', caption: '  图注  ', existingImage: {file_id: 101, url: '/u/101.jpg'}},
      {id: 'd1', type: 'divider', text: '', caption: ''},
      {id: 'd2', type: 'divider', text: '', caption: ''},
      {id: 'p1', type: 'paragraph', text: '正文内容', caption: ''},
      {id: 'd3', type: 'divider', text: '', caption: ''},
    ];
    const doc = serializeArticleDraft(blocks, b => Number(b.existingImage?.file_id || 0));
    expect(doc.version).toBe(1);
    expect(doc.blocks).toEqual([
      {id: 'h1', type: 'heading', level: 2, text: '章节一'},
      {id: 'i1', type: 'image', file_id: 101, caption: '图注'},
      {id: 'd1', type: 'divider'},
      {id: 'p1', type: 'paragraph', text: '正文内容'},
    ]);
  });

  it('preserves missing images and captions instead of silently dropping them, and refuses to serialize unresolved images', () => {
    const restored = articleDraftFromPost({
      content_blocks: {
        version: 1,
        blocks: [
          {id: 'h1', type: 'heading', level: 2, text: '小标题'},
          {id: 'i1', type: 'image', file_id: 77, caption: '正常截图'},
          {id: 'i2', type: 'image', file_id: 888, caption: '已丢失图片原图注'},
        ],
      },
      images: [{file_id: 77, url: '/u/77.jpg'}],
    });
    expect(restored.map(b => b.type)).toEqual(['heading', 'image', 'image', 'paragraph']);
    expect(restored[1].existingImage?.file_id).toBe(77);
    expect(restored[1].missingImage).toBeFalsy();
    expect(restored[2].id).toBe('i2');
    expect(restored[2].missingImage).toBe(true);
    expect(restored[2].originalFileId).toBe(888);
    expect(restored[2].caption).toBe('已丢失图片原图注');

    // 禁止静默跳过缺失图片提交。
    expect(() => serializeArticleDraft(restored, b => Number(b.existingImage?.file_id || 0))).toThrow(/不可用/);
    // 预览模式允许跳过缺失图而不崩溃。
    const previewDoc = serializeArticleDraft(restored, b => Number(b.existingImage?.file_id || 0), {allowUnresolvedForPreview: true});
    expect(previewDoc.blocks.map(b => b.id)).toEqual(['h1', 'i1']);
  });

  it('generates collision-free server-valid block IDs even with sparse existing IDs', () => {
    const existing = new Set(['b1', 'b14', 'b35']);
    for (let i = 0; i < 50; i++) {
      const id = createArticleBlockId(existing);
      expect(existing.has(id)).toBe(false);
      expect(id).toMatch(/^[a-zA-Z0-9_-]{1,40}$/);
      existing.add(id);
    }
  });
});
