import {Link,useSearchParams} from 'react-router-dom';
import {query,rows,useApi} from './api';
import {SchoolCalendar} from './school-calendar';
import {Empty,Head,Icon,Pagination,QueryState,useUI} from './ui';
import {CampusMap} from './campus-map';
import { mergeCourses, teachingWeek } from '@sylulive/academic-contracts';
import { mobileTermLabel, useMobile } from './mobile';
import { useAcademic } from './academic';
import { WeekCalendar } from './campus-chrome';

export function Campus(){
  const mobile = useMobile();
  const [params] = useSearchParams();
  return mobile && params.get('view') !== 'articles' ? <MobileCampus /> : <DesktopCampus />;
}
function DesktopCampus(){
  const [params,setParams]=useSearchParams(),ui=useUI(),mobile=useMobile();
  const page=Number(params.get('page'))||1;
  const q=useApi(query('/api/campus/articles',{page,page_size:20,q:params.get('q')}));
  const map=`${import.meta.env.BASE_URL}assets/campus-map.png`;
  function search(value:string){const next=new URLSearchParams(params);next.delete('page');if(value.trim())next.set('q',value.trim());else next.delete('q');setParams(next)}
  const openMap=()=>ui.open('校园地图',<CampusMap/>);
  // 手机「查看全部资讯」保留四项校园服务；桌面另提供竞赛、评价和工具箱。
  const services:[string,string,(()=>void)|string][]=[['file','校园公告',()=>search('')],['schedule','校历',()=>ui.open('学校校历',<SchoolCalendar/>)],['campus','校园地图',openMap],['canteen','食堂','/canteen'],...(mobile?[]:[['competition','竞赛中心','/competition'],['ratings','教师评价','/ratings'],['toolbox','工具箱','/toolbox']] as [string,string,string][])];
  const mapCard=<section className="panel panel-pad campus-map-card"><div className="section-head"><h2>校园地图</h2><button className="link-btn" onClick={openMap}>放大查看</button></div><button className="campus-map-preview" aria-label="打开校园地图" onClick={openMap}><img src={map} alt="沈阳理工大学校园地图"/></button></section>;
  return <div className={mobile?undefined:'campus-page'}><Head title={mobile?'校园服务':'校园'} description={mobile?'公告、校历、地图与公共信息':'学校公告、校历、地图和常用校园服务'}/>
    <nav className={`quick-grid ${mobile?'':'campus-services'}`} aria-label="校园服务入口">
      {services.map(([icon,label,action])=>typeof action==='function'?<button className="quick" key={label} onClick={action}><i><Icon name={icon}/></i><span>{label}</span></button>:<Link className="quick" to={action} key={label}><i><Icon name={icon}/></i><span>{label}</span></Link>)}
    </nav>
    <form className="filter-row section campus-search" onSubmit={e=>{e.preventDefault();search(String(new FormData(e.currentTarget).get('q')||''))}}><Icon name="search" size={18}/><input key={params.get('q')||''} id="campus-search" name="q" aria-label="搜索校园信息" defaultValue={params.get('q')||''} placeholder="搜索学校公告和公开服务信息"/><button className="btn">搜索</button></form>
    {params.get('q')&&<p className="source-line">在已同步的学校公开文章中搜索“{params.get('q')}”，联系方式和办理要求以原文为准。</p>}
    <div className={`section ${mobile?'two-col':'campus-columns'}`}><section className="panel campus-notices"><div className="rail-title"><b><span className="rail-heading-icon"><Icon name="file" size={16}/></span>校园公告</b><span className="muted">学校公开来源</span></div><div className="rail-body"><QueryState query={q}>{rows(q.data).map(a=><Link className="notice-line" key={a.id} to={`/campus/${a.id}`}><div className="notice-line-main"><b>{a.title}</b><p>{a.author_department&&<span className="notice-dept">{a.author_department}</span>}{a.publish_date&&<time dateTime={String(a.publish_date).slice(0,10)}>{a.publish_date}</time>}</p></div><Icon name="chevron" size={15}/></Link>)}{!rows(q.data).length&&<Empty title="没有找到相关公开信息"/>}{(page>1||Boolean(q.data?.has_more))&&<Pagination page={page} hasMore={q.data?.has_more||false} onChange={page=>{const next=new URLSearchParams(params);next.set('page',String(page));setParams(next)}}/>}</QueryState></div></section>
    {mobile?mapCard:<aside className="campus-aside" aria-label="地图与日历">{mapCard}<WeekCalendar/></aside>}</div>
  </div>;
}
function MobileCampus() {
  const ui = useUI(), store = useAcademic();
  const q = useApi('/api/campus/articles?page=1&page_size=20');
  const articles = rows(q.data);
  const date = new Date();
  const openMap = () => ui.open('校园地图', <CampusMap />);
  const openCalendar = () => ui.open('学校校历', <SchoolCalendar />);
  const week = store.data.termStart ? teachingWeek(store.data.termStart) : null;
  const today = mergeCourses(store.data.courses, store.data.overrides)
    .filter(course => course.day === (date.getDay() || 7) && (!week || course.weeks.includes(week)))
    .sort((a, b) => a.periods[0] - b.periods[0]);
  return <div className="mobile-campus">
    <header className="mobile-page-heading"><div><p>{week ? <b>第 {week} 周</b> : mobileTermLabel(store.data.term)} · {date.toLocaleDateString('zh-CN', { month: 'long', day: 'numeric', weekday: 'short' })}</p><h1>校园</h1></div><button className="mobile-icon-button" aria-label="校历" onClick={openCalendar}><Icon name="schedule" size={21} /></button></header>
    {today.length > 0 && <>
      <div className="mobile-section-title"><h2>今天的课</h2><Link to="/schedule">课表</Link></div>
      <div className="mobile-group">{today.map(course => <Link className="mobile-news-row" key={course.id} to="/schedule"><span><b>{course.name}</b><small>第 {course.periods[0]}–{course.periods.at(-1)} 节{course.room ? ` · ${course.room}` : ''}</small></span><Icon name="chevron" size={17} /></Link>)}</div>
    </>}
    <div className="mobile-section-title"><h2>服务</h2></div>
    <nav className="mobile-campus-services" aria-label="校园服务">
      <Link to="/grades"><Icon name="grades" size={25} /><b>教务中心</b></Link>
      <Link to="/canteen"><Icon name="canteen" size={25} /><b>食堂</b></Link>
      <Link to="/ratings"><Icon name="ratings" size={25} /><b>校园榜单</b></Link>
      <Link to="/polls"><Icon name="polls" size={25} /><b>投票</b></Link>
      <button onClick={openMap}><Icon name="campus" size={25} /><b>校园地图</b></button>
      <button onClick={openCalendar}><Icon name="schedule" size={25} /><b>校历</b></button>
      <Link to="/competition"><Icon name="competition" size={25} /><b>竞赛</b></Link>
      <Link to="/toolbox"><Icon name="toolbox" size={25} /><b>工具箱</b></Link>
    </nav>
    <div className="mobile-section-title"><h2>资讯</h2><Link to="/campus?view=articles">全部</Link></div>
    <QueryState query={q}>
      {articles.length ? <div className="mobile-group">{articles.map(article => <Link className="mobile-news-row" key={article.id} to={`/campus/${article.id}`}><span><b>{article.title}</b><small>{[article.category || '教务通知', article.publish_date?.slice(5, 10).replace('-', ' 月 ') + ' 日'].join(' · ')}</small></span><Icon name="chevron" size={17} /></Link>)}</div>
        : <Empty title="暂时没有校园资讯" description="校园服务入口仍可使用。" />}
    </QueryState>
  </div>;
}
