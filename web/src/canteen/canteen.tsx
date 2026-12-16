import {useEffect,useRef,useState,type CSSProperties,type ReactNode} from 'react';
import {Link} from 'react-router-dom';
import {useQueryClient} from '@tanstack/react-query';
import {DISH_DIMENSIONS,MAX_REVIEW_DISHES,formatScore,preservedReviewData,readReviewDishes,reviewTime,stringList} from './canteen-data';
import {asset,captureAuthSession,entity,errorText,request,rows,useApi,write,type Entity} from '../api';
import {useAuth} from '../auth';
import {Empty,Form,Icon,QueryState,useUI,type Field} from '../ui';
import {ServerAvatar} from '../server-avatar';
import {displayName,userHref} from '../user-level';
import {MediaGallery,MediaShowcase} from '../media';
import './canteen-detail.css';
import './dish-detail.css';

/** 1–5 分统一用下拉选择，避免数字框误输入；文案与 App 的分值按钮一致。 */
const SCORE_OPTIONS:[string,string][]=[['5','5 · 很满意'],['4','4 · 满意'],['3','3 · 一般'],['2','2 · 较差'],['1','1 · 很差']];
const DISH_SCORE_OPTIONS:[string,string][]=[['','不打分'],...SCORE_OPTIONS];
const VISIT_DIMENSIONS={taste_score:'口味',value_score:'性价比',queue_score:'排队体验',hygiene_score:'卫生',service_score:'服务'};
export const OFFLINE_READONLY_TEXT='该商家已下架，评价和图片仅供查看；食堂资料仅超级管理员可维护。';

/** 怀旧资料沿用管理接口；角色撤销或在途状态变化由服务端再次校验。 */
export function CanteenArchiveManagement({id,item,onSaved}:{id:string;item:Entity;onSaved:()=>void}){
  const auth=useAuth(),ui=useUI(),qc=useQueryClient();
  if(auth.user?.role!=='super_admin')return null;
  return <button className="btn" onClick={()=>{const isCurrent=captureAuthSession();ui.open('维护怀旧食堂',<>
    <p className="muted">修改名称和位置会保留原有评价与图片。</p>
    <Form fields={[
      {name:'name',label:'食堂名称',value:item.name,required:true},
      {name:'location_area',label:'食堂区域',value:item.location_area||'',options:[['','未设置'],['一食堂','一食堂'],['二食堂','二食堂']]},
      {name:'location_floor',label:'楼层',value:item.location_floor||'',options:[['','未设置'],['一楼','一楼'],['二楼','二楼']]},
    ]} onSubmit={async data=>{
      if(!isCurrent())throw new Error('账号已切换，请关闭表单并重新确认操作');
      await write(`/api/canteens/${id}`,data,'PATCH');
      await qc.invalidateQueries({predicate:q=>q.queryKey[0]==='api'&&String(q.queryKey[1]).startsWith('/api/canteens')});
      onSaved();ui.close();ui.notify('怀旧食堂资料已保存');
    }}/>
  </>)}}>维护怀旧食堂</button>;
}

function DishRows(){
  return <fieldset className="canteen-dish-rows">
    <legend>本次吃的菜品（可选，最多 {MAX_REVIEW_DISHES} 道，可分别打分）</legend>
    {Array.from({length:MAX_REVIEW_DISHES},(_,i)=>i+1).map(n=><div className="canteen-dish-row" key={n}>
      <label className="field">菜品 {n}<input name={`dish_name_${n}`} maxLength={40} placeholder={n===1?'例如：麻辣香锅':'可不填'}/></label>
      {DISH_DIMENSIONS.map(([key,label])=><label className="field" key={key}>{label}
        <select name={`dish_${key}_${n}`} defaultValue="">{DISH_SCORE_OPTIONS.map(([v,l])=><option key={v} value={v}>{l}</option>)}</select>
      </label>)}
    </div>)}
    <p className="muted">实拍会关联到第一道菜；不填菜品时作为就餐实拍展示。</p>
  </fieldset>;
}

