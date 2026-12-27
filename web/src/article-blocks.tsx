import {useEffect, useMemo, useState} from 'react';
import {EmojiText} from './inline-emoji';
import {ImageViewer} from './image-viewer';
import {mediaURL, type MediaItem} from './media';
import {useUI} from './ui';

export const ARTICLE_CONTENT_VERSION = 1;
export const ARTICLE_MAX_TITLE_CHARS = 60;
export const ARTICLE_MAX_BLOCKS = 80;
export const ARTICLE_MAX_IMAGES = 20;
export const ARTICLE_MAX_HEADING_CHARS = 80;
export const ARTICLE_MAX_CAPTION_CHARS = 80;
export const ARTICLE_MAX_TEXT_CHARS = 10000;

export type ArticleBlockType = 'paragraph' | 'heading' | 'image' | 'divider';

export type ArticleProtocolBlock = {
  id: string;
  type: ArticleBlockType;
  level?: number;
  text?: string;
  file_id?: number;
  caption?: string;
};

export type ArticleContentBlocks = {
  version: number;
  blocks: ArticleProtocolBlock[];
};

export type WebArticleDraftBlock = {
  id: string;
  type: ArticleBlockType;
  level?: number;
  text: string;
  caption: string;
  file?: File;
  existingImage?: MediaItem;
  /** 原图片在服务端或草稿中缺失，必须由用户显式替换或删除，禁止静默丢弃。 */
  missingImage?: boolean;
  originalFileId?: number;
};

let fallbackSeq = 0;

/** 生成符合服务端白名单 `[a-zA-Z0-9_-]` 且不与已有块冲突的稳定 Block ID。 */
export function createArticleBlockId(existingIds?: Iterable<string>): string {
  const used = new Set<string>(existingIds || []);
  for (let attempt = 0; attempt < 32; attempt++) {
    const raw = typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function'
      ? `b_${crypto.randomUUID().replace(/-/g, '').slice(0, 12)}`
      : `b_${Date.now().toString(36)}_${(++fallbackSeq).toString(36)}_${Math.random().toString(36).slice(2, 6)}`;
    if (!used.has(raw)) return raw;
  }
  return `b_${Date.now().toString(36)}_${++fallbackSeq}`;
}

export function hasSupportedArticleBlocks(raw: unknown): raw is ArticleContentBlocks {
  if (!raw || typeof raw !== 'object') return false;
  const doc = raw as Partial<ArticleContentBlocks>;
  return doc.version === ARTICLE_CONTENT_VERSION && Array.isArray(doc.blocks) && doc.blocks.length > 0;
}

export function articleDraftFromPost(post?: {content_blocks?: unknown; images?: MediaItem[]}): WebArticleDraftBlock[] {
  const byFileId = new Map<number, MediaItem>();
  for (const img of post?.images || []) {
    const fid = Number(img.file_id || img.file?.id || 0);
    if (fid > 0) byFileId.set(fid, img);
  }
  const out: WebArticleDraftBlock[] = [];
  const usedIds = new Set<string>();
  const allocId = (preferred?: string) => {
    const clean = (preferred || '').trim();
    const id = clean && !usedIds.has(clean) ? clean : createArticleBlockId(usedIds);
    usedIds.add(id);
    return id;
  };
  if (hasSupportedArticleBlocks(post?.content_blocks)) {
    for (const blk of post.content_blocks.blocks) {
      const id = allocId(blk.id);
      if (blk.type === 'image') {
        const fid = Number(blk.file_id || 0);
        const img = byFileId.get(fid);
        if (!img) {
          // 保留缺失图片块及图注，等待用户显式重新选图或移除，禁止静默丢失。
          out.push({id, type: 'image', text: '', caption: blk.caption || '', missingImage: true, originalFileId: fid || undefined});
          continue;
        }
        out.push({id, type: 'image', text: '', caption: blk.caption || '', existingImage: img});
      } else if (blk.type === 'heading') {
        out.push({id, type: 'heading', level: 2, text: blk.text || '', caption: ''});
      } else if (blk.type === 'divider') {
        out.push({id, type: 'divider', text: '', caption: ''});
      } else {
        out.push({id, type: 'paragraph', text: blk.text || '', caption: ''});
      }
    }
  }
  if (!out.length || out[out.length - 1].type !== 'paragraph') {
    out.push({id: allocId(), type: 'paragraph', text: '', caption: ''});
  }
  return out;
}

export function serializeArticleDraft(
  blocks: WebArticleDraftBlock[],
  resolveFileId: (block: WebArticleDraftBlock) => number,
  options: {allowUnresolvedForPreview?: boolean} = {},
): ArticleContentBlocks {
  const out: ArticleProtocolBlock[] = [];
  for (const b of blocks) {
    if (b.type === 'paragraph') {
      const text = b.text.trim();
      if (!text) continue;
      out.push({id: b.id, type: 'paragraph', text});
    } else if (b.type === 'heading') {
      const text = b.text.trim();
      if (!text) continue;
      out.push({id: b.id, type: 'heading', level: 2, text});
    } else if (b.type === 'image') {
      const fid = b.missingImage ? 0 : resolveFileId(b);
      if (fid <= 0) {
        if (options.allowUnresolvedForPreview) continue;
        throw new Error('文章存在不可用或未完成上传的图片，请重新选择或删除后再提交');
      }
      const caption = b.caption.trim();
      out.push(caption ? {id: b.id, type: 'image', file_id: fid, caption} : {id: b.id, type: 'image', file_id: fid});
    } else if (b.type === 'divider') {
      if (!out.length || out[out.length - 1].type === 'divider') continue;
      out.push({id: b.id, type: 'divider'});
    }
  }
  while (out.length && out[out.length - 1].type === 'divider') out.pop();
  return {version: ARTICLE_CONTENT_VERSION, blocks: out};
}

