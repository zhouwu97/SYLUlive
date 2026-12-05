import {useEffect,useId,useRef,useState,type KeyboardEvent} from 'react';
import {Link,Navigate,useLocation,useNavigate,useParams,useSearchParams} from 'react-router-dom';
import {useAuth} from './auth';
import {useAcademic, AcademicSettings} from './academic';
import {useQueryClient} from '@tanstack/react-query';
import {ApiError,asset,captureAuthSession,entity,errorText,rows,time,upload,useApi,write,type Entity} from './api';
import {Empty,Form,Head,Icon,Pagination,QueryState,Tabs,useDialogCloseGuard,useUI} from './ui';
import {PostCard} from './community';
import {AiBotIdentity} from './ai-bot-identity';
import {useMobile} from './mobile';
import {ServerAvatar} from './server-avatar';
import {displayName,isAiBotUser,userHref,userLevel,userLevelThresholds} from './user-level';
import {clearDismissed,feedFeedbackApi} from './feed-feedback';
import {LevelBadge} from './level-badge';
import {forgetSavedPasswords} from './login-history';
import {useSlidingIndicator} from './desktop-motion';
const profileTabs: [string, string][] = [["posts", "我的帖子"], ["market", "我的集市"], ["bookmarks", "我的收藏"], ["evaluations", "课程评价"], ["following", "关注"], ["followers", "粉丝"]];
const publicProfileTabs: [string, string][] = [["posts", "TA 的动态"], ["market", "TA 的闲置"]];
const profileEmpty: Record<string, {title: string; description: string; to: string; action: string}> = {
  posts: {title: '还没有发布帖子', description: '分享校园日常，发布的内容会出现在这里。', to: '/community', action: '去校园社区'},
  market: {title: '还没有发布闲置', description: '让闲置物品找到需要它的人。', to: '/market', action: '去二手集市'},
  bookmarks: {title: '还没有收藏内容', description: '遇到喜欢的帖子，收藏后就能在这里找到。', to: '/community', action: '浏览校园社区'},
  evaluations: {title: '还没有课程评价', description: '分享上课体验，帮助同学了解课程。', to: '/ratings', action: '浏览课程评价'},
  following: {title: '还没有关注同学', description: '在校园社区发现感兴趣的同学。', to: '/community', action: '去校园社区'},
  followers: {title: '还没有粉丝', description: '分享你的校园生活，让更多同学认识你。', to: '/community', action: '去校园社区'},
};
const publicProfileEmpty: Record<string, {title: string; description: string; to: string; action: string}> = {
  posts: {title: 'TA 还没有发布动态', description: '去校园社区看看其他同学的分享吧。', to: '/community', action: '逛逛校园社区'},
  market: {title: 'TA 还没有发布闲置', description: '去二手集市发现更多校园好物。', to: '/market', action: '逛逛二手集市'},
  following: {title: 'TA 还没有关注同学', description: '在校园社区认识更多同学。', to: '/community', action: '逛逛校园社区'},
  followers: {title: 'TA 还没有粉丝', description: '关注后可更快看到 TA 的校园动态。', to: '/community', action: '逛逛校园社区'},
};

