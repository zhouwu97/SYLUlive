import { StrictMode, Suspense, lazy, useEffect, useLayoutEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { flushSync } from "react-dom";
import {
  BrowserRouter,
  Link,
  matchPath,
  Navigate,
  NavLink,
  Route,
  Routes,
  useLocation,
  useNavigate,
} from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { AuthProvider, useAuth } from "./auth";
import { Empty, Head, Icon, UIProvider, useUI, DialogOutlet } from "./ui";
import { RouteBoundary } from './route-boundary';
import {LegalConfirmation} from './legal-consent';
import { useApi } from "./api";
import { CampusRail, ProfileSummary, SidebarBoards } from "./campus-chrome";
import { ServerAvatar } from "./server-avatar";
import {
  Dashboard,
  Exams,
} from "./pages";
import {Toolbox} from './toolbox';
import {Profile, PublicProfile} from './profile';
import "./styles.css";
import "./social-shell.css";
import "./web-polish.css";
import { useWorkspaceMotion } from "./shell-motion";
import { isDetailPath, useReportedDetailOrigin } from "./detail-origin";
import { type CatalogKind } from "./catalog";
import {Polls} from './polls';
import {AppScanLanding} from './phone-scan';
import { Community, PostDetail } from "./community";
import {PostEditorPage, usePostEditor} from './post-editor-page';
import {clearPostDrafts} from './post-drafts';
import { AcademicProvider, Schedule, Grades } from "./academic";
import "./commons.css";
import { useMobile } from "./mobile";
import { MobileHeader, MobileNavigation } from "./mobile-chrome";
import "./mobile-app.css";
import "./auth.css";
import "./desktop-refresh.css";
import { LoadingBar, PageLoading } from "./loading-bar";
import { AppearanceButton, applyAppearance, readAppearance } from "./appearance";
import { mountCollapsedTooltips, mountSlidingIndicator, revealTheme } from "./desktop-motion";
import { useMobileThemeRuntime, type ActiveWallpaperRenderState } from "./mobile-theme";
import "./theme-gallery.css";
const MobileThemesPage = lazy(() => import("./mobile-theme-pages").then(module => ({default: module.MobileThemesPage})));
const ThemeLandingPage = lazy(() => import("./mobile-theme-pages").then(module => ({default: module.ThemeLandingPage})));
const Admin = lazy(() => import('./admin').then(module => ({default: module.Admin})));
const Competition = lazy(() => import('./competition').then(module => ({default: module.Competition})));
const CanteenPage = lazy(() => import('./canteen/canteen-page').then(module => ({default: module.CanteenPage})));
const Campus = lazy(() => import('./campus').then(module => ({default: module.Campus})));
const RatingsList = lazy(() => import('./catalog').then(module => ({default: module.RatingsList})));
const CatalogDetail = lazy(() => import('./catalog').then(module => ({default: module.CatalogDetail})));
const Feedback = lazy(() => import('./feedback').then(module => ({default: module.Feedback})));
const TicketDetail = lazy(() => import('./feedback').then(module => ({default: module.TicketDetail})));
const Notifications = lazy(() => import('./feedback').then(module => ({default: module.Notifications})));
const ConnectedApps = lazy(() => import('./connected-apps').then(module => ({default: module.ConnectedApps})));
const ConnectedAction = lazy(() => import('./connected-apps').then(module => ({default: module.ConnectedAction})));
const Messages = lazy(() => import('./messages').then(module => ({default: module.Messages})));

function NotFound() {
  return <><Head title="页面不存在" description="链接可能已失效或地址有误"/><Empty title="找不到这个页面" description="可以返回首页，或从工具箱重新选择要使用的功能。"><Link className="btn primary" to="/">返回首页</Link><Link className="btn" to="/toolbox">打开工具箱</Link></Empty></>;
}
function AgreementsPage() {
  const auth = useAuth();
  return <><Head title="协议与隐私"/>{auth.loading ? <div className="loading-state" role="status">正在加载…</div> : auth.user ? <LegalConfirmation/> : <Empty title="登录后确认协议"><button className="btn primary" onClick={auth.login}>登录</button></Empty>}</>;
}
const queryClient = new QueryClient({
  defaultOptions: {
    queries: { staleTime: 15000, refetchOnWindowFocus: false },
  },
});
const scrollPositions = new Map<string,number>();
export const navigation = [
  ["dashboard", "校园首页"],
  ["community", "校园社区"],
  ["messages", "私信"],
  ["market", "二手集市"],
  ["schedule", "课表"],
  ["grades", "成绩与学业"],
  ["exams", "考试 · 试卷库"],
  ["campus", "校园服务"],
  ["canteen", "食堂与菜品"],
  ["competition", "竞赛中心"],
  ["ratings", "教师 · 专业评价"],
  ["polls", "投票 · 组队"],
  ["toolbox", "工具箱"],
  ["feedback", "我的工单"],
  ["profile", "我的主页"],
  ["admin", "管理中心"],
];
function Search() {
  const [value, setValue] = useState("");
  const results = useRef<HTMLDivElement>(null);
  const navigate = useNavigate();
  const ui = useUI();
  const matches = navigation.filter(([, name]) => name.toLowerCase().includes(value.trim().toLowerCase()));
  function open(id: string) {
    navigate(id === "dashboard" ? "/" : `/${id}`);
    ui.close();
  }
  return (
    <>
      <input
        className="full-width"
        data-autofocus
        aria-label="搜索功能"
        placeholder="搜索功能，例如课表、工单、竞赛…"
        value={value}
        onChange={(e) => setValue(e.target.value)}
        onKeyDown={event => {
          if (event.key === "Enter" && !event.nativeEvent.isComposing) {
            event.preventDefault();
            if (matches[0]) open(matches[0][0]);
          } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
            event.preventDefault();
            const buttons = results.current?.querySelectorAll<HTMLButtonElement>("button");
            (event.key === "ArrowDown" ? buttons?.[0] : buttons?.[buttons.length - 1])?.focus();
          }
        }}
      />
      <div className="palette-results" ref={results} onKeyDown={event => {
        const buttons = Array.from(results.current?.querySelectorAll<HTMLButtonElement>("button") || []);
        const index = buttons.indexOf(event.target as HTMLButtonElement);
        if (index < 0) return;
        let next: number;
        switch (event.key) {
          case "ArrowDown": next = (index + 1) % buttons.length; break;
          case "ArrowUp": next = (index - 1 + buttons.length) % buttons.length; break;
          case "Home": next = 0; break;
          case "End": next = buttons.length - 1; break;
          default: return;
        }
        event.preventDefault();
        buttons[next].focus();
      }}>
        {matches.map(([id, name]) => (
            <button
              className="palette-result"
              key={id}
              onClick={() => open(id)}
            >
              <Icon name={id} />
              <b>{name}</b>
            </button>
          ))}
      </div>
      {!matches.length && <div role="status"><Empty title="没有找到相关功能" description="试试课表、集市或校园，也可以清空搜索查看全部入口。"><button className="btn" onClick={() => setValue("")}>清空搜索</button></Empty></div>}
    </>
  );
}
// 分区渐变的颜色归属：与顶栏五个主分区一致
const zones: Record<string, string> = { dashboard: "home", community: "community", polls: "community", messages: "community", market: "market", schedule: "study", grades: "study", exams: "study", competition: "study", ratings: "study", campus: "discover", canteen: "canteen", toolbox: "discover" };
// 桌面顶栏五个主入口：校园圈与首页同为信息流，并入「首页」，让出位置给食堂；「发现」改名为「校园」。
const TOP_NAV = [["/", "首页", ["home", "community"]], ["/canteen", "食堂", ["canteen"]], ["/market", "集市", ["market"]], ["/schedule", "学习", ["study"]], ["/campus", "校园", ["discover"]]] as const;
// 桌面侧栏「校园生活」分组：投票与组队已在首页信息流混排，入口换成校园；手机端抽屉对照 App 保持原样。
const DESKTOP_SIDEBAR = ["dashboard", "canteen", "market", "schedule", "campus"];
const DESKTOP_GROWTH = ["grades", "exams", "competition", "ratings", "polls", "community"];
const MOBILE_SIDEBAR = ["dashboard", "community", "market", "schedule", "polls"];
const SIDEBAR_ACCOUNT = ["toolbox", "feedback", "profile", "admin"];
const DESKTOP_LABELS: Record<string, string> = { canteen: "食堂", campus: "校园" };
const zoneOf = (active: string) => zones[active] || "home";
function MobileThemeBackdrop({ wallpaper }: { wallpaper: ActiveWallpaperRenderState }) {
  const { objectUrl, fit, focalX, focalY, scrim, cssFilter } = wallpaper;
  return (
    <div className="mobile-theme-wallpaper" aria-hidden="true" data-testid="mobile-theme-wallpaper">
      <img
        src={objectUrl}
        alt=""
        style={{
          objectFit: fit,
          objectPosition: `${(focalX * 100).toFixed(1)}% ${(focalY * 100).toFixed(1)}%`,
          filter: cssFilter,
        }}
      />
      {scrim > 0 && <div className="mobile-theme-wallpaper-scrim" style={{ opacity: scrim }} />}
    </div>
  );
}

