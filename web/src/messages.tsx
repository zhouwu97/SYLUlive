import { useEffect, useRef, useState } from "react";
import { Link } from "react-router-dom";
import { useQueryClient } from "@tanstack/react-query";
import { ApiError, asset, captureAuthSession, errorText, rows, time, useApi, write, type Entity } from "./api";
import { useAuth } from "./auth";
import { displayName, userHref } from "./user-level";
import { uploadImageFiles } from "./media";
import { EmojiSelectionPreview, StickerPicker, StickerRenderer, type StickerPayload } from "./emoji";
import { messageEmojiFields } from "./emoji-selection";
import { Empty, Head, Icon, QueryState, useUI } from "./ui";
import { consumeSSE } from "./sse";

function conversationPeer(conversation: Entity, userId?: number) {
  const first = conversation.user1 || conversation.user_1;
  const second = conversation.user2 || conversation.user_2;
  return Number(conversation.user1_id) === userId ? second : first || (Number(conversation.user2_id) === userId ? first : second);
}

function messageImage(message: Entity) {
  const file = message.file || message.attachment;
  return asset(file?.download_url || file?.url || file?.path) || (message.file_id ? `/api/messages/files/${message.file_id}` : undefined);
}

function MessageBubble({ message, mine }: { message: Entity; mine: boolean }) {
  const image = messageImage(message);
  return <div className={`message-bubble ${mine ? "mine" : ""}`}>
    {message.content && message.content !== "[表情]" && <p>{message.content}</p>}
    {message.sticker_id && <StickerRenderer stickerId={message.sticker_id} assetKey={message.asset_key} packId={message.pack_id} />}
    {image && <img className="message-image" src={image} alt="消息图片" loading="lazy" />}
    <small>{time(message.created_at)}</small>
  </div>;
}

export function Messages() {
  const auth = useAuth(), ui = useUI(), qc = useQueryClient();
  const conversations = useApi(auth.user ? "/api/messages/conversations" : null);
  const [selected, setSelected] = useState<number | null>(null);
  const [realtime, setRealtime] = useState<'connecting' | 'live' | 'offline'>('connecting');
  const [streamAttempt, setStreamAttempt] = useState(0);
  const list = rows(conversations.data, "conversations");
  useEffect(() => {
    if (selected === null && list[0]?.id) setSelected(Number(list[0].id));
  }, [list, selected]);
  const active = list.find((item) => Number(item.id) === selected);
  const peer = conversationPeer(active || {}, auth.user?.id);
  const messages = useApi(selected ? `/api/messages/conversations/${selected}` : null);

  const displayedMessages = rows(messages.data, "messages");
  const currentUserId = auth.user?.id;
  const latestIncomingId = displayedMessages.reduce((latest, message) =>
    Number(message.sender_id) === currentUserId ? latest : Math.max(latest, Number(message.id) || 0), 0);

  useEffect(() => {
    if (!currentUserId || !selected || !active?.id || !messages.isSuccess || conversations.error) return;
    // 会话正文完成渲染后推进回执；后台标签页等待用户回到对话。
    const markRead = () => {
      if (document.visibilityState !== "visible") return;
      void write(`/api/messages/conversations/${selected}/read`, {}).then(() => Promise.all([
        qc.invalidateQueries({ queryKey: ["api", "/api/messages/conversations"] }),
        qc.invalidateQueries({ queryKey: ["api", "/api/messages/unread_count"] }),
      ])).catch(() => undefined);
    };
    markRead();
    document.addEventListener("visibilitychange", markRead);
    return () => document.removeEventListener("visibilitychange", markRead);
  }, [currentUserId, selected, active?.id, messages.isSuccess, conversations.error, latestIncomingId, qc]);

  useEffect(() => {
    if (!auth.user || conversations.isPending || conversations.error) return;
    const controller = new AbortController();
    setRealtime('connecting');
    fetch("/api/messages/events", { credentials: "same-origin", headers: { Accept: "text/event-stream", "X-Requested-With": "SYLUlive-Web" }, signal: controller.signal })
      .then(async response => {
        if (!response.ok || !response.headers.get('content-type')?.includes('text/event-stream')) throw new Error('实时通道未连接');
        if (controller.signal.aborted) return;
        setRealtime('live');
        await consumeSSE(response, () => { qc.invalidateQueries({ queryKey: ["api", "/api/messages/conversations"] }); if (selected) qc.invalidateQueries({ queryKey: ["api", `/api/messages/conversations/${selected}`] }); });
        if (!controller.signal.aborted) setRealtime('offline');
      })
      .catch(() => { if (!controller.signal.aborted) setRealtime('offline'); });
    return () => controller.abort();
  }, [auth.user?.id, conversations.isPending, conversations.error, qc, selected, streamAttempt]);

  return <>
    <Head title="私信" description="和同学分享图片、表情与校园日常" />
    {auth.loading ? <div className="loading-state" role="status">正在加载…</div> : !auth.user ? <Empty icon="lock" title="登录后查看私信" description="私信内容只会在账号之间传递"><button className="btn primary" onClick={auth.login}>登录</button></Empty> : conversations.error instanceof ApiError && conversations.error.status === 410 ? <Empty icon="info" title="私聊功能已暂停开放" description="当前服务未开放私信，已有会话不代表已被删除。"><button className="btn" onClick={() => conversations.refetch()}>重新检查</button></Empty> : <QueryState query={conversations}>{!list.length ? <Empty title="还没有会话" description="从同学主页发起一条消息后，会话会出现在这里" /> : <div className="chat-layout messages-shell">
      <aside className="chat-list">
        {list.map((conversation) => {
          const itemPeer = conversationPeer(conversation, auth.user?.id);
          return <button type="button" key={conversation.id} aria-pressed={selected === Number(conversation.id)} className={`chat-row ${selected === Number(conversation.id) ? "active" : ""}`} onClick={() => setSelected(Number(conversation.id))}>
            <span className="chat-avatar">{itemPeer?.nickname?.slice(0, 1) || "同"}</span>
            <span className="chat-row-copy"><b>{itemPeer?.nickname || "校园同学"}</b><small>{conversation.last_message?.content || (conversation.last_message?.sticker_id ? "表情" : "暂无消息")}</small></span>
            {Number(conversation.unread_count) > 0 && <em>{conversation.unread_count}</em>}
          </button>;
        })}
      </aside>
      <section className="chat-main">
        <div className="chat-head"><div>{peer?.id ? <Link className="author-name-link" to={userHref(peer.id, auth.user?.id) || "/messages"}><b>{displayName(peer?.nickname, "会话")}</b></Link> : <b>{displayName(peer?.nickname, "会话")}</b>}<small>私密消息</small></div><span className={`tag chat-status is-${realtime}`} role="status">{realtime === 'live' ? '实时已连接' : realtime === 'connecting' ? '正在连接' : '实时连接已断开'}</span>{realtime === 'offline' && <button className="link-btn" onClick={() => { void messages.refetch(); setStreamAttempt(value => value + 1); }}>重新连接</button>}</div>
        <QueryState query={messages} empty={!displayedMessages.length}>
          <div className="chat-messages">
            {displayedMessages.map((message) => <MessageBubble key={message.id || message.client_message_id} message={message} mine={Number(message.sender_id) === auth.user?.id} />)}
          </div>
        </QueryState>
        {peer?.id && <MessageComposer key={`${auth.user.id}:${peer.id}`} targetId={Number(peer.id)} onSent={() => { qc.invalidateQueries({ queryKey: ["api", `/api/messages/conversations/${selected}`] }); qc.invalidateQueries({ queryKey: ["api", "/api/messages/conversations"] }); }} />}
      </section>
    </div>}</QueryState>}
  </>;
}