export function Profile() {
  return useMobile() ? <MobileProfile /> : <DesktopProfile />;
}
function MobileProfile() {
  const auth = useAuth(), ui = useUI();
  const store = useAcademic();
  const [params, setParams] = useSearchParams();
  const view = params.get('view') || '';
  const posts = useApi(auth.user ? `/api/user/${auth.user.id}/posts/count` : null);
  if (auth.loading) return <div className="loading-state" role="status">正在加载个人资料…</div>;
  if (!auth.user) return <div className="mobile-profile"><h1>我</h1><section className="mobile-profile-guest"><span className="mobile-profile-avatar"><ServerAvatar name="同学" /></span><h2>欢迎来到沈理校园</h2><p>登录后记录校园日常，管理发布与收藏。</p><button className="btn primary" onClick={auth.login}>登录</button></section><Link className="mobile-service-row" to="/themes"><Icon name="palette" /><b>外观与主题</b><span aria-hidden="true">›</span></Link><Link className="mobile-service-row" to="/feedback"><Icon name="feedback" /><b>我的工单</b><span aria-hidden="true">›</span></Link></div>;
  const user = auth.user;
  if (profileTabs.some(([value]) => value === view)) return <div className="mobile-profile-content"><header className="mobile-page-heading"><button className="mobile-icon-button" aria-label="返回我的主页" onClick={() => setParams({})}><Icon name="arrow" /></button><h1>{profileTabs.find(([value]) => value === view)?.[1]}</h1></header><MyContent key={`${user.id}:${view}`} tab={view} userId={user.id}/></div>;
  type Item = { icon: string; label: string; description: string; to?: string; action?: () => void };
  const groups: { title: string; items: Item[] }[] = [
    ...(['admin', 'super_admin'].includes(user.role) ? [{ title: '管理员', items: [{ icon: 'admin', label: '管理中心', description: '处理反馈、举报与社区治理', to: '/admin' }] }] : []),
    { title: '社区参与', items: [
      { icon: 'file', label: '我的内容', description: '查看发布的帖子与闲置', to: '/profile?view=posts' },
      { icon: 'market', label: '我的集市', description: '查看到期提醒和发布记录', to: '/profile?view=market' },
      { icon: 'bookmark', label: '我的收藏', description: '整理收藏的校园内容', to: '/profile?view=bookmarks' },
      { icon: 'eye-off', label: '屏蔽管理', description: '查看并恢复首页「不看 TA」的同学', action: () => ui.open('屏蔽管理（不看 TA）', <HiddenAuthorsManager />) },
      { icon: 'messages', label: '私信', description: '与同学联系', to: '/messages' },
    ] },
    { title: '教务', items: [
      { icon: 'grades', label: '教务', description: '成绩、学分与本机校园资料', to: '/grades' },
      { icon: 'ratings', label: '课程评价', description: '查看我的评价记录', to: '/profile?view=evaluations' },
      { icon: 'schedule', label: '课表', description: '查看课程与学期安排', to: '/schedule' },
      { icon: 'file', label: '校园资料', description: '导入或导出课表与成绩', action: () => ui.open('本地资料', <AcademicSettings />) },
      { icon: 'toolbox', label: '工具箱', description: '常用校园工具', to: '/toolbox' },
    ] },
    { title: '设置与帮助', items: [
      { icon: 'palette', label: '外观与主题', description: '浏览并应用主题配色、壁纸与字体', to: '/themes' },
      { icon: 'bell', label: '通知', description: '互动回复与系统消息', to: '/notifications' },
      { icon: 'ai', label: 'QQ 助手与社区机器人', description: '绑定我的 QQ，或管理自己部署的机器人', to: '/connected-apps' },
      { icon: 'admin', label: '账号安全', description: '查看绑定信息与修改密码', action: () => ui.open('账号安全', <Security />) },
      { icon: 'file', label: '协议与隐私', description: '阅读并确认当前版本协议', to: '/agreements' },
      { icon: 'admin', label: '隐私与数据', description: '导出数据、管理本地资料', action: () => ui.open('隐私与数据', <><a className="btn" href="/api/user/privacy/export" target="_blank" rel="noreferrer">导出服务器个人数据</a><button className="btn" onClick={() => { store.clearPersonal(); ui.notify('当前页面的校园资料已清除'); ui.close(); }}>清除当前页面校园资料</button><p><Link to="/feedback" onClick={ui.close}>提交数据更正或删除请求</Link></p></>) },
      { icon: 'feedback', label: '我的工单', description: '创建工单、查看处理进度与管理员回复', to: '/feedback' },
      { icon: 'profile', label: '编辑资料', description: '昵称、头像与背景', action: () => ui.open('编辑资料', <EditProfile user={user} />) },
    ] },
  ];
  return <div className="mobile-profile">
    <button className="mobile-profile-identity" aria-label="编辑资料与图片" onClick={() => ui.open('编辑资料', <EditProfile user={user} />)}><span className="mobile-profile-avatar"><ServerAvatar src={user.avatar} animationSrc={user.avatar_animation_url} name={displayName(user.nickname)} /></span><span><b>{displayName(user.nickname)}</b><span className="mobile-profile-badges"><LevelBadge level={userLevel(user)} />{user.credit_score != null && <small>诚信 {user.credit_score}%</small>}</span></span><span aria-hidden="true">›</span></button>
    <section className="mobile-profile-stats" aria-label="我的统计"><Link to="/profile?view=posts"><b>{posts.data?.count ?? posts.data?.total ?? (posts.isPending ? '…' : '—')}</b><span>我的内容</span></Link><Link to="/profile?view=following"><b>{user.following_count ?? '—'}</b><span>关注的人</span></Link><Link to="/profile?view=followers"><b>{user.followers_count ?? '—'}</b><span>关注我的</span></Link></section>
    {posts.error && <button className="link-btn" onClick={() => posts.refetch()}>内容数量加载失败，点击重试</button>}
    {groups.map(group => <section className="mobile-profile-group" key={group.title}><h2>{group.title}</h2><div>{group.items.map(item => {
      const content = <><i><Icon name={item.icon} size={24}/></i><span><b>{item.label}</b><small>{item.description}</small></span><span aria-hidden="true">›</span></>;
      return item.to ? <Link className="mobile-service-row" key={item.label} to={item.to}>{content}</Link> : <button className="mobile-service-row" key={item.label} onClick={item.action}>{content}</button>;
    })}</div></section>)}
    <button className="btn mobile-logout" onClick={auth.logout}>退出登录</button>
  </div>;
}
function DesktopProfile() {
  const auth = useAuth(), ui = useUI(), store = useAcademic();
  const [params] = useSearchParams();
  const view = params.get('view') || '';
  const [tab, setTab] = useState(() => profileTabs.some(([k]) => k === view) ? view : 'posts');
  useEffect(() => {
    if (profileTabs.some(([k]) => k === view)) setTab(view);
  }, [view]);
  const contentId = useId();
  if (auth.loading) return <div className="profile-page"><Head title="我的主页"/><div className="loading-state" role="status">正在加载个人资料…</div></div>;
  if (!auth.user) return <div className="profile-page"><Head title="我的主页" description="记录校园日常，整理个人资料。"/><Empty icon="lock" title="登录后查看个人主页" description="你的发布、收藏和校园资料，在这里集中整理。"><button className="btn primary" onClick={auth.login}>登录</button></Empty></div>;
  const user = auth.user, nickname = displayName(user.nickname);
  const avatar = asset(user.avatar), cover = asset(user.background);
  function openContent(value: string) {
    setTab(value);
    const region = document.getElementById(contentId);
    region?.closest('.profile-content')?.scrollIntoView({block: 'start', behavior: 'instant'});
    region?.focus({preventScroll: true});
  }
  function openPrivacy() {
    ui.open('隐私与本地数据', <><p>校园资料默认仅保留在当前页面会话。扩展中启用的缓存和提醒可在课表连接及提醒设置内清除。</p><a className="btn" href="/api/user/privacy/export" target="_blank" rel="noreferrer">导出服务器个人数据</a><button className="btn" onClick={() => {store.clearPersonal();ui.notify('当前页面的校园资料已清除');ui.close()}}>清除当前页面校园资料</button><p><Link to="/feedback" onClick={ui.close}>提交数据更正或删除请求</Link></p></>);
  }
  const stats = typeof user.total_likes_received === 'number' || typeof user.following_count === 'number' || typeof user.followers_count === 'number';
  return <div className="profile-page">
    <h1 className="sr-only">我的主页</h1>
    <div className="profile-layout">
      <div className="profile-side">
        {/* 资料海报：宽屏时封面按原比例做成竖版海报，资料与操作居中排在下方；窄屏退回横幅。封面不裁切，同图模糊铺底补足留白 */}
        <section className="panel profile-card" aria-label="个人资料">
          <div className={`profile-cover-wrap${cover ? '' : ' is-empty'}`}>
            {cover ? <>
              <img className="profile-cover-backdrop" src={cover} alt="" aria-hidden="true"/>
              <ProfilePhoto key={`${user.id}:${cover}`} src={cover} cover/>
            </> : <div className="profile-cover-empty"><p>用一张照片，记录校园里的自己。</p><button className="btn" onClick={() => ui.open('编辑资料', <EditProfile user={user}/>)}><Icon name="plus" size={16}/>添加主页封面</button></div>}
          </div>
          <div className="profile-card-body">
            <div className="profile-identity">
              <div className="profile-avatar"><ProfilePhoto key={`${user.id}:${avatar}`} src={avatar} animationSrc={user.avatar_animation_url} name={nickname}/></div>
              <div className="profile-name"><div className="profile-name-heading"><h2 title={nickname}>{nickname}</h2>{!isAiBotUser(user) && <LevelBadge className="profile-level" level={userLevel(user)}/>}</div><AiBotIdentity user={user}/><span className="profile-account">账号 #{user.id}</span></div>
              <div className="profile-actions">
                <button className="btn primary profile-edit" aria-label="编辑资料与图片" onClick={() => ui.open('编辑资料', <EditProfile user={user}/>)}><Icon name="profile" size={16}/>编辑资料</button>
                <button className="btn" onClick={() => ui.open('账号安全', <Security/>)}><Icon name="admin" size={16}/>账号安全</button>
              </div>
            </div>
            {(user.bio || stats) && <div className="profile-summary">
              {user.bio && <p className="profile-description">{user.bio}</p>}
              {stats && <div className="profile-social" aria-label="个人互动统计">
                {typeof user.total_likes_received === 'number' && <span className="profile-likes"><b>{user.total_likes_received}</b><span>获赞</span></span>}
                {typeof user.following_count === 'number' && <button onClick={() => openContent('following')}><b>{user.following_count}</b><span>关注</span></button>}
                {typeof user.followers_count === 'number' && <button onClick={() => openContent('followers')}><b>{user.followers_count}</b><span>粉丝</span></button>}
              </div>}
            </div>}
          </div>
        </section>
        <aside className="panel profile-tools" aria-label="个人工具">
          <h2>资料与设置</h2>
          <Link className="profile-tool" to="/connected-apps"><span className="profile-tool-icon"><Icon name="ai"/></span><span><b>QQ 助手与社区机器人</b><small>绑定我的 QQ，或管理自己部署的机器人</small></span><span className="profile-tool-arrow" aria-hidden="true">›</span></Link>
          <button className="profile-tool" aria-label="屏蔽管理" onClick={() => ui.open('屏蔽管理（不看 TA）', <HiddenAuthorsManager/>)}><span className="profile-tool-icon"><Icon name="eye-off"/></span><span><b>屏蔽管理</b><small>查看并恢复首页「不看 TA」的同学</small></span><span className="profile-tool-arrow" aria-hidden="true">›</span></button>
          <button className="profile-tool" aria-label="导入与导出校园资料" onClick={() => ui.open('本地资料', <AcademicSettings/>)}><span className="profile-tool-icon"><Icon name="grades"/></span><span><b>校园资料</b><small>导入或导出课表与成绩</small></span><span className="profile-tool-arrow" aria-hidden="true">›</span></button>
          <button className="profile-tool" aria-label="隐私与数据管理" onClick={openPrivacy}><span className="profile-tool-icon"><Icon name="admin"/></span><span><b>隐私与数据</b><small>导出数据、管理本地资料</small></span><span className="profile-tool-arrow" aria-hidden="true">›</span></button>
          <Link className="profile-tool" to="/agreements"><span className="profile-tool-icon"><Icon name="file"/></span><span><b>协议与隐私</b><small>阅读并确认当前版本协议</small></span><span className="profile-tool-arrow" aria-hidden="true">›</span></Link>
          <button className="profile-tool profile-tool-logout" aria-label="退出登录" onClick={auth.logout}><span className="profile-tool-icon"><Icon name="logout"/></span><span><b>退出登录</b><small>退出当前浏览器中的账号</small></span></button>
        </aside>
      </div>
      <div className="profile-content"><div className="profile-content-tabs"><ProfileTabs value={tab} onChange={setTab} contentId={contentId}/></div>
      <section id={contentId} className="profile-content-region" role="tabpanel" aria-labelledby={`${contentId}-${tab}`} tabIndex={0}><MyContent key={tab} tab={tab} userId={user.id}/></section></div>
    </div>
  </div>;
}