function Shell() {
  const [menu, setMenu] = useState(false);
  const [navigationMotion, setNavigationMotion] = useState(true);
  const [dark, setDark] = useState(() => {
    try {
      return localStorage.getItem("sylulive-theme") === "dark";
    } catch {
      return false;
    }
  });
  const ui = useUI(),
    auth = useAuth(),
    location = useLocation(),
    navigate = useNavigate();
  useEffect(() => () => clearPostDrafts(), [auth.user?.id]);
  const active = location.pathname.split("/")[1] || "dashboard";
  // 查询参数变化时保留授权管理草稿和投票标签焦点，账号与列表状态由页面内的 key 隔离。
  const pollsList = matchPath("/polls", location.pathname);
  const pageKey = location.pathname === "/connected-apps" || pollsList
    ? location.pathname
    : `${location.pathname}${location.search}`;
  const composing = active === 'compose' || /^\/post\/[^/]+\/edit$/.test(location.pathname);
  const openPostEditor = usePostEditor();
  // 详情页沿用来源分区：从集市进入的闲置详情保持集市的收起侧栏与分区色，从首页进入的帖子保持首页选中
  const detail = isDetailPath(location.pathname);
  const statedFrom = typeof (location.state as { from?: unknown } | null)?.from === "string" ? (location.state as { from: string }).from : "";
  const reportedFrom = useReportedDetailOrigin();
  const originPath = detail ? (statedFrom && !isDetailPath(statedFrom) ? statedFrom : reportedFrom) : "";
  const [originPathname, originSearch = ""] = originPath.split("?");
  const section = originPath ? originPathname.split("/")[1] || "dashboard" : active;
  const feedSearch = originPath ? originSearch : location.search.slice(1);
  const topZone = section === "messages" || (section === "community" && /sort=(bookmarks|mine)/.test(feedSearch)) ? "" : zones[section] || "";
  const mobile = useMobile();
  const mobileTheme = useMobileThemeRuntime(dark, location.pathname);
  const standaloneProfile = (active === "profile" || active === "user") && !mobile;
  // 管理中心在桌面端是独立工作台：用自己的分组导航替换社区侧栏；手机端仍对照 App 保留原导航。
  const adminConsole = active === "admin" && !mobile;
  const workspace = useWorkspaceMotion(location.pathname, navigationMotion);
  const unread = useApi(auth.user ? '/api/user/notifications/unread-count' : null);
  const messageUnread = useApi(auth.user ? '/api/messages/unread_count' : null);
  useEffect(() => {
    document.documentElement.dataset.theme = dark ? "dark" : "light";
    try {
      localStorage.setItem("sylulive-theme", dark ? "dark" : "light");
    } catch {
      // 存储受限时保留当前会话明暗状态
    }
  }, [dark]);
  useEffect(() => {
    setMenu(false);
  }, [location.pathname]);
  useEffect(() => applyAppearance(readAppearance()), []);
  // 桌面导航动效：顶栏与侧栏选中块滑动、收起侧栏的名称提示（手机端对照 App，不挂载）
  useEffect(() => {
    if (mobile) return;
    const cleanups: (() => void)[] = [];
    const top = document.querySelector<HTMLElement>(".desktop-top-nav");
    if (top) cleanups.push(mountSlidingIndicator(top, "a.active"));
    const scroll = document.querySelector<HTMLElement>(".sidebar .sidebar-scroll");
    if (scroll) cleanups.push(mountSlidingIndicator(scroll, ".nav-item.active"));
    const sidebar = document.querySelector<HTMLElement>(".sidebar");
    if (sidebar) cleanups.push(mountCollapsedTooltips(sidebar));
    return () => cleanups.forEach((cleanup) => cleanup());
  }, [mobile, standaloneProfile, adminConsole]);
  const toggleTheme = (from: Element | null) => {
    const next = !dark;
    revealTheme(from, () => {
      document.documentElement.dataset.theme = next ? "dark" : "light";
      flushSync(() => setDark(next));
    });
  };
  useLayoutEffect(()=>{
    const position=scrollPositions.get(location.key)||0;
    const saveScroll=()=>scrollPositions.set(location.key,window.scrollY);
    window.addEventListener('scroll',saveScroll,{passive:true});
    const frame=requestAnimationFrame(()=>{
      window.scrollTo(0,position);
    });
    return ()=>{
      cancelAnimationFrame(frame);
      window.removeEventListener('scroll',saveScroll);
    };
  },[location.key,mobile]);
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") {
        e.preventDefault();
        ui.open("搜索功能", <Search />);
      }
      if (e.key === "Escape") setMenu(false);
    };
    window.addEventListener("keydown", key);
    return () => window.removeEventListener("keydown", key);
  }, [ui]);
  useEffect(() => {
    const hash = location.hash.slice(1);
    if (hash === "ai" || hash === "/ai") {
      navigate("/campus", { replace: true });
      return;
    }
    if (navigation.some(([id]) => id === hash))
      navigate(hash === "dashboard" ? "/" : `/${hash}`, { replace: true });
  }, []);
  const link = ([id, fullLabel]: string[]) => { const label = (!mobile && DESKTOP_LABELS[id]) || fullLabel; return (
    <NavLink
      key={id}
      title={label}
      aria-label={label}
      onClick={(event) => setNavigationMotion(event.detail !== 0)}
      to={id === "dashboard" ? "/" : `/${id}`}
      end
      className={({ isActive }) => `nav-item ${isActive || (originPath && id === section && !(id === "community" && /sort=(bookmarks|mine)/.test(feedSearch))) ? "active" : ""}`}
    >
      <span className="nav-icon">
        <Icon name={id} />
      </span>
      <span className="nav-text">{label}</span>
      {id === "messages" && Number(messageUnread.data?.unread_count || messageUnread.data?.count) > 0 && <span className="nav-unread">{messageUnread.data?.unread_count || messageUnread.data?.count}</span>}
    </NavLink>
  ); };
  return (
    <div data-mobile-page={active} data-has-mobile-wallpaper={mobile && mobileTheme.wallpaper ? "1" : undefined} data-zone={zoneOf(section)} className={`app-shell social-shell ${composing ? 'compose-shell' : ''} ${standaloneProfile ? "profile-shell" : ""} ${adminConsole ? "admin-shell" : ""} ${navigationMotion ? "" : "navigation-instant"}`}>
      {mobile && mobileTheme.wallpaper && <MobileThemeBackdrop wallpaper={mobileTheme.wallpaper} />}
      <a className="skip-link" href="#mainContent">
        跳到主要内容
      </a>
      <header className="topbar">
        <div className="topbar-inner">
          <button
            className="icon-btn menu-toggle"
            aria-label="打开导航"
            aria-expanded={menu}
            onClick={() => setMenu(!menu)}
          >
            <Icon name="menu" />
          </button>
          <div className="brand">
            <div className="brand-mark"><ServerAvatar src="/web/assets/app-icon.png" name="沈理校园" /></div>
            <div className="brand-copy">
              <b>沈理校园</b>
              <small>SYLUlive · 连接校园日常</small>
            </div>
          </div>
          <nav className="desktop-top-nav" aria-label="快捷导航">
            {TOP_NAV.map(([to, label, owned]) => <NavLink key={to} to={to} end={to === "/"} className={({ isActive }) => (isActive || (owned as readonly string[]).includes(topZone) ? "active" : "")}>{label}</NavLink>)}
          </nav>
          <div className="crumb">
            <span>校园</span>
            <span>›</span>
            <b>{navigation.find(([id]) => id === active)?.[1] || (active === "user" ? "同学主页" : "详情")}</b>
          </div>
          <button
            className="search-trigger"
            aria-label="搜索功能"
            onClick={() => ui.open("搜索功能", <Search />)}
          >
            <span>
              <Icon name="search" />
            </span>
            <span className="search-label">搜索校园功能</span>
            <kbd>Ctrl + K</kbd>
          </button>
          <div className="top-actions">
            <button
              className="icon-btn"
              aria-label="切换主题"
              onClick={(event) => toggleTheme(event.currentTarget)}
            >
              <Icon name={dark ? "sun" : "moon"} />
            </button>
            {!mobile && <AppearanceButton />}
            <button
              className="icon-btn"
              aria-label="通知中心"
              onClick={() => navigate("/notifications")}
            >
              <Icon name="bell" />
              {Number(unread.data?.unread_count||unread.data?.count)>0&&<span className="notification-count">{unread.data?.unread_count||unread.data?.count}</span>}
            </button>
            <button className="icon-btn header-messages" aria-label="私信消息" onClick={() => navigate("/messages")}>
              <Icon name="messages" />
              {Number(messageUnread.data?.unread_count || messageUnread.data?.count) > 0 && <span className="notification-count">{messageUnread.data?.unread_count || messageUnread.data?.count}</span>}
            </button>
            {!composing && <button className="btn primary header-publish" aria-label="发布校园内容" onClick={() => openPostEditor()}><Icon name="plus" size={16} />发布</button>}
            <button
              className={auth.user ? 'avatar' : 'btn primary login-button'}
              aria-label={auth.user ? "我的账号" : "登录"}
              onClick={() => (auth.user ? navigate("/profile") : auth.login())}
            >
              {auth.user ? <ServerAvatar key={auth.user.id} src={auth.user.avatar} name={auth.user.nickname || "校园同学"} /> : "登录"}
            </button>
          </div>
        </div>
      </header>
      {mobile && !composing && <MobileHeader menu={menu} onMenu={() => setMenu(!menu)} />}
      <div className="frame">
        <button
          className="nav-mask"
          hidden={!menu}
          aria-label="收起导航"
          onClick={() => setMenu(false)}
        />
        {!composing && !standaloneProfile && !adminConsole && <aside className={`sidebar ${menu ? "open" : ""}`} aria-label="主导航">
          <div className="sidebar-scroll">
            {mobile && <div className="mobile-drawer-title"><b>校园服务</b><button className="mobile-icon-button" aria-label="切换主题" onClick={() => setDark(!dark)}><Icon name={dark ? "sun" : "moon"} /></button></div>}
            <ProfileSummary />
            {mobile && !auth.user && <button className="btn primary mobile-drawer-login" onClick={auth.login}>登录</button>}
            {mobile ? <>
              <div className="nav-section">
                <div className="nav-label">社区</div>
                {MOBILE_SIDEBAR.map(id => navigation.find(item => item[0] === id)!).map(link)}
              </div>
              <div className="nav-section">
                <div className="nav-label">我的</div>
                {["messages"].map(id => navigation.find(item => item[0] === id)!).map(link)}
              </div>
              <div className="personal-feed-links">
                <Link className={`nav-item ${section === "community" && feedSearch.includes("sort=bookmarks") ? "active" : ""}`} to="/community?sort=bookmarks"><span className="nav-icon"><Icon name="bookmark" /></span><span className="nav-text">我的收藏</span></Link>
                <Link className={`nav-item ${section === "community" && feedSearch.includes("sort=mine") ? "active" : ""}`} to="/community?sort=mine"><span className="nav-icon"><Icon name="file" /></span><span className="nav-text">我的帖子</span></Link>
              </div>
              <SidebarBoards />
              <details className="sidebar-more">
                <summary>学习与校园服务 <Icon name="chevron" size={14} /></summary>
                {["grades", "exams", "competition", "ratings", "campus", "canteen"].map(id => navigation.find(item => item[0] === id)!).map(link)}
              </details>
            </> : <>
              <div className="nav-section">
                <div className="nav-label">校园生活</div>
                {DESKTOP_SIDEBAR.map(id => navigation.find(item => item[0] === id)!).map(link)}
              </div>
              <details className="sidebar-more">
                <summary aria-label="学习与成长" title="学习与成长">学习与成长 <Icon name="chevron" size={14} /></summary>
                {DESKTOP_GROWTH.map(id => navigation.find(item => item[0] === id)!).map(link)}
              </details>
              <div className="nav-section">
                <div className="nav-label">我的</div>
                {["messages"].map(id => navigation.find(item => item[0] === id)!).map(link)}
              </div>
              <div className="personal-feed-links">
                <Link className={`nav-item ${section === "community" && feedSearch.includes("sort=bookmarks") ? "active" : ""}`} to="/community?sort=bookmarks"><span className="nav-icon"><Icon name="bookmark" /></span><span className="nav-text">我的收藏</span></Link>
                <Link className={`nav-item ${section === "community" && feedSearch.includes("sort=mine") ? "active" : ""}`} to="/community?sort=mine"><span className="nav-icon"><Icon name="file" /></span><span className="nav-text">我的帖子</span></Link>
              </div>
              <SidebarBoards />
            </>}
          <div className="nav-section sidebar-account">
            {SIDEBAR_ACCOUNT
              .map(id => navigation.find(item => item[0] === id)!)
              .filter(
                ([id]) =>
                  id !== "admin" ||
                  ["admin", "super_admin"].includes(auth.user?.role || ""),
              )
              .map(link)}
          </div>
          </div>
          <div className="sidebar-footer">沈理校园 · Web</div>
        </aside>}
        <main className="workspace" id="mainContent" ref={workspace}>
          <div className={`workspace-grid ${["dashboard","community","polls"].includes(active) && !detail ? "" : "no-rail"}`}>
            <div className="main-pane">
              <section key={pageKey} className="page active">
                <RouteBoundary resetKey={pollsList ? location.search : undefined}><Suspense fallback={<PageLoading />}><Routes>
                  <Route path="/" element={<Dashboard />} />
                  <Route path="/community" element={<Community />} />
                  <Route path="/market" element={<Community market />} />
                  <Route path="/compose" element={<PostEditorPage />} />
                  <Route path="/post/:id/edit" element={<PostEditorPage />} />
                  <Route path="/messages" element={<Messages />} />
                  <Route path="/post/:id" element={<PostDetail />} />
                  <Route path="/polls/:id" element={<PostDetail poll />} />
                  <Route path="/schedule" element={<Schedule />} />
                  <Route path="/grades" element={<Grades />} />
                  <Route path="/exams" element={<Exams />} />
                  <Route path="/competition" element={<Competition/>}/>
                  <Route path="/canteen" element={<CanteenPage/>}/>
                  <Route path="/campus" element={<Campus/>}/>
                  <Route path="/ratings" element={<RatingsList />} />
                  {(
                    [
                      "campus",
                      "canteen",
                      "competition",
                      "ratings",
                    ] as CatalogKind[]
                  ).map((kind) => (
                    <Route
                      key={kind}
                      path={`/${kind}/:id`}
                      element={<CatalogDetail kind={kind} />}
                    />
                  ))}
                  <Route path="/polls" element={<Polls />} />
                  <Route path="/feedback" element={<Feedback />} />
                  <Route path="/feedback/:id" element={<TicketDetail />} />
                  <Route path="/notifications" element={<Notifications />} />
                  <Route
                    path="/admin/feedback/:id"
                    element={<TicketDetail admin />}
                  />
                  <Route path="/ai" element={<Navigate to="/campus" replace />} />
                  <Route path="/toolbox" element={<Toolbox />} />
                  <Route path="/profile" element={<Profile />} />
                  <Route path="/user/:id" element={<PublicProfile />} />
                  <Route path="/agreements" element={<AgreementsPage />} />
                  <Route path="/connected-apps" element={<ConnectedApps />} />
                  <Route path="/connected-apps/actions/:id" element={<ConnectedAction />} />
                  <Route path="/admin" element={<Admin />} />
                  <Route path="/themes" element={<MobileThemesPage dark={dark} />} />
                  <Route path="/themes/library" element={<MobileThemesPage key={auth.user?.id ?? "guest"} dark={dark} library />} />
                  <Route path="/theme/:id" element={<ThemeLandingPage />} />
                  <Route path="/themes/library/:id" element={<ThemeLandingPage library />} />
                  <Route path="/app-scan" element={<AppScanLanding />} />
                  <Route path="*" element={<NotFound />} />
                </Routes></Suspense></RouteBoundary>
              </section>
            </div>
            {["dashboard", "community", "polls"].includes(active) && !detail && <CampusRail />}
          </div>
        </main>
      </div>
      {mobile && !composing && <MobileNavigation />}
    </div>
  );
}
createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <QueryClientProvider client={queryClient}>
      <UIProvider>
        <AuthProvider>
          <AcademicProvider>
            <BrowserRouter basename="/web/">
              <LoadingBar />
              <Shell />
              <DialogOutlet />
            </BrowserRouter>
          </AcademicProvider>
        </AuthProvider>
      </UIProvider>
    </QueryClientProvider>
  </StrictMode>,
);
