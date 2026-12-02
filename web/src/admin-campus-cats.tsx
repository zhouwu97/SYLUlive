import { useState, type FormEvent } from "react";
import { captureAuthSession, errorText, query, time, useApi, write } from "./api";
import { Empty, Head, QueryState, useUI } from "./ui";

const reviewsPath = "/api/admin/campus-cats/reviews";
const suggestionsPath = "/api/admin/campus-cats/suggestions";
const catsPath = "/api/admin/campus-cats/cats";
const sightingsPath = "/api/admin/campus-cats/sightings";

const COAT_OPTIONS = ["橘猫", "狸花", "三花", "奶牛", "玳瑁", "纯黑", "纯白", "蓝猫", "其他"];

type CatCandidate = {
  id: number;
  score: number;
  name?: string;
  thumbnail_url?: string;
};

type CatReview = {
  campus_verified: boolean;
  lat_e3?: number;
  lon_e3?: number;
  id: number;
  observation?: string;
  observed_at: string;
  created_at: string;
  candidates?: CatCandidate[];
  new_score?: number;
  reference_complete?: boolean;
  suggested_outcome?: "confirm_existing" | "create_new" | "ballot" | "manual";
  suggested_cat_id?: number;
  suggested_cat_name?: string;
};

type ReviewPage = { items: CatReview[]; next_after_id: number };
type ReviewResult = { status: "confirmed" | "pending" | "rejected"; cat_id?: number };

type CatSuggestion = {
  id: number;
  cat_id: number;
  current_name: string;
  current_aliases: string;
  current_coat: string;
  current_area: string;
  current_neutered: string;
  current_summary: string;
  proposed_name?: string;
  proposed_aliases?: string;
  proposed_coat?: string;
  proposed_area?: string;
  proposed_neutered?: string;
  proposed_summary?: string;
  note?: string;
  owner_nickname: string;
  created_at: string;
  thumbnail_url?: string;
};

type SuggestionPage = { items: CatSuggestion[]; next_after_id: number };

type AdminCat = {
  id: number;
  name: string;
  aliases?: string;
  coat?: string;
  area?: string;
  neutered?: string;
  summary?: string;
  last_seen: string;
  sightings: number;
  thumbnail_url: string;
};

type AdminCatPage = { cats: AdminCat[]; next_after_id: number };
type AdminSighting = {
  id: number;
  observed_at: string;
  created_at: string;
  photo_url: string;
  thumbnail_url: string;
};
type AdminSightingPage = { items: AdminSighting[]; next_after_id: number; next_after_seen?: string };

type SubTab = "reviews" | "suggestions" | "cats";

function neuteredText(value?: string) {
  if (value === "yes") return "已绝育";
  if (value === "no") return "未绝育";
  return "未知";
}

