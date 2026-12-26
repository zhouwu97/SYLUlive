import {
  useEffect,
  useMemo,
  useRef,
  useState,
  type ChangeEvent,
  type DragEvent,
  type ReactNode,
} from "react";
import { ApiError, asset, captureAuthSession, errorText, request, uploadVariantURL, type Entity } from "./api";
import { Icon, useUI } from "./ui";
import { rejectAttachmentFiles, ticketAttachmentLimits } from "./attachments";
import "./media.css";
import {ImageViewer} from "./image-viewer";
import { useMobile } from "./mobile";

export type MediaItem = {
  id?: number;
  file_id?: number;
  thumb_url?: string;
  medium_url?: string;
  viewer_url?: string;
  origin_url?: string;
  url?: string;
  width?: number;
  height?: number;
  mime_type?: string;
  variant_status?: Record<string, string>;
  file?: Entity;
  [key: string]: unknown;
};

export type MediaUploadItem = {
  file: File;
  preview: string;
  status: "ready" | "uploading" | "uploaded" | "failed";
  error?: string;
  fileId?: number;
};

export const mediaLimits = {
  ...ticketAttachmentLimits,
  maxCount: 9,
};

export const articleMediaLimits = {
  ...mediaLimits,
  maxCount: 20,
};

export function mediaURL(item: MediaItem | Entity | undefined, variant: "thumb" | "medium" | "viewer" | "origin" = "origin") {
  if (!item) return undefined;
  const value = item[`${variant}_url`] || (variant === "origin" ? item.url : undefined) || item.file?.path || item.path || item.url;
  return asset(value);
}

/**
 * 列表、卡片里的图片：先取缩略档，失败回退原图，原图也失败时显示 fallback。
 * 外框加 `image-slot` 即可在加载前显示占位并在加载后淡入。
 */
export function ListImage({ src, variant = "thumb", alt = "", className, fallback = null }: {
  src: unknown; variant?: "thumb" | "medium"; alt?: string; className?: string; fallback?: ReactNode;
}) {
  const origin = asset(src), preferred = uploadVariantURL(src, variant) || origin;
  const [attempt, setAttempt] = useState({ origin, step: 0, loaded: false });
  const current = attempt.origin === origin ? attempt : { origin, step: 0, loaded: false };
  const url = current.step === 0 ? preferred : current.step === 1 ? origin : undefined;
  if (!url) return <>{fallback}</>;
  return <img key={url} className={className ? `list-image ${className}` : "list-image"} src={url} alt={alt} loading="lazy" decoding="async"
    data-loaded={current.loaded || undefined}
    onLoad={() => setAttempt({ ...current, loaded: true })}
    onError={() => setAttempt({ origin, step: current.step === 0 && preferred !== origin ? 1 : 2, loaded: false })} />;
}

export function normalizeMedia(value: unknown): MediaItem {
  const item = (value && typeof value === "object" ? value : {}) as MediaItem;
  const dimension = (input: unknown) => typeof input === "number" && Number.isFinite(input) && input > 0 ? input : undefined;
  // 帖子接口的宽高位于 file；先建立尺寸，避免等图片加载后才撑开外框。
  return { ...item, width: dimension(item.width) ?? dimension(item.file?.width), height: dimension(item.height) ?? dimension(item.file?.height) };
}

