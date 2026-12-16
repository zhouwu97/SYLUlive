import type {CSSProperties} from 'react';
import {Link,useNavigate,useSearchParams} from 'react-router-dom';
import {query,rows,useApi,type Entity} from '../api';
import {useAuth} from '../auth';
import {useMobile} from '../mobile';
import {ServerAvatar} from '../server-avatar';
import {displayName,userHref} from '../user-level';
import {Empty,Head,Icon,Pagination,QueryState,Tabs,useUI} from '../ui';
import {CanteenContributions,CanteenFavorites,DishDetail} from './canteen';
import {formatScore} from './canteen-data';
import {CanteenList} from './canteen-list';
import {ListImage} from '../media';
import './canteen-home.css';

const DIMENSIONS=[['taste','口味'],['value','性价比'],['queue','排队'],['hygiene','卫生'],['service','服务']] as const;
const shortTime=(value:unknown)=>typeof value==='string'&&Number.isFinite(Date.parse(value))?new Date(value).toLocaleString('zh-CN',{month:'numeric',day:'numeric',hour:'2-digit',minute:'2-digit',hour12:false}):'';
const place=(item:Entity)=>[item.location_area,item.location_floor].filter(Boolean).join(' · ');
const offlineTag=(item:Entity)=>item.is_offline?<span className="tag">已下架</span>:null;

function Stars({value}:{value:unknown}){
  const n=Math.max(0,Math.min(5,Number(value)||0));
  return <span className="food-stars" style={{'--fill':`${n/5*100}%`} as CSSProperties} aria-hidden="true"/>;
}

export function CanteenPage(){
  const [params,setParams]=useSearchParams(),auth=useAuth(),ui=useUI(),mobile=useMobile();
  const tab=params.get('tab')||'home',page=Number(params.get('page'))||1;
  const path=tab==='home'?'/api/canteens/home':tab==='ranking'?query('/api/canteens/rankings',{sort:params.get('sort')||'composite'}):(tab==='stores'||tab==='nostalgia')?query('/api/canteens',{q:params.get('q'),status:tab==='nostalgia'?'offline':'active',page,limit:20}):null;
  const q=useApi(path);
  const listed=rows(q.data,'canteens');
  const items=listed.filter(c=>tab==='nostalgia'?(c.is_offline===true||c.operating_status==='offline'):!(c.is_offline===true||c.operating_status==='offline'));
  function change(key:string,value:string){const next=new URLSearchParams(params);next.set(key,value);if(key!=='page')next.delete('page');setParams(next)}
  return <div className={mobile?undefined:'food-page'}>{mobile?<><Head title="食堂与菜品"/>{tab!=='stores'&&<button type="button" className="mobile-publish food-m-write" onClick={()=>change('tab','stores')}><Icon name="edit" size={18}/>写点评</button>}</>:<Head title="食堂与菜品" description="食堂评分、菜品、排行与贡献"><button className="btn" onClick={()=>auth.requireUser()&&ui.open('我的点评',<MyReviews/>)}>我的点评</button><button className="btn primary" onClick={()=>change('tab','stores')}>＋ 写点评</button></Head>}
    <Tabs tabs={[["home","食堂主页"],["stores","店铺菜品"],["ranking","食堂排行"],["nostalgia","怀旧食堂"],["mine","我的贡献"]]} value={tab} onChange={v=>change('tab',v)}/>
    {tab==='mine'?(auth.user?<>{mobile&&<section className="food-m-section"><h2>我的点评</h2><MyReviews/></section>}<CanteenContributions/></>:<Empty icon="lock" title="登录后查看自己的贡献"><button className="btn" onClick={auth.login}>登录</button></Empty>):<>
      {tab==='nostalgia'&&<p className="notice">那些年吃过的味道。已下架食堂不参与排名，历史评价与图片只读保留，仅超级管理员可维护食堂资料。</p>}
      {(tab==='stores'||tab==='nostalgia')&&<form className="filter-row" onSubmit={e=>{e.preventDefault();change('q',String(new FormData(e.currentTarget).get('q')||''))}}><input name="q" aria-label="搜索食堂" defaultValue={params.get('q')||''} placeholder={tab==='nostalgia'?'搜索怀旧食堂':'搜索食堂或店铺'}/><button className="btn">搜索</button></form>}
      {tab==='ranking'&&<div className="filter-row"><label>排行方式 <select value={params.get('sort')||'composite'} onChange={e=>change('sort',e.target.value)}><option value="composite">综合排行</option><option value="rating">低分优先</option><option value="review_count">点评数量</option></select></label><span className="muted">仅营业中的商家参与排名；没人评价的店不占名次</span></div>}
      <QueryState query={q}>{tab==='home'?(mobile?<MobileHome data={q.data} change={change}/>:<DesktopHome data={q.data} change={change}/>)
      :<><CanteenList items={items} ranking={tab==='ranking'} archived={tab==='nostalgia'} sort={params.get('sort')||'composite'}/>
        {!items.length&&<Empty title={tab==='nostalgia'?'暂无符合条件的怀旧食堂':undefined}/>}{(tab==='stores'||tab==='nostalgia')&&(items.length>0||page>1)&&<Pagination page={page} hasMore={items.length>0&&(q.data?.has_more??items.length===20)} onChange={n=>change('page',String(n))}/>}</>}
      </QueryState></>}
  </div>;
}