export function AdminCampusCats() {
  const [subTab, setSubTab] = useState<SubTab>("reviews");
  const [reviewPages, setReviewPages] = useState([0]);
  const [suggestionPages, setSuggestionPages] = useState([0]);
  const [catPages, setCatPages] = useState([0]);
  const [catSearchInput, setCatSearchInput] = useState("");
  const [catQuery, setCatQuery] = useState("");

  const review = useApi<ReviewPage>(
    subTab === "reviews"
      ? query(reviewsPath, { after_id: reviewPages.at(-1) || undefined })
      : null,
  );
  const suggestions = useApi<SuggestionPage>(
    subTab === "suggestions"
      ? query(suggestionsPath, { after_id: suggestionPages.at(-1) || undefined })
      : null,
  );
  const cats = useApi<AdminCatPage>(
    subTab === "cats"
      ? query(catsPath, { q: catQuery || undefined, after_id: catPages.at(-1) || undefined })
      : null,
  );

  const activeQuery = subTab === "reviews" ? review : subTab === "suggestions" ? suggestions : cats;

  return (
    <>
      <Head
        level={2}
        title="校园猫审核"
        description="核对投稿裁剪图与 AI 识别依据、审核用户提交的命名/特征建议，并维护猫咪档案。"
      >
        <button className="btn" disabled={activeQuery.isFetching} onClick={() => void activeQuery.refetch()}>
          刷新
        </button>
      </Head>

      <div className="admin-seg" role="group" aria-label="校园猫管理分区">
        <button type="button" aria-pressed={subTab === "reviews"} onClick={() => setSubTab("reviews")}>
          投稿审核
        </button>
        <button type="button" aria-pressed={subTab === "suggestions"} onClick={() => setSubTab("suggestions")}>
          资料建议
        </button>
        <button type="button" aria-pressed={subTab === "cats"} onClick={() => setSubTab("cats")}>
          档案管理
        </button>
      </div>

      {subTab === "reviews" ? (
        <QueryState query={review}>
          {(review.data?.items ?? []).length > 0 ? (
            <div className="admin-reports">
              {(review.data?.items ?? []).map(item => (
                <ReviewCard key={item.id} item={item} onReviewed={() => void review.refetch()} />
              ))}
            </div>
          ) : (
            <div className="panel">
              <Empty icon="check" title="暂无待审核投稿" />
            </div>
          )}
          {reviewPages.length > 1 || (review.data?.next_after_id ?? 0) > 0 ? (
            <nav className="admin-cat-pages" aria-label="审核队列分页">
              <button
                className="btn"
                disabled={reviewPages.length <= 1 || review.isFetching}
                onClick={() => setReviewPages(current => current.slice(0, -1))}
              >
                上一页
              </button>
              <button
                className="btn"
                disabled={!review.data?.next_after_id || review.isFetching}
                onClick={() => setReviewPages(current => [...current, review.data!.next_after_id])}
              >
                下一页
              </button>
            </nav>
          ) : null}
        </QueryState>
      ) : null}

      {subTab === "suggestions" ? (
        <QueryState query={suggestions}>
          {(suggestions.data?.items ?? []).length > 0 ? (
            <div className="admin-reports">
              {(suggestions.data?.items ?? []).map(item => (
                <SuggestionCard key={item.id} item={item} onReviewed={() => void suggestions.refetch()} />
              ))}
            </div>
          ) : (
            <div className="panel">
              <Empty icon="check" title="暂无待审核资料建议" />
            </div>
          )}
          {suggestionPages.length > 1 || (suggestions.data?.next_after_id ?? 0) > 0 ? (
            <nav className="admin-cat-pages" aria-label="资料建议分页">
              <button
                className="btn"
                disabled={suggestionPages.length <= 1 || suggestions.isFetching}
                onClick={() => setSuggestionPages(current => current.slice(0, -1))}
              >
                上一页
              </button>
              <button
                className="btn"
                disabled={!suggestions.data?.next_after_id || suggestions.isFetching}
                onClick={() => setSuggestionPages(current => [...current, suggestions.data!.next_after_id])}
              >
                下一页
              </button>
            </nav>
          ) : null}
        </QueryState>
      ) : null}

      {subTab === "cats" ? (
        <>
          <form
            className="admin-cat-search"
            onSubmit={event => {
              event.preventDefault();
              setCatPages([0]);
              setCatQuery(catSearchInput.trim());
            }}
          >
            <input
              type="search"
              value={catSearchInput}
              onChange={event => setCatSearchInput(event.target.value)}
              placeholder="搜索猫咪名称、别名、花色、片区或编号"
            />
            <button className="btn" type="submit">
              搜索
            </button>
            {catQuery ? (
              <button
                className="btn ghost"
                type="button"
                onClick={() => {
                  setCatSearchInput("");
                  setCatQuery("");
                  setCatPages([0]);
                }}
              >
                清除
              </button>
            ) : null}
          </form>
          <QueryState query={cats}>
            {(cats.data?.cats ?? []).length > 0 ? (
              <div className="admin-reports">
                {(cats.data?.cats ?? []).map(cat => (
                  <AdminCatCard key={cat.id} cat={cat} onChanged={() => void cats.refetch()} />
                ))}
              </div>
            ) : (
              <div className="panel">
                <Empty icon="image" title={catQuery ? "未找到匹配猫咪档案" : "暂无公开猫咪档案"} />
              </div>
            )}
            {catPages.length > 1 || (cats.data?.next_after_id ?? 0) > 0 ? (
              <nav className="admin-cat-pages" aria-label="档案列表分页">
                <button
                  className="btn"
                  disabled={catPages.length <= 1 || cats.isFetching}
                  onClick={() => setCatPages(current => current.slice(0, -1))}
                >
                  上一页
                </button>
                <button
                  className="btn"
                  disabled={!cats.data?.next_after_id || cats.isFetching}
                  onClick={() => setCatPages(current => [...current, cats.data!.next_after_id])}
                >
                  下一页
                </button>
              </nav>
            ) : null}
          </QueryState>
        </>
      ) : null}
    </>
  );
}