type ImageUploadOptions = {signal?: AbortSignal; onUploaded?: (file: File, id: number) => void};
export async function uploadImageFiles(files: File[], options: ImageUploadOptions = {}): Promise<number[]> {
  const isCurrent = captureAuthSession();
  const valid = files.filter((file) => file.size > 0);
  const rejected = rejectAttachmentFiles(valid, mediaLimits);
  if (rejected.length) {
    throw new Error(`图片未通过检查：${rejected.map((x) => `${x.file}（${x.reason}）`).join("；")}`);
  }
  if (!valid.length) return [];

  const body = new FormData();
  valid.forEach((file) => body.append("files", file));
  try {
    const response = await request<{ results?: Entity[] }>("/api/upload_multiple", {method: 'POST', body, signal: options.signal});
    if (!isCurrent()) throw new Error("账号已切换，请重新确认上传");
    const results = Array.isArray(response.results) ? response.results : [];
    results.forEach((item, index) => {
      const id = Number(item.file_id);
      if (valid[index] && !item.error && Number.isInteger(id) && id > 0) options.onUploaded?.(valid[index], id);
    });
    const failed = results.filter((item) => item.error);
    const ids = results.map((item) => Number(item.file_id)).filter((id) => Number.isInteger(id) && id > 0);
    if (failed.length || ids.length !== valid.length) {
      throw new Error(failed.map((item) => String(item.error)).join("；") || "部分图片上传失败，请重试");
    }
    return ids;
  } catch (error) {
    if (!isCurrent() || options.signal?.aborted || (error instanceof DOMException && error.name === "AbortError")) throw error;
    // 旧服务实例没有批量端点时退回单文件上传，保持帖子发布可用。
    if (!(error instanceof ApiError) || ![404, 405, 501].includes(error.status)) throw error;
    const ids: number[] = [];
    for (const file of valid) {
      if (!isCurrent()) throw new Error("账号已切换，请重新确认上传");
      options.signal?.throwIfAborted();
      const result = await request<{ file_id?: number }>("/api/upload", {method: 'POST', signal: options.signal, body: (() => {
        const one = new FormData();
        one.append("file", file);
        return one;
      })()});
      if (!isCurrent()) throw new Error("账号已切换，请重新确认上传");
      const id = Number(result.file_id);
      if (!Number.isInteger(id) || id <= 0) throw new Error("上传没有返回有效的图片编号");
      ids.push(id);
      options.onUploaded?.(file, id);
    }
    return ids;
  }
}

// File 对象仅在当前会话内复用编号；批量部分失败时也保留已经成功的项目。
const uploadedFileIDs = new WeakMap<File, {id: number; isCurrent: () => boolean}>();
export async function uploadIDs(form: FormData, limits = mediaLimits, options: {signal?: AbortSignal; onProgress?: (done: number, total: number) => void} = {}) {
  const isCurrent = captureAuthSession();
  const files = form.getAll('images').filter((item): item is File => item instanceof File && item.size > 0);
  const rejected = rejectAttachmentFiles(files, limits);
  if (rejected.length) throw new Error(`附件未通过检查：${rejected.map(x => `${x.file}（${x.reason}）`).join('；')}`);
  const cachedID = (file: File) => {const cached = uploadedFileIDs.get(file); return cached?.isCurrent() ? cached.id : undefined;};
  const progress = () => options.onProgress?.(files.filter(file => cachedID(file) !== undefined).length, files.length);
  progress();
  const uncached = files.filter(file => cachedID(file) === undefined);
  if (uncached.length) await uploadImageFiles(uncached, {signal: options.signal, onUploaded: (file, id) => {
    if (!isCurrent() || options.signal?.aborted) return;
    uploadedFileIDs.set(file, {id, isCurrent}); progress();
  }});
  options.signal?.throwIfAborted();
  if (!isCurrent()) throw new Error('账号已切换，请重新确认上传');
  return [...new Set(files.map(file => cachedID(file)).filter((id): id is number => typeof id === 'number'))];
}

/**
 * 文章模式专用分批图片上传：保持全局 mediaLimits.maxCount=9 不变，按 9 张/批上传最多 20 张，
 * 并复用当前会话的 WeakMap 缓存，部分批次失败后重试不重复上传已成功图片。
 */
export async function uploadArticleFiles(
  files: File[],
  options: {signal?: AbortSignal; onProgress?: (done: number, total: number) => void} = {},
): Promise<Map<File, number>> {
  const isCurrent = captureAuthSession();
  const valid = files.filter((item): item is File => item instanceof File && item.size > 0);
  const rejected = rejectAttachmentFiles(valid, articleMediaLimits);
  if (rejected.length) {
    throw new Error(`附件未通过检查：${rejected.map(x => `${x.file}（${x.reason}）`).join('；')}`);
  }
  const cachedID = (file: File) => {
    const cached = uploadedFileIDs.get(file);
    return cached?.isCurrent() ? cached.id : undefined;
  };
  const progress = () => options.onProgress?.(valid.filter(file => cachedID(file) !== undefined).length, valid.length);
  progress();

  // 去重同一 File 对象，避免同一块或重复引用上传两次；按 9 张/批满足 uploadImageFiles 限制。
  const uncached: File[] = [];
  const seen = new Set<File>();
  for (const file of valid) {
    if (cachedID(file) === undefined && !seen.has(file)) {
      seen.add(file);
      uncached.push(file);
    }
  }
  const batchSize = mediaLimits.maxCount;
  for (let i = 0; i < uncached.length; i += batchSize) {
    options.signal?.throwIfAborted();
    if (!isCurrent()) throw new Error('账号已切换，请重新确认上传');
    const batch = uncached.slice(i, i + batchSize);
    await uploadImageFiles(batch, {
      signal: options.signal,
      onUploaded: (file, id) => {
        if (!isCurrent() || options.signal?.aborted) return;
        uploadedFileIDs.set(file, {id, isCurrent});
        progress();
      },
    });
  }
  options.signal?.throwIfAborted();
  if (!isCurrent()) throw new Error('账号已切换，请重新确认上传');

  const result = new Map<File, number>();
  for (const file of valid) {
    const id = cachedID(file);
    if (typeof id !== 'number' || id <= 0) {
      throw new Error('部分图片未完成上传，请重试');
    }
    result.set(file, id);
  }
  return result;
}