function ProfileTabs({value, onChange, contentId, items = profileTabs}: {value: string; onChange: (value: string) => void; contentId: string; items?: [string, string][]}) {
  // 桌面端选中标签由滑动指示器标出（样式见 desktop-refresh.css）
  const tablist = useSlidingIndicator<HTMLDivElement>('.tab.active');
  function navigate(event: KeyboardEvent<HTMLButtonElement>, index: number) {
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
    let next: number;
    switch (event.key) {
      case 'ArrowRight': next = (index + 1) % items.length; break;
      case 'ArrowLeft': next = (index + items.length - 1) % items.length; break;
      case 'Home': next = 0; break;
      case 'End': next = items.length - 1; break;
      default: return;
    }
    event.preventDefault();
    onChange(items[next][0]);
    const button = event.currentTarget.parentElement?.querySelectorAll<HTMLButtonElement>('[role="tab"]')[next];
    button?.focus({preventScroll: true});
    button?.scrollIntoView({block: 'nearest', inline: 'nearest', behavior: 'instant'});
  }
  return <div className="tabs" role="tablist" aria-label="个人内容" ref={tablist}>{items.map(([key, label], index) => <button key={key} id={`${contentId}-${key}`} className={`tab ${value === key ? 'active' : ''}`} role="tab" aria-selected={value === key} aria-controls={contentId} tabIndex={value === key ? 0 : -1} onClick={event => {onChange(key);event.currentTarget.scrollIntoView({block: 'nearest', inline: 'nearest', behavior: 'instant'})}} onKeyDown={event => navigate(event, index)}>{label}</button>)}</div>;
}