export function CanteenReviewForm({id,item,onSaved}:{id:string;item?:Entity;onSaved?:()=>void}){
  const ui=useUI();
  const fields:Field[]=[
    ...Object.entries(VISIT_DIMENSIONS).map(([name,label])=>({name,label,options:SCORE_OPTIONS,required:true,value:String(item?.[name]||4)})),
    {name:'comment',label:'就餐体验（不超过 500 字）',type:'textarea',value:item?.comment,required:true},
    ...(!item?[{name:'images',label:'上传就餐或菜品实拍',type:'file',multiple:true,accept:'image/*'}]:[]),
  ];
  return <Form fields={fields} onSubmit={async(values,form)=>{
    const images:string[]=[],photoIds:number[]=[];
    const scores=Object.fromEntries(Object.keys(VISIT_DIMENSIONS).map(key=>[key,Number(values[key])]));
    // 先校验菜品，再上传图片，避免填错后白传图片。
    const dishes=item?[]:readReviewDishes(form,[]);
    if(!item)for(const file of form.getAll('images'))if(file instanceof File&&file.size){
      const body=new FormData();body.set('file',file);
      const result=await write('/api/upload',body);
      if(typeof result.url!=='string'||!Number.isInteger(result.file_id))throw new Error('上传未返回有效图片');
      images.push(result.url);photoIds.push(result.file_id);
    }
    if(dishes.length&&photoIds.length)dishes[0].photo_file_ids=photoIds;
    const data:Entity={...scores,comment:values.comment,...(item?preservedReviewData(item):{images,tags:[]}),...(!item&&dishes.length?{dishes}:{})};
    await write(item?`/api/canteens/reviews/${item.id}`:`/api/canteens/${id}/reviews`,data,item?'PATCH':'POST');
    await ui.act(async()=>{},'评价已保存，状态以服务器回读为准');
    onSaved?.();
    ui.close();
  }}>{!item&&<><DishRows/><p className="muted">新菜品与实拍随本次评价提交，是否展示以当前服务端规则为准。</p></>}</Form>;
}

function CanteenReviewEditor({id,reviewId,onSaved}:{id:string;reviewId:number;onSaved:()=>void}){
  const q=useApi(`/api/canteens/reviews/${reviewId}/edit-context`);
  return <QueryState query={q}>{q.data&&<CanteenReviewForm id={id} item={entity(q.data,'review')} onSaved={onSaved}/>}</QueryState>;
}

function ReviewScores({review}:{review:Entity}){
  const parts=Object.entries(VISIT_DIMENSIONS).filter(([key])=>Number(review[key])>0).map(([key,label])=>`${label} ${review[key]}`);
  return parts.length?<div className="canteen-review-dims">{parts.map(part=><span key={part}>{part}</span>)}</div>:null;
}

