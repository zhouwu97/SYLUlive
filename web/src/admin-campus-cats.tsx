import { useState, type FormEvent } from "react";
import { captureAuthSession, errorText, query, time, useApi, write } from "./api";
import { Empty, Head, QueryState, useUI } from "./ui";

const reviewsPath = "/api/admin/campus-cats/reviews";

type CatReview = { id: number; observed_at: string; created_at: string };
type ReviewPage = { items: CatReview[]; next_after_id: number };
type ReviewResult = { status: "confirmed" | "pending" | "rejected" };

export function AdminCampusCats() {
  const [pages, setPages] = useState([0]);
  const review = useApi<ReviewPage>(query(reviewsPath, { after_id: pages.at(-1) || undefined }));
  const items = review.data?.items ?? [];
  const next = review.data?.next_after_id ?? 0;

  return <>
    <Head level={2} title="校园猫审核" description="检查投稿裁剪图。审核通过后，照片会归入图鉴或进入待辨认投票。">
      <button className="btn" disabled={review.isFetching} onClick={() => void review.refetch()}>刷新</button>
    </Head>
    <QueryState query={review}>
      {items.length > 0 ? (
        <div className="admin-reports">
          {items.map(item => <ReviewCard key={item.id} item={item} onReviewed={() => void review.refetch()} />)}
        </div>
      ) : <div className="panel"><Empty icon="check" title="暂无待审核投稿" /></div>}
      {pages.length > 1 || next > 0 ? (
        <nav className="admin-cat-pages" aria-label="审核队列分页">
          <button className="btn" disabled={pages.length <= 1 || review.isFetching}
            onClick={() => setPages(current => current.slice(0, -1))}>上一页</button>
          <button className="btn" disabled={!next || review.isFetching}
            onClick={() => setPages(current => [...current, next])}>下一页</button>
        </nav>
      ) : null}
    </QueryState>
  </>;
}

function ReviewCard({ item, onReviewed }: { item: CatReview; onReviewed: () => void }) {
  const ui = useUI();
  const [expanded, setExpanded] = useState(false);
  const [photoState, setPhotoState] = useState<"loading" | "ready" | "error">("loading");
  const [photoAttempt, setPhotoAttempt] = useState(0);
  const [rejecting, setRejecting] = useState(false);
  const [reason, setReason] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [handled, setHandled] = useState(false);
  const endpoint = reviewsPath + "/" + item.id;

  async function submit(action: "approve" | "reject", event?: FormEvent) {
    event?.preventDefault();
    if (busy || handled || (action === "approve" && photoState !== "ready")) return;
    if (action === "reject" && !reason.trim()) {
      setError("请填写驳回原因");
      return;
    }
    const isCurrent = captureAuthSession();
    setBusy(true);
    setError("");
    try {
      const result = await write<ReviewResult>(endpoint, {
        action, reason: action === "reject" ? reason.trim() : "",
      });
      if (!isCurrent()) return;
      setHandled(true);
      ui.notify(result.status === "confirmed" ? "审核通过，已归档" :
        result.status === "pending" ? "审核通过，已开放投票" : "已驳回投稿");
      onReviewed();
    } catch (failure) {
      if (isCurrent()) setError(errorText(failure));
    } finally {
      if (isCurrent()) setBusy(false);
    }
  }

  return (
    <article className="panel admin-report">
      <div className="admin-report-title">
        <b>投稿 #{item.id}</b>
        <span className="tag warn">待审核</span>
        <span className="admin-report-id">提交于 {time(item.created_at)}</span>
      </div>
      <p className="admin-report-note">目击时间 {time(item.observed_at)}</p>
      {expanded ? (
        <>
          <div className="admin-cat-preview" aria-busy={photoState === "loading"}>
            {photoState === "error" ? (
              <Empty title="裁剪图读取失败">
                <button className="btn" onClick={() => {
                  setPhotoState("loading");
                  setPhotoAttempt(attempt => attempt + 1);
                }}>重试加载照片</button>
              </Empty>
            ) : (
              <img key={photoAttempt} src={endpoint + "/photo"}
                alt="待审核的猫咪裁剪图"
                onLoad={() => setPhotoState("ready")}
                onError={() => setPhotoState("error")} />
            )}
          </div>
          {rejecting ? (
            <form className="admin-cat-rejection" onSubmit={event => void submit("reject", event)}>
              <label>
                驳回原因
                <textarea value={reason} onChange={event => setReason(event.target.value)}
                  maxLength={300} rows={3} disabled={busy || handled} required />
              </label>
              <div className="admin-report-actions">
                <button type="button" className="btn" onClick={() => { setRejecting(false); setError(""); }}
                  disabled={busy || handled}>取消</button>
                <button className="btn danger" disabled={busy || handled}>{busy ? "正在提交…" : "确认驳回"}</button>
              </div>
            </form>
          ) : (
            <div className="admin-report-actions">
              <button className="btn" disabled={busy || handled} onClick={() => setRejecting(true)}>驳回</button>
              <button className="btn primary" disabled={busy || handled || photoState !== "ready"}
                onClick={() => void submit("approve")}>{busy ? "正在提交…" : "审核通过"}</button>
            </div>
          )}
          {error ? <p className="admin-report-note" role="alert">{error}</p> : null}
        </>
      ) : (
        <div className="admin-report-actions">
          <button className="btn" onClick={() => setExpanded(true)}>查看裁剪图</button>
        </div>
      )}
    </article>
  );
}
