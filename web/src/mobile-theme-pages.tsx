import { useEffect, useRef, useState, type FormEvent } from "react";
import { useQueries } from "@tanstack/react-query";
import { Link, useParams } from "react-router-dom";
import { Empty, Icon } from "./ui";
import { ApiError, captureAuthSession, request, write } from "./api";
import { ThemeMotionPreview } from "./theme-motion-preview";
import { useAuth } from "./auth";
import { useMobile } from "./mobile";
import {
  applyMobileThemeFromCatalog,
  legacyThemeFor,
  syncLegacyThemes,
  restoreDefaultMobileTheme,
  retryMobileThemeResources,
  useMobileThemeRuntime,
  type CatalogThemeItem,
} from "./mobile-theme";

const ALLOWED_TAGS = [
  "浅色",
  "深色",
  "明暗自适应",
  "简约",
  "清新",
  "可爱",
  "动漫",
  "风景",
  "校园",
  "节日",
  "纯色",
  "高对比",
  "复古",
  "科技",
];

async function fetchJson<T>(url: string, signal?: AbortSignal): Promise<T> {
  const resp = await fetch(url, {
    signal,
    credentials: "same-origin",
    headers: { Accept: "application/json", "X-Requested-With": "SYLUlive-Web" },
  });
  if (!resp.ok) {
    let message = `请求失败 (${resp.status})`;
    let code = "";
    try {
      const data = await resp.json();
      message = String(data.error || data.message || message);
      code = String(data.code || "");
    } catch {
      // 非 JSON 错误体
    }
    const err = new Error(message) as Error & { status?: number; code?: string };
    err.status = resp.status;
    err.code = code;
    throw err;
  }
  return (await resp.json()) as T;
}

/** 商城卡片传 thumb，取服务端约 360 宽的预览缩略图；详情页仍用原图。 */
function ThemeArtwork({ src, alt, thumb = false }: { src?: string; alt: string; thumb?: boolean }) {
  const [failed, setFailed] = useState<string>();
  const [loaded, setLoaded] = useState<string>();
  const url = src && thumb ? `${src}${src.includes("?") ? "&" : "?"}size=thumb` : src;
  return (
    <div className="theme-artwork image-slot">
      <Icon name="palette" size={28} />
      {url && url !== failed && (
        <img className="list-image" src={url} alt={alt} loading="lazy" decoding="async" data-loaded={loaded === url || undefined} onLoad={() => setLoaded(url)} onError={() => setFailed(url)} />
      )}
    </div>
  );
}

function ThemeResourceNotice({
  storageWarning,
  resourceError,
}: {
  storageWarning: string | null;
  resourceError: string | null;
}) {
  return (
    <>
      {storageWarning && <p className="theme-notice theme-notice-error" role="alert">{storageWarning}</p>}
      {resourceError && (
        <div className="theme-notice" role="status">
          <span>{resourceError}</span>
          <button type="button" className="btn" onClick={retryMobileThemeResources}>重试资源</button>
        </div>
      )}
    </>
  );
}

// 公开列表不依赖登录状态。按页单独取权益，查询失败时保留“查看详情”。
function useCatalogAccess(items: CatalogThemeItem[], userId?: number) {
  const pages: string[][] = [];
  if (userId) {
    for (let i = 0; i < items.length; i += 20) {
      pages.push(items.slice(i, i + 20).map((item) => item.familyId));
    }
  }
  const results = useQueries({
    queries: pages.map((ids) => ({
      queryKey: ["api", "/api/themes/library", userId, ids],
      queryFn: ({ signal }: { signal: AbortSignal }) =>
        request<{ items: CatalogThemeItem[] }>(`/api/themes/library?ids=${ids.join(",")}`, { signal }),
      retry: false,
      staleTime: 0,
    })),
  });
  const access = new Map<string, boolean>();
  results.forEach(({ data, isError }, index) => {
    if (isError || !Array.isArray(data?.items)) return;
    const owned = new Set(data.items.map((row) => row.familyId));
    for (const id of pages[index]) access.set(id, owned.has(id));
  });
  return access;
}