function MessageComposer({ targetId, onSent }: { targetId: number; onSent: () => void }) {
  const ui = useUI();
  const [content, setContent] = useState("");
  const [files, setFiles] = useState<File[]>([]);
  const [sticker, setSticker] = useState<StickerPayload | null>(null);
  const [showStickers, setShowStickers] = useState(false);
  const [busy, setBusy] = useState(false);
  const alive = useRef(true), locked = useRef(false);
  const attempt = useRef<{ signature: string; id: string; fileId?: number } | null>(null);
  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);
  async function send() {
    if (busy || locked.current || (!content.trim() && !files.length && !sticker)) return;
    if (files.length && sticker) { ui.notify("图片和表情不能同时发送"); return; }
    const session = captureAuthSession(), isCurrent = () => alive.current && session();
    const signature = JSON.stringify([content.trim(), files.map((file) => [file.name, file.size, file.lastModified]), sticker]);
    if (attempt.current?.signature !== signature) attempt.current = { signature, id: crypto.randomUUID() };
    const submission = attempt.current;
    locked.current = true; setBusy(true);
    try {
      if (files.length && !submission.fileId) submission.fileId = (await uploadImageFiles(files))[0];
      if (!isCurrent()) return;
      await write(`/api/messages/${targetId}`, { content: content.trim(), ...(submission.fileId ? { file_id: submission.fileId } : {}), ...(sticker ? messageEmojiFields(sticker) : {}), client_message_id: submission.id });
      if (!isCurrent()) return;
      attempt.current = null; setContent(""); setFiles([]); setSticker(null); setShowStickers(false); onSent(); ui.notify("消息已发送");
    } catch (error) { if (isCurrent()) ui.notify(errorText(error)); } finally { locked.current = false; if (isCurrent()) setBusy(false); }
  }
  return <div className="message-composer">
    {sticker && <div className="composer-sticker"><EmojiSelectionPreview selection={sticker} /><button type="button" className="icon-btn" disabled={busy} onClick={() => setSticker(null)} aria-label="移除表情">×</button></div>}
    {files.length > 0 && <div className="composer-file">已选择 {files.length} 张图片<button type="button" className="link-btn" disabled={busy} onClick={() => setFiles([])}>清除</button></div>}
    {showStickers && <StickerPicker compact disabled={busy} onSelect={(value) => { setSticker(value); setFiles([]); }} />}
    <textarea aria-label="私信内容" value={content} disabled={busy} onChange={(event) => setContent(event.target.value)} placeholder="写下想说的话…" rows={2} onKeyDown={(event) => { if (event.key === "Enter" && (event.ctrlKey || event.metaKey)) { event.preventDefault(); send(); } }} />
    <div className="composer-actions"><button type="button" className={`icon-btn ${showStickers ? "active" : ""}`} disabled={busy} aria-label="选择表情" onClick={() => setShowStickers((value) => !value)}><span>☺</span></button><label className="icon-btn"><Icon name="file" /><input type="file" className="sr-only" aria-label="添加图片" disabled={busy} accept="image/jpeg,image/png,image/gif" onChange={(event) => { const files = Array.from(event.target.files || []).slice(0, 1); setFiles(files); setSticker(null); }} /></label><button type="button" className="btn primary" disabled={busy || (!content.trim() && !files.length && !sticker)} onClick={send}>{busy ? "发送中…" : "发送"}</button></div>
  </div>;
}