function ProfilePhoto({src, animationSrc, name = '', cover = false}: {src?: string; animationSrc?: string; name?: string; cover?: boolean}) {
  const ui = useUI();
  const [failed, setFailed] = useState(false), [loaded, setLoaded] = useState(false);
  const label = cover ? '完整封面' : '头像';
  const fallback = <span className="profile-avatar-fallback" role="img" aria-label={`${name}的头像`}>{Array.from(name)[0] || '同'}</span>;
  if (!src) return cover ? null : fallback;
  return <button type="button" className="profile-photo-button" aria-label={failed ? `${label}加载失败，点击重试` : `查看${label}`} title={failed ? '图片加载失败，点击重试' : `查看${label}`} onClick={() => failed ? setFailed(false) : ui.open(cover ? '个人封面' : '头像', <ProfileImagePreview src={src} label={label}/>)}>
    {!cover && animationSrc
      ? <ServerAvatar src={src} animationSrc={animationSrc} name={name} fallback={fallback} />
      : failed ? cover ? <span className="profile-photo-error">封面加载失败 · 点击重试</span> : fallback : <img src={src} alt={cover ? '个人封面' : `${name}的头像`} onLoad={() => setLoaded(true)} onError={() => setFailed(true)}/>}
    {cover && !failed && !loaded && <span className="profile-photo-loading" role="status">正在加载封面…</span>}
    {cover && !failed && loaded && <span className="profile-photo-hint"><Icon name="search" size={14}/>查看完整封面</span>}
  </button>;
}

function ProfileImagePreview({src, label}: {src: string; label: string}) {
  const [failed, setFailed] = useState(false);
  return <div className="profile-image-preview">
    <div className="profile-image-stage">{failed ? <Empty title="图片暂时无法加载" description="请重试，或打开原图查看。"><button className="btn" onClick={() => setFailed(false)}>重试</button></Empty> : <img src={src} alt={label} onError={() => setFailed(true)}/>}</div>
    <a className="btn" href={src} target="_blank" rel="noreferrer">打开原图<Icon name="search" size={16}/></a>
  </div>;
}
async function avatarGifPreviewError(file: File): Promise<string> {
  if (file.size > 3 * 1024 * 1024) return 'GIF 头像不能超过 3 MiB';
  const header = new Uint8Array(await file.slice(0, 10).arrayBuffer());
  const signature = String.fromCharCode(...header.subarray(0, 6));
  if (header.length < 10 || (signature !== 'GIF87a' && signature !== 'GIF89a')) return '请选择 GIF 文件';
  const width = header[6] + header[7] * 256, height = header[8] + header[9] * 256;
  return width > 0 && height > 0 && Math.max(width, height) <= 512
    ? ''
    : 'GIF 头像最长边不能超过 512 像素';
}