type HomeProps={data:Entity|undefined;change:(key:string,value:string)=>void};

/** 手机端对照 App：推荐卡带实拍和关键评分，热门菜带排名与缩略图。 */
function MobileHome({data,change}:HomeProps){
  const ui=useUI();
  const hero=data?.hero as Entity|undefined,dims=hero?.dimension_scores as Record<string,number>|undefined;
  const hot=rows(data,'hot_dishes'),feed=rows(data,'feed'),reviews=rows(data,'recent_reviews');
  const icon=(size:number)=><span className="food-media-empty"><Icon name="canteen" size={size}/></span>;
  return <div className="food-m">
    <CanteenFavorites render={items=><section className="food-m-section"><h2>我常去</h2><div className="food-m-card">{items.map(c=><Link className="food-m-row" key={`fav:${c.id}`} to={`/canteen/${c.id}`}><span className="food-m-thumb image-slot"><ListImage src={c.image} fallback={icon(18)}/></span><span className="food-m-copy"><b>{c.name} {offlineTag(c)}</b><small>{place(c)}</small></span><span className="food-chip">{c.rating_count?<><i aria-hidden="true">★</i>{formatScore(c.average_star)}</>:'暂无评分'}</span></Link>)}</div></section>}/>
    {hero?<Link className="food-m-hero" to={`/canteen/${hero.canteen_id}`}>
      <span className="food-m-hero-media image-slot"><ListImage src={hero.image} variant="medium" fallback={icon(36)}/><span className="food-card-kind">综合推荐</span></span>
      <span className="food-m-hero-body">
        <b className="food-m-hero-name">{hero.canteen_name}</b>
        {place(hero)&&<small>{place(hero)}</small>}
        <span className="food-m-score"><b>{formatScore(hero.average_star)}</b><Stars value={hero.average_star}/><small>{hero.rating_count||0} 人评分</small></span>
        {dims&&<span className="food-m-dims">{DIMENSIONS.slice(0,3).filter(([key])=>dims[key]!=null).map(([key,label])=><span key={key}>{label}<b>{formatScore(dims[key])}</b></span>)}</span>}
      </span>
    </Link>:<Empty title="暂无足够的评价数据"/>}
    <section className="food-m-section"><h2>今日热门</h2>{hot.length?<ol className="food-m-card">{hot.map((d,i)=><li key={`hot:${d.id??''}:${d.canteen_id??''}:${d.name??''}:${i}`}>
      <button type="button" className="food-m-row" onClick={()=>ui.open(d.name,<DishDetail canteenId={String(d.canteen_id)} id={d.id}/>)}>
        <span className={`food-rank${i<3?` top-${i+1}`:''}`}>{i+1}</span>
        <span className="food-m-thumb image-slot"><ListImage src={d.cover_image} fallback={icon(18)}/></span>
        <span className="food-m-copy"><b>{d.name}</b>{d.canteen_name&&d.canteen_name!==d.name&&<small>{d.canteen_name}</small>}</span>
        <span className="food-chip">{Number(d.average_score)>0?<><i aria-hidden="true">★</i>{formatScore(d.average_score)}</>:`${d.photo_count||0} 张实拍`}</span>
      </button></li>)}</ol>:<p className="food-muted">今天还没有热门菜品</p>}</section>
    <section className="food-m-section"><div className="section-head"><h2>今天吃什么</h2><button className="link-btn" onClick={()=>change('tab','stores')}>查看全部店铺</button></div>
      <div className="food-m-card">{feed.map((f,i)=><Link className="food-m-row" key={`feed:${f.id??''}:${f.canteen_id??''}:${f.dish_name??''}:${i}`} to={`/canteen/${f.canteen_id}`}>
        <span className="food-m-thumb large image-slot"><ListImage src={f.image||(Array.isArray(f.images)?f.images[0]:undefined)} fallback={icon(22)}/></span>
        <span className="food-m-copy"><b>{f.dish_name||f.canteen_name}</b><small>{f.reason||f.title}</small></span></Link>)}</div></section>
    <section className="food-m-section"><div className="section-head"><h2>最新点评</h2>{Number(data?.recent_effective_review_count)>0&&<small className="muted">近 7 天新增 {data!.recent_effective_review_count} 条</small>}</div>
      <div className="food-m-card">{reviews.map((r,i)=><Link className="food-m-review" key={`review:${r.id??''}:${r.canteen_id??''}:${r.created_at??''}:${i}`} to={`/canteen/${r.canteen_id}`}>
        <span className="food-m-review-head"><b>{r.user_name||'同学'}</b><small>{r.canteen_name}</small><span className="food-chip"><i aria-hidden="true">★</i>{formatScore(r.overall_score)}</span></span>
        {r.comment&&<span className="food-m-review-text">{r.comment}</span>}</Link>)}</div></section>
  </div>;
}