function MediaTile({ item, src, fallback, title, index, extra, onOpen }: { item: MediaItem; src: string; fallback?: string; title: string; index: number; extra: number; onOpen: () => void }) {
  const [failed, setFailed] = useState(false);
  const [retry, setRetry] = useState(0);
  // 推导出的变体可能尚未生成：首次失败先换原图，原图也失败才显示重试。
  const [useFallback, setUseFallback] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const [long, setLong] = useState(Number(item.height) / Number(item.width) > 2.2);
  const url = useFallback && fallback ? fallback : src;
  return <button type="button" className={`media-tile image-slot ${long ? "media-tile--long" : ""}`} onClick={() => failed ? (setFailed(false), setRetry(value => value + 1)) : onOpen()} aria-label={`${title}第 ${index + 1} 张`}>
    {!failed ? <img key={`${retry}:${url}`} className="list-image" data-loaded={loaded || undefined} src={url} alt={`${title}第 ${index + 1} 张`} loading="lazy" decoding="async" width={item.width || undefined} height={item.height || undefined}
      onLoad={event => { setLoaded(true); setLong(event.currentTarget.naturalHeight / event.currentTarget.naturalWidth > 2.2); }}
      onError={() => { setLoaded(false); if (fallback && !useFallback && fallback !== src) setUseFallback(true); else setFailed(true); }} /> : <span className="media-state">图片加载失败 · 点击重试</span>}
    {long && !failed && <span className="media-long-label">长图 · 点击查看</span>}
    {extra > 0 && <span className="media-more">+{extra}</span>}
  </button>;
}

/** 帖子图片在不同位置的取图：显示尺寸较小时取 medium，单张大图详情取 viewer；没有服务端变体字段的旧数据按命名规则推导。 */
function tileSource(item: MediaItem, large: boolean) {
  const origin = mediaURL(item, "origin");
  const explicit = (large ? asset(item.viewer_url) : undefined) || asset(item.medium_url);
  // 接口明确给出的变体失败时显示重试；只有按命名规则推导的变体（可能尚未生成）才回退原图。
  if (explicit) return { src: explicit, fallback: undefined };
  return { src: uploadVariantURL(origin, "medium") || origin, fallback: origin };
}

function openViewer(ui: ReturnType<typeof useUI>, media: MediaItem[], index: number, title: string) {
  ui.open("图片预览", <ImageViewer images={media.map(item => ({src:mediaURL(item, "viewer") || mediaURL(item, "origin")!, original:mediaURL(item, "origin"), thumb:mediaURL(item, "thumb")}))} initial={index} title={title}/>, "media");
}

export function MediaGallery({ items, title = "图片", className = "", maxVisible = 3, variant = "preview" }: { items?: unknown[]; title?: string; className?: string; maxVisible?: number; variant?: "preview" | "detail" }) {
  const ui = useUI(), mobile = useMobile();
  const media = useMemo(() => (items || []).map(normalizeMedia).filter((item) => mediaURL(item, "origin")), [items]);
  if (!media.length) return null;
  const visible = media.slice(0, maxVisible);
  return <div className={`media-gallery media-gallery-${Math.min(visible.length, 3)} media-gallery-${variant} ${className}`}>
    {visible.map((item, index) => {
      // 多图网格每格只有两三百像素，用 medium 即可；只有桌面详情的单张大图使用 viewer，手机屏宽用 medium 足够。
      const { src, fallback } = tileSource(item, !mobile && variant === "detail" && visible.length === 1);
      const extra = media.length - visible.length;
      return src ? <MediaTile key={`${item.id || item.file_id || index}:${src}`} item={item} src={src} fallback={fallback} title={title} index={index} extra={index === visible.length - 1 ? extra : 0} onOpen={() => openViewer(ui, media, index, title)} /> : null;
    })}
  </div>;
}