export function MobileThemesPage({ dark, library = false }: { dark: boolean; library?: boolean }) {
  const auth = useAuth();
  const endpoint = library ? "/api/themes/library" : "/api/themes";
  const title = library ? "主题仓库" : "主题商城";
  const runtime = useMobileThemeRuntime();
  const mobile = useMobile();
  const [sort, setSort] = useState<"latest" | "popular" | "official">("latest");
  const [motionOnly, setMotionOnly] = useState(false);
  const [selectedTag, setSelectedTag] = useState<string>("");
  const [searchInput, setSearchInput] = useState("");
  const [appliedQuery, setAppliedQuery] = useState("");
  const [items, setItems] = useState<CatalogThemeItem[]>([]);
  const [nextCursor, setNextCursor] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadingMore, setLoadingMore] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [loadMoreError, setLoadMoreError] = useState<string | null>(null);
  const [reloadTick, setReloadTick] = useState(0);
  const loadMoreControllerRef = useRef<AbortController | null>(null);
  const syncedLegacy = useRef<number | null>(null);
  // 旧版接口会忽略 motion 参数，筛选时只展示确实声明了动效的作品。
  const visibleItems = motionOnly ? items.filter((item) => item.motion?.effects?.length) : items;
  const access = useCatalogAccess(visibleItems, library ? undefined : auth.user?.id);
  const switchCatalog = <Link className="btn" to={library ? "/themes" : "/themes/library"}>
    {library ? "主题商城" : "主题仓库"}
  </Link>;

  function cardStatus(item: CatalogThemeItem) {
    if (library) return `v${item.version}`;
    if (auth.loading) return "查看详情";
    if (auth.user) {
      if (item.author?.id === auth.user.id) return "本人";
      if (!access.has(item.familyId)) return "查看详情";
      if (access.get(item.familyId)) return "已购";
    }
    return "3 张补签卡";
  }

  useEffect(() => {
    loadMoreControllerRef.current?.abort();
    loadMoreControllerRef.current = null;
    if (library && !auth.user) return;
    const controller = new AbortController();
    setLoading(true);
    setLoadingMore(false);
    setError(null);
    setLoadMoreError(null);
    setNextCursor(null);
    const params = new URLSearchParams({ sort });
    if (motionOnly) params.set("motion", "1");
    if (selectedTag) params.set("tag", selectedTag);
    if (appliedQuery) params.set("q", appliedQuery);
    const load = async () => {
      if (library && auth.user && syncedLegacy.current !== auth.user.id) {
        await syncLegacyThemes(controller.signal);
        if (!controller.signal.aborted) syncedLegacy.current = auth.user.id;
      }
      return request<{ items: CatalogThemeItem[]; nextCursor?: string }>(
        `${endpoint}?${params.toString()}`, {signal:controller.signal},
      );
    };
    load()
      .then((data) => {
        if (!controller.signal.aborted) {
          setItems(Array.isArray(data.items) ? data.items : []);
          setNextCursor(typeof data.nextCursor === "string" && data.nextCursor ? data.nextCursor : null);
          setLoading(false);
        }
      })
      .catch((err) => {
        if (!controller.signal.aborted) {
          setError(err instanceof Error ? err.message : "加载主题商城失败");
          setLoading(false);
        }
      });
    return () => {
      controller.abort();
      loadMoreControllerRef.current?.abort();
      loadMoreControllerRef.current = null;
    };
  }, [sort, selectedTag, motionOnly, appliedQuery, reloadTick, library, endpoint, auth.user?.id]);

  const handleLoadMore = () => {
    if (!nextCursor || loading || loadingMore) return;
    loadMoreControllerRef.current?.abort();
    const controller = new AbortController();
    loadMoreControllerRef.current = controller;
    setLoadingMore(true);
    setLoadMoreError(null);
    const params = new URLSearchParams({ sort, cursor: nextCursor });
    if (motionOnly) params.set("motion", "1");
    if (selectedTag) params.set("tag", selectedTag);
    if (appliedQuery) params.set("q", appliedQuery);
    request<{ items: CatalogThemeItem[]; nextCursor?: string }>(
      `${endpoint}?${params.toString()}`, {signal:controller.signal},
    )
      .then((data) => {
        if (!controller.signal.aborted && loadMoreControllerRef.current === controller) {
          const incoming = Array.isArray(data.items) ? data.items : [];
          setItems((prev) => {
            const seen = new Set(prev.map((x) => x.familyId));
            return [...prev, ...incoming.filter((x) => !seen.has(x.familyId))];
          });
          setNextCursor(typeof data.nextCursor === "string" && data.nextCursor ? data.nextCursor : null);
          setLoadingMore(false);
        }
      })
      .catch((err) => {
        if (!controller.signal.aborted && loadMoreControllerRef.current === controller) {
          setLoadMoreError(err instanceof Error ? err.message : "加载更多主题失败");
          setLoadingMore(false);
        }
      });
  };

  const onSearchSubmit = (e: FormEvent) => {
    e.preventDefault();
    setAppliedQuery(searchInput.trim());
  };

  const clearSearch = () => {
    setSearchInput("");
    setAppliedQuery("");
  };

  return (
    <div className="mobile-themes-page">
      <header className="theme-gallery-heading">
        <h1>{title}</h1>
        {!mobile && switchCatalog}
        {mobile && library && (
          <div className="theme-current">
            <span className="theme-current-icon"><Icon name="palette" size={20} /></span>
            <div>
              <span>当前外观</span>
              <strong>{runtime.saved?.name || "沈理青"}</strong>
            </div>
            {runtime.saved && (
              <button type="button" className="btn" disabled={runtime.loading} onClick={restoreDefaultMobileTheme}>恢复默认</button>
            )}
          </div>
        )}
      </header>
      {mobile && (
        <ThemeResourceNotice
          storageWarning={runtime.storageWarning}
          resourceError={runtime.saved ? runtime.resourceError : null}
        />
      )}

      <div className="theme-catalog-toolbar">
        <form onSubmit={onSearchSubmit} className="theme-search" role="search">
          <Icon name="search" size={18} />
          <input
            aria-label="搜索主题"
            placeholder="搜索主题…"
            enterKeyHint="search"
            value={searchInput}
            onChange={(e) => setSearchInput(e.target.value)}
          />
          {(searchInput || appliedQuery) && (
            <button type="button" className="theme-search-action" aria-label="清除搜索" onClick={clearSearch}>
              <Icon name="close" size={15} />
            </button>
          )}
          <button type="submit" className="theme-search-action">搜索</button>
        </form>
        <div className="theme-sort" role="tablist" aria-label="主题排序">
          {([
            ["latest", "最新"],
            ["popular", "热门"],
            ["official", "官方"],
          ] as const).map(([key, label]) => (
            <button
              key={key}
              type="button"
              role="tab"
              aria-selected={sort === key}
              onClick={() => setSort(key)}
            >
              {label}
            </button>
          ))}
        </div>
        {mobile && switchCatalog}
      </div>

      <div className="theme-filters" role="group" aria-label="主题标签">
        <button
          type="button"
          aria-pressed={selectedTag === "" && !motionOnly}
          onClick={() => {setSelectedTag(""); setMotionOnly(false);}}
        >
          全部
        </button>
        <button type="button" aria-pressed={motionOnly}
          onClick={() => setMotionOnly(!motionOnly)}>动态主题</button>
        {ALLOWED_TAGS.map((tag) => (
          <button
            key={tag}
            type="button"
            aria-pressed={selectedTag === tag}
            onClick={() => setSelectedTag(selectedTag === tag ? "" : tag)}
          >
            {tag}
          </button>
        ))}
      </div>

      {library && !auth.loading && !auth.user ? (
        <Empty title="登录后查看主题仓库"><button className="btn primary" onClick={auth.login}>登录</button></Empty>
      ) : loading ? (
        <div className="theme-catalog-loading" role="status">
          <span>正在加载主题列表…</span>
          <div className="mobile-theme-grid" aria-hidden="true">
            {[0, 1, 2].map((index) => <div key={index} className="theme-card-placeholder" />)}
          </div>
        </div>
      ) : error ? (
        <Empty title={`无法加载${title}`} description={error}>
          <button type="button" className="btn primary" onClick={() => setReloadTick((v) => v + 1)}>
            重试
          </button>
        </Empty>
      ) : visibleItems.length === 0 && !nextCursor ? (
        <Empty icon="palette" title={library && !appliedQuery && !selectedTag && !motionOnly ? "还没有已购主题" : "暂无符合条件的主题"}>
          {(appliedQuery || selectedTag || motionOnly || sort === "official") && (
            <button type="button" className="btn" onClick={() => {
              clearSearch();
              setSelectedTag("");
              setMotionOnly(false);
              setSort("latest");
            }}>清除筛选</button>
          )}
        </Empty>
      ) : (
        <>
          <div className="mobile-theme-grid">
            {visibleItems.map((item) => {
              const isCurrent =
                mobile && runtime.saved?.familyId === item.familyId &&
                runtime.saved?.version === item.version;
              return (
                <Link
                  key={item.familyId}
                  to={`${library ? "/themes/library" : "/theme"}/${item.familyId}`}
                  className="mobile-theme-card"
                >
                  <div className="mobile-theme-card-cover">
                    <ThemeArtwork
                      src={dark ? item.previewDark || item.previewLight : item.previewLight || item.previewDark}
                      alt=""
                      thumb
                    />
                    {isCurrent ? (
                      <span className="mobile-theme-badge">使用中</span>
                    ) : item.source === "official" ? (
                      <span className="mobile-theme-badge">官方</span>
                    ) : null}
                    {Boolean(item.motion?.effects?.length) && <span className="mobile-theme-badge theme-motion-badge">动效</span>}
                  </div>
                  <div className="mobile-theme-card-body">
                    <b>{item.name}</b>
                    <small><span>{item.author?.nickname || "创作者"}</span><span>{cardStatus(item)}</span></small>
                    <span className="theme-card-arrow"><Icon name="chevron" size={16} /></span>
                  </div>
                </Link>
              );
            })}
          </div>
          {(nextCursor || loadMoreError) && (
            <div className="theme-catalog-more">
              {loadMoreError && (
                <p role="alert" className="theme-notice-error">
                  {loadMoreError}
                </p>
              )}
              <button
                type="button"
                className="btn"
                disabled={loadingMore}
                onClick={handleLoadMore}
              >
                {loadingMore ? "正在加载…" : loadMoreError ? "重试加载更多" : "加载更多"}
              </button>
            </div>
          )}
        </>
      )}
    </div>
  );
}

