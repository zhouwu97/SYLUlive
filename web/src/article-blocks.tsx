import {useEffect, useMemo, useState} from 'react';
import {EmojiText} from './inline-emoji';
import {mediaURL, type MediaItem} from './media';

export const ARTICLE_CONTENT_VERSION = 1;
export const ARTICLE_MAX_TITLE_CHARS = 60;
export const ARTICLE_MAX_BLOCKS = 80;
export const ARTICLE_MAX_IMAGES = 20;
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
};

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
  if (hasSupportedArticleBlocks(post?.content_blocks)) {
    for (const blk of post.content_blocks.blocks) {
      if (blk.type === 'image') {
        const img = byFileId.get(Number(blk.file_id || 0));
        if (!img) continue;
        out.push({id: blk.id || `b${out.length + 1}`, type: 'image', text: '', caption: blk.caption || '', existingImage: img});
      } else if (blk.type === 'heading') {
        out.push({id: blk.id || `b${out.length + 1}`, type: 'heading', level: 2, text: blk.text || '', caption: ''});
      } else if (blk.type === 'divider') {
        out.push({id: blk.id || `b${out.length + 1}`, type: 'divider', text: '', caption: ''});
      } else {
        out.push({id: blk.id || `b${out.length + 1}`, type: 'paragraph', text: blk.text || '', caption: ''});
      }
    }
  }
  if (!out.length || out[out.length - 1].type !== 'paragraph') {
    out.push({id: `b${out.length + 1}`, type: 'paragraph', text: '', caption: ''});
  }
  return out;
}

export function serializeArticleDraft(
  blocks: WebArticleDraftBlock[],
  resolveFileId: (block: WebArticleDraftBlock) => number,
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
      const fid = resolveFileId(b);
      if (fid <= 0) continue;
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

/** 图文混排文章只读渲染器，供详情页与 Web 发布前预览共用。 */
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
  const byFileId = useMemo(() => {
    const map = new Map<number, MediaItem>();
    for (const img of images || []) {
      const fid = Number(img.file_id || img.file?.id || 0);
      if (fid > 0) map.set(fid, img);
    }
    return map;
  }, [images]);

  const [lightbox, setLightbox] = useState<{src: string; caption: string} | null>(null);
  const heading = String(title || '').trim();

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
          const viewerSrc = localUrls?.get(block.id) || (item ? (mediaURL(item, 'viewer') || mediaURL(item, 'origin')) : src);
          if (!src) return null;
          return (
            <figure className="article-figure" key={block.id}>
              <img
                src={src}
                alt={block.caption?.trim() || '文章图片'}
                loading="lazy"
                onClick={() => setLightbox({src: viewerSrc || src, caption: block.caption?.trim() || ''})}
              />
              {block.caption?.trim() && <figcaption>{block.caption.trim()}</figcaption>}
            </figure>
          );
        }
        return null;
      })}
      {lightbox && (
        <div className="article-lightbox" role="dialog" aria-modal="true" onClick={() => setLightbox(null)}>
          <img src={lightbox.src} alt={lightbox.caption || '查看大图'} />
          {lightbox.caption && <p>{lightbox.caption}</p>}
        </div>
      )}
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
  const doc = serializeArticleDraft(blocks, b => {
    if (b.existingImage) return Number(b.existingImage.file_id || b.existingImage.file?.id || 1);
    return b.file ? 999999 : 0;
  });
  return <ArticleBody title={title} doc={doc} images={existingImages} localUrls={localUrls} />;
}