function EditProfile({user}: {user: Entity}) {
  const ui = useUI();
  const qc = useQueryClient();
  const [isCurrent] = useState(captureAuthSession);
  const saving = useRef(false);
  const savedProfile = useRef({nickname: user.nickname, gender: user.gender || ''});
  const [savedItems, setSavedItems] = useState<string[]>([]);
  const [submitting, setSubmitting] = useState(false);
  useDialogCloseGuard(() => !saving.current);
  const stillCurrent = () => {
    if (!isCurrent()) throw new ApiError(409, 'auth_session_changed', '账号已切换，请重新编辑资料');
  };

  const minLevel = Number(user.avatar_animation_min_level || 0);
  const canAnimate = minLevel > 0 && userLevel(user) >= minLevel;
  const staticInput = useRef<HTMLInputElement>(null), gifInput = useRef<HTMLInputElement>(null);
  const backgroundInput = useRef<HTMLInputElement>(null);
  const [gif, setGif] = useState<File>();
  const [preview, setPreview] = useState({url: '', error: '', loaded: false});
  useEffect(() => {
    if (!gif) return;
    let current = true, url = '';
    void avatarGifPreviewError(gif).then(error => {
      if (!current) return;
      if (!error) url = URL.createObjectURL(gif);
      setPreview({url, error, loaded: false});
    }, () => {
      if (current) setPreview({url: '', error: '读取 GIF 失败，请重新选择', loaded: false});
    });
    return () => {
      current = false;
      if (url) URL.revokeObjectURL(url);
    };
  }, [gif]);

  function selectGif(file: File | undefined) {
    if (file && staticInput.current) staticInput.current.value = '';
    setGif(file);
    setPreview({url: '', error: '', loaded: false});
  }

  async function saveProfile(values: Entity, form: FormData) {
    stillCurrent();
    saving.current = true;
    setSubmitting(true);
    setSavedItems([]);
    const selfKey = ['api', '/api/user/profile'];
    let refreshProfile = false;
    const saved: string[] = [];
    const failures: string[] = [];
    let formError: ApiError | undefined;

    async function updateCachedProfile(fields: Entity) {
      // 停止保存前发出的资料请求，避免旧快照盖住刚确认的结果。
      await qc.cancelQueries({queryKey: selfKey, exact: true});
      stillCurrent();
      qc.setQueryData<Entity>(selfKey, current => {
        const profile = entity(current, 'user', 'data');
        return profile.id === user.id ? {...profile, ...fields} : current;
      });
    }

    async function saveItem(label: string, action: () => Promise<void>) {
      stillCurrent();
      try {
        await action();
        stillCurrent();
        saved.push(label);
        setSavedItems([...saved]);
      } catch (error) {
        stillCurrent();
        failures.push(`${label}保存失败，${errorText(error)}`);
        if (error instanceof ApiError && ['legal_consent_required', 'community_rules_required'].includes(error.code)) {
          formError ??= error;
        }
      }
    }

    try {
      const avatar = gif || form.get('avatar');
      if (avatar instanceof File && avatar.size) {
        await saveItem('头像', async () => {
          const url = await upload(avatar);
          stillCurrent();
          const stored = await write('/api/user/avatar', {avatar: url}, 'PUT');
          if (typeof stored.avatar === 'string' && typeof stored.avatar_animation_url === 'string') {
            await updateCachedProfile({avatar: stored.avatar, avatar_animation_url: stored.avatar_animation_url});
          } else {
            // 旧服务的保存响应只有消息，后续刷新独立于提交结果。
            refreshProfile = true;
          }
          stillCurrent();
          if (staticInput.current) staticInput.current.value = '';
          if (gifInput.current) gifInput.current.value = '';
          selectGif(undefined);
        });
      }
      const details = {nickname: String(values.nickname).trim(), gender: String(values.gender)};
      if (details.nickname !== savedProfile.current.nickname || details.gender !== savedProfile.current.gender) {
        await saveItem('昵称和性别', async () => {
          const stored = await write('/api/user/profile', details, 'PUT');
          await updateCachedProfile({nickname: stored.nickname, gender: stored.gender});
          savedProfile.current = details;
        });
      }
      const background = form.get('background');
      if (background instanceof File && background.size) {
        await saveItem('背景', async () => {
          const url = await upload(background);
          stillCurrent();
          const stored = await write('/api/user/background', {background: url}, 'PUT');
          await updateCachedProfile({background: stored.background, background_preview_url: stored.background_preview_url});
          if (backgroundInput.current) backgroundInput.current.value = '';
        });
      }
      stillCurrent();
      if (saved.length) {
        void qc.invalidateQueries({
          queryKey: ['api'],
          predicate: query => refreshProfile || query.queryKey[1] !== selfKey[1],
        });
      }
      if (failures.length) {
        const message = failures.join('。');
        throw formError ? new ApiError(formError.status, formError.code, message) : new Error(message);
      }
      ui.notify(saved.length ? `${saved.join('、')}已保存` : '资料无需更新');
      ui.close();
    } finally {
      saving.current = false;
      setSubmitting(false);
    }
  }

  return <Form fields={[
    {name: 'nickname', label: '昵称', value: user.nickname, required: true},
    {name: 'gender', label: '性别', value: user.gender || '', options: [['', '不公开'], ['male', '男'], ['female', '女']]},
  ]} submitDisabled={Boolean(gif && (!preview.loaded || preview.error))} onSubmit={saveProfile}>
    <label className="field">更新头像
      <span className="file-field">
        <b>选择文件</b><small>JPG、PNG</small>
        <input ref={staticInput} className="file-upload-input" type="file" name="avatar"
          accept="image/jpeg,image/png" disabled={submitting} onChange={() => {
            if (gifInput.current) gifInput.current.value = '';
            selectGif(undefined);
          }} />
      </span>
    </label>
    {minLevel > 0 && <label className="field">动态头像
      {canAnimate ? <span className="file-field">
        <b>选择 GIF</b><small>3 MiB 以内 · 最长边 512 像素 · 最多 60 帧</small>
        <input ref={gifInput} className="file-upload-input" type="file" accept="image/gif,.gif" aria-label="选择 GIF" disabled={submitting}
          onChange={event => selectGif(event.currentTarget.files?.[0])} />
      </span> : <small className="muted">Lv.{minLevel} 解锁 · {user.exp ?? 0}/{userLevelThresholds[minLevel - 1]} 经验</small>}
    </label>}
    {gif && <div className="avatar-gif-preview">
      {preview.url && !preview.error && <img src={preview.url} alt="动态头像预览"
        onLoad={() => setPreview(value => ({...value, loaded: true}))}
        onError={() => setPreview(value => ({...value, error: 'GIF 无法预览，请重新选择'}))} />}
      {preview.error ? <p role="alert" className="field-error">{preview.error}</p>
        : !preview.loaded && <span role="status">正在读取 GIF…</span>}
      <button className="link-btn" type="button" disabled={submitting} onClick={() => {
        if (gifInput.current) gifInput.current.value = '';
        selectGif(undefined);
      }}>移除 GIF</button>
    </div>}
    <label className="field">更新背景
      <span className="file-field">
        <b>选择文件</b><small>主页封面</small>
        <input ref={backgroundInput} className="file-upload-input" type="file" name="background" disabled={submitting} />
      </span>
    </label>
    {savedItems.length > 0 && <p role="status">{savedItems.join('、')}已保存</p>}
  </Form>;
}
function MyContent({tab,userId,self=true}:{tab:string;userId:number;self?:boolean}){
  const ui=useUI(),auth=useAuth(),location=useLocation();
  const path=tab==='bookmarks'?'/api/user/bookmarks':tab==='evaluations'?'/api/user/course-evaluations':tab==='market'?`/api/user/${userId}/market-posts?post_type=all`:`/api/user/${userId}/${tab}`;
  const q=useApi(self&&tab==='market'?null:path);const people=['following','followers'].includes(tab);
  const rawItems=rows(q.data,'users','following','followers');
  const items=!self&&tab==='posts'?rawItems.filter(x=>Number((x.post||x)?.board_id)!==2):rawItems;
  const empty=(self?profileEmpty:publicProfileEmpty)[tab]||(self?profileEmpty.posts:publicProfileEmpty.posts);
  if(self&&tab==='market') return <MyMarketContent key={userId} userId={userId}/>;
  if (!q.isPending && !q.error && !items.length) return <Empty title={empty.title} description={empty.description}><Link className="btn profile-empty-action" to={empty.to}>{empty.action}</Link></Empty>;
  const back={from:location.pathname+location.search};
  return <QueryState query={q}><div className={tab==='market'&&!self?'market-grid':`profile-feed ${people||tab==='evaluations'?'panel':''}`}>{items.map(x=>{
    if(people){
      const name=displayName(x.nickname),href=userHref(x.id,auth.user?.id);
      const inner=<><span className="avatar user-list-avatar"><ServerAvatar src={x.avatar} name={name}/></span><div className="list-main"><div className="user-list-name"><b>{name}</b>{!isAiBotUser(x) && <LevelBadge className="author-level" level={userLevel(x)}/>}</div><AiBotIdentity user={x}/></div></>;
      return <div className="list-row user-list-row" key={x.id}>{href?<Link className="user-list-link" to={href} state={back}>{inner}</Link>:<div className="user-list-link">{inner}</div>}{self&&tab==='following'&&<button className="btn" onClick={()=>void ui.act(()=>write(`/api/user/${x.id}/follow`,{},'DELETE'),'已取消关注')}>取消关注</button>}</div>;
    }
    if(tab==='evaluations')return <div className="list-row" key={x.id}><div className="list-main"><b>{x.subject_name||x.course_name||'课程评价'}</b><p>{x.status} · {x.comment||x.content}</p></div></div>;
    return <PostCard key={x.id} post={x.post||x} market={tab==='market'&&!self}/>;
  })}</div></QueryState>;
}