interface BoundThemeDetailState {
  boundId: string;
  item: CatalogThemeItem | null;
  loading: boolean;
  notFound: boolean;
  error: string | null;
}

type ThemeAccess = {owned: boolean; price: number; makeup_cards: number};

function ThemePurchaseAction({item, library, children, onVersionChange}: {
  item: CatalogThemeItem;
  library: boolean;
  children: React.ReactNode;
  onVersionChange: () => void;
}) {
  const auth = useAuth();
  const [access,setAccess] = useState<ThemeAccess>();
  const [error,setError] = useState("");
  const [confirming,setConfirming] = useState(false);
  const [busy,setBusy] = useState(false);
  const [retry,setRetry] = useState(0);
  const base = `/api/themes/${encodeURIComponent(item.familyId)}`;
  useEffect(() => {
    if (!auth.user) return;
    const controller = new AbortController();
    const old = legacyThemeFor(item.familyId);
    const load = old
      ? write<ThemeAccess>(`${base}/claim-installed`,{version:old.version})
      : request<ThemeAccess>(`${base}/purchase`,{signal:controller.signal});
    void load.then(data => {
      if (!controller.signal.aborted) setAccess(data);
    }).catch(err => {
      if (!controller.signal.aborted) setError(err.message || "无法读取购买状态");
    });
    return () => controller.abort();
  }, [auth.user?.id, base, item.familyId, retry]);
  async function buy() {
    const current = captureAuthSession();
    setBusy(true);
    try {
      const result = await write<ThemeAccess>(`${base}/purchase?version=${item.version}`);
      if (current()) setAccess(result);
    } catch (err) {
      if (current() && err instanceof ApiError && err.code === "theme_conflict") {
        onVersionChange();
      } else if (current()) {
        setError(err instanceof Error ? err.message : "未能确认购买结果，请重试");
      }
    } finally {
      setBusy(false);
      setConfirming(false);
    }
  }
  if (auth.loading) return <span role="status">正在读取账号…</span>;
  if (!auth.user) return <button className="btn primary" onClick={auth.login}>登录后查看</button>;
  if (library && access && !access.owned) {
    return <Link className="btn" to={`/theme/${item.familyId}`}>前往商城购买</Link>;
  }
  if (error || (access && !access.owned && access.makeup_cards < access.price)) return <>
    <span role="alert">{error || `需要 ${access!.price} 张补签卡，当前有 ${access!.makeup_cards} 张`}</span>
    <button className="btn" onClick={() => {setAccess(undefined); setError(""); setRetry(v=>v+1);}}>{error ? "重试" : "刷新余额"}</button>
  </>;
  if (!access) return <span role="status">正在查询购买状态…</span>;
  if (library) return children;
  if (access.owned) return <Link className="btn primary" to="/themes/library">已拥有，前往主题仓库</Link>;
  return confirming ? <>
    <span>消耗 {access.price} 张补签卡，余额从 {access.makeup_cards} 张变为 {access.makeup_cards - access.price} 张。购买后进入仓库，外观保持不变，更新免费。通过教务认证的发布者可得 1 张。</span>
    <button className="btn primary" disabled={busy} onClick={()=>void buy()}>{busy ? "正在购买…" : "确认购买"}</button>
    <button className="btn" disabled={busy} onClick={()=>setConfirming(false)}>取消</button>
  </> : <button className="btn primary" onClick={()=>setConfirming(true)}>用 {access.price} 张补签卡购买</button>;
}