/** 店铺评价：按服务端游标分页；商家下架后只读，不再显示编辑和删除。 */
export function CanteenReviews({id,offline=false}:{id:string;offline?:boolean}){
  const first=useApi(`/api/canteens/${id}/reviews`),ui=useUI(),auth=useAuth(),qc=useQueryClient();
  const [more,setMore]=useState<Entity[]>([]),[cursor,setCursor]=useState<string|undefined>(),[loading,setLoading]=useState(false),[error,setError]=useState('');
  const pending=useRef<AbortController|null>(null);
  useEffect(()=>()=>{pending.current?.abort();pending.current=null;},[]);
  const nextCursor=cursor??(typeof first.data?.next_cursor==='string'?first.data.next_cursor:undefined);
  const items=[...rows(first.data,'reviews'),...more];
  async function refresh(){pending.current?.abort();pending.current=null;setLoading(false);setMore([]);setCursor(undefined);await qc.invalidateQueries({queryKey:['api',`/api/canteens/${id}/reviews`]});}
  async function loadMore(){
    if(!nextCursor||loading)return;
    const controller=new AbortController();pending.current=controller;
    setLoading(true);setError('');
    try{
      const page=await request<Entity>(`/api/canteens/${id}/reviews?cursor=${encodeURIComponent(nextCursor)}`,{signal:controller.signal});
      if(pending.current!==controller||controller.signal.aborted)return;
      setMore(prev=>[...prev,...rows(page,'reviews')]);
      setCursor(typeof page.next_cursor==='string'?page.next_cursor:'');
    }catch(err){if(!controller.signal.aborted)setError(errorText(err))}finally{if(pending.current===controller){pending.current=null;setLoading(false)}}
  }
  return <QueryState query={first}>
    <div className="canteen-review-list">{items.map(r=>{
      const reviewer=displayName(r.user_name||r.user?.nickname,'同学');
      const href=r.is_anonymous?null:userHref(r.user_id||r.user?.id,auth.user?.id);
      return <article className="canteen-review-card" key={r.id||r.review_id}>
      <header className="canteen-review-header">
        {href?<Link className="canteen-review-avatar" to={href} aria-label={`查看 ${reviewer} 的主页`}><ServerAvatar src={r.user_avatar||r.user?.avatar} name={reviewer}/></Link>:<span className="canteen-review-avatar"><ServerAvatar src={r.user_avatar||r.user?.avatar} name={reviewer}/></span>}
        <div className="canteen-review-author">{href?<Link className="author-name-link" to={href}><b>{reviewer}</b></Link>:<b>{reviewer}</b>}<time>{reviewTime(r)}</time></div>
        <span className="canteen-review-score"><i aria-hidden="true">★</i>{formatScore(r.overall_score||r.star)} 分</span>
      </header>
      <ReviewScores review={r}/>
      {r.comment&&<p className="canteen-review-text">{r.comment}</p>}
      {stringList(r.recommended_dishes).length>0&&<p className="canteen-review-dishes"><Icon name="canteen" size={14}/>吃了：{stringList(r.recommended_dishes).join('、')}</p>}
      <MediaGallery items={stringList(r.images).map(url=>({url}))} title={`${reviewer}的就餐实拍`} className="canteen-review-media"/>
      {!offline&&r.user_id===auth.user?.id&&<div className="form-actions">
        <button className="btn" onClick={()=>ui.open('编辑我的评价',<CanteenReviewEditor id={id} reviewId={r.id} onSaved={()=>void refresh()}/>)}>编辑</button>
        <button className="btn" onClick={()=>ui.open('删除评价',<><p>删除后这条评价、菜品打分和实拍都会撤下。</p><button className="btn" onClick={async()=>{if(await ui.act(()=>write(`/api/canteens/reviews/${r.id}`,{},'DELETE'),'评价已删除')){ui.close();await refresh();}}}>确认删除</button></>)}>删除</button>
      </div>}
    </article>;})}
    {!items.length&&<Empty title="还没有就餐评价"/>}
    {error&&<p className="error" role="alert">{error}</p>}
    {nextCursor?<button className="btn canteen-review-more" disabled={loading} aria-busy={loading} onClick={()=>void loadMore()}>{loading?'正在加载…':error?'重试加载更多':'加载更多评价'}</button>:null}
    </div>
  </QueryState>;
}

/** 收藏与分享：未登录点收藏先登录；分享复制 Web 详情链接，复制失败时展示链接。 */
export function CanteenDetailActions({id,name,favorite}:{id:string;name:string;favorite:boolean}){
  const ui=useUI(),auth=useAuth(),qc=useQueryClient();
  const [state,setState]=useState<boolean|undefined>(),[busy,setBusy]=useState(false);
  const on=state??favorite;
  async function toggle(){
    if(!auth.requireUser()||busy)return;
    setBusy(true);
    try{
      await write(`/api/user/canteen-favorites/${id}`,{},on?'DELETE':'PUT');
      setState(!on);
      ui.notify(on?'已取消收藏':'已收藏，可在食堂主页“我常去”找到');
      void qc.invalidateQueries({queryKey:['api','/api/user/canteen-favorites']});
    }catch(err){ui.notify(errorText(err))}finally{setBusy(false)}
  }
  async function share(){
    const url=`${window.location.origin}/web/canteen/${id}`;
    try{await navigator.clipboard.writeText(`「${name}」来沈理校园看同学的真实评价：${url}`);ui.notify('商家链接已复制');}
    catch{ui.open('分享商家',<p className="details-text">{url}</p>);}
  }
  return <>
    <button type="button" className="btn" aria-pressed={on} disabled={busy} onClick={()=>void toggle()}><Icon name="heart" size={16}/>{on?'已收藏':'收藏'}</button>
    <button type="button" className="btn" onClick={()=>void share()}><Icon name="share" size={16}/>分享</button>
  </>;
}