function MyMarketContent({userId}: {userId:number}) {
  const [params, setParams] = useSearchParams();
  const pending = params.get('market_scope') !== 'all';
  const [page, setPage] = useState(1);
  const limit = 20;
  const path = '/api/user/' + userId + '/market-posts?post_type=all&limit=' + limit + '&page=' + page + (pending ? '&pending=1' : '');
  const q = useApi(path);
  const posts = rows(q.data, 'items');
  const total = Number(q.data?.total ?? posts.length);
  return <>
    <Tabs tabs={[['pending', '待处理'], ['all', '全部发布']]} value={pending ? 'pending' : 'all'} onChange={value => {
      const next = new URLSearchParams(params);
      next.set('view', 'market');
      if (value === 'all') next.set('market_scope', 'all');
      else next.delete('market_scope');
      setParams(next, {replace: true});
      setPage(1);
    }}/>
    <QueryState query={q}>
      {posts.length ? <div className="profile-feed">{posts.map(post => <PostCard key={post.id} post={post}/>)}</div>
        : <Empty title={pending ? '暂无待处理发布' : '还没有发布'} description={pending ? '已过期和三天内到期的集市发布会显示在这里。' : undefined}/>}
      <Pagination page={page} hasMore={page * limit < total} onChange={setPage}/>
    </QueryState>
  </>;
}

