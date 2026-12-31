import {useEffect, useRef, useState} from 'react';
import {createPortal} from 'react-dom';
import {useQueryClient} from '@tanstack/react-query';
import {ApiError, asset, errorText, request, rows, time, useApi} from './api';
import {Empty, Head, Icon, Modal, Pagination, QueryState, useUI} from './ui';
import './admin-gifts.css';

const gifts = '/api/super/gifts';
const skins = '/api/super/gift-skins';
const statuses = {draft:'草稿', admin_only:'仅超管可见', published:'已发布', closed:'已关闭'};
const modes = {instant:'当场开奖', timed:'定时开奖', off:'不抽奖'};
const kinds = {bili:'大会员', card_plus:'补签卡大份', card:'补签卡', exp:'经验', secret:'隐藏奖'};
const animations = {fire:'烟花', paper:'彩纸', lantern:'孔明灯', log:'滚木', own:'上传动图', off:'不放'};
type Status = keyof typeof statuses;
type Kind = keyof typeof kinds;
type Prize = {
  kind: Kind; name: string; description: string; amount: number; rate: number; stock: number;
  animation: string; animation_url: string; image_url: string;
};
type Summary = {
  id: number; title: string; status: Status; mode: keyof typeof modes; starts_at: string; ends_at: string;
};
type Campaign = Summary & {
  letter: {body: string; signer: string; date: string}; reply_enabled: boolean;
  skin_id: number; lottery_id: number; prizes: Prize[];
};
type Stats = {
  opened: number; replied: number; drawn: number; average_score: number | null;
  topics: Record<string, number>;
  prizes: {kind: Kind; issued: number; remaining: number | null}[];
};
type Detail = {campaign: Campaign; stats: Stats};
type Skin = {id: number; name: string; files: Record<string, string>};
type Winner = {nickname: string; ticket_no: string; drawn_at: string};
type Reply = {score: number | null; topics: string[]; text: string; replied_at: string};

function localTime(iso: string) {
  if (!iso) return '';
  const date = new Date(iso);
  return new Date(date.getTime() - date.getTimezoneOffset() * 60000).toISOString().slice(0, date.getSeconds() ? 19 : 16);
}

function newCampaign(): Campaign {
  const start = new Date();
  start.setHours(24, 0, 0, 0);
  const end = new Date(start);
  end.setDate(end.getDate() + 3);
  const media = {animation_url:'', image_url:''};
  return {
    id:0, title:'', status:'draft', mode:'instant', starts_at:start.toISOString(), ends_at:end.toISOString(),
    letter:{body:'', signer:'沈理校园 开发者', date:localTime(start.toISOString()).slice(0,10)},
    reply_enabled:true, skin_id:0, lottery_id:0,
    prizes:[
      {...media, kind:'bili', name:'B站大会员', description:'加群找群主对线，报上票号领取。\n收好后可从首页礼盒再次查看。', amount:1, rate:1, stock:1, animation:'fire'},
      {...media, kind:'card_plus', name:'补签卡', description:'已放进签到，在签到日历里选漏签日期使用。', amount:10, rate:500, stock:10000, animation:'fire'},
      {...media, kind:'card', name:'补签卡', description:'已放进签到，在签到日历里选漏签日期使用。', amount:5, rate:2000, stock:10000, animation:'paper'},
      {...media, kind:'exp', name:'经验', description:'已加到账号，到个人主页查看。', amount:100, rate:0, stock:0, animation:'paper'},
      {...media, kind:'secret', name:'滚木一根', description:'这根滚木留在礼盒里，随时都能回来看它。', amount:1, rate:2999, stock:10000, animation:'log'},
    ],
  };
}

// 较早保存的礼盒没有补签卡大份，补一行零概率供填写。
function withAllPrizes(campaign: Campaign): Campaign {
  return {...campaign, prizes:newCampaign().prizes.map(p=>campaign.prizes.find(row=>row.kind === p.kind) ?? {...p, rate:0})};
}