/** 首页“我常去”：只在登录后读取本人收藏，失败不影响主页其他内容。 */
export function CanteenFavorites({render}:{render:(items:Entity[])=>ReactNode}){
  const auth=useAuth();
  const q=useApi(auth.user?'/api/user/canteen-favorites':null);
  const items=rows(q.data);
  return auth.user&&items.length?<>{render(items)}</>:null;
}

const CONTRIBUTION_LABELS:Record<string,string>={canteen:'商家',dish:'菜品',dish_photo:'实拍',dish_review:'菜品评价',pending:'待审核',active:'已展示',approved:'已通过',rejected:'未通过',merged:'已合并',offline:'已下架'};
const CONTRIBUTION_TONES:Record<string,string>={pending:'warn',approved:'is-resolved',active:'is-resolved',rejected:'danger',merged:'brand'};

export function CanteenContributions(){
  const q=useApi('/api/user/canteen-contributions');
  const items=rows(q.data,'items');
  return <QueryState query={q}>
    {items.length>0&&<div className="panel canteen-contributions">{items.map((x,i)=>{
      const typeLabel=CONTRIBUTION_LABELS[x.type]||x.type,statusLabel=CONTRIBUTION_LABELS[x.status]||x.status;
      const summary=`${x.type!=='canteen'&&x.canteen_name?`${x.canteen_name} · `:''}${typeLabel} · ${statusLabel}`;
      const submitted=reviewTime({created_at:x.submitted_at});
      return <article className="canteen-contribution-row" key={`${x.type}:${x.canteen_id??''}:${x.dish_id??''}:${x.photo_id??''}:${i}`}>
        {x.image?<a className="canteen-contribution-thumb" href={asset(x.image)} target="_blank" rel="noreferrer"><img src={asset(x.image)} alt={`${x.dish_name||x.canteen_name}实拍`} loading="lazy"/></a>:<span className="canteen-contribution-icon" aria-hidden="true"><Icon name="canteen" size={18}/></span>}
        <div className="canteen-contribution-main">
          <div className="canteen-contribution-head">
            <b>{x.type==='canteen'?x.canteen_name:x.dish_name}</b>
            <span className={`tag ${CONTRIBUTION_TONES[x.status]||''}`}>{statusLabel}</span>
          </div>
          <p className="canteen-contribution-sub">{summary}</p>
          {x.reject_reason&&<p className="canteen-contribution-reason">{x.reject_reason}</p>}
          {x.merged_into_dish_name&&<p className="canteen-contribution-merged">已合并至：{x.merged_into_dish_name}</p>}
          {submitted&&<time className="canteen-contribution-time">{submitted}</time>}
        </div>
        {x.canteen_id&&<Link className="btn canteen-contribution-open" to={`/canteen/${x.canteen_id}`}>查看食堂</Link>}
      </article>;
    })}</div>}
    {!items.length&&<Empty title="暂无食堂贡献"/>}
  </QueryState>;
}

