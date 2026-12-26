import {captureAuthSession} from './api';
import type {MediaItem} from './media';
import type {WebArticleDraftBlock} from './article-blocks';

export type PostDraft = {
  contentKind?: 'normal' | 'article';
  articleBlocks?: WebArticleDraftBlock[];
  /** 编辑已发布文章时记录草稿基线 revision，防止跨设备修改后被旧草稿静默覆盖。 */
  baseRevision?: number;
  title: string; content: string; postType: string; price: string; contactType: string; contact: string;
  files: File[]; existing: MediaItem[]; imagesChanged: boolean; uncertain: boolean;
};
const drafts = new Map<string, {value: PostDraft; isCurrent: () => boolean}>();
export function readPostDraft(key: string): PostDraft | undefined {
  for (const [id, draft] of drafts) if (!draft.isCurrent()) drafts.delete(id);
  return drafts.get(key)?.value;
}
export function savePostDraft(key: string, value: PostDraft) {
  drafts.set(key, {value, isCurrent: captureAuthSession()});
}
export function removePostDraft(key: string) {drafts.delete(key);}
export function clearPostDrafts() {drafts.clear();}