function giftWrite<T>(path: string, key: string, body: FormData | string, method = 'POST') {
  return request<T>(path, {method, headers:{'Idempotency-Key':key}, body});
}

export function AdminGifts() {
  const list = useApi<{items: Summary[]}>(gifts);
  const items = list.data?.items ?? [];
  const [selected, setSelected] = useState<number>();
  const id = selected ?? items[0]?.id;
  const detail = useApi<Detail>(id ? `${gifts}/${id}` : null);
  const [busy, setBusy] = useState(false);
  const [editing, setEditing] = useState(false);
  // 列表重取时，新建的活动会排到首位。保留当前选择，避免卸载正在编辑的表单。
  useEffect(()=>{ if (selected === undefined && id) setSelected(id); }, [selected,id]);
  const denied = [list, detail].find(q=>q.error instanceof ApiError && (q.error.status === 401 || q.error.status === 403));
  if (denied) return <QueryState query={denied}>{null}</QueryState>;

  function select(next: number) {
    if (editing && !window.confirm('放弃未保存的礼盒修改？')) return;
    setEditing(false);
    setSelected(next);
  }

  return <>
    <Head level={2} title="节日礼盒" description="同一时间只有一个礼盒生效。发布后，学生在活动期间打开首页就会看到。">
      {items.length > 0 && <select className="gift-switch" aria-label="切换礼盒" value={id} disabled={busy} onChange={e=>select(Number(e.target.value))}>
        {id === 0 && <option value="0">新建礼盒</option>}
        {items.map(item=><option key={item.id} value={item.id}>#{item.id} {item.title} · {statuses[item.status]}</option>)}
      </select>}
      {list.isSuccess && id !== 0 && <button className="btn primary" disabled={busy} onClick={()=>select(0)}><Icon name="plus" size={16}/>新建礼盒</button>}
    </Head>
    <QueryState query={list}>{null}</QueryState>
    {!!id && <QueryState query={detail}>{null}</QueryState>}
    {list.isSuccess && id === undefined && <Empty icon="gift" title="暂无节日礼盒" description="点“新建礼盒”，先把活动保存为草稿。"/>}
    {(id === 0 || detail.data) && <GiftEditor key={id} original={detail.data} busy={busy || list.isFetching || detail.isFetching}
      setBusy={setBusy} setEditing={setEditing} onSaved={setSelected}
      refresh={()=>{void list.refetch(); if (id) void detail.refetch();}}/>}
  </>;
}

function GiftEditor({original, busy, setBusy, setEditing, onSaved, refresh}: {
  original?: Detail; busy: boolean; setBusy: (pending: boolean)=>void; setEditing: (dirty:boolean)=>void;
  onSaved: (id:number)=>void; refresh: ()=>void;
}) {
  const qc = useQueryClient();
  const ui = useUI();
  const form = useRef<HTMLFormElement>(null);
  const [draft, setDraft] = useState<Campaign | null>(()=>original ? null : newCampaign());
  const saved = original?.campaign;
  const data = draft ?? withAllPrizes(saved!);
  const {id, title, mode, prizes, letter} = data;
  const status = saved?.status ?? 'draft';
  const stats = original?.stats;
  const path = `${gifts}/${id}`;
  const [error, setError] = useState('');
  const [confirm, setConfirm] = useState<'publish'|'live'|'close'>();
  const lastWrite = useRef<{url:string; method:string; body:string; key:string} | null>(null);
  const count = Array.from(letter.body.trim()).length;
  const remainder = 10000 - prizes.reduce((sum,p)=>sum+p.rate, 0);
  const issued = !!stats?.drawn;
  const canSwitch = !!id && !draft;

  function ask(action: NonNullable<typeof confirm>) {
    ui.notify('');
    setConfirm(action);
  }

  function edit(changes: Partial<Campaign>) {
    setDraft({...data, ...changes});
    setEditing(true);
    setError('');
  }

  async function update(url: string, payload: object, message: string, method = 'POST') {
    setConfirm(undefined);
    setError('');
    setBusy(true);
    const body = JSON.stringify(payload);
    const last = lastWrite.current;
    const key = last && last.url === url && last.method === method && last.body === body ? last.key : crypto.randomUUID();
    lastWrite.current = {url, method, body, key};
    try {
      const result = await giftWrite<Detail>(url, key, body, method);
      const {campaign} = result;
      lastWrite.current = null;
      qc.setQueryData(['api', `${gifts}/${campaign.id}`], result);
      qc.setQueryData(['api', gifts], (old: {items: Summary[]})=>({
        items:old.items.some(item=>item.id === campaign.id)
          ? old.items.map(item=>item.id === campaign.id ? campaign : item)
          : [campaign,...old.items],
      }));
      setDraft(null);
      setEditing(false);
      onSaved(campaign.id);
      ui.notify(message);
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  }

  function save() {
    const {id, status, ...config} = data;
    void update(id ? path : gifts, {
      ...config, lottery_id:mode === 'timed' ? data.lottery_id : 0,
    }, '礼盒已保存', id ? 'PUT' : 'POST');
  }
  function changeStatus(status: Status) {
    void update(`${path}/status`, {status}, `礼盒状态已更新为「${statuses[status]}」`);
  }
  function proceed() {
    if (confirm === 'publish') changeStatus('published');
    if (confirm === 'close') changeStatus('closed');
    if (confirm === 'live') save();
  }

  return <>
    <fieldset className="gift-layout" disabled={busy} aria-busy={busy}>
      <div className="gift-column">
        <form className="gift-column" ref={form} onSubmit={e=>e.preventDefault()}>
          <section className="panel gift-panel">
            <h3>礼盒</h3>
            <SkinPicker value={data.skin_id} onChange={skin_id=>edit({skin_id})} setBusy={setBusy}/>
            <label className="field">标题<input value={title} required maxLength={100} onChange={e=>edit({title:e.target.value})}/></label>
            <div className="gift-pair">
              <label className="field">开始时间<input type="datetime-local" step="any" required value={localTime(data.starts_at)}
                onChange={e=>edit({starts_at:e.target.value && new Date(e.target.value).toISOString()})}/></label>
              <label className="field">结束时间<input type="datetime-local" step="any" required value={localTime(data.ends_at)}
                onChange={e=>edit({ends_at:e.target.value && new Date(e.target.value).toISOString()})}/></label>
            </div>
          </section>
          <section className="panel gift-panel">
            <h3>信</h3>
            <label className="field">
              <span className="gift-line">正文 <span className={count > 600 ? 'field-error' : ''}>{count} / 600 字 · 发布至少 60 字</span></span>
              <textarea rows={7} aria-label="信件正文" value={letter.body} onChange={e=>edit({letter:{...letter, body:e.target.value}})}/>
            </label>
            <div className="gift-pair">
              <label className="field">署名<input value={letter.signer} maxLength={100} onChange={e=>edit({letter:{...letter, signer:e.target.value}})}/></label>
              <label className="field">落款日期<input type="date" required value={letter.date} onChange={e=>edit({letter:{...letter, date:e.target.value}})}/></label>
            </div>
          </section>
          <section className="panel gift-panel">
            <label className="gift-line"><b>回信和打分</b><input type="checkbox" checked={data.reply_enabled} onChange={e=>edit({reply_enabled:e.target.checked})}/></label>
          </section>
          <section className="panel gift-panel">
            <h3>抽奖</h3>
            <div className="gift-modes">
              {(Object.keys(modes) as (keyof typeof modes)[]).map(m=><button type="button" key={m} aria-pressed={mode === m} onClick={()=>edit({mode:m})}>{modes[m]}</button>)}
            </div>
            {mode === 'timed' && <LotteryPicker id={data.lottery_id} onChange={lottery_id=>edit({lottery_id})}/>}
            {mode === 'off' && <p>当前不抽奖。</p>}
            {mode !== 'off' && <p>大会员、补签卡和隐藏奖发完后，抽中该奖的同学获得保底经验。大会员由中奖同学加群找群主领取。</p>}
            <p>奖品图片用 720×720 透明底 PNG 或 WebP 静图，最多 260 KB。动图支持 GIF、PNG 或 WebP，最多 2 MB。</p>
            {prizes.map(p=><PrizeRow key={p.kind} prize={p} remainder={remainder} stats={stats} setBusy={setBusy}
              change={patch=>edit({prizes:prizes.map(item=>item.kind === p.kind ? {...p, ...patch} : item)})}/>)}
            {remainder < 0 && <p role="alert" className="field-error">中奖率之和超过 100%，请调低中奖率。</p>}
          </section>
        </form>
      </div>
      <div className="gift-column gift-aside">
        <section className="panel gift-panel">
          <h3>{statuses[status]}{draft && !!id && ' · 未保存'}</h3>
          <button className="btn primary" disabled={!draft || count > 600 || remainder < 0} onClick={()=>{
            if (form.current!.reportValidity()) status === 'published' ? ask('live') : save();
          }}>{id ? '保存修改' : '保存草稿'}</button>
          {id > 0 && <>
            {status !== 'admin_only' && !issued && <button className="btn" disabled={!canSwitch} onClick={()=>changeStatus('admin_only')}>仅超管可见</button>}
            {status !== 'published' && <button className="btn" disabled={!canSwitch} onClick={()=>ask('publish')}>发布给所有人</button>}
            {status !== 'draft' && !issued && <button className="btn" disabled={!canSwitch} onClick={()=>changeStatus('draft')}>退回草稿</button>}
            {(status === 'published' || status === 'admin_only') && <button className="btn danger" disabled={!canSwitch} onClick={()=>ask('close')}>关闭活动</button>}
            {!canSwitch && <p>切换状态前，请先保存修改。</p>}
          </>}
          {busy && <p role="status">正在处理…</p>}
          {error && <p role="alert" className="field-error">{error}</p>}
          {error && !id && <button className="btn" onClick={refresh}>刷新列表核对草稿</button>}
          <p>{issued ? '已有真实开奖记录，不能退回草稿或测试。' : '切到仅超管可见，用手机 App 试。测试不会发放奖品。'}</p>
        </section>
        {stats && <GiftStats stats={stats} refresh={refresh}/>}
      </div>
      {!!id && <div className="gift-column"><Winners id={id}/><Replies id={id}/></div>}
    </fieldset>
    {confirm && createPortal(<Modal title={{publish:'确认发布礼盒', live:'确认更新已发布礼盒', close:'关闭活动'}[confirm]} close={()=>setConfirm(undefined)}>
      {confirm === 'close' ? <p>关闭《{title}》后，学生将看不到礼盒和中奖票面。</p> :
       <PublishSummary data={data} stats={stats!} remainder={remainder}/>}
      <div className="form-actions">
        <button className="btn" onClick={()=>setConfirm(undefined)}>取消</button>
        <button className="btn primary" onClick={proceed}>{{publish:'确认发布',live:'确认更新',close:'确认关闭'}[confirm]}</button>
      </div>
    </Modal>,document.body)}
  </>;
}

function GiftImage({url, alt}: {url:string; alt:string}) {
  const [failed, setFailed] = useState(false);
  return failed ? <button type="button" className="gift-link" onClick={()=>setFailed(false)}>重试加载图片</button> :
    <img src={asset(url)} alt={alt} onError={()=>setFailed(true)}/>;
}

function SkinPicker({value, onChange, setBusy}: {value:number; onChange:(id:number)=>void; setBusy:(busy:boolean)=>void}) {
  const qc = useQueryClient();
  const query = useApi<{items:Skin[]}>(skins);
  const [open, setOpen] = useState(false);
  const [name, setName] = useState('');
  const [file, setFile] = useState<File>();
  const [error, setError] = useState('');
  const key = useRef('');

  async function upload() {
    if (file!.size > 12 * 1024 * 1024) {
      setError('皮肤包不能超过 12 MB。');
      return;
    }
    const body = new FormData();
    body.set('name',name.trim());
    body.set('file',file!);
    setBusy(true);
    setError('');
    key.current ||= crypto.randomUUID();
    try {
      const {skin} = await giftWrite<{skin:Skin}>(skins,key.current,body);
      qc.setQueryData(['api', skins], (old: {items:Skin[]})=>({items:[skin,...old.items]}));
      onChange(skin.id);
      setFile(undefined);
      setName('');
      setOpen(false);
      key.current = '';
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  }

  return <QueryState query={query}>
    <div className="gift-skins">
      {query.data?.items.map(skin=><div key={skin.id} className="gift-skin">
        <GiftImage url={skin.files['closed.webp']} alt=""/>
        <button type="button" aria-pressed={value === skin.id} onClick={()=>onChange(skin.id)}>{skin.name}</button>
      </div>)}
      <button type="button" aria-expanded={open} onClick={()=>{setOpen(!open);setFile(undefined);setError('');}}><Icon name="plus"/>上传皮肤</button>
    </div>
    {!query.data?.items.length && <p>还没有皮肤，上传后即可选择。</p>}
    {open && <div className="gift-upload">
      <label className="field">皮肤名称<input maxLength={80} value={name} onChange={e=>{setName(e.target.value);key.current='';}}/></label>
      <label className="field">皮肤包（ZIP，最多 12 MB，上传后不可修改）
        <input type="file" accept=".zip,application/zip" onChange={e=>{
          setFile(e.target.files?.[0]);setError('');key.current='';
        }}/>
      </label>
      {error && <p className="field-error" role="alert">{error}</p>}
      <button type="button" className="btn" disabled={!name.trim() || !file} onClick={()=>void upload()}>上传并选用</button>
    </div>}
  </QueryState>;
}

function LotteryPicker({id,onChange}: {id:number; onChange:(id:number)=>void}) {
  const query = useApi('/api/super/lottery/events?page=1&page_size=30');
  const events = rows(query.data, 'items').filter(e=>Number(e.status) === 0 && new Date(e.draw_time).getTime() > Date.now());
  return <QueryState query={query}>
    <p>关联抽奖开奖时，系统在同一笔事务中按下方配置向已开盒、已参与且通过教务认证的同学发放礼盒奖品。原有抽奖名额、权重和通知保持不变。</p>
    <label className="field">关联抽奖
      <select value={id || 0} onChange={e=>onChange(Number(e.target.value))}>
        <option value={0}>请选择进行中的抽奖</option>
        {!!id && !events.some(e=>e.id === id) && <option value={id}>#{id} · 已结束或取消</option>}
        {events.map(e=><option key={e.id} value={e.id}>#{e.id} {e.title} · {time(e.draw_time)} 开奖</option>)}
      </select>
    </label>
    {!events.length && <p>暂无进行中的抽奖，请先到“抽奖管理”创建活动。</p>}
  </QueryState>;
}

function PrizeRow({prize, remainder, stats, change, setBusy}: {
  prize:Prize; remainder:number; stats?: Stats; change:(patch:Partial<Prize>)=>void; setBusy:(busy:boolean)=>void;
}) {
  const {kind, name, amount, rate, stock, animation, image_url, animation_url} = prize;
  const label = kinds[kind];
  const picture = useRef<HTMLInputElement>(null);
  const motion = useRef<HTMLInputElement>(null);
  const [error, setError] = useState('');
  const [uploading, setUploading] = useState(false);
  const count = stats?.prizes.find(p=>p.kind === kind)?.issued ?? 0;

  async function upload(type: 'prize'|'animation', input: HTMLInputElement) {
    const file = input.files?.[0];
    if (!file) return;
    input.value = '';
    if (file.size > (type === 'prize' ? 260000 : 2000000)) {
      setError(type === 'prize' ? '奖品图片不能超过 260 KB。' : '动图不能超过 2 MB。');
      return;
    }
    setBusy(true);
    setUploading(true);
    setError('');
    const body = new FormData();
    body.set('kind',type);
    body.set('file',file);
    try {
      const {url} = await giftWrite<{url:string}>('/api/super/gift-media', crypto.randomUUID(), body);
      change(type === 'prize' ? {image_url:url} : {animation_url:url, animation:'own'});
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
      setUploading(false);
    }
  }

  return <div className="gift-prize" role="group" aria-label={label}>
    <b>{label}{kind === 'exp' && <small>保底</small>}</b>
    <label className="field">奖品名称<input value={name} required maxLength={100} onChange={e=>change({name:e.target.value})}/></label>
    <label className="field">每份数量<input type="number" min={1} max={100000} required readOnly={kind==='bili' || kind==='secret'}
      value={Number.isNaN(amount) ? '' : amount} onChange={e=>change({amount:e.target.valueAsNumber})}/></label>
    {kind === 'exp' ? <div className="field">中奖率<b>{remainder >= 0 ? `${remainder/100}%` : '超出'}</b></div> :
      <label className="field">中奖率 (%)<input type="number" min={0} max={100} step={0.01} required value={Number.isNaN(rate) ? '' : rate/100}
        onChange={e=>change({rate:Math.round(e.target.valueAsNumber*100)})}/></label>}
    {kind === 'exp' ? <div className="field">库存<b>不限</b></div> :
      <label className="field">总库存<input type="number" required min={count} value={Number.isNaN(stock) ? '' : stock}
        onChange={e=>change({stock:e.target.valueAsNumber})}/></label>}
    <label className="field">开奖动画
      <select value={animation} onChange={e=>{
        if (e.target.value === 'own' && !animation_url) motion.current!.click();
        else change({animation:e.target.value});
      }}>
        {Object.entries(animations).map(([value,text])=><option key={value} value={value}>{text}</option>)}
      </select>
    </label>
    <div className="gift-photo">
      {image_url ? <GiftImage key={image_url} url={image_url} alt={label+'奖品图片'}/> : <Icon name="image" size={22}/>}
      <div>
        <button type="button" className="gift-link" aria-label={'上传'+label+'奖品图片'} onClick={()=>picture.current!.click()}>{image_url ? '更换' : '奖品图片'}</button>
        {image_url && <button type="button" className="gift-link" onClick={()=>change({image_url:''})}>恢复默认</button>}
      </div>
      <input type="file" hidden ref={picture} accept="image/png,image/webp" onChange={e=>void upload('prize',e.target)}/>
    </div>
    <label className="field gift-description">领取说明
      <textarea rows={kind === 'bili' ? 2 : 1} maxLength={500} value={prize.description} onChange={e=>change({description:e.target.value})}/>
    </label>
    <div className="gift-motion">
      <button type="button" className="gift-link" aria-label={'上传'+label+'动图'} onClick={()=>motion.current!.click()}>{animation_url ? '更换动图' : '上传动图'}</button>
      <input type="file" hidden ref={motion} accept="image/gif,image/png,image/webp" onChange={e=>void upload('animation',e.target)}/>
    </div>
    {uploading && <p role="status">正在上传…</p>}
    {error && <p role="alert" className="field-error">{error} 请重新选择文件。</p>}
  </div>;
}

function PublishSummary({data, stats, remainder}: {data:Campaign; stats:Stats; remainder:number}) {
  return <div className="gift-confirm">
    <h3>《{data.title}》 · {modes[data.mode]}</h3>
    <p>{localTime(data.starts_at).replace('T',' ')} 至 {localTime(data.ends_at).replace('T',' ')}（本地时间）</p>
    {data.status === 'admin_only' && <p>发布后清除测试记录，正式发放奖品。</p>}
    {data.mode === 'timed' && <p>关联抽奖 #{data.lottery_id}，按关联活动开奖。</p>}
    {data.mode !== 'off' && <>
      <div className="gift-summary"><b>奖品</b><b>中奖率</b><b>剩余</b></div>
      {data.prizes.map(p=>{
        const issued = stats.prizes.find(row=>row.kind === p.kind)?.issued ?? 0;
        return <div className="gift-summary" key={p.kind}>
          <span>{p.name} × {p.amount}</span><span>{(p.kind === 'exp' ? remainder : p.rate)/100}%</span>
          <span>{p.kind === 'exp' ? '不限' : p.stock-issued}</span>
        </div>;
      })}
      <p>有限奖品发完后，该奖的中奖者改领经验。</p>
    </>}
  </div>;
}

function GiftStats({stats, refresh}: {stats:Stats; refresh:()=>void}) {
  return <section className="panel gift-panel gift-stats">
    <div className="gift-line"><h3>数据</h3><button className="gift-link" onClick={refresh}>刷新数据</button></div>
    <dl>
      <dt>拆开</dt><dd>{stats.opened} 人</dd>
      <dt>回信</dt><dd>{stats.replied} 人</dd>
      <dt>平均分</dt><dd>{stats.average_score == null ? '—' : stats.average_score.toFixed(2)}</dd>
      <dt>已开奖</dt><dd>{stats.drawn} 人</dd>
    </dl>
    <div>
      <div className="gift-summary"><span>奖品</span><span>已发</span><span>剩余</span></div>
      {stats.prizes.map(p=><div key={p.kind} className="gift-summary">
        <span>{kinds[p.kind]}</span><span>{p.issued}</span><span>{p.remaining ?? '不限'}</span>
      </div>)}
    </div>
    <h3>圈选人数</h3>
    <dl>{Object.entries(stats.topics).map(([topic,n])=><div className="gift-line" key={topic}><dt>{topic}</dt><dd>{n} 人</dd></div>)}</dl>
  </section>;
}

function Winners({id}: {id:number}) {
  const query = useApi<{items:Winner[]}>(`${gifts}/${id}/winners`);
  const items = query.data?.items;
  return <section className="panel gift-panel gift-replies">
    <div className="gift-line"><h3>大会员中奖名单{items && ` · ${items.length}`}</h3><button className="gift-link" onClick={()=>void query.refetch()}>刷新名单</button></div>
    <p>中奖同学进群后，核对昵称和票号再发放。</p>
    <QueryState query={query}>
      {items?.length ? items.map(w=><div className="gift-line" key={w.ticket_no + w.drawn_at}>
        <b>{w.nickname}</b><span>№ {w.ticket_no}</span><time>{time(w.drawn_at)}</time>
      </div>) : <p>还没有人抽中</p>}
    </QueryState>
  </section>;
}

function Replies({id}: {id:number}) {
  const [page,setPage] = useState(1);
  const query = useApi<{items:Reply[]; page_size:number; total:number}>(`${gifts}/${id}/replies?page=${page}`);
  const data = query.data;
  return <section className="panel gift-panel gift-replies">
    <div className="gift-line"><h3>回信{data && ` · ${data.total}`}</h3><button className="gift-link" onClick={()=>void query.refetch()}>刷新回信</button></div>
    <QueryState query={query}>
      {!data?.items.length ? <p>暂无回信</p> : data.items.map((r,i)=><article key={i}>
        <div className="gift-line"><b>{r.score == null ? '未打分' : `${r.score} 分`}</b><time>{time(r.replied_at)}</time></div>
        {!!r.topics.length && <p>{r.topics.join(' · ')}</p>}
        {r.text && <div>{r.text}</div>}
      </article>)}
      {data && (page > 1 || data.total > data.page_size) &&
        <Pagination page={page} onChange={setPage} hasMore={page * data.page_size < data.total}/>}
    </QueryState>
  </section>;
}
