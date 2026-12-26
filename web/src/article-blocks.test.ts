import {describe, expect, it} from 'vitest';
import {
  articleDraftFromPost,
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

  it('restores draft blocks from post and safely falls back on unsupported version', () => {
    const restored = articleDraftFromPost({
      content_blocks: {
        version: 1,
        blocks: [
          {id: 'h1', type: 'heading', level: 2, text: '小标题'},
          {id: 'i1', type: 'image', file_id: 77, caption: '截图'},
        ],
      },
      images: [{file_id: 77, url: '/u/77.jpg'}],
    });
    expect(restored.map(b => b.type)).toEqual(['heading', 'image', 'paragraph']);
    expect(restored[1].existingImage?.file_id).toBe(77);
    expect(restored[1].caption).toBe('截图');

    const unsupported = articleDraftFromPost({
      content_blocks: {version: 99, blocks: [{id: 'b1', type: 'paragraph', text: 'future'}]},
      images: [],
    });
    expect(unsupported).toHaveLength(1);
    expect(unsupported[0].type).toBe('paragraph');
    expect(unsupported[0].text).toBe('');
  });
});