/** 菜品详情：实拍、三维评分与同学评价（含每条评价的菜品打分）。 */
/** 菜品详情弹窗：对照 App 菜品页——实拍、综合分与三项评分、「大家怎么说」点评列表、去店铺入口。弹窗标题已是菜名，正文不再重复。 */
export function DishDetail({canteenId,id}:{canteenId:string;id:number}){
  const q=useApi(`/api/canteens/${canteenId}/dishes/${id}`),reviews=useApi(`/api/canteens/dishes/${id}/reviews`);
  const ui=useUI(),auth=useAuth();
  const d=entity(q.data,'dish'),scores=(q.data?.scores||{}) as Entity,rated=Number(q.data?.rated_count)||0;
  const photos=rows(q.data,'photos').filter(p=>p.image).map(p=>({id:p.id,url:p.image}));
  const photoTotal=Math.max(Number(q.data?.photo_count)||0,photos.length),mentions=Number(q.data?.mention_count)||0;
  const list=rows(reviews.data,'reviews'),offline=d.canteen_operating_status==='offline';
  const average=Math.max(0,Math.min(5,Number(scores.average)||0));
  return <QueryState query={q}><div className="dish-detail">
    <div className={`dish-detail-top${photos.length?' has-photo':''}`}>
      {photos.length>0&&<div className="dish-detail-photo"><MediaShowcase items={photos} title={`${d.name||'菜品'}实拍`}/></div>}
      <section className="dish-detail-summary" aria-label="菜品评分">
        {d.canteen_name&&<p className="dish-detail-store"><Icon name="canteen" size={15}/>{d.canteen_name}{offline&&<span className="tag">已下架</span>}</p>}
        <p className="dish-detail-meta">{mentions} 人评价中提到 · {photoTotal} 张同学实拍</p>
        {rated>0?<>
          <div className="dish-detail-score">
            <b>{formatScore(scores.average)}</b>
            <span><span className="dish-detail-stars" style={{'--fill':`${average/5*100}%`} as CSSProperties} aria-hidden="true"/><small>{rated} 人打分</small></span>
          </div>
          <dl className="dish-detail-bars">{DISH_DIMENSIONS.map(([key,label])=>{const v=Math.max(0,Math.min(5,Number(scores[key])||0));return <div key={key}>
            <dt>{label}</dt><dd><span style={{'--v':`${v/5*100}%`} as CSSProperties}/></dd><b>{formatScore(scores[key])}</b>
          </div>;})}</dl>
        </>:<p className="dish-detail-empty">还没有同学给这道菜打分，写评价时可以顺手打个分</p>}
        {offline&&<p className="dish-detail-note">所属商家已下架，历史菜品与实拍仅供参考</p>}
      </section>
    </div>
    <section className="dish-detail-reviews" aria-labelledby={`dish-reviews-${id}`}>
      <h4 id={`dish-reviews-${id}`}>大家怎么说{list.length>0&&<span> · {list.length}</span>}</h4>
      <QueryState query={reviews}>{list.length?<ul>{list.map(r=>{
        const name=displayName(r.user_name||r.user?.nickname,'同学'),href=r.is_anonymous?null:userHref(r.user_id,auth.user?.id);
        const dims=Number(r.portion_score)>0||Number(r.taste_score)>0?DISH_DIMENSIONS.filter(([key])=>Number(r[`${key}_score`])>0):[];
        return <li key={`${r.review_source||''}:${r.id}`}>
          <span className="dish-detail-avatar"><ServerAvatar src={r.user_avatar} name={name}/></span>
          <div className="dish-detail-review-body">
            <div className="dish-detail-review-head">{href?<Link to={href} onClick={()=>ui.close()}><b>{name}</b></Link>:<b>{name}</b>}<time>{reviewTime(r)}</time></div>
            {dims.length>0&&<div className="dish-detail-chips">{dims.map(([key,label])=><span key={key}>{label} {r[`${key}_score`]}</span>)}</div>}
            {r.comment&&<p>{r.comment}</p>}
          </div>
        </li>;})}</ul>:<p className="dish-detail-empty">还没有同学评价这道菜</p>}</QueryState>
    </section>
    {canteenId&&<Link className="btn dish-detail-store-link" to={`/canteen/${canteenId}`} onClick={()=>ui.close()}>查看{d.canteen_name?`「${d.canteen_name}」`:'店铺'}的全部菜品与点评<Icon name="chevron" size={15}/></Link>}
  </div></QueryState>;
}