export function PublicProfile() {
  const { id } = useParams();
  const targetId = Number(id);
  const auth = useAuth(), ui = useUI(), mobile = useMobile();
  const location = useLocation(), navigate = useNavigate();
  const [params] = useSearchParams();
  const view = params.get('view') || '';
  const [tab, setTab] = useState(() => publicProfileTabs.some(([k]) => k === view) ? view : 'posts');
  const [pendingFollow, setPendingFollow] = useState(false);
  const lock = useRef(false);
  const contentId = useId();
  useEffect(() => {
    setTab(publicProfileTabs.some(([k]) => k === view) ? view : 'posts');
  }, [targetId, view]);
  const validId = Number.isInteger(targetId) && targetId > 0;
  const isSelf = validId && !auth.loading && auth.user?.id === targetId;
  const q = useApi(validId && !isSelf ? `/api/user/${targetId}` : null);
  if (!validId) return <div className="profile-page"><Empty title="找不到这位同学" description="用户地址无效或已失效。"><Link className="btn primary" to="/community">返回校园社区</Link></Empty></div>;
  if (isSelf) return <Navigate to={view ? `/profile?view=${encodeURIComponent(view)}` : "/profile"} replace />;
  const user = entity(q.data, 'user', 'data');
  const nickname = displayName(user.nickname);
  const avatar = asset(user.avatar), cover = asset(user.background || user.background_preview_url);
  const followed = Boolean(user.is_following);
  const from = typeof (location.state as { from?: unknown } | null)?.from === 'string' ? (location.state as { from: string }).from : '';
  const goBack = () => from ? navigate(-1) : navigate('/community');
  async function toggleFollow() {
    if (lock.current || !auth.requireUser()) return;
    lock.current = true;
    setPendingFollow(true);
    try {
      if (await ui.act(() => write(`/api/user/${targetId}/follow`, {}, followed ? 'DELETE' : 'POST'), followed ? '已取消关注' : '已关注')) {
        await q.refetch();
      }
    } finally {
      lock.current = false;
      setPendingFollow(false);
    }
  }
  function openContent(value: string) {
    setTab(value);
    const region = document.getElementById(contentId);
    region?.closest('.profile-content')?.scrollIntoView({ block: 'start', behavior: 'instant' });
    region?.focus({ preventScroll: true });
  }
  if (mobile) {
    return <div className="mobile-profile public-user-mobile">
      <header className="mobile-page-heading">
        <button className="mobile-icon-button" aria-label="返回上一页" onClick={goBack}><Icon name="arrow" /></button>
        <h1>{q.data ? `${nickname} 的主页` : '同学主页'}</h1>
      </header>
      <QueryState query={q}>
        <section className="mobile-profile-identity public-mobile-card">
          <span className="mobile-profile-avatar"><ServerAvatar src={user.avatar} animationSrc={user.avatar_animation_url} name={nickname} /></span>
          <span>
            <b>{nickname}</b>
            <span className="mobile-profile-badges"><LevelBadge level={userLevel(user)} />{user.credit_score != null && <small>信用分 {user.credit_score}</small>}</span>
            <AiBotIdentity user={user} />
          </span>
          <button type="button" className={`btn ${followed ? '' : 'primary'}`} disabled={pendingFollow} aria-pressed={followed} aria-busy={pendingFollow} onClick={() => void toggleFollow()}>{followed ? '已关注' : '关注'}</button>
        </section>
        {user.bio && <p className="public-mobile-bio">{user.bio}</p>}
        <section className="mobile-profile-stats" aria-label="互动统计">
          <span><b>{user.total_likes_received ?? 0}</b><span>获赞</span></span>
          <span><b>{user.following_count ?? 0}</b><span>关注</span></span>
          <span><b>{user.followers_count ?? 0}</b><span>粉丝</span></span>
        </section>
        <Tabs tabs={publicProfileTabs} value={tab} onChange={setTab} />
        <MyContent key={`${targetId}:${tab}`} tab={tab} userId={targetId} self={false} />
      </QueryState>
    </div>;
  }
  const stats = typeof user.total_likes_received === 'number' || typeof user.following_count === 'number' || typeof user.followers_count === 'number';
  return <div className="profile-page public-profile-page">
    <div className="public-profile-bar">
      <button type="button" className="btn post-back" onClick={goBack}><Icon name="arrow" size={16} />返回</button>
      <span className="muted">同学主页</span>
    </div>
    <QueryState query={q}>
      <h1 className="sr-only">{nickname} 的主页</h1>
      <div className="profile-layout">
        <div className="profile-side">
          <section className="panel profile-card" aria-label="同学资料">
            <div className={`profile-cover-wrap${cover ? '' : ' is-empty is-public-empty'}`}>
              {cover ? <>
                <img className="profile-cover-backdrop" src={cover} alt="" aria-hidden="true" />
                <ProfilePhoto key={`${user.id}:${cover}`} src={cover} cover />
              </> : <div className="profile-cover-default" aria-hidden="true"><Icon name="campus" size={28} /></div>}
            </div>
            <div className="profile-card-body">
              <div className="profile-identity">
                <div className="profile-avatar"><ProfilePhoto key={`${user.id}:${avatar}`} src={avatar} animationSrc={user.avatar_animation_url} name={nickname} /></div>
                <div className="profile-name">
                  <div className="profile-name-heading"><h2 title={nickname}>{nickname}</h2>{!isAiBotUser(user) && <LevelBadge className="profile-level" level={userLevel(user)} />}</div>
                  <AiBotIdentity user={user} />
                  <span className="profile-account">{user.credit_score != null ? `信用分 ${user.credit_score} · ` : ''}UID {user.id}</span>
                </div>
                <div className="profile-actions public-profile-actions">
                  <button type="button" className={`btn ${followed ? '' : 'primary'}`} disabled={pendingFollow} aria-pressed={followed} aria-busy={pendingFollow} onClick={() => void toggleFollow()}>
                    <Icon name={followed ? 'check' : 'plus'} size={16} />{followed ? '已关注' : '关注 TA'}
                  </button>
                </div>
              </div>
              {(user.bio || stats) && <div className="profile-summary">
                {user.bio && <p className="profile-description">{user.bio}</p>}
                {stats && <div className="profile-social" aria-label="同学互动统计">
                  {typeof user.total_likes_received === 'number' && <span className="profile-likes"><b>{user.total_likes_received}</b><span>获赞</span></span>}
                  {typeof user.following_count === 'number' && <span className="profile-likes"><b>{user.following_count}</b><span>关注</span></span>}
                  {typeof user.followers_count === 'number' && <span className="profile-likes"><b>{user.followers_count}</b><span>粉丝</span></span>}
                </div>}
              </div>}
            </div>
          </section>
        </div>
        <div className="profile-content">
          <div className="profile-content-tabs"><ProfileTabs value={tab} onChange={setTab} contentId={contentId} items={publicProfileTabs} /></div>
          <section id={contentId} className="profile-content-region" role="tabpanel" aria-labelledby={`${contentId}-${tab}`} tabIndex={0}>
            <MyContent key={`${targetId}:${tab}`} tab={tab} userId={targetId} self={false} />
          </section>
        </div>
      </div>
    </QueryState>
  </div>;
}
function HiddenAuthorsManager() {
  const q = useApi('/api/feed/hidden-authors');
  const ui = useUI(), auth = useAuth();
  const items = rows(q.data, 'authors');
  return <QueryState query={q}>
    <p className="muted">被标记「不看 TA」的同学不会出现在首页推荐、最新、关注与热门信息流中，恢复后立即重新展示。</p>
    {!items.length ? <Empty icon="eye-off" title="没有屏蔽的同学" description="在信息流帖子右上角选择「不看 TA」后，可在这里集中查看或恢复。" /> : <div className="data-list">{items.map((item) => {
      const authorId = Number(item.author_id || item.id);
      const name = displayName(item.nickname);
      const href = userHref(authorId, auth.user?.id, item.nickname);
      const inner = <><span className="avatar user-list-avatar"><ServerAvatar src={item.avatar} name={name} /></span><div className="list-main"><div className="user-list-name"><b>{name}</b></div>{item.hidden_at && <span className="muted">设置于 {time(item.hidden_at)}</span>}</div></>;
      return <div className="list-row user-list-row" key={authorId}>
        {href ? <Link className="user-list-link" to={href} onClick={ui.close}>{inner}</Link> : <div className="user-list-link">{inner}</div>}
        <button type="button" className="btn" onClick={() => void ui.act(async () => {
          await feedFeedbackApi.restoreAuthor(authorId);
          if (auth.user) clearDismissed(auth.user.id, { kind: 'author', authorId, postId: 0, authorName: name });
          await q.refetch();
        }, `已恢复显示 ${name} 的帖子`)}>恢复显示</button>
      </div>;
    })}</div>}
  </QueryState>;
}
function Security(){const q=useApi('/api/user/account-security'),ui=useUI(),auth=useAuth();return <QueryState query={q}><p>绑定邮箱：{q.data?.email_masked||q.data?.email||'未绑定'}</p><Form fields={[{name:'old_password',label:'当前密码',type:'password',required:true},{name:'new_password',label:'新密码（8–32 位）',type:'password',required:true,autoComplete:'new-password'}]} submit="修改密码" onSubmit={async values=>{const userId=auth.user?.id;await write('/api/change_password',values);let message='密码已修改，请按服务器状态重新登录';if(userId)try{await forgetSavedPasswords({userId})}catch{message='密码已修改，本机旧密码未能清理，请移除对应记录'}ui.notify(message);ui.close()}}/></QueryState>}