export function ArticleImage({src, alt, onOpen}: {src: string; alt: string; onOpen: () => void}) {
  const [shape, setShape] = useState('normal');
  return (
    <button type="button" className={`article-inline-image is-${shape}`} onClick={onOpen}>
      <img
        src={src}
        alt={alt}
        loading="lazy"
        onLoad={({currentTarget: image}) => {
          const ratio = image.naturalHeight / image.naturalWidth;
          setShape(ratio > 2.4 ? 'long' : ratio > 1 ? 'portrait' : 'normal');
        }}
      />
      {shape === 'long' && <span>长图 · 点击查看完整</span>}
    </button>
  );
}

/** 图文混排文章只读渲染器，供详情页与 Web 发布前预览共用，复用全站 ImageViewer。 */
export function ArticleBody({
  title,
  doc,
  images,
  localUrls,
}: {
  title?: string;
  doc: ArticleContentBlocks;
  images?: MediaItem[];
  localUrls?: Map<string, string>;
}) {
  const ui = useUI();
  const byFileId = useMemo(() => {
    const map = new Map<number, MediaItem>();
    for (const img of images || []) {
      const fid = Number(img.file_id || img.file?.id || 0);
      if (fid > 0) map.set(fid, img);
    }
    return map;
  }, [images]);

  const viewerEntries = useMemo(() => {
    const entries: {blockId: string; src: string; original?: string; thumb?: string}[] = [];
    for (const block of doc.blocks) {
      if (block.type !== 'image') continue;
      const item = block.file_id ? byFileId.get(Number(block.file_id)) : undefined;
      const local = localUrls?.get(block.id);
      const viewer = local || (item ? (mediaURL(item, 'viewer') || mediaURL(item, 'origin')) : '');
      const origin = local || (item ? mediaURL(item, 'origin') : '');
      const thumb = local || (item ? mediaURL(item, 'thumb') : '');
      if (viewer || origin) {
        entries.push({blockId: block.id, src: viewer || origin!, original: origin || undefined, thumb: thumb || undefined});
      }
    }
    return entries;
  }, [doc.blocks, byFileId, localUrls]);

  const heading = String(title || '').trim();
  const openViewerAt = (blockId: string) => {
    const index = viewerEntries.findIndex(entry => entry.blockId === blockId);
    if (index < 0) return;
    ui.open(
      '图片预览',
      <ImageViewer
        images={viewerEntries.map(({src, original, thumb}) => ({src, original, thumb}))}
        initial={index}
        title={heading || '文章图片'}
      />,
      'media',
    );
  };

  return (
    <div className="article-body">
      {heading && <h1 className="article-title"><EmojiText text={heading} /></h1>}
      {doc.blocks.map(block => {
        if (block.type === 'heading' && block.text?.trim()) {
          return <h2 className="article-h2" key={block.id}><EmojiText text={block.text.trim()} /></h2>;
        }
        if (block.type === 'paragraph' && block.text?.trim()) {
          return <p className="post-body details-text article-p" key={block.id}><EmojiText text={block.text} /></p>;
        }
        if (block.type === 'divider') {
          return <hr className="article-hr" key={block.id} />;
        }
        if (block.type === 'image') {
          const item = block.file_id ? byFileId.get(Number(block.file_id)) : undefined;
          const src = localUrls?.get(block.id) || (item ? (mediaURL(item, 'medium') || mediaURL(item, 'origin')) : '');
          if (!src) return null;
          return (
            <figure className="article-figure" key={block.id}>
              <ArticleImage key={src} src={src} alt={block.caption?.trim() || '文章图片'} onOpen={() => openViewerAt(block.id)} />
              {block.caption?.trim() && <figcaption>{block.caption.trim()}</figcaption>}
            </figure>
          );
        }
        return null;
      })}
    </div>
  );
}

/** 预览本地未上传草稿中的图片 ObjectURL 辅助组件。 */
export function ArticleDraftPreview({title, blocks}: {title: string; blocks: WebArticleDraftBlock[]}) {
  const [localUrls, setLocalUrls] = useState<Map<string, string>>(new Map());
  useEffect(() => {
    const map = new Map<string, string>();
    for (const b of blocks) {
      if (b.type === 'image' && b.file) map.set(b.id, URL.createObjectURL(b.file));
    }
    setLocalUrls(map);
    return () => {for (const url of map.values()) URL.revokeObjectURL(url);};
  }, [blocks]);

  const existingImages = blocks.map(b => b.existingImage).filter((x): x is MediaItem => Boolean(x));
  const doc = serializeArticleDraft(
    blocks,
    b => {
      if (b.existingImage) return Number(b.existingImage.file_id || b.existingImage.file?.id || 1);
      return b.file ? 999999 : 0;
    },
    {allowUnresolvedForPreview: true},
  );
  return <ArticleBody title={title} doc={doc} images={existingImages} localUrls={localUrls} />;
}