function ReviewCard({ item, onReviewed }: { item: CatReview; onReviewed: () => void }) {
  const ui = useUI();
  const [expanded, setExpanded] = useState(false);
  const [photoState, setPhotoState] = useState<"loading" | "ready" | "error">("loading");
  const [photoAttempt, setPhotoAttempt] = useState(0);
  const [overrideMode, setOverrideMode] = useState<"" | "assign" | "new_cat" | "ballot">("");
  const [overrideCatId, setOverrideCatId] = useState("");
  const [rejecting, setRejecting] = useState(false);
  const [reason, setReason] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [handled, setHandled] = useState(false);
  const endpoint = reviewsPath + "/" + item.id;

  const outcomeLabel =
    item.suggested_outcome === "confirm_existing"
      ? `默认去向：自动归入 ${item.suggested_cat_name || `档案 #${item.suggested_cat_id}`}`
      : item.suggested_outcome === "create_new"
        ? "默认去向：自动新建档案"
        : item.suggested_outcome === "ballot"
          ? "默认去向：进入 24 小时待辨认投票"
          : item.suggested_outcome === "manual" ? "候选档案已失效，请手动选择处理方式" : "";

  async function submit(action: "approve" | "reject", event?: FormEvent) {
    event?.preventDefault();
    if (busy || handled || (action === "approve" && photoState !== "ready")) return;
    if (action === "reject" && !reason.trim()) {
      setError("请填写驳回原因");
      return;
    }
    const payload: Record<string, unknown> = {
      action,
      reason: action === "reject" ? reason.trim() : "",
    };
    if (action === "approve" && overrideMode) {
      payload.override_mode = overrideMode;
      if (overrideMode === "assign") {
        const parsed = Number.parseInt(overrideCatId.trim(), 10);
        if (!Number.isFinite(parsed) || parsed <= 0) {
          setError("请填写有效的目标档案编号");
          return;
        }
        payload.cat_id = parsed;
      }
    }
    const isCurrent = captureAuthSession();
    setBusy(true);
    setError("");
    try {
      const result = await write<ReviewResult>(endpoint, payload);
      if (!isCurrent()) return;
      setHandled(true);
      ui.notify(
        result.status === "confirmed"
          ? "审核通过，已归档"
          : result.status === "pending"
            ? "审核通过，已开放投票"
            : "已驳回投稿",
      );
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
      <p className="admin-report-note">
        目击时间 {time(item.observed_at)}
        {outcomeLabel ? ` · ${outcomeLabel}` : ""}
      </p>
      <p className="admin-report-note">{item.campus_verified ? "上报地点已通过浑南校界校验；仍需核对照片场景，疑似校外请驳回。" : "没有校内核验记录，不能通过审核。"}</p>
      {item.lat_e3 != null && item.lon_e3 != null && <p className="admin-report-note">目击地点（约）：{item.lat_e3 / 1000}°，{item.lon_e3 / 1000}°</p>}
      {item.observation && <p className="admin-report-note">投稿观察：{item.observation}</p>}
      {expanded ? (
        <>
          <div className="admin-cat-preview" aria-busy={photoState === "loading"}>
            {photoState === "error" ? (
              <Empty title="裁剪图读取失败">
                <button
                  className="btn"
                  onClick={() => {
                    setPhotoState("loading");
                    setPhotoAttempt(attempt => attempt + 1);
                  }}
                >
                  重试加载照片
                </button>
              </Empty>
            ) : (
              <img
                key={photoAttempt}
                src={endpoint + "/photo"}
                alt="待审核的猫咪裁剪图"
                onLoad={() => setPhotoState("ready")}
                onError={() => setPhotoState("error")}
              />
            )}
          </div>

          {(item.candidates?.length ?? 0) > 0 || typeof item.new_score === "number" ? (
            <div className="admin-cat-ai">
              <div className="admin-cat-ai-meta">
                <span>AI 参考：新猫分数 {((item.new_score ?? 0) * 100).toFixed(0)}%</span>
                {item.reference_complete === false ? <span>（当前全站档案超过 12 只，参考集未覆盖全部老猫）</span> : null}
              </div>
              {(item.candidates ?? []).length > 0 ? (
                <div className="admin-cat-candidates">
                  {(item.candidates ?? []).map(cand => (
                    <button
                      key={cand.id}
                      type="button"
                      className={`admin-cat-cand${overrideMode === "assign" && overrideCatId === String(cand.id) ? " is-selected" : ""}`}
                      onClick={() => {
                        setOverrideMode("assign");
                        setOverrideCatId(String(cand.id));
                      }}
                    >
                      {cand.thumbnail_url ? <img src={cand.thumbnail_url} alt={cand.name || `档案 #${cand.id}`} /> : null}
                      <span>
                        <b>{cand.name || `档案 #${cand.id}`}</b>
                        <small>#{cand.id} · 匹配 {(cand.score * 100).toFixed(0)}%</small>
                      </span>
                    </button>
                  ))}
                </div>
              ) : null}
            </div>
          ) : null}

          {!rejecting ? (
            <div className="admin-cat-override">
              <label>
                <span>通过去向</span>
                <select
                  value={overrideMode}
                  disabled={busy || handled}
                  onChange={event => setOverrideMode(event.target.value as "" | "assign" | "new_cat" | "ballot")}
                >
                  <option value="">按 AI 规则自动处理</option>
                  <option value="assign">指定归入已有档案</option>
                  <option value="new_cat">直接新建档案</option>
                  <option value="ballot">强制进入社区投票</option>
                </select>
              </label>
              {overrideMode === "assign" ? (
                <label>
                  <span>目标档案编号</span>
                  <input
                    type="number"
                    min={1}
                    value={overrideCatId}
                    disabled={busy || handled}
                    placeholder="例如 2"
                    onChange={event => setOverrideCatId(event.target.value)}
                  />
                </label>
              ) : null}
            </div>
          ) : null}

          {rejecting ? (
            <form className="admin-cat-rejection" onSubmit={event => void submit("reject", event)}>
              <label>
                驳回原因
                <textarea
                  value={reason}
                  onChange={event => setReason(event.target.value)}
                  maxLength={300}
                  rows={3}
                  disabled={busy || handled}
                  required
                />
              </label>
              <div className="admin-report-actions">
                <button
                  type="button"
                  className="btn"
                  onClick={() => {
                    setRejecting(false);
                    setError("");
                  }}
                  disabled={busy || handled}
                >
                  取消
                </button>
                <button className="btn danger" disabled={busy || handled}>
                  {busy ? "正在提交…" : "确认驳回"}
                </button>
              </div>
            </form>
          ) : (
            <div className="admin-report-actions">
              <button className="btn" disabled={busy || handled} onClick={() => setRejecting(true)}>
                驳回
              </button>
              <button
                className="btn primary"
                disabled={busy || handled || !item.campus_verified || (item.suggested_outcome === "manual" && !overrideMode) || photoState !== "ready"}
                onClick={() => void submit("approve")}
              >
                {busy ? "正在提交…" : "审核通过"}
              </button>
            </div>
          )}
          {error ? (
            <p className="admin-report-note" role="alert">
              {error}
            </p>
          ) : null}
        </>
      ) : (
        <div className="admin-report-actions">
          <button className="btn" onClick={() => setExpanded(true)}>
            查看裁剪图
          </button>
        </div>
      )}
    </article>
  );
}

function SuggestionCard({ item, onReviewed }: { item: CatSuggestion; onReviewed: () => void }) {
  const ui = useUI();
  const [rejecting, setRejecting] = useState(false);
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  const diffs: [string, string, string][] = [];
  if (item.proposed_name) diffs.push(["名称", item.current_name, item.proposed_name]);
  if (item.proposed_aliases) diffs.push(["别名", item.current_aliases || "（空）", item.proposed_aliases]);
  if (item.proposed_coat) diffs.push(["花色", item.current_coat || "（空）", item.proposed_coat]);
  if (item.proposed_area) diffs.push(["常出没片区", item.current_area || "（空）", item.proposed_area]);
  if (item.proposed_neutered) {
    diffs.push(["绝育状态", neuteredText(item.current_neutered), neuteredText(item.proposed_neutered)]);
  }
  if (item.proposed_summary) diffs.push(["特征备注", item.current_summary || "（空）", item.proposed_summary]);

  async function submit(action: "approve" | "reject", event?: FormEvent) {
    event?.preventDefault();
    if (busy) return;
    if (action === "reject" && !reason.trim()) {
      setError("请填写驳回原因");
      return;
    }
    const isCurrent = captureAuthSession();
    setBusy(true);
    setError("");
    try {
      await write(`${suggestionsPath}/${item.id}`, {
        action,
        reason: action === "reject" ? reason.trim() : "",
      });
      if (!isCurrent()) return;
      ui.notify(action === "approve" ? "已采纳并更新猫咪档案" : "已驳回资料建议");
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
        <b>
          {item.current_name} (#{item.cat_id})
        </b>
        <span className="tag warn">待审核</span>
        <span className="admin-report-id">
          {item.owner_nickname || "学生"} 提交于 {time(item.created_at)}
        </span>
      </div>
      <div className="admin-cat-diff-row">
        {item.thumbnail_url ? (
          <img className="admin-cat-thumb" src={item.thumbnail_url} alt={item.current_name} />
        ) : null}
        <dl className="admin-cat-diffs">
          {diffs.map(([label, from, to]) => (
            <div key={label}>
              <dt>{label}</dt>
              <dd>
                <span className="admin-cat-old">{from}</span> → <b>{to}</b>
              </dd>
            </div>
          ))}
          {item.note ? (
            <div>
              <dt>补充说明</dt>
              <dd>{item.note}</dd>
            </div>
          ) : null}
        </dl>
      </div>
      {rejecting ? (
        <form className="admin-cat-rejection" onSubmit={event => void submit("reject", event)}>
          <label>
            驳回原因
            <textarea
              value={reason}
              onChange={event => setReason(event.target.value)}
              maxLength={300}
              rows={2}
              disabled={busy}
              required
            />
          </label>
          <div className="admin-report-actions">
            <button
              type="button"
              className="btn"
              disabled={busy}
              onClick={() => {
                setRejecting(false);
                setError("");
              }}
            >
              取消
            </button>
            <button className="btn danger" disabled={busy}>
              {busy ? "正在提交…" : "确认驳回"}
            </button>
          </div>
        </form>
      ) : (
        <div className="admin-report-actions">
          <button className="btn" disabled={busy} onClick={() => setRejecting(true)}>
            驳回
          </button>
          <button className="btn primary" disabled={busy} onClick={() => void submit("approve")}>
            {busy ? "正在提交…" : "采纳并更新"}
          </button>
        </div>
      )}
      {error ? (
        <p className="admin-report-note" role="alert">
          {error}
        </p>
      ) : null}
    </article>
  );
}

function AdminCatCard({ cat, onChanged }: { cat: AdminCat; onChanged: () => void }) {
  const ui = useUI();
  const [mode, setMode] = useState<"view" | "edit" | "merge" | "takedown">("view");
  const [name, setName] = useState(cat.name);
  const [aliases, setAliases] = useState(cat.aliases || "");
  const [coat, setCoat] = useState(cat.coat || "");
  const [area, setArea] = useState(cat.area || "");
  const [neutered, setNeutered] = useState(cat.neutered || "unknown");
  const [summary, setSummary] = useState(cat.summary || "");
  const [mergeTarget, setMergeTarget] = useState("");
  const [takedownTarget, setTakedownTarget] = useState<number | null>(null);
  const [takedownReason, setTakedownReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [sightingPages, setSightingPages] = useState<{ after_id?: number; after_seen?: string }[]>([{}]);
  const catSightings = useApi<AdminSightingPage>(
    mode === "takedown" ? query(`${catsPath}/${cat.id}/sightings`, sightingPages.at(-1)!) : null,
  );

  async function saveProfile(event: FormEvent) {
    event.preventDefault();
    if (busy) return;
    if (!name.trim()) {
      setError("猫咪名称不能为空");
      return;
    }
    const isCurrent = captureAuthSession();
    setBusy(true);
    setError("");
    try {
      await write(
        `${catsPath}/${cat.id}`,
        { name: name.trim(), aliases: aliases.trim(), coat, area: area.trim(), neutered, summary: summary.trim() },
        "PATCH",
      );
      if (!isCurrent()) return;
      ui.notify("猫咪档案已更新");
      setMode("view");
      onChanged();
    } catch (failure) {
      if (isCurrent()) setError(errorText(failure));
    } finally {
      if (isCurrent()) setBusy(false);
    }
  }

  async function mergeCat(event: FormEvent) {
    event.preventDefault();
    if (busy) return;
    const targetId = Number.parseInt(mergeTarget.trim(), 10);
    if (!Number.isFinite(targetId) || targetId <= 0 || targetId === cat.id) {
      setError("请输入不同的目标档案编号");
      return;
    }
    const isCurrent = captureAuthSession();
    setBusy(true);
    setError("");
    try {
      await write(`${catsPath}/${cat.id}/merge`, { target_cat_id: targetId }, "POST");
      if (!isCurrent()) return;
      ui.notify(`档案 #${cat.id} 已合并到 #${targetId}`);
      setMode("view");
      onChanged();
    } catch (failure) {
      if (isCurrent()) setError(errorText(failure));
    } finally {
      if (isCurrent()) setBusy(false);
    }
  }

  async function takedownSighting(event: FormEvent) {
    event.preventDefault();
    if (busy || takedownTarget === null) return;
    const isCurrent = captureAuthSession();
    setBusy(true);
    setError("");
    try {
      await write(`${sightingsPath}/${takedownTarget}`, { reason: takedownReason.trim() }, "DELETE");
      if (!isCurrent()) return;
      ui.notify(`目击 #${takedownTarget} 已下架`);
      setTakedownTarget(null);
      setTakedownReason("");
      void catSightings.refetch();
      onChanged();
    } catch (failure) {
      if (isCurrent()) setError(errorText(failure));
    } finally {
      if (isCurrent()) setBusy(false);
    }
  }

  return (
    <article className="panel admin-report">
      <div className="admin-cat-diff-row">
        <img className="admin-cat-thumb" src={cat.thumbnail_url} alt={cat.name} />
        <div className="admin-cat-meta">
          <div className="admin-report-title">
            <b>
              {cat.name} (#{cat.id})
            </b>
            {cat.coat ? <span className="tag">{cat.coat}</span> : null}
            {cat.area ? <span className="tag">{cat.area}</span> : null}
            {cat.neutered && cat.neutered !== "unknown" ? (
              <span className="tag">{neuteredText(cat.neutered)}</span>
            ) : null}
            <span className="admin-report-id">
              {cat.sightings} 条目击 · 最近 {time(cat.last_seen)}
            </span>
          </div>
          {cat.aliases ? <p className="admin-report-note">别名：{cat.aliases}</p> : null}
          {cat.summary ? <p className="admin-report-note">{cat.summary}</p> : null}
        </div>
      </div>

      {mode === "view" ? (
        <div className="admin-report-actions">
          <button className="btn" onClick={() => { setError(""); setMode("edit"); }}>
            编辑资料
          </button>
          <button className="btn" onClick={() => { setError(""); setMode("merge"); }}>
            合并到其他档案
          </button>
          <button className="btn danger" onClick={() => { setError(""); setTakedownTarget(null); setSightingPages([{}]); setMode("takedown"); }}>
            管理目击 / 下架
          </button>
        </div>
      ) : null}

      {mode === "edit" ? (
        <form className="admin-cat-form" onSubmit={event => void saveProfile(event)}>
          <div className="admin-cat-form-grid">
            <label>
              名称
              <input value={name} maxLength={40} onChange={event => setName(event.target.value)} disabled={busy} required />
            </label>
            <label>
              别名
              <input value={aliases} maxLength={120} onChange={event => setAliases(event.target.value)} disabled={busy} />
            </label>
            <label>
              花色
              <select value={coat} onChange={event => setCoat(event.target.value)} disabled={busy}>
                <option value="">未填写</option>
                {COAT_OPTIONS.map(option => (
                  <option key={option} value={option}>
                    {option}
                  </option>
                ))}
              </select>
            </label>
            <label>
              常出没片区
              <input value={area} maxLength={80} onChange={event => setArea(event.target.value)} disabled={busy} />
            </label>
            <label>
              绝育状态
              <select value={neutered} onChange={event => setNeutered(event.target.value)} disabled={busy}>
                <option value="unknown">未知</option>
                <option value="yes">已绝育</option>
                <option value="no">未绝育</option>
              </select>
            </label>
          </div>
          <label>
            特征与性格备注
            <textarea
              value={summary}
              maxLength={300}
              rows={2}
              onChange={event => setSummary(event.target.value)}
              disabled={busy}
            />
          </label>
          <div className="admin-report-actions">
            <button type="button" className="btn" disabled={busy} onClick={() => setMode("view")}>
              取消
            </button>
            <button className="btn primary" disabled={busy}>
              {busy ? "保存中…" : "保存档案"}
            </button>
          </div>
        </form>
      ) : null}

      {mode === "merge" ? (
        <form className="admin-cat-form" onSubmit={event => void mergeCat(event)}>
          <p className="admin-report-note">
            将当前档案 #{cat.id}（{cat.name}）的所有目击迁移到目标档案并删除当前重复档案。
          </p>
          <label>
            目标档案编号
            <input
              type="number"
              min={1}
              value={mergeTarget}
              onChange={event => setMergeTarget(event.target.value)}
              disabled={busy}
              required
            />
          </label>
          <div className="admin-report-actions">
            <button type="button" className="btn" disabled={busy} onClick={() => setMode("view")}>
              取消
            </button>
            <button className="btn danger" disabled={busy}>
              {busy ? "合并中…" : "确认合并"}
            </button>
          </div>
        </form>
      ) : null}

      {mode === "takedown" ? (
        <div className="admin-cat-form">
          <div className="admin-report-actions">
            <span className="admin-report-note">选择要下架的公开目击记录</span>
            <button type="button" className="btn sm" disabled={busy} onClick={() => { setTakedownTarget(null); setMode("view"); }}>
              收起
            </button>
          </div>
          <QueryState query={catSightings}>
            {(catSightings.data?.items ?? []).length > 0 ? (
              <div className="admin-cat-sightings">
                {(catSightings.data?.items ?? []).map(item => (
                  <div key={item.id} className="admin-cat-sighting-row">
                    <a href={item.photo_url} target="_blank" rel="noreferrer">
                      <img src={item.thumbnail_url} alt={`目击 #${item.id}`} />
                    </a>
                    <div className="admin-cat-sighting-info">
                      <b>目击 #{item.id}</b>
                      <small>目击于 {time(item.observed_at)}</small>
                    </div>
                    <button
                      type="button"
                      className="btn sm danger"
                      disabled={busy}
                      onClick={() => { setError(""); setTakedownTarget(item.id); setTakedownReason(""); }}
                    >
                      下架
                    </button>
                  </div>
                ))}
              </div>
            ) : (
              <Empty title="该档案暂无已公开目击" />
            )}
          </QueryState>
          {(sightingPages.length > 1 || !!catSightings.data?.next_after_id) && (
            <nav className="admin-cat-pages" aria-label="下架目击分页">
              <button className="btn" disabled={busy || catSightings.isFetching || sightingPages.length === 1}
                onClick={() => { setTakedownTarget(null); setSightingPages(p => p.slice(0, -1)); }}>上一页</button>
              <button className="btn" disabled={busy || catSightings.isFetching || !catSightings.data?.next_after_id}
                onClick={() => { setTakedownTarget(null); setSightingPages(p => [...p, { after_id: catSightings.data!.next_after_id, after_seen: catSightings.data!.next_after_seen }]); }}>下一页</button>
            </nav>
          )}
          {takedownTarget !== null ? (
            <form className="admin-cat-form" onSubmit={event => void takedownSighting(event)}>
              <label>
                确认下架目击 #{takedownTarget} 的原因（可选，将通知投稿人）
                <input
                  value={takedownReason}
                  maxLength={300}
                  onChange={event => setTakedownReason(event.target.value)}
                  disabled={busy}
                />
              </label>
              <div className="admin-report-actions">
                <button type="button" className="btn" disabled={busy} onClick={() => setTakedownTarget(null)}>
                  取消
                </button>
                <button className="btn danger" disabled={busy}>
                  {busy ? "处理中…" : "确认下架"}
                </button>
              </div>
            </form>
          ) : null}
        </div>
      ) : null}

      {error ? (
        <p className="admin-report-note" role="alert">
          {error}
        </p>
      ) : null}
    </article>
  );
}
