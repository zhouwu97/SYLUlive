import { Link, NavLink, useLocation, useNavigate, useSearchParams } from "react-router-dom";
import { useAuth } from "./auth";
import {usePostEditor} from './post-editor-page';
import { Icon, Tabs } from "./ui";

const destinations = [
  ["/", "首页", "home"],
  ["/market", "集市", "market"],
  ["/schedule", "课表", "schedule"],
  ["/campus", "校园", "campus"],
  ["/profile", "我", "profile"],
];

function MobileNavIcon({ name }: { name: string }) {
  const paths: Record<string, string> = {
    home: "M12 2 1 11h3v10h6v-6h4v6h6V11h3L12 2Z",
    market: "M4 2h16l3 6a4 4 0 0 1-7 2 4 4 0 0 1-8 0 4 4 0 0 1-7-2l3-6Zm0 10v10h16V12a6 6 0 0 1-4-1 6 6 0 0 1-8 0 6 6 0 0 1-4 1ZM6 4 5 8h2l1-4H6Zm5 0v4h2V4h-2Zm5 0 1 4h2l-1-4h-2Z",
    schedule: "M4 4h16a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2Zm0 2v12h2.5V6H4Zm4.5 0v12H11V6H8.5Zm4.5 0v12h2.5V6H13Zm4.5 0v12H20V6h-2.5Z",
    campus: "M5 13.2v4L12 21l7-3.8v-4L12 17l-7-3.8ZM12 3 1 9l11 6 9-4.9V17h2V9L12 3Z",
    profile: "M12 2a5 5 0 1 1 0 10 5 5 0 0 1 0-10Zm0 12c5 0 9 3 9 6v2H3v-2c0-3 4-6 9-6Z",
  };
  return <svg width="24" height="24" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d={paths[name]} fillRule="evenodd" /></svg>;
}

export function MobileHeader({ menu, onMenu }: { menu: boolean; onMenu: () => void }) {
  const location = useLocation(), navigate = useNavigate();
  const auth = useAuth();
  const [params, setParams] = useSearchParams();
  const home = location.pathname === "/";
  if (location.pathname.startsWith("/post/") || /^\/polls\/\d+/.test(location.pathname) || !home && destinations.some(([path]) => path === location.pathname)) return null;
  const titles: Record<string, string> = { community: "校园社区", messages: "消息", grades: "教务中心", exams: "考试与试卷库", campus: "校园资讯", canteen: "食堂", competition: "竞赛中心", ratings: "校园榜单", polls: "校园投票", toolbox: "工具箱", feedback: "我的工单", notifications: "通知", "connected-apps": "已授权助手", admin: "管理中心", themes: "主题商城", theme: "主题详情" };
  if (location.pathname.startsWith("/themes/library")) titles.themes = "主题仓库";
  titles["connected-apps"] = location.pathname.includes("/actions/") ? "确认助手草稿" : "QQ 助手与社区机器人";
  return <header className={`mobile-header ${home ? "mobile-home-header" : ""}`}>
    <button className="mobile-icon-button" aria-label={home ? "打开导航" : "返回上一页"} aria-expanded={home ? menu : undefined} onClick={home ? onMenu : () => window.history.state?.idx ? navigate(-1) : navigate("/")}><Icon name={home ? "menu" : "arrow"} /></button>
    {home ? <Tabs tabs={[["time", "最新"], ["all", "综合"], ["featured", "精华"], ["following", "关注"]]} value={params.get("sort") || "all"} onChange={sort => {
      if (sort === "following" && !auth.requireUser()) return;
      setParams({ sort });
    }} /> : <b className="mobile-header-title">{titles[location.pathname.split("/")[1]] || "沈理校园"}</b>}
    {home ? <span className="mobile-capsule"><Link className="mobile-icon-button" to="/community" aria-label="搜索帖子"><Icon name="search" size={21} /></Link><Link className="mobile-icon-button" to="/notifications" aria-label="通知"><Icon name="bell" size={21} /></Link></span>
      : !auth.user ? <button className="mobile-icon-button" onClick={auth.login}>登录</button> : <span className="mobile-icon-button" aria-hidden="true" />}
  </header>;
}

export function MobileNavigation() {
  const location = useLocation(), openPostEditor = usePostEditor();
  if (!destinations.some(([path]) => path === location.pathname)) return null;
  const market = location.pathname === "/market";
  return <>
    {["/", "/market"].includes(location.pathname) && <button className="mobile-publish" aria-label={market ? "发布闲置" : "发布校园内容"} onClick={() => openPostEditor({market})}><Icon name="plus" size={26} /></button>}
    <nav className="mobile-bottom-nav" aria-label="底部导航">
      {destinations.map(([path, label, icon]) => <NavLink key={path} to={path} end><MobileNavIcon name={icon} /><span>{label}</span></NavLink>)}
    </nav>
  </>;
}