/** 手机集市详情顶部的整宽轮播：左右滑动切换（scroll-snap），点按打开大图，右下角显示序号。 */
export function MediaCarousel({ items, title = "图片" }: { items?: unknown[]; title?: string }) {
  const ui = useUI();
  const media = useMemo(() => (items || []).map(normalizeMedia).filter((item) => mediaURL(item, "origin")), [items]);
  const [index, setIndex] = useState(0);
  if (!media.length) return null;
  return <div className="media-carousel">
    <div className="media-carousel-track" onScroll={event => {
      const track = event.currentTarget;
      setIndex(Math.round(track.scrollLeft / Math.max(1, track.clientWidth)));
    }}>
      {media.map((item, i) => <button type="button" key={`${item.id || item.file_id || i}`} className="media-carousel-slide image-slot" onClick={() => openViewer(ui, media, i, title)} aria-label={`查看${title}第 ${i + 1} 张大图`}>
        <ListImage src={mediaURL(item, "origin")} variant="medium" alt={`${title}第 ${i + 1} 张`} fallback={<span className="media-state">图片暂不可用</span>} />
      </button>)}
    </div>
    {media.length > 1 && <span className="media-carousel-count" aria-live="polite">{Math.min(index, media.length - 1) + 1} / {media.length}</span>}
  </div>;
}

/** 集市详情的图片橱窗：一张等比主图，下方缩略图切换；点主图打开大图查看器，左右方向键切换。 */
export function MediaShowcase({ items, title = "图片" }: { items?: unknown[]; title?: string }) {
  const ui = useUI();
  const media = useMemo(() => (items || []).map(normalizeMedia).filter((item) => mediaURL(item, "origin")), [items]);
  const [active, setActive] = useState(0);
  if (!media.length) return null;
  const index = Math.min(active, media.length - 1);
  const current = media[index];
  const move = (step: number) => setActive((index + step + media.length) % media.length);
  return <div className="media-showcase" onKeyDown={event => {
    if (media.length < 2 || !["ArrowLeft", "ArrowRight"].includes(event.key)) return;
    event.preventDefault(); move(event.key === "ArrowLeft" ? -1 : 1);
  }}>
    <button type="button" className="media-showcase-stage image-slot" onClick={() => openViewer(ui, media, index, title)} aria-label={`查看${title}第 ${index + 1} 张大图`}>
      <ListImage key={mediaURL(current, "origin")} src={mediaURL(current, "origin")} variant="medium" alt={`${title}第 ${index + 1} 张`} fallback={<span className="media-state">图片暂不可用</span>} />
      {media.length > 1 && <span className="media-showcase-count" aria-hidden="true">{index + 1} / {media.length}</span>}
      <span className="media-showcase-zoom" aria-hidden="true"><Icon name="search" size={15} />查看大图</span>
    </button>
    {media.length > 1 && <div className="media-showcase-thumbs" role="group" aria-label="切换图片">
      {media.map((item, i) => <button type="button" key={`${item.id || item.file_id || i}`} className={`image-slot ${i === index ? "active" : ""}`} aria-label={`第 ${i + 1} 张`} aria-pressed={i === index} onClick={() => setActive(i)}>
        <ListImage src={mediaURL(item, "origin")} />
      </button>)}
    </div>}
  </div>;
}

