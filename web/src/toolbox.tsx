import {useState,useEffect} from 'react';
import {Link} from 'react-router-dom';
import {gradeStats} from '@sylulive/academic-contracts';
import {calculateWeightedGpa,weeklyAvailability} from './toolbox-calculations';
import {PhoneSync, useAcademic} from './academic';
import {useMobile} from './mobile';
import {useAuth} from './auth';
import {useAssistantProbe} from './use-assistant-probe';
import {AssistantInstallGuide} from './assistant-guide';
import {ApiError,useApi,write,entity,rows,time} from './api';
import {Empty,Form,Head,Icon,QueryState,useUI} from './ui';
// 工具箱分组与 App（client/lib/screens/toolbox_screen.dart）保持一致；Web 独有的计算与诊断放在「更多工具」。
type Tool = { id: string; title: string; subtitle: string; icon: string; to?: string; href?: string; modal?: string };
const groups: { title: string; tools: Tool[] }[] = [
  { title: '常用工具', tools: [
    { id: 'erke', title: '二课分查询', subtitle: '支持 WebVPN 穿透', icon: 'grades', to: '/grades?tab=erke' },
    { id: 'physical', title: '体测成绩', subtitle: '通过教务助手查询', icon: 'ratings', to: '/grades?tab=physical' },
    { id: 'exams', title: '考试日程', subtitle: '考试安排与倒计时', icon: 'exams', to: '/exams' },
    { id: 'papers', title: '试卷库', subtitle: '历年试卷 / 投稿审核', icon: 'file', to: '/exams?tab=papers' },
    { id: 'sites', title: '网站大全', subtitle: '用得到的网站', icon: 'campus', modal: 'sites' },
  ] },
  { title: '校园与娱乐', tools: [
    { id: 'genshin', title: '云原神', subtitle: '点击即玩', icon: 'ai', href: 'https://ys.mihoyo.com/cloud/' },
    { id: 'lottery', title: '抽奖活动', subtitle: '公平福利派送', icon: 'competition', modal: 'lottery' },
  ] },
  { title: '更多工具', tools: [
    { id: 'gpa', title: 'GPA 计算', subtitle: '按学分加权计算，以学校公布结果为准', icon: 'trending', modal: 'gpa' },
    { id: 'free', title: '空闲时间', subtitle: '从当前课表计算本周无课节次', icon: 'clock', modal: 'free' },
    { id: 'checkin', title: '校园签到', subtitle: '查看连续签到和补签状态', icon: 'check', modal: 'checkin' },
    { id: 'phone', title: '手机扫码同步', subtitle: '用 App 扫码，把课表、成绩、二课、体测带到网页', icon: 'scan', modal: 'phone' },
    { id: 'diagnostic', title: '教务连接诊断', subtitle: '检测助手版本及本机连接能力', icon: 'monitor', modal: 'diagnostic' },
  ] },
];
// 与 App「网站大全」同一份清单。
const sites: [string, string, string][] = [
  ['省大创平台', '创新创业训练计划', 'https://cxcy.upln.cn/'],
  ['教务处', '教务通知与公告', 'https://jwc.sylu.edu.cn/'],
  ['创院', '创新创业学院', 'https://cxcyxy.sylu.edu.cn/'],
  ['查二课', 'WebVPN 入口', 'https://webvpn.sylu.edu.cn/'],
  ['图书馆', '馆藏与资源服务', 'https://tsg.sylu.edu.cn/'],
  ['沈理就业网', '招聘就业信息', 'https://job.sylu.edu.cn/'],
  ['蓝桥杯成绩', '竞赛成绩快速查询', 'https://c16h22o4.github.io/'],
  ['四六级', 'CET 报名与成绩查询', 'https://cet.neea.edu.cn/'],
  ['计算机等级考试', 'NCRE 报名与证书查询', 'https://ncre.neea.edu.cn/'],
  ['教师资格证', 'NTCE 报名与认定', 'https://ntce.neea.edu.cn/'],
];
export function Toolbox(){
  const ui=useUI(),auth=useAuth(),mobile=useMobile();
  function open(tool:Tool){
    if(['checkin','lottery'].includes(tool.id)&&!auth.requireUser())return;
    ui.open(tool.modal==='phone'?'手机 App 扫码同步':tool.title,tool.modal==='gpa'?<Gpa/>:tool.modal==='free'?<Free/>:tool.modal==='checkin'?<Checkin/>:tool.modal==='lottery'?<Lottery/>:tool.modal==='sites'?<Sites/>:tool.modal==='phone'?<PhoneSync/>:<Diagnostic/>);
  }
  const body=(tool:Tool)=><><span className="tool-icon"><Icon name={tool.icon} size={24}/></span><span className="tool-tile-copy"><b>{tool.title}</b><small>{tool.subtitle}</small></span><Icon name={tool.href?'share':'chevron'} size={16}/></>;
  return <><Head title="工具箱" description="学习、查询与校园工具"/>
    {groups.map(group=><section className="tool-group" key={group.title} aria-label={group.title}>
      <h2 className="tool-group-title">{group.title}</h2>
      <div className="tool-grid">{group.tools.filter(tool=>!(mobile&&tool.id==='phone')).map(tool=>tool.to?<Link key={tool.id} className="tool-tile" to={tool.to}>{body(tool)}</Link>
        :tool.href?<a key={tool.id} className="tool-tile" href={tool.href} target="_blank" rel="noopener noreferrer">{body(tool)}</a>
        :<button key={tool.id} type="button" className="tool-tile" onClick={()=>open(tool)}>{body(tool)}</button>)}</div>
    </section>)}
  </>;
}
function Sites(){return <div className="site-list">{sites.map(([title,subtitle,url])=><a key={url} className="site-link" href={url} target="_blank" rel="noopener noreferrer"><b>{title}</b><small>{subtitle}</small><Icon name="share" size={15}/></a>)}</div>}
function Gpa(){const {data}=useAcademic();const stats=gradeStats(data.grades);const [result,setResult]=useState<number|null>(null);return <><p>已导入成绩的加权 GPA：{stats.gpa?.toFixed(2)||'暂无数据'}</p><Form fields={[{name:'rows',label:'每行填写：学分,绩点',type:'textarea',required:true}]} submit="计算" onSubmit={async values=>{setResult(null);setResult(calculateWeightedGpa(String(values.rows)))}}/>{result!==null&&<p className="metric">加权 GPA：{result.toFixed(3)}</p>}</>}
function Free(){
  const {data}=useAcademic(),ui=useUI(),availability=weeklyAvailability(data);
  const schedule=<Link to="/schedule" onClick={ui.close}>前往课表</Link>;
  if(!availability.ready)return <Empty title={availability.title} description={availability.description}>{schedule}</Empty>;
  return <><p>第 {availability.week} 周 · 基于当前课表，本地计算</p>{availability.days.map((periods,i)=><p key={i}>周{'一二三四五六日'[i]}：{periods.join('、')||'没有空闲节次'}</p>)}<p className="muted">结果仅依据已导入的排课，临时调课、考试和其他活动请另行核对。</p>{schedule}</>;
}
function Checkin(){const q=useApi('/api/user/checkin/status'),ui=useUI();return <QueryState query={q}><p>{q.data?.check_in_date} · {q.data?.checked_in?'今天已签到':'今天未签到'}</p><p>连续 {q.data?.streak_days||0} 天 · 补签卡 {q.data?.makeup_cards||0} 张</p><p className="muted">通过教务认证后，连签每满 7 天、帖子首次加精、主题每售出一次各得 1 张。补签卡永久有效。</p><button className="btn primary" disabled={q.data?.checked_in} onClick={()=>void ui.act(()=>write('/api/user/checkin'),'签到成功')}>今日签到</button><Form fields={[{name:'check_in_date',label:'补签日期',type:'date',required:true}]} submit="使用补签卡" onSubmit={async values=>{await write('/api/user/checkin/makeup',values);await q.refetch();ui.notify('补签成功')}}/></QueryState>}
function formatLotteryCountdown(drawTime?:string,nowMs:number=Date.now()){
  if(!drawTime)return '-';
  const target=new Date(drawTime).getTime();
  if(Number.isNaN(target))return drawTime;
  const diff=target-nowMs;
  if(diff<=0)return '即将开奖';
  const totalSec=Math.floor(diff/1000);
  const days=Math.floor(totalSec/86400);
  const hours=Math.floor((totalSec%86400)/3600);
  const minutes=Math.floor((totalSec%3600)/60);
  const seconds=totalSec%60;
  if(days>0)return `${days}天 ${hours}时 ${minutes}分`;
  if(hours>0)return `${hours}时 ${minutes}分 ${seconds}秒`;
  return `${minutes}分 ${seconds}秒`;
}
function lotteryStatusText(status:unknown){
  switch(Number(status)){
    case 0:return '进行中';
    case 1:return '已开奖';
    case 2:return '已流拍';
    case 3:return '已取消';
    default:return '已结束';
  }
}
function lotteryWinnerSummary(ev:any){
  const winners=Array.isArray(ev?.winners)?ev.winners:[];
  const winnerIds=Array.isArray(ev?.winner_ids)?ev.winner_ids:[];
  const names=winners.map((w:any)=>typeof w?.nickname==='string'&&w.nickname?w.nickname:'').filter(Boolean);
  if(!names.length&&ev?.winner?.nickname)names.push(ev.winner.nickname);
  const total=winnerIds.length||winners.length||(ev?.winner_id||ev?.winner?1:0);
  const deleted=Math.max(0,total-names.length);
  if(deleted>0)names.push(deleted===1?'已注销用户':`已注销用户×${deleted}`);
  return names.join('、')||'暂无中奖者';
}
function Lottery(){
  const auth = useAuth();
  const q=useApi('/api/lottery/current');
  const historyQ=useApi('/api/lottery/history?page=1&page_size=10');
  const {refetch:refetchCurrent}=q;
  const {refetch:refetchHistory}=historyQ;
  const ui=useUI();
  const [nowMs,setNowMs]=useState(()=>Date.now());
  const event=entity(q.data,'event');
  const history=rows(historyQ.data,'items');
  const isNotFound=q.error instanceof ApiError&&(q.error.status===404||q.error.code==='lottery_not_found');
  const isOngoing=Number(event.status)===0;
  const drawMs=event.draw_time?new Date(event.draw_time).getTime():NaN;
  const isDue=!Number.isNaN(drawMs)&&drawMs<=nowMs;
  const academicConfigured=q.data?.academic_configured!==false;
  const boost = Number(q.data?.card_boost ?? 0);
  const balance = Number(q.data?.makeup_cards ?? 0);
  const weight = Number(q.data?.my_weight || 1);
  const [pending, setPending] = useState<{userId: number; eventId: number; target: number; from: number} | null>(null);
  const [boosting, setBoosting] = useState(false);
  const target = pending && pending.userId === auth.user?.id && pending.eventId === event.id && pending.from === boost ? pending.target : undefined;
  const cost = (to: number) => 2 ** to - 2 ** boost;
  async function confirmBoost(to: number) {
    setBoosting(true);
    try {
      const ok = await ui.act(() => write(`/api/lottery/${event.id}/boost`, {target_boost: to}), '本期权重已更新');
      if (!ok) await q.refetch();
      setPending(null);
    } finally {
      setBoosting(false);
    }
  }

  useEffect(()=>{
    if(!isOngoing||isDue)return;
    const id=window.setInterval(()=>setNowMs(Date.now()),1000);
    return ()=>window.clearInterval(id);
  },[isOngoing,isDue]);

  useEffect(()=>{
    if(!isOngoing||!isDue)return;
    const id=window.setInterval(()=>{void refetchCurrent();void refetchHistory();},15000);
    return ()=>window.clearInterval(id);
  },[isOngoing,isDue,refetchCurrent,refetchHistory]);

  const joinDisabled=Boolean(q.data?.joined)||!isOngoing||isDue||!academicConfigured;
  const joinLabel=q.data?.joined?'已参与':!isOngoing?lotteryStatusText(event.status):isDue?'已截止，等待系统开奖':!academicConfigured?'需先连接教务后参与':'参加本期活动';

  return <>
    {isNotFound?<Empty title="暂无抽奖活动" description="目前没有进行中或已开奖的官方抽奖活动。"/>:<QueryState query={q}>
      <h3>{event.title||event.prize_name||'校园抽奖'} · {lotteryStatusText(event.status)}</h3>
      <p><b>奖品：</b>{event.prize_name||'-'}</p>
      {event.description&&<p>{event.description}</p>}
      <p className="muted">
        中奖名额 {Number(event.winner_count)||1} 人
        {' · '}参与人数 {q.data?.participant_count??event.participant_count??0}
        {' · '}开奖时间 {event.draw_time?time(event.draw_time):'-'}
        {isOngoing?` · 距离开奖 ${formatLotteryCountdown(event.draw_time,nowMs)}`:''}
      </p>
      {Number(event.status)===1&&<p><b>获奖者：</b>{lotteryWinnerSummary(event)}</p>}
      {Number(event.status)===2&&<p className="muted">本期无有效参与者，已流拍。</p>}
      {q.data?.joined && <p>本期权重 {weight} 份（等级 {weight - boost} 份 + 补签卡 {boost} 份）</p>}
      {auth.user && q.data?.joined && isOngoing && !isDue && q.data?.makeup_cards != null && (
        <section className="lottery-boost" aria-label="补签卡加权">
          <h4>补签卡加权<span>可用 {balance} 张</span></h4>
          {boost === 5 ? <p>本期加成已达上限</p> : <>
            <p className="muted">{balance < cost(boost+1) ? `下一档需要 ${cost(boost+1)} 张，补签卡不足` : '在等级权重之外再加几份，继续提升只补差额'}</p>
            <div className="lottery-boost-levels">
              {[1,2,3,4,5].filter(level=>level>boost).map(level=>
                <button key={level} type="button" aria-pressed={target===level} aria-label={`+${level} 份 · ${cost(level)} 张`}
                  disabled={boosting || cost(level)>balance}
                  onClick={()=>auth.user && setPending({userId:auth.user.id, eventId:event.id, target:level, from:boost})}>
                  <b>+{level}</b><small>{cost(level)} 张</small>
                </button>)}
            </div>
            {target && <p className="lottery-boost-actions">
              <button type="button" className="btn primary" disabled={boosting || cost(target)>balance}
                onClick={()=>void confirmBoost(target)}>消耗 {cost(target)} 张，权重 {weight} → {weight + target - boost} 份</button>
              <button type="button" className="btn" disabled={boosting} onClick={()=>setPending(null)}>取消</button>
            </p>}
          </>}
        </section>
      )}
      {isOngoing&&!q.data?.joined&&!academicConfigured&&<p className="muted">参与抽奖需先完成教务连接并同步课表配置。</p>}
      <p className="muted">已完成教务配置的账号每期可参与一次。开奖权重为最新等级加上本期加成，每档依次消耗 1、2、4、8、16 张补签卡。</p>
      <button type="button" className="btn primary" disabled={joinDisabled} onClick={()=>void ui.act(async()=>{await write(`/api/lottery/${event.id}/join`);await q.refetch();},'参与成功')}>{joinLabel}</button>
    </QueryState>}
    <section style={{marginTop:16}}>
      <h4>往期抽奖记录</h4>
      <QueryState query={historyQ} empty={!history.length}>
      {history.map((item)=>
        <p key={item.id} className="muted">
          {item.title}（{item.prize_name} · 抽 {Number(item.winner_count)||1} 名）· {lotteryStatusText(item.status)} · 参与 {item.participant_count??0} 人
          {Number(item.status)===1?` · 中奖者：${lotteryWinnerSummary(item)}`:''}
        </p>
      )}
      </QueryState>
    </section>
  </>;
}
const providerNames:Record<string,string>={undergraduate:'本科教务',graduate:'研究生教务',erke:'二课 WebVPN',physical:'体测'};
function Diagnostic(){
  const assistant=useAssistantProbe({autoStart:false});
  const [status,setStatus]=useState('点击检测，检查网页与教务助手的连接');
  useEffect(()=>{
    if(assistant.state==='ready'){
      // 新版助手会在握手时报告本机授权位，这里据此区分「装了但没授权」和「还没装」。
      const granted=assistant.authorized?Object.entries(assistant.authorized).filter(([,ok])=>ok).map(([p])=>providerNames[p]||p):[];
      setStatus(`已连接助手 ${assistant.extensionVersion||'未知版本'}，提供 ${assistant.capabilityCount} 个系统适配器。${granted.length?`本机已授权：${granted.join('、')}。`:''}学校登录与查询状态请在对应资料页面核对。`);
    }
    else if(assistant.state==='missing')setStatus('未检测到教务助手，请按下方说明安装，装好后本页会自动复检，不必刷新。');
  },[assistant.state,assistant.extensionVersion,assistant.capabilityCount,assistant.authorized]);
  return <><p role="status">{status}</p><button className="btn" onClick={assistant.recheck}>检测助手</button><AssistantInstallGuide state={assistant.state} onRecheck={assistant.recheck}/></>;
}