export function ThemeLandingPage({ library = false }: {library?: boolean}) {
  const auth = useAuth();
  const back = library ? "/themes/library" : "/themes";
  const { id = "" } = useParams();
  const runtime = useMobileThemeRuntime();
  const mobile = useMobile();
  const [detailState, setDetailState] = useState<BoundThemeDetailState>({
    boundId: id,
    item: null,
    loading: Boolean(id),
    notFound: !id,
    error: null,
  });
  const [applyError, setApplyError] = useState<{ boundId: string; message: string } | null>(null);
  const [reloadTick, setReloadTick] = useState(0);

  useEffect(() => {
    const requestedId = id;
    if (!requestedId) {
      setDetailState({ boundId: "", item: null, loading: false, notFound: true, error: null });
      return;
    }
    const controller = new AbortController();
    setDetailState({ boundId: requestedId, item: null, loading: true, notFound: false, error: null });
    fetchJson<CatalogThemeItem>(`/api/themes/${encodeURIComponent(requestedId)}`, controller.signal)
      .then((detail) => {
        if (
          !controller.signal.aborted &&
          String(detail.familyId || "").toLowerCase() === requestedId.toLowerCase()
        ) {
          setDetailState({
            boundId: requestedId,
            item: detail,
            loading: false,
            notFound: false,
            error: null,
          });
        }
      })
      .catch((err: Error & { status?: number }) => {
        if (!controller.signal.aborted) {
          setDetailState({
            boundId: requestedId,
            item: null,
            loading: false,
            notFound: err.status === 404,
            error: err.status === 404 ? null : err.message || "加载主题详情失败",
          });
        }
      });
    return () => controller.abort();
  }, [id, reloadTick]);

  const item = detailState.boundId === id ? detailState.item : null;
  const loading = Boolean(id) && (detailState.boundId !== id || detailState.loading);
  const notFound = !id || (detailState.boundId === id && detailState.notFound);
  const error = detailState.boundId === id ? detailState.error : null;
  const currentApplyError = applyError?.boundId === id ? applyError.message : null;

  if (loading) {
    return <div className="loading-state" role="status">正在加载主题详情…</div>;
  }
  if (notFound || !item) {
    return (
      <Empty
        title={notFound ? "主题不存在或已下架" : "加载主题详情失败"}
        description={notFound ? "该分享链接对应的主题已被作者撤回或下架。" : error || "请检查网络后重试"}
      >
        {!notFound && (
          <button type="button" className="btn primary" onClick={() => setReloadTick((v) => v + 1)}>
            重试
          </button>
        )}
        <Link className="btn" to="/themes">浏览主题商城</Link>
      </Empty>
    );
  }

  const isApplied =
    runtime.saved?.familyId === item.familyId &&
    runtime.saved?.version === item.version;
  const isApplyingThis = runtime.applyingFamilyId === item.familyId;

  const handleApplyOnWeb = async () => {
    const targetId = item.familyId;
    setApplyError(null);
    try {
      await applyMobileThemeFromCatalog(item);
    } catch (err) {
      setApplyError({
        boundId: targetId,
        message: err instanceof Error ? err.message : "应用主题失败，请重试",
      });
    }
  };

  return (
    <div className="theme-landing-page">
      <Link className="theme-back-link" to={back}><Icon name="arrow" size={16} />{library ? "主题仓库" : "主题商城"}</Link>
      <section className="panel theme-landing-layout">
        <header className="theme-detail-intro">
          <h1>{item.name}</h1>
          <p>{item.author?.nickname || "创作者"} <span>·</span> v{item.version}</p>
        </header>

        <div className="theme-landing-previews">
          <figure className="theme-landing-preview-box">
            <ThemeArtwork src={item.previewLight} alt={`${item.name} 浅色预览`} />
            <figcaption><Icon name="sun" size={15} />浅色</figcaption>
          </figure>
          <figure className="theme-landing-preview-box">
            <ThemeArtwork src={item.previewDark} alt={`${item.name} 深色预览`} />
            <figcaption><Icon name="moon" size={15} />深色</figcaption>
          </figure>
        </div>

        <div className="theme-detail-info">
          {item.motion && <ThemeMotionPreview key={`${id}:${item.version}`} motion={item.motion}
            base={`/api/themes/${encodeURIComponent(id)}/versions/${item.version}`} />}
          {item.tags?.length > 0 && (
            <div className="theme-landing-tags">
              {item.tags.map((tag) => <span key={tag}>{tag}</span>)}
            </div>
          )}
          {item.description && <p className="theme-detail-description">{item.description}</p>}
          <dl className="theme-detail-facts">
            <div><dt>下载次数</dt><dd>{item.downloads}</dd></div>
            <div><dt>许可</dt><dd>{item.license}</dd></div>
            <div><dt>最低 App 版本</dt><dd>{item.minAppVersion}</dd></div>
          </dl>
        </div>

        <div className="theme-landing-actions">
          {currentApplyError && (
            <p role="alert" className="theme-notice theme-notice-error">{currentApplyError}</p>
          )}
          {mobile && (
            <ThemeResourceNotice
              storageWarning={runtime.storageWarning}
              resourceError={runtime.saved && runtime.resourceError !== currentApplyError ? runtime.resourceError : null}
            />
          )}
          <div className="theme-detail-buttons">
            <ThemePurchaseAction key={`${auth.user?.id}:${id}:${item.version}`} item={item} library={library}
              onVersionChange={() => {
                setApplyError({boundId: id, message: "作品已更新，未扣卡。请查看新版后再确认。"});
                setReloadTick((n) => n + 1);
              }}>
              {mobile && (
                <button
                  type="button"
                  className="btn primary"
                  disabled={isApplyingThis || isApplied}
                  onClick={() => void handleApplyOnWeb()}
                >
                  {isApplied && <Icon name="check" size={16} />}
                  {isApplyingThis ? "正在应用…" : isApplied ? "已在网页上应用" : "在网页上应用"}
                </button>
              )}
            </ThemePurchaseAction>
            <a
              className={`btn${mobile ? "" : " primary"}`}
              href={`sylulive://theme/${encodeURIComponent(item.familyId)}`}
            >
              在 App 中打开
            </a>
            {library && mobile && isApplied && (
              <button type="button" className="btn" disabled={runtime.loading} onClick={restoreDefaultMobileTheme}>
                恢复默认
              </button>
            )}
          </div>
          {!mobile && <p className="theme-device-hint">在 App 或手机网页的主题仓库中使用已购主题。</p>}
        </div>
      </section>
    </div>
  );
}