export function MediaUploadPicker({ name = "images", initialFiles = [], onFilesChange, maxCount = mediaLimits.maxCount, disabled = false, compact = false }: { name?: string; initialFiles?: File[]; onFilesChange?: (files: File[]) => void; maxCount?: number; disabled?: boolean; compact?: boolean }) {
  const inputRef = useRef<HTMLInputElement>(null);
  const [files, setFiles] = useState(initialFiles);
  const [items, setItems] = useState<MediaUploadItem[]>([]);
  const [dragIndex, setDragIndex] = useState<number | null>(null);
  const [pickerError, setPickerError] = useState("");

  const syncFiles = (next: File[]) => {
    setFiles(next);
    onFilesChange?.(next);
  };
  useEffect(() => {
    const next = files.map(file => ({file, preview: URL.createObjectURL(file), status: 'ready' as const}));
    setItems(next);
    if (inputRef.current) {
      const transfer = new DataTransfer();
      files.forEach(file => transfer.items.add(file));
      inputRef.current.files = transfer.files;
    }
    return () => next.forEach(item => URL.revokeObjectURL(item.preview));
  }, [files]);

  const addFiles = (incoming: File[]) => {
    if (disabled) return;
    const next = [...files], errors: string[] = [];
    for (const file of incoming) {
      const rejected = rejectAttachmentFiles([file], mediaLimits);
      if (rejected.length) {errors.push(...rejected.map(x => `${x.file}（${x.reason}）`)); continue;}
      if (next.some(item => item.name === file.name && item.size === file.size && item.lastModified === file.lastModified)) {errors.push(`已跳过重复图片：${file.name}`); continue;}
      if (next.length >= maxCount) {errors.push('图片数量已达上限，请先移除部分图片'); break;}
      next.push(file);
    }
    setPickerError(errors.join('；'));
    syncFiles(next);
  };
  const addRef = useRef(addFiles); addRef.current = addFiles;
  useEffect(() => {
    const form = inputRef.current?.closest('form');
    const paste = (event: ClipboardEvent) => {
      const incoming = Array.from(event.clipboardData?.files || []);
      if (incoming.length) {event.preventDefault(); addRef.current(incoming);}
    };
    form?.addEventListener('paste', paste);
    return () => form?.removeEventListener('paste', paste);
  }, []);
  const onChange = (event: ChangeEvent<HTMLInputElement>) => addFiles(Array.from(event.target.files || []));
  const onDrop = (event: DragEvent<HTMLLabelElement>) => {
    event.preventDefault();
    addFiles(Array.from(event.dataTransfer.files || []));
  };
  const remove = (index: number) => {
    if (!disabled) syncFiles(files.filter((_, candidateIndex) => candidateIndex !== index));
  };
  const move = (from: number, to: number) => {
    if (disabled || to < 0 || to >= files.length || from === to) return;
    const next = [...files];
    const [item] = next.splice(from, 1);
    next.splice(to, 0, item);
    syncFiles(next);
  };

  return <div className={`media-upload-picker${compact ? ' media-upload-picker-compact' : ''}`} aria-disabled={disabled}>
    <label className="media-upload-drop" onDragOver={(event) => event.preventDefault()} onDrop={onDrop}>
      <input className="media-upload-input sr-only" ref={inputRef} name={name} type="file" accept="image/jpeg,image/png,image/gif" multiple disabled={disabled || files.length >= maxCount} onChange={onChange} aria-label="选择图片" aria-description={compact ? 'JPG、PNG、GIF，单张 10 MB 以内，可拖入或粘贴图片' : undefined} />
      <span className="media-upload-icon" aria-hidden="true">{compact ? <Icon name="image" size={19}/> : '＋'}</span>
      <b>{files.length >= maxCount ? '图片数量已达上限' : compact ? '添加图片' : '选择、拖入或粘贴图片'}</b><span>{compact ? `可拖入或粘贴 · 最多 ${maxCount} 张` : `JPG、PNG、GIF · 最多 ${maxCount} 张 · 单张 10 MB 以内`}</span>
    </label>
    {pickerError && <p className="media-upload-error" role="alert">{pickerError}</p>}
    {items.length > 0 && <div className="media-upload-grid" aria-live="polite">
      {items.map((item, index) => <div className="media-upload-item" key={`${item.file.name}-${item.file.lastModified}-${item.file.size}`} draggable={!disabled} onDragStart={() => setDragIndex(index)} onDragEnd={() => setDragIndex(null)} onDragOver={(event) => event.preventDefault()} onDrop={event => {event.preventDefault(); event.stopPropagation(); if (dragIndex !== null) move(dragIndex, index); setDragIndex(null); }}>
        <img src={item.preview} alt={`${item.file.name}预览`} />
        <div className="media-upload-meta"><span>{index + 1}</span><button type="button" disabled={disabled} aria-label={`移除${item.file.name}`} onClick={() => remove(index)}>×</button></div>
        <small>{item.file.name}</small>
        <div className="media-upload-order"><button type="button" disabled={disabled || index === 0} aria-label={`将${item.file.name}前移`} onClick={() => move(index, index - 1)}>←</button><button type="button" disabled={disabled || index === items.length - 1} aria-label={`将${item.file.name}后移`} onClick={() => move(index, index + 1)}>→</button></div>
      </div>)}
    </div>}
  </div>;
}

export function imageUploadError(error: unknown) {
  return errorText(error) || "图片上传失败，请重试";
}