/** 桌面食堂主页：推荐店铺大卡 + 今日热门榜，下方实拍卡片流与点评卡片。 */
function DesktopHome({data,change}:HomeProps){
  const ui=useUI(),auth=useAuth(),navigate=useNavigate();
  const hero=data?.hero as Entity|undefined;
  const hot=rows(data,'hot_dishes'),feed=rows(data,'feed'),reviews=rows(data,'recent_reviews');
  const total=Number(data?.ranking_entry?.total)||0;
  // 首页“第 1 / N”只数有人评价的店；旧服务端没有 rated_total 时退回 total。
  const ratedTotal=Number(data?.ranking_entry?.rated_total??total)||0;
  const dims=hero?.dimension_scores as Record<string,number>|undefined;
  // 推荐理由与评分行重复时（「真实评分 4.7 · 9 人评价」）不再单列
  const reason=typeof hero?.reason==='string'&&!hero.reason.startsWith('真实评分')?hero.reason:'';
  return <div className="food-home">
    <CanteenFavorites render={items=><section className="section food-section"><div className="section-head"><h2>我常去</h2><small className="food-muted">你收藏的商家</small></div><CanteenList items={items} showHeading={false}/></section>}/>
    <div className="food-top">
      <section className="panel food-hero" aria-label="综合推荐">
        {hero?<>
          <Link className="food-hero-media image-slot" to={`/canteen/${hero.canteen_id}`} tabIndex={-1} aria-hidden="true">
            <ListImage src={hero.image} variant="medium" fallback={<span className="food-media-empty"><Icon name="canteen" size={40}/></span>}/>
          </Link>
          <div className="food-hero-body">
            <span className="food-badge"><Icon name="trending" size={14}/>综合推荐{ratedTotal>0?` · 已评 ${ratedTotal} 家第 1`:''}</span>
            <h2>{hero.canteen_name}</h2>
            {place(hero)&&<p className="food-place"><Icon name="campus" size={15}/>{place(hero)}</p>}
            <div className="food-hero-score">
              <b>{formatScore(hero.average_star)}</b>
              <div><Stars value={hero.average_star}/><small>{hero.rating_count||0} 人评分{hero.visit_review_count?` · ${hero.visit_review_count} 条就餐点评`:''}</small></div>
            </div>
            {reason&&<p className="food-reason">{reason}</p>}
            {dims&&<dl className="food-dims">{DIMENSIONS.filter(([key])=>dims[key]!=null).map(([key,label])=><div key={key}>
              <dt>{label}</dt><dd><span style={{'--v':`${Math.min(5,Number(dims[key])||0)/5*100}%`} as CSSProperties}/></dd><b>{formatScore(dims[key])}</b>
            </div>)}</dl>}
            <div className="food-hero-actions">
              <Link className="btn primary" to={`/canteen/${hero.canteen_id}`}>查看店铺与点评</Link>
              {total>0&&<button className="btn" onClick={()=>change('tab','ranking')}>食堂排行（共 {total} 家营业）</button>}
            </div>
          </div>
        </>:<Empty title="暂无足够的评价数据"/>}
      </section>
      <section className="panel food-hot" aria-labelledby="food-hot-title">
        <div className="food-card-head"><h3 id="food-hot-title">今日热门</h3><small>来自同学的实拍与评价</small></div>
        {hot.length?<ol>{hot.map((d,i)=><li key={`hot:${d.id??''}:${d.canteen_id??''}:${d.name??''}:${i}`}>
          <button type="button" className="food-hot-item" onClick={()=>ui.open(d.name,<DishDetail canteenId={String(d.canteen_id)} id={d.id}/>)}>
            <span className={`food-rank${i<3?` top-${i+1}`:''}`}>{i+1}</span>
            <span className="food-thumb image-slot"><ListImage src={d.cover_image} fallback={<Icon name="canteen" size={20}/>}/></span>
            <span className="food-hot-copy"><b>{d.name}</b>{d.canteen_name&&d.canteen_name!==d.name&&<small>{d.canteen_name}</small>}</span>
            <span className="food-chip">{Number(d.average_score)>0?<><i aria-hidden="true">★</i>{formatScore(d.average_score)}</>:`${d.photo_count||0} 张实拍`}</span>
          </button>
        </li>)}</ol>:<p className="food-muted">今天还没有热门菜品</p>}
      </section>
    </div>

    <section className="section food-section">
      <div className="section-head"><h2>今天吃什么</h2><button className="link-btn" onClick={()=>change('tab','stores')}>查看全部店铺<Icon name="chevron" size={14}/></button></div>
      {feed.length?<div className="food-feed">{feed.map((f,i)=>{
        const image=f.image||(Array.isArray(f.images)?f.images[0]:undefined);
        const tags=Array.isArray(f.tags)?f.tags.filter((tag:unknown):tag is string=>typeof tag==='string').slice(0,3):[];
        return <Link className="food-card" key={`feed:${f.id??''}:${f.canteen_id??''}:${f.dish_name??''}:${i}`} to={`/canteen/${f.canteen_id}`}>
          <span className="food-card-media image-slot"><ListImage src={image} fallback={<span className="food-media-empty"><Icon name="canteen" size={32}/></span>}/>{f.title&&<span className="food-card-kind">{f.title}</span>}</span>
          <span className="food-card-body">
            <b>{f.dish_name||f.canteen_name}</b>
            {f.dish_name&&f.canteen_name?<small>{f.canteen_name}</small>:place(f)&&<small>{place(f)}</small>}
            {f.type==='recommended_store'&&Number(f.average_star)>0?<span className="food-card-score"><Stars value={f.average_star}/>{formatScore(f.average_star)}<small>· {f.rating_count||0} 人</small></span>:f.reason&&<span className="food-card-reason">{f.reason}</span>}
            {tags.length>0&&<span className="food-tags">{tags.map((tag:string)=><span key={tag}>{tag}</span>)}</span>}
          </span>
        </Link>;
      })}</div>:<Empty title="暂时没有推荐"/>}
    </section>

    <section className="section food-section">
      <div className="section-head"><h2>最新点评</h2>{Number(data?.recent_effective_review_count)>0&&<small className="food-muted">近 7 天新增 {data!.recent_effective_review_count} 条</small>}</div>
      {reviews.length?<div className="food-reviews">{reviews.map((r,i)=>{
        const reviewer=displayName(r.user_name,'同学'),href=r.is_anonymous?null:userHref(r.user_id,auth.user?.id);
        return <Link className="food-review" key={`review:${r.review_id??r.id??''}:${r.canteen_id??''}:${r.created_at??''}:${i}`} to={`/canteen/${r.canteen_id}`}>
        <span className="food-review-head">
          <span className="food-review-avatar" onClick={href?e=>{e.preventDefault();e.stopPropagation();navigate(href);}:undefined}><ServerAvatar src={r.user_avatar} name={reviewer}/></span>
          <span className="food-review-who"><b onClick={href?e=>{e.preventDefault();e.stopPropagation();navigate(href);}:undefined}>{reviewer}</b><small>{shortTime(r.updated_at&&Date.parse(r.updated_at)-Date.parse(r.created_at)>1000?r.updated_at:r.created_at)}</small></span>
          <span className="food-review-score"><i aria-hidden="true">★</i>{formatScore(r.overall_score)}</span>
        </span>
        <span className="food-review-store"><Icon name="canteen" size={14}/>{r.canteen_name}</span>
        <span className="food-review-text">{r.comment}</span>
      </Link>;})}</div>:<Empty title="暂无点评"/>}
    </section>
  </div>;
}

function MyReviews(){const q=useApi('/api/user/canteen-reviews');return <QueryState query={q}>{rows(q.data).map(r=><Link className="list-row" key={`${r.source}:${r.id}`} to={`/canteen/${r.canteen_id}`}><div><b>{r.canteen_name||'食堂评价'}</b><p>{r.comment}</p></div><span>{formatScore(r.overall_score)} 分</span></Link>)}{!rows(q.data).length&&<Empty title="暂无点评"/>}</QueryState>}
