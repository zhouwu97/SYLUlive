# 沈理校园 (SYLUlive) Backend API Documentation

本文件旨在提供沈理校园后端的 HTTP API 接口概览。所有的接口均基于 RESTful 风格设计，通过 JSON 格式进行数据交互。

## 应用更新与测试通道

| 方法与路径 | 权限 | 说明 |
| --- | --- | --- |
| `GET /api/app/update` | 公开 | Query 或 `X-App-*` 请求头提供 `platform`、`channel`、`version_name`、`version_code`；平台为 `android`／`ohos`，通道为 `stable`／`beta` |
| `GET/HEAD /api/app/releases/:id/download` | 公开 | 仅已发布记录可下载；沿用 Range、完整性与撤回校验 |
| `GET/POST /api/super/app-releases` | 超级管理员 | 列表／上传草稿；multipart 的 `channel` 缺省 `stable`，可选 `beta` |
| `GET/PATCH/DELETE /api/super/app-releases/:id` | 超级管理员 | 查看／修改草稿或正式版最低支持构建号／删除未发布草稿；平台、通道、包体与构建号不可修改 |
| `POST /api/super/app-releases/:id/publish` | 超级管理员 | 显式发布已校验的草稿 |
| `POST /api/super/app-releases/:id/withdraw` | 超级管理员 | 停止新下载；Beta 可全部下架，正式通道保留可用回退版本 |

更新响应新增 `channel`，表示目标版本所属通道。`stable` 只返回正式版并执行既有构建号与最低支持策略；`beta` 只返回测试版下载信息，不比较当前构建号、不回退正式版。已发布 Beta 的 `update_available=true`、`update_type=optional` 仅表示下载入口可用，客户端独立保存，不进入应用内更新或安装流程。创建 Beta 时最低支持构建号规范化为 1，不能提高。对应通道没有已发布版本时返回 `update_available=false`。客户端始终另查 `stable`，其强制更新优先。其余版本字段、交付方式和错误码沿用既有协议。完整功能边界见[应用更新通道契约](../docs/design/app-update-channels.md)，发布入口见[发布手册](../docs/ops/app-release.md)。

## 应用静态资源

`GET/HEAD /api/app/assets/v1/{filename}` 公开提供校园平面图 `map.png`、`wallpaper_custom_01.png`、`tablet_default_landscape.png`、`bg-mobile.webp` 和 `NotoSansCJKsc-Regular.otf`，支持 Range 请求。目录及其他文件名返回 404。响应允许缓存一年，同一版本的文件内容固定。

资源从 `server/static/app-assets/v1/` 嵌入 Go 二进制，随服务部署。先验证上述五个地址可用，再分发依赖它们的客户端。更新资源时保留旧版路径，供已发布的客户端继续下载。

## 安全中心预警来源

`GET /api/admin/security/events` 与 `GET /api/admin/security/events/:id` 延续管理员鉴权；普通用户不可访问。`source_key` 仍只提供给超级管理员，用于既有 HMAC 来源封禁。

需处置预警的账号／邮箱目标新增可选 `target_account` 和 `target_account_status`，管理员列表和详情按相同口径返回实际提交的完整登录名，不要求目标已经注册。目标由 `security_events.target_account_ciphertext` 的 AES-GCM 密文解密，且必须与事件 HMAC 摘要一致；`available` 表示读取成功，`unavailable` 表示密钥或密文异常。升级前无密文的登录暴力尝试可从现有 active 账号邮箱精确核对，成功标为 `matched`；无法核对标为 `not_recorded`，客户端明确提示历史完整值无法还原。不属于账号／邮箱预警的事件省略状态。`target_masked` 保留原值，旧客户端仍可读取。普通用户接口、通用事件 JSON、外发邮件和日志不返回完整目标。

预警新增 `source_ip`、`source_ip_status`、`source_region`、`source_region_status`。IP 仅在可信来源且该预警已保存有效密文时返回，状态为 `available`；`not_recorded` 表示历史记录或普通审计未记录 IP，`untrusted` 表示来源归因不可信，`unavailable` 表示密文无法读取。归属地是国家／省／市的离线查询结果，不含经纬度；状态为 `resolved`、`private`、`local`、`reserved`、`unknown`、`database_unavailable` 或 `database_error`。缺少 IP 时不猜测归属地。

列表继续返回 `items`、`total`、`page`、`limit`，客户端支持加载后续页及失败重试。统计接口 `protection.security_ip_location` 和 `security_ip_location_note` 报告本地 IPv4／IPv6 库是否可用。数据库缺失只影响归属地，不能伪装为归属地正常，也不阻断事件采集。

## 基础信息

账号风险封禁在正确密码登录、会话刷新和已登录请求中返回 HTTP 403、`code=account_banned`，`error` 说明风险、临时到期时间或永久封禁以及申诉邮箱 `3170305904@qq.com`。登录与刷新响应另含 `banned_until`。错误密码沿用原有错误及限流规则。临时期限按 UTC+8 显示，到期自动恢复正常认证，永久封禁须由维护者解除。已撤销的历史凭据继续失效。App 登录界面按错误码显示“账号已封禁”弹窗及邮箱申诉入口。

- **基础路由 (Base URL)**: `/api`
- **内容类型 (Content-Type)**: `application/json` (除文件上传外)
- **鉴权方式 (Authentication)**: 大部分接口依赖 JWT 进行鉴权，通过 `Authorization: Bearer <token>` 传递。

### 身份与写入重试

- 必需登录的接口在当前请求核验签名、账号、角色、令牌版本和适用的协议状态。令牌带 `session_id` 时还要求该用户的同一设备会话族仍有效。撤销先于本次鉴权查询提交时，旧设备请求返回 401。账号风险封禁或强制协议限制返回 403。身份数据读取失败返回 503。公开接口的可选登录校验未通过时按访客处理。
- 接入通用 `Idempotency-Key` 的写请求先通过路由的登录、角色和社区规则检查。登录账号、键、方法与完整路径定位同一操作，正文指纹区分内容。角色变化不产生新操作。取得写入名额或准备重放时再次查库，等待期间退出、权限或协议失效会阻止执行和重放。
- 每个登录账号限 1,000 条未到期记录。旧版反馈的匿名请求按来源 IP 区分重试，单个匿名来源限 240 条未到期记录，所有匿名来源合计限 1,000 条，变更 UA 或未通过验证的凭据不会增加总额。新键超额返回 429 `idempotency_scope_limit`，已有键仍能查询。匿名超额日志 `IDEMPOTENCY_QUOTA` 的 `bucket` 按 `anonymous_source` 和 `anonymous_global` 区分单来源及全局容量告警，不记录来源标识。记录自占位起 24 小时到期，按批清理。超过该时限须先核对实际业务结果。
- 登录、验证码、刷新、密码、绑定及授权等凭据接口不缓存通用回执。教务配置、集成草稿、表情和主题投稿等自行保存结果的接口沿用各自契约。教师及课程合并的只读预览每次重新计算。

| 重试结果 | 调用方处理 |
| --- | --- |
| `Idempotency-Replay: true` | 接收原状态码和原正文。课程评价、工单、评论、私信和日历等先复核资源归属、可见性或成员资格。通知已读等返回路由授权范围内的原确认消息。原接口返回 204 时仍无正文。 |
| 409 `idempotency_request_in_progress` | 尚未取得结果。等待预算为 30 秒，覆盖数据库查询和锁竞争。稍后使用同一请求和原键重试。 |
| 409 `idempotency_result_unavailable` | 写入已完成。敏感或未开放正文重放、旧记录缺少正文、无法定位资源或正文超过 256 KiB 时先查业务详情。没有可用 JSON 时不返回空的成功回执。 |
| 403 `idempotency_replay_forbidden` | 当前不可读取原结果，不返回原文。 |
| 409 `idempotency_request_failed`、`idempotency_request_expired` | 上次结果未知。先查业务记录，不自动换键重发。 |
| 409 `idempotency_legacy_conflict`、`idempotency_key_reused` | 旧版指纹无法匹配，或新版同键对应不同内容。核对原记录与当前请求，禁止把冲突自动改为新操作。 |

### 社区页面上下文（只读增量）

现有 `POST /api/ai/runs` 的 `context.context_refs` 增加 `post`、`reply` 两种引用，ID 为十进制字符串。仅在服务端开启 `AI_COMMUNITY_READ_ENABLED` 且相应读取工具已注册时接受；继续使用当前 JWT 身份和现有 AI 额度。

~~~json
{
  "client_request_id": "7ad76984-81e7-45fd-b4c8-f5c7319f971b",
  "message": "请阅读这条讨论，概括大家的意见",
  "context": {
    "entrypoint": "post_detail",
    "context_refs": [{"type": "post", "id": "123"}]
  }
}
~~~

帖子引用在生成前读取当前正文和首批评论；评论引用读取评论及所属帖子、适用的根评论与精确回复目标。更多评论由只读工具分页获取。隐藏、删除、非水帖或投票等范围外来源返回 HTTP 422 / `invalid_agent_context`，与不存在的 ID 一致，不返回私有内容。通过验证后状态改变，预读取仍重新查询；预读取失败沿用现有 Run 失败/不完整结果处理，不根据客户端对象猜测事实。

此接口不创建社区评论，不改变真人浏览统计；不会自动查询私信或上传图片。Flutter 页面入口和审核发布 UI 尚未在该增量中交付。

---

## 目录

1. [认证与注册 (Auth)](#1-认证与注册-auth)
2. [用户与个人中心 (User)](#2-用户与个人中心-user)
3. [教务系统 (Edu)](#3-教务系统-edu)
4. [帖子与社区 (Posts & Replies)](#4-帖子与社区-posts--replies)
4.1. [Feed 推荐用户控制 (Feed)](#41-feed-推荐用户控制-feed)
4.2. [Feed 行为事件采集 (Feed Events)](#42-feed-行为事件采集-feed-events)
5. [榜单与评价 (Ratings)](#5-榜单与评价-ratings)
6. [消息与通知 (Messages)](#6-消息与通知-messages)
7. [管理员与超级管理员 (Admin)](#7-管理员与超级管理员-admin)
8. [公共服务 (Public & AI)](#8-公共服务-public--ai)

---

## 1. 认证与注册 (Auth)

公共接口，无需 JWT 鉴权。

| Method | Endpoint | Description |
|---|---|---|
| `POST` | `/api/send_code` | 发送邮箱验证码 |
| `POST` | `/api/verify_code` | 验证邮箱验证码 |
| `POST` | `/api/register` | 用户注册 (邮箱) |
| `POST` | `/api/login` | 用户登录 (邮箱+密码) |
| `POST` | `/api/login_edu` | 已退役，固定返回 `410` |
| `POST` | `/api/register_with_edu` | 已退役，固定返回 `410` |
| `POST` | `/api/password/email/code` | 发送邮箱密码找回验证码 |
| `POST` | `/api/password/email/reset` | 使用邮箱验证码重置密码 |
| `POST` | `/api/forgot_password` | 旧教务找回入口，已退役，固定返回 `410` |
| `POST` | `/api/change_password` | 修改密码 (需 JWT) |

普通登录未达到限制时，错误密码返回 `401` / `INVALID_CREDENTIALS`。账号连续失败 100 次或来源 IP 累计失败 300 次触发 24 小时冷却，返回 `429` / `LOGIN_COOLDOWN`、`error` 提示和 `Retry-After` 剩余秒数（向上取整，至少为 1）。重复请求不延长冷却；15 分钟失败计数重置不能提前解除有效冷却。用户可等待结束或通过未登录页面中的公开开发者联系方式申诉，申诉由人工核查，不自动解锁。计数重置、旧记录兼容与邮箱找回边界以 [登录安全运维](../docs/ops/auth-security.md#普通登录密码容错) 为准。

## 2. 用户与个人中心 (User)

大部分需 JWT 鉴权。

| Method | Endpoint | Description |
|---|---|---|
| `GET` | `/api/user/profile` | 获取当前用户资料 |
| `GET` | `/api/user/account-security` | 当前账号的私有安全资料；普通用户查看本人完整邮箱的入口 |
| `POST` | `/api/user/email/code` | 向目标邮箱发送绑定或换绑验证码；省略 `purpose` 时按账号实际绑定状态推导 |
| `PUT` | `/api/user/email` | 使用邮箱验证码和当前 App 密码绑定或换绑邮箱，成功签发新会话 |
| `DELETE` | `/api/user/email` | 使用当前 App 密码解除邮箱；唯一登录方式不能解除 |
| `PUT` | `/api/user/profile` | 更新个人资料 (昵称、性别等) |
| `PUT` | `/api/user/avatar` | 用本人上传的图片更换头像 |
| `PUT` | `/api/user/background`| 更新个人主页背景 |
| `GET` | `/api/user/:id` | 获取指定用户信息 |
| `POST`| `/api/user/checkin` | 用户每日签到 |
| `POST`| `/api/user/checkin/makeup` | 使用补签卡补签本月过去的未签到日期 |
| `GET` | `/api/user/checkin/status` | 获取签到状态 |
| `GET` | `/api/user/checkin/calendar?month=YYYY-MM` | 获取指定月份的签到记录。由停机补偿补齐的日期返回 `is_compensation: true`，该记录的 `exp_earned` 为 0，补偿经验通过领取接口单独入账。 |

AstrBot 的独立授权接口为 `GET /api/integrations/v1/me/checkin`（本人状态）与 `POST /api/integrations/v1/me/checkin`（本人当日签到），二者需本人明确批准 `checkin:write`，不要求教务核验或学校连接。不接受用户编号、日期、补签或经验参数；与 App 共用同日事实、奖励及幂等，撤权与签到串行复核。请求体仅允许空或 `{}`，拒绝额外字段／查询参数；返回日期、连续天数、本次奖励等最小数据，不返回学号或经验总额。

公开工具接口 `GET /api/integrations/v1/public/community/{posts,posts/:id,posts/:id/replies,replies/:id/context,stickers,sections}` 无需账号令牌，仍按固定字段／可见状态过滤、限流且不增加浏览量。原有带授权路径保留兼容；本人资料／签到／草稿不属于该公开命名空间。食堂、校园资讯 `/api/campus/articles`、学校校历 `/api/campus-calendars/current` 沿用既有公开接口。
| `POST`| `/api/user/:id/follow` | 关注指定用户 |
| `DELETE`| `/api/user/:id/follow`| 取消关注指定用户 |
| `GET` | `/api/user/:id/posts` | 获取指定用户发布的帖子 |

更换头像沿用 `POST /api/upload`，将返回的 `url` 提交为 `PUT /api/user/avatar` 的 `avatar`。静态头像支持 JPG、PNG。GIF 头像要求全站 Lv.6（2500 经验）及以上，最大 3 MiB、最长边 512 像素、最多 60 帧。保存时校验当前等级、文件归属与真实格式。提交成功返回 `message`、带版本的 `avatar` 和 `avatar_animation_url`，静态头像的动图地址为空字符串。客户端可直接更新头像。权限不足返回 `403 avatar_level_required`，无效引用或图片分别返回 `422 invalid_avatar_file` 和 `422 invalid_avatar_image`。

动态头像保存后，通用 `avatar` 字段返回 PNG 封面。本人资料额外返回功能门槛 `avatar_animation_min_level`。本人和公开个人主页接口仅在头像所有者达标时返回 `avatar_animation_url`，用于展示 GIF。等级回落后资料只提供封面，重新达标后恢复原动图。换头像和账号注销时，旧动图及派生封面的公开访问按剩余的公开业务引用重新计算。

补签卡永久有效。所有新发卡由 `HasVerifiedAcademicIdentity` 校验，要求有有效的认证时间，且来源为学校核验（`school_profile`）或历史服务端认证回填（`legacy_migration`）。仅本机声明或同步课表配置不能领卡，未认证仍可签到获得经验。每段连签按天数整除 7 计算，每满 7 天奖励 1 张，补签和补偿只结算新增档位。未认证时错过的奖励不在日后重建时补发。升级只补当前连签差额，保留当日有效余额，已使用和已过期的卡不恢复。

同一帖子首次被设为版块或首页精华时，认证通过的帖子作者获得 1 张。两个入口共享结算标记，取消后再加精不重复发卡。升级前已有加精记录的帖子不追发。主题销售奖励见[主题商城](#主题商城投稿与审核)。

补签响应中的 `check_in_exp` 为补签日经验，`exp_earned` 为本次总入账经验，包含补签日及后续受影响日期的连续签到补差。每个受影响日期用重算奖励减去原连签规则奖励与已入账经验中的较高值，差额最低为 0。

补签日期限上海时间本月今天之前的未签到日期。每次补签使用 1 张，重复请求不重复扣卡。`makeup_cards` 为有效批次余额，`makeup_cards_awarded` 为本次签到或补签实际发放数量。

已报名且未截止的抽奖可调用 `POST /api/lottery/:id/boost`，请求 `{"target_boost":3}` 指定本期目标加成 1 至 5。累计消耗依次为 1、3、7、15、31 张，按目标减当前档累计用量扣差额，重复或更低目标不扣卡。`GET /api/lottery/current` 和加权响应均含 `card_boost`、`my_weight`、`makeup_cards`，加权响应另含实扣 `spent`。余额不足或已截止返回 409。开奖按最新等级加本期加成计算，开奖后使用结算权重。

运维与超级管理员管理接口：
- `POST /api/admin/checkin/users/:id/rebuild`：根据不可变事实表重算并更新指定用户的连续签到天数、最长天数与补签卡汇总。
- `GET /api/admin/checkin/inspect`：只读检查全量用户的签到事实与汇总一致性，返回存在差异的账号、原因及期望值。
- `POST /api/admin/checkin/rebuild-all`：批量对账并修复所有签到连续天数或汇总不一致的账号，并写入 `check_in_repair_logs` 审计流水。
- 命令行工具：`go run ./cmd/reconcile_checkin_streaks [--inspect|--apply] [--user <id>]`。

## 3. 教务系统 (Edu)

教务接口处于本地化迁移期，必须区分路由状态：

- **Active**：新版客户端可以使用的账号、社区、公共服务和用户明确授权的结构化快照接口。
- **Migration compatibility**：仅供旧客户端迁移、回归或受控内部环境使用的教务兼容接口。
- **Retired**：已退役并固定返回 `410` 的旧登录、注册或教务入口；客户端必须依据能力探测停止调用。

个人教务访问的目标路径是客户端直接连接学校系统。迁移期兼容服务是否加载由 `SCHOOL_AUTHORITY_RETIRED` 控制，Go 服务端旧教务路由还受 `SCHOOL_ACADEMIC_ROUTES_RETIRED` 控制；两者均不能在文档中被默认当作生产 Active 能力。

| Method | Endpoint | Description |
|---|---|---|
| `POST` | `/api/edu/bind` | **Migration compatibility**：旧客户端教务绑定；生产状态以开关为准 |
| `DELETE` | `/api/edu/bind` | **Migration compatibility**：撤销迁移期绑定 |
| `GET` | `/api/edu/status` | **Migration compatibility**：查询迁移期绑定状态 |
| `POST` | `/api/edu/session/resume` | **Migration compatibility**：恢复迁移期教务会话 |
| `POST` | `/api/edu/courses` | **Migration compatibility**：旧客户端课表读取 |
| `POST` | `/api/edu/grades` | **Migration compatibility**：旧客户端成绩读取 |
| `POST` | `/api/exam/extract` | **Migration compatibility**：旧教务考题提取能力 |
| `POST` | `/api/erke/scores` | **Migration compatibility**：旧二课读取能力 |

旧登录、注册和密码找回入口 `/api/login_edu`、`/api/register_with_edu`、`/api/forgot_password` 等已退役并返回 `410`，不应继续接入新客户端。

### 原教务绑定自动核验与补交

`POST /api/student-identity/verify-session` 沿用原绑定入口，没有新增学生绑定入口。需 JWT、有效协议、正常账号和 `X-Expected-App-User`（提供时必须匹配）；原有身份写入开关继续生效。请求仅接受 `provider_id`、`student_id` 和 `school_session: {cookies: ["NAME=value"], session_path_prefix?: "/(S(...))"}`，总大小不超过 24 KiB。配置必须是本人、匹配学号的 active 记录；不接受客户端 verified、网页、资料正文或 URL。

服务端临时使用会话访问固定学校本人资料入口。本科通过带内部服务令牌的 Python `/api/edu/verify_session` 读取，不附带调用方提供的 `su`／学号查询参数；学校页面三个身份字段必须一致。研究生沿用固定学校资料协议。核对学号后事务内重新检查账号、协议、配置版本和90秒有效尝试；然后幂等写入 `school_profile/session-profile-v1` 可信绑定。学校会话、密码、完整学籍资料不落库、不返回、不记录日志。每账号10分钟最多5次、每IP最多20次尝试，超限429并建议600秒后重试。

教务返回的空辅助 Cookie 和同名同值项可与有效凭据一起提交。同名非空值冲突时返回 400。研究生学校仅使用 URL 会话段时可提交空 Cookie 列表，仍须通过学校本人资料核验。

请求学校前协议未确认或授权已撤销返回409 `LEGAL_CONSENT_REQUIRED`，不消耗尝试次数；客户端提示到「设置 → 隐私与数据」确认，确认后直接重试，无需重新登录教务。配置变化或解绑返回409 `ACADEMIC_BINDING_CHANGED`，学校拒绝／身份不一致不授予资格，学校资料接口限流返回429，暂不可用返回503；客户端仅对临时故障退避重试。解绑原子撤销匹配身份、配置及在途尝试。旧 `/student-identity/bind` 仍只是低保证声明，不能作为学生权限依据。

### Active：已授权二课快照

以下接口均需 JWT。它们只接受手机已解析的结构化二课数据，用于校园 Agent 的后续分析；服务端拒绝密码、Cookie、会话、设备密钥和原始 HTML，客户端传入的哈希不会被信任。

| Method | Endpoint | Description |
|---|---|---|
| `PUT` | `/api/personal-snapshots/erke` | 按用户明确授权上传或替换二课结构化快照 |
| `GET` | `/api/personal-snapshots/erke` | 读取当前用户已上传的二课快照及来源、更新时间、过期状态 |
| `DELETE` | `/api/personal-snapshots/erke` | 删除已上传的二课快照，后续校园 Agent 不再读取 |

`PUT /api/personal-snapshots/erke` 请求示例：

```json
{
  "schema_version": 2,
  "fetched_at": "2026-07-25T09:20:00+08:00",
  "graduation": {"earned_total": 42.5, "required_total": 60},
  "yearly": {"year": "2025-2026", "earned_total": 12},
  "recent_activities": [{"name": "志愿服务", "credits": 1.5}]
}
```

错误码：`invalid_erke_snapshot` 表示字段不符合结构、超过大小限制或含敏感字段；`personal_snapshot_not_found` 表示尚未上传或已经删除；`personal_snapshot_unavailable` 表示服务暂时不可用。

### 手机 App 扫码同步到网页

以下接口均需 JWT，可携带 `X-Expected-App-User` 核对账号（不一致返回 409 `APP_USER_CHANGED`）。服务端只在进程内存中转端到端加密的密文，不落库、不写日志，重启后在途会话失效；加密协议与字段契约见 `web/src/academic-transfer.ts` 和 `client/lib/features/academic_transfer/`。

| Method | Endpoint | 调用方 | Description |
|---|---|---|---|
| `POST` | `/api/academic-transfer/sessions` | 网页 | 创建 5 分钟有效的会话，返回 `session_id`、`status`、`expires_at`、`ttl_seconds`；单用户最多 3 个在途会话（淘汰最早的），10 分钟内最多创建 30 个，超出返回 429 `TRANSFER_RATE_LIMITED` |
| `GET` | `/api/academic-transfer/sessions/:id` | 网页 | 轮询状态 `pending` / `claimed` / `ready`；`ready` 时附带 `payload` 密文信封，网页确认前可重复读取 |
| `POST` | `/api/academic-transfer/sessions/:id/claim` | App | 扫码后标记已扫到；已上传过返回 409 `TRANSFER_ALREADY_UPLOADED` |
| `PUT` | `/api/academic-transfer/sessions/:id/payload` | App | 上传一份资料；响应丢失可重试完全相同的 `{"app_public_key","nonce","ciphertext"}`，返回 `ready` 且不重复占用内存，替换内容仍返回 409 `TRANSFER_ALREADY_UPLOADED`。信封字段使用 base64url（P-256 未压缩公钥、12 字节随机数、AES-GCM 密文含标签），密文上限 600 KiB；未 claim 返回 409 `TRANSFER_NOT_CLAIMED` |
| `DELETE` | `/api/academic-transfer/sessions/:id` | 两端 | 网页解密后清除或任一端取消，幂等返回 204 |

旧版已安装 App 重复拼接 `/api` 的兼容路径仅提供 `POST /api/api/academic-transfer/sessions/:id/claim`、`PUT .../:id/payload`、`DELETE .../:id`，与规范路径共享会话、JWT及本人归属校验；不提供重复的网页创建或读取入口。新版App始终使用规范路径。

错误码：`TRANSFER_SESSION_NOT_FOUND`（404，不存在或已过期）、`TRANSFER_ACCOUNT_MISMATCH`（403，扫码账号与网页账号不同）、`INVALID_TRANSFER_PAYLOAD`（400，含未知字段、编码或公钥无效）、`TRANSFER_PAYLOAD_TOO_LARGE`（413）、`TRANSFER_BUSY`（503，进程在途密文总量超过 96 MiB）。

### 课表 AI 导入

- `POST /api/ai/schedule-import` 需要有效 App 登录，使用 `multipart/form-data`。提交 `text`（至多 4000 字）、`image`（一张 JPEG/PNG，至多 4 MiB），两者至少一项。`reference_date` 是本次识别的北京时间参考日期，可省略。
- 返回 `courses` 和 `classes`。课程包括 `name`、`date` 或 `weekday` 与 `weeks`、`start_section`、`end_section`、`location`、`teacher`、`note`。单次相对周安排在服务端按周一为起点换算成 `date`。只识别到钟点时，另返回可选的 `start_time`、`end_time`（`HH:mm`），未确定的节次填 0。新版 App 仅按当前标准作息的精确端点换算，无法匹配时提示补充节次。不同班级有不同安排时返回班级候选，App 携带选定的 `class_label` 重新提交。App 校验后展示预览，用户确认后才写入当前学期的本机加密课表。
- 无素材或格式错误返回 400，过大返回 413，无课程返回 422，超过每账号一分钟八次返回 429。关闭时返回 503，上游失败或超时返回 502 或 504。素材和模型结果仅作本次识别处理。

### 考试 AI 导入

- `POST /api/ai/exam-import` 需要有效 App 登录，表单、图片限制、参考日期和班级筛选参数与课表导入相同，复用课表识别配置。该接口单独限制每账号一分钟八次。
- 返回 `exams` 和 `classes`。每场考试包含 `name`、`date`（`YYYY-MM-DD`）、`start_time`、`end_time`（`HH:mm`）及 `location`。缺失日期、钟点或地点保留空字符串，不推测考试时长；不返回考生姓名、学号、座位号或监考教师。班级安排不同时先返回候选标签，携带 `class_label` 再识别。
- App 要求科目、日期和起止钟点齐全才显示确认预览；地点可留空。用户确认后添加到选定学期的本机考试日程，不写课程表。本站不持久化请求、识别结果或幂等响应，响应使用 `Cache-Control: no-store`。
- 输入格式、图片格式、体积、鉴权与限流状态分别为 400、400、413、401/403 和 429；无考试为 422 / `exam_import_no_exams`，未配置为 503 / `exam_import_unavailable`，上游错误为 502 / `exam_import_provider_failed`，超时为 504 / `exam_import_timeout`。

## 4. 帖子与社区 (Posts & Replies)

**帖子 (Posts)**
| Method | Endpoint | Description |
|---|---|---|
| `GET` | `/api/posts` | 获取帖子列表 (支持分页、分类、搜索) |
| `POST` | `/api/posts` | 发布新帖子 |
| `GET` | `/api/posts/:id` | 获取单篇帖子详情 |
| `DELETE` | `/api/posts/:id` | 删除帖子 |
| `POST` | `/api/posts/:id/like` | 点赞帖子 |

公共集市列表（`board=2`）只返回进行中的发布。筛选出售或求购时，`type=sell`、`type=buy` 和对应旧值 `marketplace_sell`、`marketplace_buy` 都会匹配同类历史记录。新建和编辑统一写入 `sell`、`buy`。已完成发布保留在详情和个人集市记录中。搜索匹配标题与正文，分页沿用 `page`、`limit` 和响应中的 `has_more`。

集市列表 `type=trade` 读取出售、求购和办事，`type=lost_found` 读取寻物和招领。过期发布从公共列表和搜索的分页候选中移除，详情和个人集市记录保留并返回 `market_expires_at`。出售和寻物默认 30 天，求购 14 天，招领 60 天。寻物、招领发布或编辑时至少保留 1 张图片，历史无图帖子仍可正常浏览。

办事发布接口可传整小时 `market_duration_hours`（1–168，缺省为 168），自成功发布起计时。作者可用 `PATCH /api/posts/:id/status` 传 `status=normal` 续期，办事可同时指定新的 `market_duration_hours`，自续期时重新计算。编辑正文或评论不延长期限，续期保留原帖编号、发布时间和收藏。

寻物和招领接口可附 `lost_found_at`（RFC3339）、`lost_found_place`（1–80 字）及选填的 `lost_found_area`（预设片区 ID）。发布表单可省略这些字段，编辑时省略则保留已有字段。寻物、招领分类按事发时间排序，记录没有该字段时用发布时间，集市搜索可匹配手填地点。校内片区由 `GET /cats/api/areas` 提供。

表单字段 `file_ids` 传逗号分隔的图片编号。编辑时省略该字段会保留原图，传空字符串会申请移除所有原图，仍须满足发布类型的图片要求。

水帖（`board_id=1`）支持图文混排文章模式：`content_kind=article` 时以 `content_blocks_json`（`{"version":1,"blocks":[...]}`）为唯一正文来源，不再使用 `file_ids`。标题选填（0–60 字），支持 `paragraph`、`heading`（`level=2`）、`image`（`file_id` 与 0–80 字 `caption`，最多 20 张）与 `divider`，整篇最多 80 块、正文总字数不超过 10000 字，禁止与组队招募字段/标签混用。服务端在同一事务内校验文件归属、派生兼容纯文本写入 `content` 并按顺序同步 `post_images`；列表接口不返回 `content_blocks`，详情/创建/编辑接口返回完整 `content_blocks`。更新已发布文章（`PUT /api/posts/:id`）必须携带 `content_blocks_json` 与 `expected_revision`（缺失分别返回 `400 article_requires_article_payload` 与 `409 revision_conflict`），已发布文章不可转普通帖且暂不支持共同创作。

作者可用 `GET /api/user/:id/market-posts?post_type=all&pending=1` 查看已过期和三天内到期的发布。每个发布在同一有效期内只生成一次 `market_expiring` 站内提醒，续期后按新截止时间重新计算。

**回复与评论 (Replies)**
| Method | Endpoint | Description |
|---|---|---|
| `GET` | `/api/posts/:id/replies`| 获取某帖子的回复列表 |
| `POST` | `/api/posts/:id/replies`| 发表回复或楼中楼 |
| `DELETE` | `/api/replies/:id` | 删除回复 |
| `POST` | `/api/replies/:id/like`| 点赞回复 |

楼中楼请求传 `parent_reply_id`（线程根）与 `reply_to_reply_id`（实际点击的评论）。服务端校验两者属于同一线程并推导 `reply_to_user_id`，回复通知仅发给实际对象；客户端传入的用户 ID 不作为通知依据。回复响应中的 `reply_to_name` 为对象的公开昵称，列表、子回复分页、定位和创建响应均携带；客户端持续展示“回复 @昵称”，不要求把昵称写入正文。

评论可选传 `mention_user_ids`（逗号分隔用户 ID，去重后最多 10 个，格式非法或超量返回 400）。服务端把其中真实存在的用户按 `[{user_id, nickname}]` 快照写入评论的 `mentions`（创建响应、列表、楼中楼预览均返回，客户端只高亮这些 `@昵称`），并给他们发 `type=reply` 通知，内容以固定前缀“@了你：”开头，客户端据此把标题显示为“@了你”；通知按（用户, 评论）去重，已作为回复对象收到通知的人和作者本人不会重复收到。客户端只提交正文中仍保留 `@昵称` 的用户，候选来自本帖评论者与 `GET /api/search?type=users`。

## 4.1 Feed 推荐用户控制 (Feed) — FEED-1

需要登录（AuthMiddleware）。负反馈过滤自动作用于首页信息流：
- 不看TA（隐藏作者）：综合 / 最新 / 精华 / 关注 全部生效；
- 不感兴趣：仅「综合」生效（最新/关注是用户主动查看路径，不偷偷过滤）。

| Method | Endpoint | Description |
|---|---|---|
| `PUT` | `/api/feed/posts/:post_id/not-interested` | 标记不感兴趣。`source` query 可选：`all`/`time`/`featured`/`following`，表示点击时所在 Tab，仅用于分析，默认 `all`。有效期 90 天，重复标记会续期 |
| `DELETE` | `/api/feed/posts/:post_id/not-interested` | 撤销不感兴趣（幂等） |
| `PUT` | `/api/feed/authors/:author_id/hidden` | 不看TA：隐藏该作者（幂等，不取消关注） |
| `DELETE` | `/api/feed/authors/:author_id/hidden` | 恢复显示该作者（幂等） |
| `GET` | `/api/feed/hidden-authors` | 获取已隐藏作者列表（含昵称/头像，按隐藏时间倒序） |

语义说明：

- `HideFromFeed != BlockUser`：隐藏只影响 Feed 列表，不影响搜索、主页、直接帖子 URL、评论区与私信。
- 「不看TA」与关注关系（`UserFollow`）无关：隐藏不取消关注，恢复后作者自然重新出现在关注流。

FEED-H1 加固：
- `not_interested` 有效期 90 天（`expires_at`），重复标记刷新有效期；历史无 `expires_at` 记录视为仍有效。
- 不能隐藏自己、不能对自己的帖子标记不感兴趣（返回 `400`）。
- 帖子列表、详情与评论等读取在每个 Go 实例内共享一分钟额度，登录账号 600 次、匿名来源 IP 240 次。网关另按出口限流；应用层超额返回 429 `read_rate_limited` 及 `Retry-After`。
- 综合推荐 Snapshot 在连接同一数据库的实例间共享，有效期 10 分钟。Snapshot 绑定用户：`loadmore` 时归属不匹配返回 `409 feed_session_expired`；隐藏作者 / 不感兴趣 / 撤销 / 恢复后，旧综合快照立即失效。

## 4.2 Feed 行为事件采集 (Feed Events) — FEED-2

需要登录（AuthMiddleware）。用于推荐系统曝光 / 打开 / 停留数据采集。

| Method | Endpoint | Description |
|---|---|---|
| `POST` | `/api/feed/events/batch` | 批量上报 Feed 行为事件（幂等） |

请求体：

```json
{
  "feed_session_id": "事件专用 session，与快照 session_id 分离",
  "feed_kind": "all | time | featured | following",
  "algorithm_version": "home_all_v3_poll",
  "events": [
    { "type": "impression", "post_id": 1, "position": 3, "visible_ms": 800 },
    { "type": "open", "post_id": 1 },
    { "type": "dwell", "post_id": 1, "dwell_ms": 5000 }
  ]
}
```

幂等语义（单次请求内相同 `user + feed_session_id + feed_kind + post_id` 合并为一行）：

- `impression`：upsert，`visible_ms` 取最大；
- `open`：`opened_at` 取最早非空值，重复发送不增加数量；
- `dwell`：`dwell_ms` 取最大，禁止累加，防止重试把阅读时长翻倍。

限制：单次最多 500 条事件。`feed_session_id` 与现有快照 `session_id` 是两个概念，不要混用。

## 5. 榜单与评价 (Ratings)

提供教师避雷榜、专业榜、食堂榜的评价体系。

课表入口和教师详情入口共用 `course_evaluation_submissions` 评价主记录。`source` 仅表达来源，历史回填为 `legacy_teacher`，所有记录使用真实主记录 ID、`revision` 与同一 PATCH 编辑流程。`teacher_ratings` 是兼容公开评价 ID、投票、举报与榜单的派生展示；正文和评分由同一事务同步，不独立接收用户写入。历史数据须先完成[统一迁移](../docs/ops/academic-evaluation-unification.md)，未完成时增强列表拒绝返回缺项的成功结果。

`include_teacher_ratings=true` 保留为兼容能力参数，响应含 `includes_teacher_ratings`、`total`，但不再拼接两个表的评价。分页只按主记录创建时间和 ID 排序；旧混合来源游标失效时重新读取首页。公开评价 ID 只出现在 `teacher_rating_id` 中，不能作为主记录 PATCH 的 ID。两个入口正文上限统一为 500 个 Unicode 字符，迁移保留原文、评分、时间及治理状态。

`include_content_counts=true` 随合并列表返回 `content_counts={posts,market,evaluations,count}`，仅统计当前认证用户可管理的三个页签：普通帖子、全部集市历史、统一主记录中的学科评价。本人受限内容保留，已删除内容按原列表规则排除。客户端不得指定其他用户或以管理员身份扩大此读取范围；公共 `/user/:id/posts/count` 的可见性保持原样。GET 本身只读，历史关联仅由显式迁移命令处理。

| Method | Endpoint | Description |
|---|---|---|
| `GET` | `/api/teachers` | 获取教师榜单列表 |
| `GET` | `/api/teachers/:id` | 获取教师详情及评价 |
| `POST` | `/api/teachers/:id/rate` | 兼容入口：转入课程评价状态机 |
| `DELETE` | `/api/teachers/rating/:id` | 删除自己的教师评价 |
| `POST` | `/api/course-evaluations` | 创建课程评价（重复目标返回 409） |
| `GET` | `/api/user/course-evaluations` | 当前用户的评价记录；支持 `limit` / `cursor`。显式传 `include_teacher_ratings=true` 返回统一评价主记录及总数；加 `include_content_counts=true` 返回三个内容页签的汇总 |
| `PATCH` | `/api/user/course-evaluations/:id` | 更新课程评价（必须携带当前 `revision`） |
| `GET` | `/api/majors` | 获取专业评价列表 |
| `GET` | `/api/majors/:id` | 获取专业详情及评价 |
| `POST` | `/api/majors/:id/rate` | 评价专业 |
| `DELETE` | `/api/majors/rating/:id` | 删除自己的专业评价 |
| `GET` | `/api/canteens` | 获取食堂评分列表（Bayesian 排序；含 `dish_count`/`dish_photo_count`） |
| `GET` | `/api/canteens/:id?review_sort=best\|latest&review_filter=all\|with_image\|high\|low` | 公开获取食堂详情及评价；登录时附带个人评价/投票状态 |
| `POST` | `/api/canteens/:id/rate` | 评价食堂（需登录并绑定教务） |
| `PUT` | `/api/canteens/ratings/:ratingId/vote` | 给食堂评价点赞/点踩/取消投票，不能给自己的评价投票 |
| `GET` | `/api/canteens/meta` | 下发区域、楼层、评价标签与 `supports_unified_management`；值为 `true` 表示支持资料及展示标签一次保存 |
| `GET` / `PUT` | `/api/canteens/:id/display-tags` | 管理员读取或保存位置及排行展示标签。GET 另返回 `automatic_tags: [{key,name,count}]`，用于预览自动汇总结果。PUT 必须提供 `location_area`、`location_floor` 和 `tags`；`tags: null` 恢复评价自动汇总，数组按顺序指定最多三个既有评价标签，空数组表示不展示。修改不改变原始评价或评分。 |
| `PUT` | `/api/canteens/:id/image` | (管理员) 修改食堂封面图片 |
| `POST` | `/api/canteens` | (需登录) 提交新商家，进入管理员待审核列表；`verified=false` 不公开。请求体 `{"name", "image", "location_area", "location_floor"}`；`location_area` 可选值 `一食堂`/`二食堂`/`其他`，`location_floor` 可选值 `一楼`/`二楼`（旧客户端可省略） |
| `GET` | `/api/canteens/pending` | (管理员) 待审核食堂列表（含 `creator_name` 提交人昵称与 `location_area`/`location_floor` 位置标签） |
| `POST` | `/api/canteens/:id/approve` | (管理员) 通过审核，文件转 `public`，通知提交者；提交者获得 10 经验奖励（幂等，仅用户提交，响应含 `exp_awarded`） |
| `DELETE` | `/api/canteens/:id/pending` | (管理员) 驳回并删除待审提交，可带 `{"reason": "..."}` 通知提交者 |
| `POST` | `/api/canteens/:id/offline` | (管理员) 下架已公开食堂（历史数据保留）；如有未收回的提交奖励经验则收回，经验扣至下限 0 |
| `POST` | `/api/canteens/:id/online` | (超级管理员) 恢复已下架食堂；返还此前因下架收回的提交奖励经验 |
| `PATCH` | `/api/canteens/:id` | (管理员；下架食堂仅超级管理员) 一次修改名称、位置和展示标签，保留历史评价、菜品和图片。可选字段 `name`、`location_area`、`location_floor`、`tags`，至少传一项；整组校验、更新与审计在同一事务中完成 |
| `DELETE` | `/api/canteens/:id` | (管理员；下架食堂仅超级管理员) 永久删除食堂；如有未收回的提交奖励经验则收回 |

### 商家管理与区域

区域「其他」表示食堂以外的商家，使用现有 `location_area` 字段，不需要数据迁移；其楼层可为空。旧数据的空区域仍表示「未设置」，不会自动改为「其他」。公开列表、搜索、排行与管理端共用服务端区域白名单。

统一编辑使用 `PATCH /api/canteens/:id`。`tags` 省略表示保持原设置，`null` 表示恢复评价自动汇总，`[]` 表示隐藏标签；非空数组按给定顺序展示最多三个不重复的既有标签。名称／位置冲突、非法标签、权限不足或审计写入失败时整组回滚。旧 `PUT /display-tags` 接口继续兼容旧端，二者共享标签校验。

管理端读取设置时，`automatic_tags` 返回本店最近 30 天有效评价汇总的前三个标签，字段为 `key`、`name`、`count`，无标签时为 `[]`。它始终表示自动汇总结果，与当前 `tags` 的手动覆盖独立，切换回自动模式时可直接预览；读取不修改原始评价或店铺设置。旧服务未提供该字段时，客户端只提示保存后自动更新，不展示虚构标签。

新版客户端先确认 `/meta` 的 `supports_unified_management`，旧服务或配置读取失败时阻止统一保存并提供重试，避免旧服务忽略新增 `tags` 字段却被误报保存成功。先升级服务端，再升级客户端；回退客户端仍可使用旧接口。回退服务端不会删除「其他」或已保存标签，但旧服务白名单无法继续编辑「其他」，应恢复配套服务后再维护此类商家。

### 食堂下架与怀旧存档

下架保留食堂、历史评价、评分、菜品和图片。下架商家退出首页推荐、热门菜品、发现搜索和所有排行榜；`GET /api/canteens/rankings` 只计算营业商家，兼容旧客户端传入 `scope=all`，返回 `meta.scope=current`，不再把下架商家纳入排名或评分先验。

独立怀旧版块通过 `GET /api/canteens?status=offline` 读取，支持原有 `q`、`page`、`limit`，先筛选再分页；顶层数组结构保持兼容，默认不传状态时仍返回全部已审核商家。怀旧列表按下架时间倒序、同时间按 ID 倒序，缺失下架时间的旧记录排在最后；历史星级保留，`ranking_score=0`，客户端不显示名次。

下架详情、评价与图片保持公开可读。普通用户（包括原作者）不能新增、编辑、删除评价或投票，返回 `409 canteen_offline`。普通管理员对怀旧资料只读；修改名称、位置、展示标签、封面、菜品、实拍、恢复营业、永久删除以及通过举报治理改变历史内容，均仅允许当前有效的超级管理员，拒绝时返回 `403 canteen_archive_super_admin_required`。举报本身仍可提交，普通管理员可查看与忽略，确认治理须由超级管理员处理。超级管理员维护食堂资料不代替作者改写历史评价；治理沿用原有隐藏和审计流程。

维护事务锁定食堂状态，并从数据库复核超级管理员角色及有效账号，旧会话角色不作为授权依据。恢复营业后重新参与推荐、搜索和排名，用户写操作恢复；原有提交奖励的收回、返还与幂等规则保留。无需数据库迁移或批量改写既有下架记录。

### 食堂评价投票

`PUT /api/canteens/ratings/:ratingId/vote`

请求体：

```json
{
  "vote": "up"
}
```

`vote` 可选值：

| Value | Description |
|---|---|
| `up` | 点赞；已点赞时再次提交会取消 |
| `down` | 点踩；已点踩时再次提交会取消 |
| `none` | 取消当前投票 |

成功响应：

```json
{
  "message": "操作成功",
  "rating_id": 1,
  "helpful_count": 12,
  "unhelpful_count": 1,
  "my_vote": "up"
}
```

食堂详情返回的每条 `ratings` 会包含 `helpful_count`、`unhelpful_count`、`my_vote`。`my_vote` 为 `up`、`down` 或 `null`。

### 食堂菜品实拍 (Canteen Dish Photos)

菜品图库：每道菜最多 3 张审核通过的实拍；`dish.status = active AND approved 实拍 > 0` 才公开展示。菜名不单独审核，管理员审核图片时一并查看。

| Method | Endpoint | Description |
|---|---|---|
| `GET` | `/api/canteens/:id/dishes` | 公开菜品列表（approved-only），返回 `id/name/cover_image/photo_count/last_photo_at` |
| `GET` | `/api/canteens/:canteenId/dishes/:dishId` | 公开菜品详情 + approved 实拍列表 |
| `POST` | `/api/canteens/:canteenId/dish-photos` | 已退休，返回 `410 dish_submission_retired`；请改用食堂评价关联菜品实拍 |
| `GET` | `/api/canteens/dish-photos/:photoId` | (管理员) 查看实拍详情（含上传者信息） |
| `POST` | `/api/canteens/dish-photos/:photoId/archive` | (管理员) 下架实拍（事后治理，业务隐藏，回收孤儿文件公开权限） |
| `PATCH` | `/api/canteens/dishes/:dishId` | (管理员) 重命名或隐藏菜品 |
| `POST` | `/api/canteens/dishes/:dishId/merge` | (管理员) 合并疑似重复菜品到已有菜品并创建 alias |

**实拍提交迁移**

独立菜品投稿接口 `/dish-photos`、`/dish-submissions` 和菜品 `resubmit` 已退休，统一返回
`410` 与 `code=dish_submission_retired`。客户端应通过 `POST /api/canteens/:id/reviews`
提交食堂评价，在 `dishes[].dish_name` 中关联菜品，并在 `dishes[].photo_file_ids` 中绑定实拍文件；
评价提交流程负责菜品归一化、直接创建 active 菜品和 approved 实拍。

错误码：

| Status | code | 说明 |
|---|---|---|
| 403 | `edu_binding_required` | 未绑定教务 |
| 409 | `dish_gallery_full` | 该菜品已有 3 张审核实拍 |
| 409 | `pending_photo_exists` | 同一用户同一菜已有待审核实拍 |
| 409 | `duplicate_photo` | 图片文件已被其他投稿引用 |
| 409 | `already_reviewed` | 实拍已被审核处理 |

**驳回原因 code**：`unrelated`（与菜品不符）、`blurry`（图片过于模糊）、`duplicate`（重复图片）、`privacy`（包含明显个人隐私）、`advertisement`（广告/二维码）、`inappropriate`（不适宜内容）、`other`（其他）。

**文件生命周期**：`/upload` → `temporary/private` → 投稿 `ClaimPrivateFiles` → `active/private` → 管理员通过 `ClaimPublicImageFiles` → `active/public`；驳回保持 `private`；下架仅业务隐藏，不强制 revoke（文件可能被其他公开业务引用）。

## 宿舍设备

`GET /api/dorm` 与下列新平台接口同样要求登录和当前协议确认。写操作复用洗衣限流。旧 `/api/laundry` 仍只返回 U净 洗衣机，响应格式不变。

| 方法和路径 | 请求及结果 |
| --- | --- |
| GET `/api/dorm?building_id=14` | 返回 `buildings`（每项含 `brands`，值为平台数组）、`home_id`、`building_id`、`devices`。不传 `building_id` 时看住处。只读，不改绑定。`devices` 含该楼已公开的 U净 洗衣机、新平台设备，以及本人待审设备（`pending: true`）。每台含 `id`（U净 没有）、`code`、`brand`、`device`、`building_id`、`floor`、`position`、`pending`、`mine`。 |
| POST `/api/dorm/lookup` | 传 `brand`、`code`，返回 `device` 或 null。只查新平台，以及本人待审的该平台设备。 |
| POST `/api/dorm/devices` | 登记非 U净 设备，传 `brand`、`code`、`device`、`building_id`、`floor`、`position`。返回 `device` 和 `pending: true`。登记人立刻能在列表里看到。维码器编号为 `^[0-9A-Za-z]{4,32}$`。慧生活798 仅接受 `brand=life798`、`device=water` 和 15 位数字设备号，其他用户在管理员审核通过后可见。企鹅共享暂不接受登记。 |
| PUT `/api/dorm/devices/:id` | 登记人或管理员改 `building_id`、`floor`、`position`，立即生效。不是登记人也不是管理员时返回 403 和「只有登记人或管理员可以改位置」。 |
| GET `/api/admin/dorm/pending` | 待审的新平台设备。 |
| POST `/api/admin/dorm/devices/:id/review` | `{"decision":"approve"}` 或 `reject`。驳回即删除该行。 |
| DELETE `/api/admin/dorm/devices/:id` | 管理员删除。 |

新平台设备写在 `dorm_devices`，不改 `shared_washers`。洗衣机位置占用同时查两张表。注销时删除本人待审的新平台行，已公开的行去掉登记人。

## 洗衣吹风

所有路径要求有效校园登录和当前基础协议确认，包括读取与查找。未登录返回 401，未确认或撤销返回 403。管理路径另需现有 `admin` 或 `super_admin` 权限。新增、换楼、取消绑定、纠错和管理写入复用账号窗口限流，同一 Go 实例每账号合计每分钟 20 次，超额返回 429 `laundry_rate_limited` 和 `Retry-After`。请求和响应均为 JSON，楼栋选择只取当前会话账号，不接受指定目标账号。

| 方法和路径 | 请求及结果 |
| --- | --- |
| GET `/api/laundry` | 返回 `buildings`（每项为 `id,name,active`）、本人 `building_id`（未绑定为 null）、本楼 `washers`（未绑定为空数组）。按楼层和序号升序。保留停用楼名称用于展示旧数据。 |
| PUT 或 DELETE `/api/laundry/building` | PUT 传 `{"building_id":8}` 绑定或换楼，DELETE 无请求体，清除绑定。成功返回 `{"ok":true}`。不改变共享登记。 |
| POST `/api/laundry/lookup` | 只读，传 `{"code":"000000000000000001"}`，返回 `{"washer":登记或null}`，可查到其他楼并保持绑定不变。 |
| POST `/api/laundry/washers` | 只传下述四字段。返回 `{"washer":申请位置,"pending":true}`，管理员审核通过前首页、楼栋机器列表和查找均不可见。 |
| GET `/api/laundry/registrations` | 仅本人待审申请。`registrations` 数组每项包括登记四字段、整数 `id` 和 `created_at`，按申请 ID 升序。 |
| GET `/api/admin/laundry/registrations` | 管理员查看全部待审，结构同上。 |
| POST `/api/admin/laundry/registrations/:id/review` | 按申请 ID 传 `{"decision":"approve"}` 或 `{"decision":"reject"}`。通过后发布原申请，驳回后可重提。成功均移除待审并返回 `{"ok":true}`。重复审核返回 404。楼栋停用或位置已被占用时通过返回 409，保留待审。 |
| PUT `/api/laundry/washers` | 按设备码更正位置，同上四字段。登记人和管理员立即生效，其他账号的意见未达成一致时返回 200、`pending:true` 和当前有效登记。 |
| POST `/api/admin/laundry/buildings` | `{"name":"新苑"}`，名称去首尾空白，1 至 32 字符，不能重名。可附 `active`，默认启用。返回楼栋。 |
| PATCH `/api/admin/laundry/buildings/:id` | 传 `name` 或 `active`，可同时传两项。改名和停用都保留原 ID、绑定和机器。 |
| GET `/api/admin/laundry/washers?building_id=8` | 管理员读取指定楼栋的 `washers`，无住户信息。 |
| PUT 或 DELETE `/api/admin/laundry/washers` | PUT 同纠错四字段，直接修改。DELETE 请求体只传 `code`，移除登记及对应纠错。 |

共享登记形如 `{"code":"000000000000000001","building_id":8,"floor":3,"position":2}`。设备码为 18 位数字字符串，楼层与从门口数的序号为 1 至 99 的整数，楼栋由服务端下发。不存在的楼或停用楼不可作为新目标，返回 409 `building_inactive`。无效输入返回 400，纠错时目标已删除返回 404。重复待审设备码或位置返回 409 `washer_pending`，不返回申请详情。重复已发布设备码或占用现有位置返回 409 `washer_conflict`，`washer` 为已有登记，优先返回同码机器。所有成功和冲突响应均无登记人、投票人、住户名单和本机备注。

设备码主键、楼栋与楼层及序号组合唯一索引共同约束写入。事务按账号、目标楼栋、纠错设备加锁。每账号每台只保留一个待处理意见，重交覆盖，提交原位置撤回本人意见。两个不同账号同意同一目标后更新位置并清空该机意见。管理员删除后可重新登记。注销时清除本人绑定、待审申请、意见及登记人关联，保留共享位置。个人数据导出仅含本人的楼栋 ID，公开资料不含此项。启动迁移新增 `washer_registrations`，保留历史已发布机器。回退到直接发布的旧版本前须关闭登记写入口，保留待审表。

### 洗衣进度共享与一次性空闲提醒

以下接口沿用洗衣模块登录和协议同意校验。时间使用 RFC 3339。

- `GET /api/laundry/live` 返回本楼的 `estimates`（机器码到预计结束时间）、本人 `own` 共享列表、`subscription`（无则 null）、本楼两分钟内的反馈 `observations` 和订阅开关 `subscriptions_enabled`。其他用户看不到共享者账号。时间由客户端提供，仅供估算。
- `PUT /api/laundry/share` 提交 `{"code":"123456789012345678","ends_at":"2026-12-26T13:30:00Z"}`，时间须在未来三小时内。新建只接受本人绑定楼栋的已上线设备，一机一条，冲突返回 409。更新时带原记录 `id`。撤回用 `DELETE /api/laundry/share`，请求体为 `{"id":1}`。只操作本人的记录。
- `PUT /api/laundry/subscription` 提交 `building_id` 表示整栋，加 `floor` 表示整层，或加 `code` 指定一台。仅限绑定的楼栋，每人一条，新建覆盖旧订阅，两小时失效。`DELETE /api/laundry/subscription` 取消本人订阅。
- `PUT /api/laundry/observations` 接收 `items` 数组（每批 1 至 100 条），每条含 `code`、布尔值 `free` 和 RFC 3339 格式的 `observed_at`。仅接受本楼已上线设备，按时间保留最新反馈，两分钟失效。每分钟检查订阅后产生的有效反馈，空闲时生成站内提醒，已启用推送的用户另走极光。反馈未经 U净 服务端核验，不用于交易或设备控制。服务器不请求 U净。

## 6. 消息与通知 (Messages)

| Method | Endpoint | Description |
|---|---|---|
| `GET` | `/api/messages/conversations` | 获取私信会话列表 |
| `GET` | `/api/messages/conversations/:id`| 分页获取聊天记录，支持 `limit` 和 `before_id` |
| `POST`| `/api/messages/:user_id` | 发送私信，首次发送时自动创建会话 |
| `POST`| `/api/messages/conversations/:id/read` | 将会话中的接收消息标记为已读 |
| `GET` | `/api/messages/unread_count` | 获取私信未读总数 |
| `GET` | `/api/user/notifications/unread_count`| 获取未读系统通知和互动红点数，不包含工单更新 |
| `POST`| `/api/user/notifications/read` | 将当前账号的通用通知标为已读，不消费工单会话更新 |
| `POST`| `/api/notifications/read-selected` | 以当前登录用户为接收者。支持 `{"ids":[通知ID]}`（最多100个），或成功打开目标回复后发送 `{"post_id":帖子ID,"reply_id":回复ID}`；只消费匹配的回复通知 |
| `POST` | `/api/notifications/replies/read` | 将当前账号全部回复通知标为已读，包含未加载分页；不影响其他类型通知。旧服务端无此路径返回 `404`，客户端保留提醒且提示重试，不降级为全部通知已读 |
| `GET` | `/api/user/likes/received` | 当前用户的帖子、评论收到的有效点赞；`limit` 默认30、最大50，`cursor` 为上一页返回的点赞ID。响应 `{items,has_more,next_cursor}`，每项含 `id,user_id,nickname,avatar,target_type,target_id,post_id,post_title,created_at`；过滤自赞、取消的赞、已删除/受限内容和注销账号 |

用户资料的 `total_likes_received` 与此明细采用同一有效点赞查询：统计他人对本人公开帖子（`normal/sold/closed`）及这些帖子下本人正常评论的现存点赞，每个“点赞人 + 内容类型 + 内容 ID”计一次。同一人赞三条不同内容计 3 次。整帖删除或治理隐藏时，其下各评论作者的获赞也不再计入；恢复公开后仍存在的有效赞重新计入。自赞、已撤回的赞、已删除评论以及点赞账号非 `active`（兼容空状态）的记录不计。本人资料、会话刷新、公开资料及关联作者加载均从事实投影，不直接展示数据库兼容列的历史数值；无有效记录时返回 `0`。分页协议和字段类型不变。

通知已读接口在原有响应上附加 `read_receipt`：`recipient_user_id` 表示接收账号，单条/目标回复读取返回实际归属该账号的 `ids` 和 `reply_ids`，全部已读返回 `all_before_id`。全部已读只处理该水位之前的通用通知，新产生的通知保持未读。旧客户端可忽略此附加字段。Android 用回执清理系统通知并阻止延迟重放；新回复推送附带 `notification_id`，使用 `reply_notifications_v1` 高优先级渠道，仍遵从用户的系统通知权限。

`GET /api/notifications` 的列表与上述通用未读计数均排除 `feedback_update`、`feedback_admin_update`；历史工单通知保留在库内，由工单详情消费，不删除或批量改写历史。用户与管理员的工单入口分别使用以下计数：

| 方法 | 路径 | 未读语义 |
| --- | --- | --- |
| `GET` | `/api/feedback/tickets/unread-count` | 本人存在未读管理员回复的工单数，响应 `unread_count` |
| `GET` | `/api/admin/feedback/tickets/stats` | 原业务队列统计保留；新增 `unread_count` 为当前管理员未读更新关联的不同工单数 |
| `GET` | `/api/admin/feedback/tickets` | 每项新增 `admin_unread_count`，为当前管理员在该会话内的未读更新条数，不新增数据库列 |
| `GET` | `/api/feedback/tickets/:id` | 仅本人可查看；成功读取完整详情后在同一事务更新工单未读与本账号该会话的通知 |
| `GET` | `/api/admin/feedback/tickets/:id` | 沿用管理员权限；成功读取完整详情后消费当前管理员在该会话的通知，不替其他管理员已读 |

详情读取先固定本账号该会话的通知 ID 水位。读取期间新增的消息和通知继续保留未读；读取失败、无权访问或已读写入失败均不消费工单未读。已读操作不推进工单业务 `updated_at`。客户端从旧缓存工单通知进入详情时，返回后重新读取通用通知列表。

工单诊断快照（`diagnostics_json`）适用于以下两个用户写入接口：

- `POST /api/feedback/tickets`：可选提交 `diagnostics_json`（JSON 对象字符串，建议采用 `schema_version: 2`，含 `environment`、`runtime_status`、`log_stats`、`recent_logs`）。服务端限制原始大小不超过 `64 KB`，超限时返回 `400`（`诊断数据超出大小限制`）且不落库；入库前按精确敏感键词组剔除凭据与敏感标识，并对字符串值内的 `Bearer`、JWT 三段式及 `cookie/password/token/authorization` 键值进行 `[REDACTED]` 脱敏。
- `POST /api/feedback/tickets/:id/messages`：仅工单提交人可用，`content` 仍必填；新增可选字段 `diagnostics_json`，遵循同一 `64 KB` 上限与清洗规则。非空时以 `{"diagnostics": <cleaned>}` 写入 `feedback_messages.metadata_json`，为空时不写入 `metadata_json`。

## 6.1 统一搜索 (Search)

| Method | Endpoint | Description |
|---|---|---|
| `GET` | `/api/search?type=posts&q=关键词&sort=relevance` | 按标题或正文搜索帖子，支持 relevance/latest/hot |
| `GET` | `/api/search?type=users&q=用户ID或昵称&sort=relevance` | 公开搜索仅支持精确用户 ID 或昵称，支持 relevance/newest |

`q` 去除首尾空白后须为 1 至 64 个 Unicode 字符，支持单字符关键词（例如 `2`、`好`）和单数字用户 ID。不能只包含 `%`、`_`、`*`、`?`、`\` 等通配符。无效输入返回 `400`，正常搜索但无匹配内容返回 `200` 和空 `items`。匿名搜索每个来源每分钟最多 30 次，超限返回 `429` 和 `Retry-After: 60`。

校园资讯 `GET /api/campus/articles?q=关键词` 同样支持 1 至 64 个字符；省略 `q` 时仍返回未按关键词筛选的列表。

## 7. 管理员与超级管理员 (Admin)

需要特殊角色权限 (Admin/SuperAdmin)。

**管理员管理 (Admin)**
| Method | Endpoint | Description |
|---|---|---|
| `GET` | `/api/admin/members` | 获取当前管理员列表，返回用户 ID 与学号/登录账号 |
| `GET` | `/api/admin/candidates` | 管理员候选列表，`q` 支持用户 ID、学号/账号或昵称；分页保留候选资格筛选 |
| `GET` | `/api/admin/candidates/stats` | `edu` 为有有效云端教务配置、可信身份或旧教务授权的现存用户去重数，`other=total-edu`；不表示身份验证人数 |
| `POST` | `/api/admin/invite/:id`| 邀请指定用户成为管理员 |
| `POST` | `/api/teachers/admin/:id/vote-remove` | 投票罢免管理员 |
| `GET` | `/api/admin/feed/metrics?from=YYYY-MM-DD&to=YYYY-MM-DD&feed_kind=all` | Feed 每日指标（曝光/open/CTR/avg_dwell/互动密度/负反馈）；默认最近 7 个上海自然日 |
| `GET` | `/api/admin/feed/metrics/baseline?date=YYYY-MM-DD` | 单日补充基线：top-20 多样性 / 新帖公平性 / 冷启动 CTR |

**超级管理员 (Super Admin)**
| Method | Endpoint | Description |
|---|---|---|
| `GET` | `/api/super/users` | 全局用户风控管理列表，可按用户 ID、学号/登录账号或昵称搜索 |
| `PUT` | `/api/super/users/:id/role`| 直接修改用户角色层级 |
| `POST`| `/api/super/users/:id/reset_password`| 强制重置密码 |
| `GET` | `/api/super/stats` | 获取系统整体统计大盘数据 |

管理用户摘要中的 `student_id` 依次取可信身份学号、最近更新的有效云端配置学号、旧登录账号字段。`academic_configured` 仅表示存在有效配置；食堂评价、集市发布和试卷库统一按 `edu_authorized`（兼容旧 `edu_bound`）判断教务认证准入，登记配置或仅本机连接不授予权限。搜索包含所有有效云端配置学号，已删除配置不用于搜索或展示。本机连接尚未同步时服务端无法据此登记；管理接口不返回学校密码、Cookie 或会话，公开用户接口也不增加学号。

### 教师与课程合并

管理员使用 `/api/admin/teacher-governance`。保留旧客户端的 `/api/api/admin/teacher-governance` 前缀，两者执行相同的登录和管理员权限检查。

| 操作 | 预览 | 执行 |
| --- | --- | --- |
| 教师合并 | `POST /merge-preview` | `POST /merge` |
| 课程合并 | `POST /course-merge-preview` | `POST /course-merge` |

确认预览后提交同一份输入和服务端签发的 `snapshot_token`。课程合并中的 `teacher_pairs` 固定每对来源教师、保留教师及最终姓名。修改名称或配对需重新预览。教师、课程归属及相关数据变化时，执行事务拒绝旧快照并返回 409 `GOVERNANCE_SNAPSHOT_STALE`。升级前生成的旧版预览也需重新获取。写入失败时合并与审计一起回滚。

同一管理员携带相同方案、原因与原凭证重试时，服务端从合并审计返回原执行结果。教师合并回执保留迁移、去重和投票统计，剔除学生冲突明细与评价原文。重新预览相同已执行方案会标记已合并。旧记录缺少完整凭据或回执、批次仅部分重合、管理员或方案改变时返回冲突。预览查询失败返回错误。并发修改关联评价、投票或提交时遇到行锁冲突返回 409，刷新预览后由管理员重新确认。

快照包含相关课程和教师别名。预览按最终教师规范名与别名的归属检查冲突，包含不同来源课程、独立迁入与配对改名。`total_submissions_relinked` 统计本次实际迁入目标课程的来源投稿，排除历史淘汰项及在教师配对阶段被归档且未迁入的来源记录。归属、去重键或状态被治理操作修改的评价推进 `revision`，客户端需刷新后再编辑。

课程合并预览的 `course_aliases_to_create` 和 `total_teacher_aliases_to_create` 分别给出待新增的课程别名列表与教师别名总数，已有别名重挂不计入新增。同名教师合并且保留原名时，新增教师别名数为 0。目标课程改名时，旧名只在该批次的一条课程记录中计数。处理记录的 `loser_course` 和 `subject_name` 分别表示原课程和保留课程。

### 安全中心

| Method | Endpoint | 权限与行为 |
|---|---|---|
| `GET` | `/api/admin/security/overview?range=24h` | 管理员；支持 `1h`、`24h`、`7d`，返回统计与防护运行状态 |
| `GET` | `/api/admin/security/events` | 管理员；按 `severity`、`status`、`actionable` 筛选，返回 `items/total/page/limit` |
| `GET` | `/api/admin/security/events/:id` | 管理员；单条事件详情 |
| `POST` | `/api/admin/security/events/:id/resolve` | 管理员；仅从 `active` 标记为已处理，备注可选，最多 500 个 Unicode 字符 |
| `POST` | `/api/admin/security/events/:id/false-positive` | 管理员；仅从 `active` 标记为误报，备注规则同上 |
| `POST` | `/api/admin/security/events/:id/block` | 管理员；用该事件记录的来源封禁 `{"scope":"route|account","duration_minutes":15|60|1440,"reason":"必填"}`，`route` 取事件所在接口；同一事务内把仍为 `active` 的事件结案（备注“已封禁来源 …：原因”），返回 `event_resolved`；不接受 `all`，来源缺失或归因不可信返回 `409` |
| `GET` | `/api/admin/security/blocks?page=1` | 管理员；生效封禁列表，`source_key` 原值仅超级管理员可见 |
| `DELETE` | `/api/admin/security/blocks/:id` | 管理员；一次解除同一操作组全部封禁 |
| `GET` | `/api/admin/security/logs?page=1` | 管理员；安全中心操作记录（`security_*`：结案、误报、封禁、解除），每页 30 条，按时间倒序；完整管理日志仍为 `/api/super/admin_logs` |
| `GET` | `/api/super/security/blocks?page=1` | 超级管理员；每页 200 条生效封禁，同一操作按 `group_id` 归组 |
| `POST` | `/api/super/security/blocks` | 超级管理员；按来源指纹封禁，`route/account/all` 作用域，`all` 必须 `confirm_global=true`；时长 15/60/1440 分钟；原因最多 200 个 Unicode 字符 |
| `DELETE` | `/api/super/security/blocks/:id` | 超级管理员；一次解除同一操作组全部封禁 |

事件列表默认每页 50 条，最多 100 条；事件和封禁页码最多 10000。事件按最后发生时间、ID 倒序稳定排序。普通登录失败、自动冷却、验证码额度及搜索／内容限流等通过 `actionable=false` 区分，默认待办使用 `actionable=true&status=active`。`severity` 是当前分类解释后的等级，历史严重程度筛选与 DTO 一致；普通记录即使原始等级为 high/critical，也只显示信息／提示且不外发高危邮件。`active_high_count` 与 `actionable_high_count` 均排除普通记录。多账号登录异常按同一可信来源在 10 分钟区间至少 20 个目标、100 次实际失败判定，证据见 `metadata_json.distinct_targets/failure_count/window`，冷却重复请求不参与；具体边界见 [安全运维](../docs/ops/auth-security.md#安全中心降噪与异常核查)。普通管理员只取得脱敏来源指纹，完整来源键仅返回给超级管理员。

结案、误报、封禁和解除都会写入管理员操作日志（`security_event_resolved`、`security_event_false_positive`、`security_block_created`、`security_block_revoked`），封禁日志记录原因、作用域前缀和时长。

事件处置请求接受 `{"note":"处理说明"}`，兼容空请求体；非法 JSON 返回 `400`，不存在返回 `404`，已被其他请求处置返回 `409/security_event_already_handled`，保留第一次处理结论和审计。数据库故障返回 `500`。客户端收到冲突后刷新列表。防护数据加载失败时不沿用旧的健康状态；缺失的运行态保持“未验证”。

## 8. 公共服务 (Public & AI)

### 端侧 Agent

以下接口均要求本站登录，依次检查 `AI_AGENT_DEVICE_ENABLED`（默认关闭）、`AI_AGENT_DEVICE_USER_IDS`（逗号分隔，空名单放行所有登录账号）和有效教务配置（`models.HasAcademicConfig`）。端侧开关独立于 `AI_ENABLED`、`AI_AGENT_ENABLED`。拒绝时返回 403，错误码依次为 `agent_disabled`、`agent_not_allowed`、`agent_edu_required`。收到最后一种错误时引导绑定教务。

- `GET /api/ai/agent/config?client_version=1.7.21&tools=get_schedule,get_exams` 接受三段数字版本和逗号分隔或重复传入的 tools。版本不符合要求返回 403 和 `agent_version_required`。成功返回 min_client_version、system_prompt、model、max_reasoning_effort、file_overview、calculate、tools、skills、budget、remaining、reset_at、unlimited。tools 是已启用且客户端支持的名称到说明的映射。skills 按本次可用工具生成指引，不授予权限。预算含 timeout_seconds、max_rounds、max_tools_per_round、max_calls 和可选的 context_tokens（默认 32768，供 App 选择上下文，旧版本可忽略）。配置源见 [嵌入文件](internal/ai/agentconfig/default.json)。
  - 顶层可选布尔字段 `file_overview` 为 `true` 时，内置代理支持 `read_file` 的 `view` 参数。旧客户端可忽略此字段。字段缺失或为 `false` 时，客户端只声明和发送 `part` 与可选的 `offset`。该能力不授予附件访问权。
  - 顶层可选布尔字段 `calculate` 为 `true` 时，内置代理允许同名只读工具。缺失或关闭时不声明该工具。用户自配接口可直接使用本机验算。旧客户端忽略此字段。
  - `max_reasoning_effort` 固定为 `medium`，仅约束内置 AI。用户使用自己的 API 时仍需通过配置准入，手机直接向所选接口发送模型请求，不向本站提交 API Key，不调用本站模型代理，不占用内置额度。
  - 客户端声明支持的工具，服务端另按 `CAMPUS_CATS_ENABLED` 筛选图鉴。所有查询仍遵循业务页的账号、可见性和授权。配置响应不授予本机访问权，服务端不代查学校、U净或胖乖。旧客户端只声明 `get_laundry_status` 时仍下发共享状态说明。协商到吹风或热水工具后下发新版洗衣参数指引及宿舍设备技能。新客户端连接旧服务端时不注册未下发的工具。
  - `get_erke` 兼容空对象。单问二课直接使用此工具。可传字符串 `year`（学年或起始年份）、`category`（分项名或 A 至 E 代码）和 `query`（本人参加过的活动名关键词），分别最多 16、32、80 个字符。续页保留原条件，将返回的 `next_offset` 传给 `offset`（0–10000 整数）。区分毕业累计、学年要求和分项缺口，筛选活动不改变总分。未同步或不完整时按返回的页面引导本人核对，不把缺项算作零。没有开放活动报名工具。
  - `get_laundry_status` 的 `view` 默认 `status`，取本楼近两分钟的 U净 共享反馈。`devices` 查登记位置，`programs` 查指定楼层和机位的套餐，`orders` 查本人全部在洗进度，不按楼层或机位筛选。`get_water_status` 仅提供本楼热水设备登记位置和使用引导。楼层 `floor` 和机位 `position` 均为 1–99 的整数。企鹅共享吹风机无楼栋目录，`get_dryer_status` 仅接受可选布尔参数 `scan`。Android 本人确认且登录胖乖生活后在本机扫码查机位和标价，iOS 引导到吹风页面。禁止传入原始设备码、凭据或付款信息，助手不提供下单、支付或启停工具。
  - `get_campus_polls` 按分类、发布时间或截止时间查询公开投票列表。`get_lottery_status` 经本人授权查询本期抽奖和个人参与状态。没有投票、加入抽奖或加权工具。
  - `file_stats` 和 `file_table` 仅针对本人当轮选择的 CSV 选区，按 1 起始的列号引用数据。前者用 `value` 和可选的 `group` 做本机统计。后者仅在 App 开启可视化时注册，`columns` 可选 1–12 列，单次最多 200 行，向模型提供前三行预览。图解协议由 App 按开关写入模型请求，`figure_ref` 指向本机已读取的数据。关闭后不要求生成图解。代理不执行图解、不读取本地文件或抓取网页。
  - 仅当考试识别器已就绪且客户端支持时下发 `propose_exam_import`。未下发时，通知技能只整理考试信息。
  - 复习规划先查考试和空档。支持 `propose_study_plan` 的 App 接收整份计划提案，参数为 `{title, tasks: [{title, start, end}]}`，起止时间为本地 ISO 8601 日期时间，精确到分钟。一次最多连续 14 天，每天最多 3 项，每项最多 2 小时。用户勾选并确认后由 App 复核并逐项添加到个人日历。旧客户端继续用表格展示，并可按本人要求用 `propose_calendar_event` 提议单项添加。
- `GET /api/ai/agent/policies?query=转专业 条件` 检索随服务端发布的学校规定原文，关键词去除首尾空白后须为 1–500 个字符，越界返回 400 和 `agent_invalid_request`。返回 `items`，每项含 `title`、`effective_from`（未知时省略）和 `text`，最多四段，没有匹配时为空数组。不计任务额度。
- `POST /api/ai/agent/completions` 使用 OpenAI Chat Completions JSON，最大 8 MiB。model 必须匹配 AI_CHAT_MODEL。同一任务的每次请求使用相同的 `X-Agent-Task-Id` UUID。模型或任务 ID 错误返回 400，超长返回 413。服务端通过 AI_BASE_URL 和 AI_API_KEY 请求中转站。流式请求强制开启 stream_options.include_usage，并逐块转发 SSE。上游 429 保留 Retry-After。
  - 占用额度前检查非空消息、当前开放的工具名、工具参数和结果配对。拒绝越界的校园及附件查询、凭据字段、宿舍楼栋和订单编号、已知设备码格式及远程图片。消息正文和工具数据另检查明确的明文凭据赋值及扫码链接。用户图片仅接受内嵌 JPEG，尺寸上限为每边 4096 像素。非法请求返回 400 和 `agent_invalid_request`，不调用上游。历史与收尾请求可以保留已授权的成对查询，省略当前轮工具声明。客户端拦截的无效调用用 `_guga_invalid`、空参数和仅含 `error` 的结果配对，不回传原参数。该标记不能注册成工具。
  - `read_file` 读取本人当轮选择的长文档。`part` 为 1–50000 的整数，`offset` 为 0–2000000 的整数。可选的 `view` 枚举为 `text`（默认，读取正文）和 `overview`（从指定段起概览，省略偏移或传 0）。实际范围和授权由 App 复核，概览带非零偏移时由 App 返回错误回执。
  - `calculate` 只接收 `expression` 字符串（1–256 个字符）。App 本机按双精度验算，支持十进制、科学记数、四则、幂、括号、`pi`、`π`、`e`、常用初等函数和弧度制三角函数。嵌套最多 24 层，最多 96 个表达式节点，非零值绝对值限制为 1e-100 至 1e100。成功返回数值 `value`，错误返回 `error`。使用普通工具批次上限。服务端只校验和转发，不能访问手机数据。
  - 代理按白名单构造请求，只接受顶层 `reasoning_effort` 选择强度。`low` 保留，未填、高于中档或未知值统一使用 `medium`。忽略 `reasoning`、`thinking`、`enable_thinking` 和供应商扩展。上游以 400 或 422 拒绝强度参数时，返回 422 `agent_reasoning_unsupported`，不自动改用未知默认强度重试。其他普通响应保留中转站状态码和正文。
- 北京时间零点重置。AI_AGENT_DAILY_TASK_LIMIT 默认 5，AI_AGENT_TASK_MAX_CALLS 默认 12。超限返回 429 和 `agent_daily_limit` 或 `agent_task_limit`。AI_QUOTA_EXEMPT_USER_IDS 仅免每日限制，返回 unlimited=true、remaining=-1。一次调用在输出前失败时释放该调用的占位，仍计入该任务的调用次数。当天同任务存在其他在途或成功调用时仍占一次日额度。
- Go 仅转发消息、工具数据和模型响应，正文不入库、不写日志。额度表关联账号、任务和调用 ID，用量表记录用户哈希、调用 ID、模型、Token、延迟和错误分类。升级前在既有 AI 表上执行 [增量迁移](sql/20261218_ai_device_agent.sql)。关闭端侧开关并重启可停用入口。回退旧版本时保留新增列和账本，旧滚动窗口忽略端侧状态。

### 本人 AI 权限总览

| 方法 | 路径 | 结果 |
| --- | --- | --- |
| GET | `/api/ai/permissions/overview` | 需登录，`Cache-Control: no-store`。返回 `services`（服务 ID、名称、站点配置状态、说明）、`policies`（可选策略）、`permissions`（当前用户每项 scope、策略、名称、说明和可编辑状态）、`competition_profile_enabled`。 |
| PUT | `/api/ai/personal-data-access` | 用 `scope` 和 `policy` 更新本账号的单项偏好，策略为 `ask`、`always` 或 `never`。 |
| PUT | `/api/user/competition-capability-profile/ai-access` | 用 `enabled` 更新本账号的竞赛画像 AI 解释授权。 |

`GET /api/ai/capabilities` 同时返回 `services` 和总览路径。`device_agent` 表示 App 校园助手站点开关，账号准入以 `/api/ai/agent/config` 为准。`campus_agent` 和顶层 `chat_enabled` 仍表示旧版服务端问答。

连接范围仍由本人连接接口管理。机器人 runtime 新增 `publication`，每项含 `action`、`reason`、`message`。插件仅在 `/bot/policy` 包含 `publication_controls_supported: true` 时在心跳附加本机评论与发帖开关。详见[统一权限契约](../docs/design/adr/006-ai-permission-management.md)。

### 其他公共服务

| Method | Endpoint | Description |
|---|---|---|
| `POST` | `/api/upload` | 上传单张图片/文件 |
| `POST` | `/api/upload_multiple` | 逐项返回结果的图片批量上传，1–9 张 |
| `GET` | `/api/announcements/active` | 获取活跃系统公告 |
| `POST` | `/api/feedback` | 提交产品功能建议或Bug |
| `POST` | `/api/ai/schedule-import` | 已登录用户提交课表通知，返回待核对的预览，详见上文「课表 AI 导入」。 |
| `POST` | `/api/ai/exam-import` | 已登录用户提交考试通知，返回班级选项或待确认的考试安排，详见上文「考试 AI 导入」。 |

> **注**: 以上仅为摘要级接口列表。请求载荷 (Body) 和返回体结构请参考对应处理器 (Handlers) 的 Go 源码定义。

图片上传接受 JPG、PNG、GIF，单张最多 10 MiB，最长边不超过 12000 像素且总像素不超过 5000 万；先校验尺寸，再解码验证图片内容。客户端选择后即可上传，响应继续返回 `file_id`、`url`，发帖只需认领已上传的文件。上传后仍为 `temporary/private`，未发出的图片沿用临时文件留存与配额规则；成功重传相同图片会刷新当前用户授权的临时保留窗口，文件创建时间与访问权限保持不变，正在删除的文件仍拒绝复用。发帖认领后才生成公开预览任务。GIF 保留动画原文件，静态首帧预览使用保留透明度的 PNG；PNG 预览同样保留透明度并采用无损编码压缩。

预览沿用 `_v1_thumb`、`_v1_medium`、`_v1_viewer` 路径与原图回退。普通图片的长边上限仍为 480、1280、2048；长宽比达到 3 的长图改按短边 320、960、1280 和总像素 150 万、500 万、1000 万的双重预算等比缩放，避免长截图文字被固定长边缩成窄条，不放大小图，不为达到固定字节数强行降清晰度。已有 ready 预览和原图保持不变，无需迁移或批量重编码。

### 校园猫图鉴、识猫与投票

图鉴接口允许游客访问。识猫、待辨认照片、投票和本人投稿复用主站账号鉴权。识别请求必须提供 `site: {"source":"photo","lat_e3":41727,"lon_e3":123488}`；数值是 WGS84 千分之一度整数。`source=camera` 只供本次现场拍摄，须附终点 `accuracy_m`、`captured_at` 和 `capture`：`start_lat_e3/start_lon_e3/start_accuracy_m/start_fix_at/opened_at/returned_at/end_fix_at`。时间为 RFC3339。相机前取点在打开前 15 秒内，返回后自动取点在 20 秒内（2 秒时钟容差），窗口最多 90 秒，收到请求距返回不超过五分钟。前后网格距离不得超过 150 米，两点及定位误差必须均可确认在校内。图片带有 GPSHPositioningError 时通过 `accuracy_m` 向上取整传入。无校内凭据、校外或靠近校界导致无法确认时返回 422，不送视觉网关。通过后 `verified_site` 只返回给任务所有者。公开投稿传 `share_location=true` 才使用已核验地点，发布端不能另传坐标覆盖；默认不公开地点。只有已归档且有点的目击进入地图，旧记录不补点。公开投稿可带选填的 `observation`（去首尾空白后最多 120 个 Unicode 码点），一并用于所选裁剪区域；管理员需核对观察与照片。公开投稿按猫咪裁剪区域独立审核。待审核图只对管理员开放。

| 方法与路径 | 行为 |
| --- | --- |
| `GET /cats/map` | 目击地图；默认显示列表，主动打开高德底图才连接第三方。 |
| `GET /cats/api/feed` | 加 `located=1` 只查有地点的记录，额外返回 `lat_e3`、`lon_e3`。 公开的已归档目击，按目击时间、目击 ID 倒序；同时传回 `after_seen`、`after_id` 翻页。每项含档案编号、猫名、照片、目击时间及选填的 `observation`。 |
| `GET /cats/api/home` | 图鉴列表、最近 30 天活跃档案数和待投票数。`q` 按名称片段或编号查全库，`ids` 可传最多 200 个以逗号分隔的收藏 ID，`sort=recent` 按最后目击排序 |
| `GET /cats/api/cats/{id}` | 档案和公开目击，包含目击时间、图像与缩略图地址 |
| `GET /cats/media/{crop\|thumb}/{sighting_id}.jpg` | 已归档的公开区域图。待辨认、无有效结论或已撤回的图片返回 404 |
| `PUT /api/campus-cats/recognitions/{id}` | 上传识别，接受后返回 202 和任务状态 |
| `GET /api/campus-cats/recognitions/{id}` | 当前账号指定任务的状态和结果 |
| `GET /api/campus-cats/recognitions/latest` | 当前账号最近一个未过期任务 |
| `GET /api/campus-cats/recognitions/{id}/crops/{region}` | 本人读取待发布的实际裁剪图，区域下标从 0 开始 |
| `POST /api/campus-cats/recognitions/{id}/publish` | 显式提交 `{"regions":[1],"observed_at":"2026-11-30T07:32:00Z","publish_photo":true}`，生成待审核记录。同任务重复提交返回首次结果 |
| `GET /api/campus-cats/ballots` | 读取开放的投票、候选档案的公开参考照、票数和本人已选项。`id` 可定位指定投票 |
| `GET /api/campus-cats/ballots/{id}/photo` | 读取开放投票的裁剪图 |
| `POST /api/campus-cats/ballots/{id}/vote` | 提交 `{"option_id":123}`，截止前可改选，截止后返回 409 |
| `GET /api/campus-cats/sightings` | 本人投稿、目击时间、投票截止时间和驳回原因。`sort=recent` 按提交顺序倒排，`status` 可筛选 `review`、`pending`、`confirmed`、`rejected` |
| `DELETE /api/campus-cats/sightings/{id}` | 撤回本人投稿并删除对应照片与开放投票，返回 204 |
| `GET /api/admin/campus-cats/cats/{id}/sightings` | 下架管理分页，每页 40 条；下一页同时传回 `next_after_id`、`next_after_seen` 对应的 `after_id`、`after_seen`。 |
| `GET /api/admin/campus-cats/reviews` | 管理员读取待审核队列 |
| `GET /api/admin/campus-cats/reviews/{id}/photo` | 管理员查看待审核裁剪图 |
| `POST /api/admin/campus-cats/reviews/{id}` | 管理员提交 `{"action":"approve"}` 或 `{"action":"reject","reason":"…"}`，驳回必须填写原因。重复审核返回 409 |

列表支持 `after_id`，每页最多 40 条，`next_after_id=0` 表示读完。图鉴及档案详情使用 `sort=recent` 时，同时传回响应中的 `next_after_seen` 作为下一页 `after_seen`。历史记录以提交时间作为目击时间。

识别接受 JPG、PNG、WebP，解码前照片大小上限 6 MiB，同时限制像素。`id` 格式为 `cats-` 加 32 位小写十六进制。`cloud_photo=true` 表示本人同意照片交由统一视觉网关处理。新版发送 `stage_publication=true` 暂存可公开区域供本人预览，可附 `reference_cat_id` 优先比对当前档案。`publish_photo=true` 的旧版请求在识别成功后将可公开区域提交审核。识别状态为 `queued`、`running`、`done`、`failed`，猫框为 0 到 1 的 `[x, y, width, height]`。`scene_status=no_cat` 返回空列表。网络重发沿用任务编号。任务和未发表裁剪预览最多在内存保留 30 分钟。单实例运行一个识别任务并保留四个等待位置，每账号每 30 分钟接受六次。

审核通过后才按分数归档、建档或开放 24 小时投票。投票期限从审核通过计算，图鉴按用户提交的目击时间展示。统一视觉网关最多接收 12 个档案参考照，参考列表截断时停止自动建档。已有档案分数达到 0.70 且不低于新猫选项时可自动归档。参考完整且新猫分数达到 0.80 并领先候选时可自动建档。投票按有效票数、模型分数和选项编号结算，同一张照片的两个区域不能归到同一档案。零有效票时清除对应图像。驳回时清除裁剪图并保留原因。审核和操作日志同事务提交。

## 表情包导入、投稿与审核

本机图片/ZIP 导入不发送文件到服务端。以下接口仅用于用户主动上传分享和审核。

| 方法 | 路径 | 权限与行为 |
| --- | --- | --- |
| GET | `/api/emoji/packs` | 公开目录默认仅含官方包，`include_community=true` 增加已审核的社区包。两类包均可返回 `media_version: 1`、`cover_asset_id`、`icon_asset_id` 与最多四个 `preview_asset_ids` |
| GET | `/api/emoji/packs/:id`、`/:id/manifest`、`/:id/assets/:assetId` | id 为稳定作品 ID；默认当前上架版，version 可显式选择已审核历史版，前提是整包仍上架；发送图片支持 Range/If-Range |
| GET | `/api/emoji/packs/:id/cover`、`/:id/assets/:assetId?variant=thumbnail` | 已上架作品的封面/静态缩略图；cover 支持 `variant=icon`；同样校验 version 和整包状态 |
| GET/POST | `/api/emoji/creator` | 本人读取申请/创作者状态，或提交 `{description, rights_confirmed:true, version}`；未申请返回 `{status:none,version:0}` |
| GET | `/api/emoji/submissions` | 当前账号投稿；page 默认 1，limit 默认 20、最大 50；返回 items/total/page/limit，按创建时间和 ID 倒序 |
| POST | `/api/emoji/submissions` | 登录 + 社区规则确认 + 当前 active 创作者权限；multipart 上传；同账号内的 Idempotency-Key 唯一 |
| GET | `/api/emoji/submissions/:id`、`/:id/assets/:assetId` | 作者或现任管理员预览；其他账号返回 404 |
| DELETE | `/api/emoji/submissions/:id` | 仅作者撤回，幂等；停止公开访问并回收服务端图片，保留状态记录 |
| GET | `/api/admin/emoji-packs` | 现任管理员；默认 status=pending；支持 published/rejected/unpublished/withdrawn 及同一分页协议 |
| GET | `/api/admin/emoji-packs/:id`、`/:id/assets/:assetId` | 现任管理员查看详情和全部内容 |
| POST | `/api/admin/emoji-packs/:id/review` | JSON `{action: approve\|reject\|unpublish, reason: string}`；仅允许合法状态转换，不能审核自己投稿 |
| GET | `/api/admin/emoji-creators` | 现任管理员；status 为 pending（默认）/active/rejected/suspended，page 默认 1，每页 20 |
| POST | `/api/admin/emoji-creators/:userId/review` | `{action: approve\|reject\|suspend, reason, version}`；本人不能自审；拒绝/暂停必填原因；乐观版本失效返回 409 |

投稿 multipart 字段：`name`（1–40 个字符）、`description`（可选，最多 300 个字符）、`rights_confirmed=true`、`names`（与图片一一对应的名称 JSON 数组），多张图片共用 `images` 字段。`Idempotency-Key` 为 16–64 位字母、数字、下划线或短横线；重试必须沿用同一键和同一内容，不同内容复用键返回 409。字符按 grapheme 计数，名称/单张名称额外上限 1200 UTF-8 bytes，简介 6000 bytes。

新增可选字段 `cover_index`、`icon_index` 为从 0 开始的素材序号，缺省封面为首张、图标跟随封面；`tags` 是最多 5 个、每个最多 12 个 grapheme 的公开标签 JSON 数组。更新作品时传 `pack_id`（本人稳定作品 ID），同一作品只允许一份待审新版本，版本号由服务端持锁递增。公开图片、文字、封面和标签均绑定该不可变版本，客户端不能手工指定官方身份或版本号。

创作者申请 description 为 1–300 个 grapheme、最多 6000 UTF-8 bytes。pending 状态相同内容重试幂等，已驳回/暂停可携当前 version 补充材料重新申请；active 不能通过申请接口自行变更权限。审核原因最多 300 个 grapheme 且 500 个 code points。创作者权限暂停不删除已安装内容或自动下架原已审核作品，但会阻断新增投稿及待审作品通过；历史投稿无需补授权记录，历史作者不自动成为创作者。

每次最多 100 张；单张 10 MiB；包括 multipart 开销在内的请求体最多 50 MiB，客户端保留开销余量，图片总量最多 49 MiB。每账号最多 5 份待审核、有效投稿图片合计最多 100 MiB。仅接受真实 PNG/JPEG/GIF，静图边长最多 4096，动图边长最多 2048、最多 500 帧且累计逻辑画布最多 32M 像素。服务端检测真实格式并规范化图片，不信任文件名、客户端 Hash/MIME 或资源路径。

审核 `reject` / `unpublish` 必须填写原因；最多 300 个 grapheme，且不超过 500 个 Unicode code points 以兼容管理员日志字段。审核状态变化和管理员日志同事务写入，重复/过期处理返回 409。新表单可重新投稿；已拒绝/撤回的旧请求重试仍返回原记录，不会重新进入待审。

社区目录条目在旧字段外增加 `source=community` 和 `description`，不包含作者 ID。Manifest 使用与 Dart 一致的递归排序紧凑 JSON，不额外转义 HTML 字符；图片名称中的 Unicode 行/段分隔符规范为空格。社区包下载到本机后使用 local 资源身份发送；official 身份仍只授予内嵌官方资源。原内嵌官方包及其 Hash/版本保持不变。下架/撤回的包在目录中消失，详情/Manifest/资源返回 404；下载资源使用 `Cache-Control: no-store`，私有预览为 `private, no-store`。

目录另返回 `author_name`（公开昵称快照）、`tags`、`cover_asset_id`、`icon_asset_id`、`preview_asset_ids`、`media_version=1`。派生图不进入旧 Manifest；服务端按 256/320/96px 长边生成静态缩略图/封面/图标，旧包按授权后的发送图回退生成。GIF 先合成局部增量帧再缩放。私有详情的 assets 接口也支持 `variant=thumbnail`，本人/管理员的 `/:id/cover` 与 `variant=icon` 受相同权限保护。

新版本通过后，原公开版转为 superseded；目录只显示当前 published 版本。下架关闭该作品所有历史版本的公开路由。撤回待审/驳回版本只回收该次投稿；撤回已发布或 superseded 作品回收整个版本族（含待审更新）。账号 100 MiB 投稿空间包括服务端派生图。全部表情包免费，不引入价格或订单。

错误码：400 `emoji_pack_invalid` / `emoji_rights_required`；401 认证失败；403 `admin_required` 或既有社区规则门禁；404 `emoji_pack_not_found`；409 `emoji_pack_conflict`；413 `request_body_too_large` / `emoji_pack_too_large`（请求体超限）；429 `emoji_pack_quota`；503 `emoji_upload_busy` 并附 Retry-After。该上传路径使用业务事务幂等，不经过普通写接口的 1 MiB 幂等响应缓存；其他写接口的大小限制保持不变。未审核图片不写普通 `files` 公开记录，存储与清理见 [运维说明](../docs/ops/emoji-packs.md)。

403 `emoji_creator_required` 表示尚未开通、已暂停或账号不可用；这不等于当前操作管理员被撤权。申请、审核、封面、缩略图与版本状态均由服务端复核。

## 试卷库

普通接口均需 JWT；普通用户还需完成教务认证，管理员可绕过教务认证。

- `GET /api/exam-papers`：已发布列表，支持 `keyword`、`academic_year`、`semester`、`exam_type`、`sort`、`page`、`page_size`。响应额外包含 `academic_years`：全部已发布试卷的去重学年列表，按倒序排列，不受本次筛选条件影响。
- `GET /api/exam-papers/:id`：已发布详情。
- `POST /api/exam-papers/upload-sessions`：创建 10 分钟有效的远端直传会话。JSON 字段为 `course_name`、`academic_year`、`semester`、`exam_type`、`privacy_confirmed=true`、`file_size`，成功返回 `session_id`、`upload_url`、`upload_token` 和 `expires_at`。文件服务器按 `expected_size + 1` 字节流式早停，实际 PDF 字节数必须与授权中的 `expected_size` 完全一致，大小不符时不会进入 PDF 深度校验或落盘。
- `POST /api/exam-papers/upload-sessions/:id/complete`：提交文件服务器返回的 `receipt`，验证会话归属和回执后创建试卷投稿；普通用户最多同时保留 5 份待审核投稿。重复完成同一会话会返回同一份试卷，不重复创建记录或任务。
- `POST /api/exam-papers`：仅供 `local` 存储模式下的旧客户端使用。启用 `remote` 后立即返回 HTTP `426` 和 `client_upgrade_required`，主服务器不会读取 multipart 文件体。
- `GET /api/exam-papers/my-submissions`：我的投稿列表，支持 `status=all|pending|published|unpublished`、`page`、`page_size`；响应中的 `status_counts` 返回本人全部投稿在 `all`、`pending`、`published`、`unpublished` 各状态下的数量。未传 `status` 时为兼容旧客户端，仅返回待审核和已发布投稿。
- `DELETE /api/exam-papers/my-submissions/:id`：删除本人投稿。`pending` 状态执行撤回；`published`、`unpublished` 状态执行永久删除，并按实际奖励状态撤销经验。成功响应为 `{"message":"投稿已撤回|投稿已永久删除","exp_revoked":true|false}`。
- `GET /api/exam-papers/:id/preview`：内联预览，不增加下载量。
- `GET /api/exam-papers/:id/download`：附件下载并原子增加下载量。

用户投稿首次审核通过时发放 30 经验。管理员下架或投稿人永久删除时按该投稿的原发放金额扣回。试卷列表和详情响应中的 `reward_revocable` 仅当已发放奖励且尚未撤销时为 `true`。

管理员接口：

- `GET /api/admin/exam-papers?status=pending|published`
- `GET /api/admin/exam-papers/pending-count`
- `GET /api/admin/exam-papers/:id`
- `POST /api/admin/exam-papers/:id/approve`
- `POST /api/admin/exam-papers/:id/reject`
- `PATCH /api/admin/exam-papers/:id`
- `POST /api/admin/exam-papers/:id/unpublish`

功能错误统一为 `{"error":"中文说明","code":"机器错误码"}`。

远端上传相关错误码包括：`request_body_too_large`、`invalid_upload_session_request`、`privacy_confirmation_required`、`invalid_file_size`、`file_too_large`、`upload_session_not_found`、`upload_session_expired`、`upload_session_invalid`、`upload_receipt_invalid`、`upload_retry_exhausted`、`upload_unclaimed_quota_exceeded`、`exam_paper_pending_limit_reached`、`duplicate_exam_paper`、`storage_unavailable` 和 `client_upgrade_required`。两个上传会话 JSON 接口的请求体上限均为 64 KiB，超限返回 HTTP `413`。上传 token 只能对应一个上传会话和一个 `expected_size`；首次成功后，同一 token 的重放返回原始回执且不会重复落盘，其他 token 不得消费该会话。独立文件服务对同一会话最多记录 3 次上传失败，第 4 次在读取请求体和占用 PDF 校验槽位前返回 HTTP `429` 与 `upload_retry_exhausted`；失败事实会保留至授权过期后 24 小时，孤立且超过保留期的记录由维护任务清理，避免重启或维护意外重置有效重试限制。每个用户的未认领文件实际字节数和进行中上传预留量合计最多 100 MiB，超限同样在读取请求体前返回 HTTP `429` 与 `upload_unclaimed_quota_exceeded`。文件被认领、移入回收站或作为 7 天未认领文件清理后会持久释放配额。损坏的 `uploading` 或 `completed` 会话状态会按单份 20 MiB 保守计入配额，并由维护任务隔离为 `.corrupt` 文件；隔离文件保留 7 天后清理。`readonly-remote` 模式禁止创建新上传会话和旧 multipart 上传，但允许已创建会话提交回执完成入库。

文件存储维护结果除原有文件、回收站和会话清理计数外，还包含 `upload_failure_records_removed`、`corrupt_upload_session_records_quarantined`、`corrupt_upload_session_records_removed` 和 `upload_session_temp_files_removed`，分别表示过期孤立失败记录、当次隔离的损坏状态、过期隔离状态及崩溃遗留会话临时文件的清理数量。


## 个人 AstrBot 集成（默认关闭）

启用与真实联调状态见 [插件 README](../astrbot_plugin_sylulive/README.md)。主模型在人部署的 AstrBot，业务仍由 Go 统一校验。以下 OAuth/集成/连接管理接口绕过全局响应幂等缓存，不能缓存凭证、nonce 或重放旧来源；动作使用业务内 `operation_id`/`action_id`。

| 路径 | 身份 | 用途 |
| --- | --- | --- |
| `POST /api/oauth/device_authorization` | 公开客户端 `client_id=sylulive-astrbot` | URLencoded：`installation_id` UUID、自报名称、scope；返回 RFC8628 字段，有效10分钟 |
| `POST /api/oauth/device_authorization/cancel` | 本次设备 secret | URLencoded `client_id`、`device_code`；取消待处理请求，已批准但未完成换令牌的授权也撤销；不接受网页 user_code |
| `POST /api/oauth/token` | 设备 secret 或 refresh token | URLencoded；device grant 或 refresh grant。access 10分钟、refresh闲置7天、绝对30天；同一 `refresh_request_id`（UUID）可恢复丢失的刷新结果，其他旧 refresh 重用撤销该授权 |
| `POST /api/oauth/revoke` | 所撤凭证 | RFC7009，同属授权一并撤销；不会注销 App 登录 |
| `GET /api/connected-apps` | App 登录 | 本人的连接列表及 `personal_data_enabled` 服务状态，不返回凭证 |
| `POST /api/connected-apps/personal-sync/grades` | 本人 App 当前有效登录、明确上传确认 | `consent:true`、`fetched_at`、`year`、`semester`（3/12/16）及最多1000条 `grades`；白名单字段 `course_name`、`score`、`credits`、可选 `gpa`/`course_nature`，不收学校凭据；需个人查询开关与隐私设置允许，来源标记为用户上传，不授予学生资格 |
| `DELETE /api/connected-apps/personal-sync/grades` | 本人 App 登录 | 删除本人上传成绩副本，关个人查询开关后仍可删除，不删除 App 原有教务快照 |
| `GET /api/integrations/v1/me/grades` | `academic:grades:read` | 仅本人的已同步成绩，支持 `offset`、`limit`（1至50），返回覆盖学期、过期/部分标记与下一页；需个人查询开关 |
| `GET /api/integrations/v1/me/erke` | `academic:erke:read` | 仅本人主动同步的二课摘要；上传/删除沿用 `/api/personal-snapshots/erke`，不是学校实时查询 |
| `POST /api/connected-apps/device-requests/lookup` | 本人 App 登录 | JSON `user_code`，返回待核对范围与一次性确认 nonce |
| `POST /api/connected-apps/device-requests/:id/decision` | 本人当前有效 App 登录 | `allow`、`scopes`、`confirmation_nonce`；替换还须旧 `replace_binding_id` 与 `expected_epoch` |
| `POST /api/connected-apps/:id/revoke` | 本人 App 登录 | 立即撤销，无近期登录额外门槛 |
| `GET /api/connected-apps/bot` | 本人 App 登录 | 返回 `can_create`（当前角色是否允许新建）、`policy_supported`、安全公开板块选项、`bot`（独立ID、名字、头像、启停、公开创建者、policy）和实际自动评论开关／授权状态 |
| `GET /api/connected-apps/bot/runtime` | 本人 App 登录 | 本人机器人的控制／连接／心跳综合状态及最近浏览、计划、成功发言元数据；不返回凭据或执行会话ID |
| `POST /api/integrations/v1/bot/runtime` | 有效集成授权及 `community:read` | 仅报告绑定自己的非正文运行元数据并获得两分钟执行占用；不授予内容写入权限 |
| `POST /api/connected-apps/bot` | 本人当前有效 App 登录；新建仅限管理员／超级管理员 | `{name,avatar,enabled,policy}`；一人一个。普通用户新建返回 `403 admin_required`，已存在的本人机器人仍可编辑、启用或暂停。纯暂停只发 `{enabled:false}`，无需近期认证。旧请求省略头像和policy时保留已有值 |
| `GET /api/integrations/v1/bot/policy` | `community:read` | 仅返回本连接对应bot的ID、启停和policy，不含创建者私有资料；无bot返回null |
| `GET /api/integrations/v1/binding` | scoped Bearer | `profile:read_minimal`，账号 ID 与昵称、授权范围 |
| `POST /api/oauth/legal-consent/challenge` | `client_id` 与当前有效未使用的 `refresh_token` 表单 | 返回当前 `version`、10分钟 `nonce`、`expires_in`、`base_required`、`edu_required`；只展示不记录同意，不轮换凭据 |
| `POST /api/oauth/legal-consent/decision` | 同上及本人明确确认 | 表单另含 `nonce`、`version`、`agreement_type=base/education`、`accepted=true`；只接受已展示的同类当前版本，消费 nonce 并原子保存 `scene=astrbot` 同意及审计，基础协议不捆绑教务专项授权 |
| `GET /api/integrations/v1/community/posts` | `community:read` | `query`、`after_id`、`limit`（1至20），最近/搜索公开普通水帖 |
| `GET /api/integrations/v1/community/posts/:id` | 同上 | 文字详情、`post_id`、`source_version`；`data` 就是帖子 DTO |
| `GET /api/integrations/v1/community/posts/:id/replies` | 同上 | 评论分页，`after_id` 与 `limit` |
| `GET /api/integrations/v1/community/replies/:id/context` | 同上 | 线程根和精确目标；删除正文不恢复 |
| `GET /api/integrations/v1/community/stickers` | 同上 | `query`、`limit`、`after_sticker_id`，内置表情 ID 与标签 |
| `GET /api/integrations/v1/community/sections` | 同上 | 活跃版块 slug 与标题 |
| `GET /api/integrations/v1/me/public-posts` | `content:read_own_public` | 服务端从授权推导本人；不接收 owner 参数，仅正常普通社区帖子 |
| `GET /api/integrations/v1/bot/capabilities` | `community:bot_post` | 返回当前 `auto_post` / `media_upload`；服务、授权、bot 状态与独立策略共同限制 |
| `POST /api/integrations/v1/bot/media` | 同上 | 仅一个 `file` multipart 字段，最多4MiB，每授权24小时最多6次；实际格式/尺寸及上传配额复用原校验，文件属于独立 bot，未发布前私有 |
| `POST /api/integrations/v1/bot/posts` | 同上及提案依赖 | `kind=post`、本轮来源 `sources`、可选 `image_file_ids`；服务开启且 bot 明确允许才发布，每24小时最多1帖 |
| `POST /api/integrations/v1/actions` | `community:propose` | 只创建草稿，不能发布；需开启提案开关 |
| `GET /api/integrations/v1/actions/:id` | `actions:read_own` | 本授权动作，不能得到发布确认 nonce；来源变更时阻断旧草稿正文 |
| `GET /api/connected-apps/actions/:id` | 本人 App 登录 | 草稿预览与5分钟确认 nonce；本人官网使用 |
| `POST /api/connected-apps/actions/:id/decision` | 本人 App 当前有效登录 | `allow`、`draft_version`、`payload_hash`、`confirmation_nonce`；发布需独立开关，拒绝无需重复验证 |

核对设备请求、批准新连接、机器人创建／编辑／启用和本人确认发布均使用当前有效的本站登录及对应 nonce／版本校验，不额外要求30分钟密码证明。`POST /api/auth/reauthenticate` 返回 `valid_until`，不新建登录、不延长令牌、不影响其他会话。

助手凭证不能调用普通 App API，App JWT 也不能调用集成 API。允许的 scope 为 `profile:read_minimal community:read content:read_own_public actions:read_own community:propose checkin:write community:bot_reply community:bot_post academic:grades:read academic:erke:read` 的子集；提案必须同时批准读取和结果查询，自动评论和发帖分别需独立 scope，旧连接不自动扩权。个人查询需 `INTEGRATION_PERSONAL_DATA_ENABLED` 开启，Web/App 不因同步成功自动选择查询 scope。QQ 连接和本站签到不要求学校身份；本人同步资料不会因此获得可信学生资格。缺少学校资料返回 `academic_sync_required`，在官网「个人资料同步」修复，不撤销基础连接；无权限失败返回稳定 `code`，OAuth 错误使用 `error`。所有含授权数据的响应设置 `Cache-Control: no-store`。

机器人 `policy` 字段包括 `public_read_enabled`、`reply_enabled`、`sticker_enabled`、`post_enabled`、`image_enabled`、`allowed_post_types`、`blocked_terms`、`block_links`、`hourly_reply_limit`（可选，0–60，0或缺省表示无小时上限）、`daily_reply_limit`（1–100）和 `min_reply_interval_minutes`（1–1440）。默认只读，新增发帖与配图字段缺省为 false，旧评论权限不扩大为发帖权限。允许板块为校园生活／课程学习，禁链接，新建默认每滚动1小时15条、每滚动24小时100条且至少间隔1分钟；`GET /api/connected-apps/bot` 的 `default_policy` 是新建表单的默认规则，已有机器人使用 `bot.policy`，保存后重新读取服务端确认结果。已有设置保持不变；本人可保存更高频率，平台最高100条／滚动24小时、至少间隔1分钟；投诉、迎新求助、敏感或停用板块不可授权。屏蔽词最多20个，每个1–24字，按全角ASCII、零宽及空白规范化后匹配；不是语义审核。认证社区读取受机器人启停与白名单约束，最终自动发布事务复核规则、scope、信誉、社区禁言和平台开关。发帖来源版本重新核验，图片只接受 bot 自有或获上传授权的有效文件，发布与图片绑定原子提交。普通人工确认路径拒绝 bot 来源/配图载荷。公开用户 `ai_bot` 只返回创建者公开ID与昵称，普通用户昵称不会产生系统标记。

**AI 等级**：机器人账号的 `exp` 与公开用户 `exp` 字段同源，`GET /api/connected-apps/bot` 也返回 `exp`。机器人与用户一样获得每日首帖 10、首评 3 经验；他人点赞机器人帖子或评论每次 +2，取消对称扣回且不低于 0，创建者本人点赞不计。客户端对带 `ai_bot` 的作者使用独立阈值 0/30/100/250/600/1200/2500/5000 计算 AI Lv.1–8，并以「创建者昵称创建的 ✦ AI Lv.N」胶囊代替普通等级徽章。

自动评论在同一事务复核当前授权、独立身份、来源版本、版块、禁言、规则和额度；同一操作幂等；顶层评论同帖只参与一次，精确回复按真实目标评论去重，含删除后的历史回复，不因删内容重置。精确目标需同帖、正常且版本一致；拒绝自己或其他托管 AI 的评论及对AI帖的顶层自评；AI帖下人类的具体评论仍可跟进，根线程及通知对象由服务端推导。顶层、楼中楼和表情共用本人设置的滚动24小时额度和间隔（平台最高100条、最短1分钟）。自动机器人不受人工确认代发的20次发布上限阻挡；自动提案仍受每24小时130次尝试上限约束。读取在返回前再次核验暂停和范围变化；权限变化返回稳定错误，不返回已读取的旧正文。

运行状态协议：管理响应新增 `runtime_supported:true` 与 `runtime`；`/bot/policy` 同时返回本人 binding 的不透明ID／代次及 bot `revision`。资料、权限或启停保存递增版本。心跳只接受 `session_id`（UUID）、`sequence`（递增正整数）、`revision`、`state`、`error_code`、`round_id`（可空UUID）、`read_count`（0–5）与 `next_run_in_seconds`（0–86400），拒绝额外字段／查询参数；每绑定每分钟最多12次。状态限定 idle/waiting/loading/completed/empty/error/paused/disabled/scope_required/cooldown/stopped，错误码限定为空或固定的执行／网络／模型配置错误，不接受正文、账号参数或客户端发布结果。

`GET /bot/policy?reply_targets=1` 可为已启用文字自动评论的本人机器人返回最近24小时内最多8条待处理的公开评论。同一响应的 `mention_name` 提供服务端已核实唯一的机器人显示名（小写），无可用名称时为空，供定时浏览与优先互动一致识别点名。每项目仅包含 `post_id`、`post_type`、`reply_id` 和 `source_version`。候选来自对机器人评论的明确回复、机器人帖子下的顶层评论，以及公开评论中以空格或标点分隔的唯一机器人昵称 `@名称`。排除已答复、已删除、AI 发送和当前不可读的来源。未获得 `community:bot_reply` 或仍处于发言额度限制时无候选。执行端沿用公开上下文与原发布接口复核来源。

同一有效 binding 的不同执行会话在两分钟占用内返回 `bot_runtime_busy`；旧序号返回 `stale_bot_runtime`，旧规则版本返回 `bot_policy_changed`。正常 stopped 释放占用，异常退出等待过期。首次加入运行协议后，自动评论／发帖必须携带当前 `runtime_session_id` 和 `bot_revision`，最终事务验证 binding、会话、占用和版本；旧插件省略这些字段返回 `bot_runtime_required`，普通本人确认发布拒绝这些机器人载荷。历史未加入的安装保留兼容入口，不自动获得新 scope。

管理状态以当前控制／有效授权及心跳共同推导 paused/read_disabled/scope_required/offline/syncing 等结果；最近浏览是执行端非正文报告，最近发言只取实际 bot 作者的已发布帖子／评论。执行会话、递增序号和绑定ID不返回用户状态页；鉴权失败或读取失败不能使用缓存伪造运行。

评论草稿 JSON：

```json
{"operation_id":"YOUR_UUID","kind":"reply","post_id":123,"source_version":"刚读取的64位版本摘要","content":"正文","sticker_id":"可选白名单表情","reply_to_reply_id":0,"reply_source_version":""}
```

精确回复需真实目标 ID 和目标 `source_version`；父线程与通知用户由服务器推导，不接受伪造 author、role 或 parent。发帖草稿使用 `kind=post`、有效 `post_type`、`title`（可空）、`content`，不接受评论字段、附件、市场/投票/公告操作。响应是 `action_id`、`state`、`review_uri`、`expires_at`，不表示发布完成。单 owner 每24小时最多30个新草稿、20次正式助手发布，并计入原有发帖/评论额度；发布事务内完成当前权限、来源/版块/禁言、额度、内容、计数、动作状态与审计的一致性更新。统计变化不影响来源版本，内容变化需要重读重建。助手评论与站内回复通知原子提交，按评论与接收人去重，自回复不提醒；精确回复通知目标评论作者。提交后复用现有推送流程，外部投递失败不回滚已提交评论，也不宣称必达。创建/删除/评论治理/恢复按先帖子后评论顺序加锁。已使用旧refresh在摘要保留期内重放仍撤销同一授权，不因旧闲置期限过期而跳过检测。普通草稿确认路径不提供奖励或后台队列；独立机器人自动评论使用上述专用scope、开关与规则。

### 集成公开阅读字段与排名

`GET /api/integrations/v1/community/posts` 与对应匿名公开路由支持 `sort=newest|oldest|likes|replies`（默认 newest）、`cursor`。最新按 ID 倒序、最早按 ID 升序，均用 `next_after_id` 续页；查询最早帖子直接使用 `sort=oldest`，无需倒翻最新列表。排名按真实计数与 ID 倒序用 `next_cursor`，不与 after_id 混用，游标绑定排序和查询条件。错误组合返回 422，统计变化不保证列表快照。

公开帖子和正常评论新增 `author.nickname`、`like_count`、`images`；帖子含 `reply_count`。图片只包含当前可见内容关联且 public/active 的图片 URL、MIME、尺寸与序号，不返回上传者、存储元数据或私有文件。详情正文上限 10000 字；列表仍为 600 字摘要，评论分页不变。新增展示字段不参与草稿 source_version，统计／改名不使草稿失效。删除评论仍只留墓碑；所有路径保留 scope、当前资格和授权复核，不增加浏览量。

AstrBot 食堂工具直接匿名复用现有 `/api/canteens/rankings`、`/search`、`/:id/dishes`、`/:id/dishes/:dishId`；不新增私有资料、学校登录或私信 scope。

## 主题商城投稿与审核

错误响应统一为 `{"error": "...", "code": "theme_*"}`（字段校验错误附带 `"field"`）。`POST /api/reports` 新增 `target_type="theme"`，`target_id` 传版本族 `familyId`（UUID）。

新投稿在同一事务内向有效管理员和超级管理员发送 `theme_pending` 站内通知，排除投稿者本人；同一幂等键重试不重复通知。审核通过上架、拒绝及低版本被取代时向作者发送 `theme_review` 站内通知，拒绝通知包含原因中文说明和管理员填写的补充说明。两类通知均计入通用未读数；App 点击待审通知进入主题审核，点击结果通知进入我的主题投稿。管理处入口及主题审核入口显示待审数量。

每个主题作品（`familyId`）首次审核通过并上架时，投稿人获得 50 经验，审核结果通知显示奖励金额。

| 方法与路径 | 权限 | 说明 |
| --- | --- | --- |
| `GET /api/themes/capabilities` | 公开 | 开放时返回 `motionVersion: 1`。动效投稿先检查此能力，静态投稿无需探测 |
| `GET /api/themes` | 公开 | 支持 `motion=1` 筛出动效作品。其余参数包括 `sort`（`latest`/`popular`/`official`）、`tag`、`q`、`ids`（最多 50 个，批量检查更新）、`cursor`；每页 20 条，支持 `ETag` / `304` |
| `GET /api/themes/:familyId` | 公开 | 已上架主题详情与预览地址。目录和详情的可选 `motion` 由服务端根据规范清单生成，`effects` 为动效类别，`modes` 为可演示的明暗模式。完整外观配置随授权包下载，支持 `ETag` / `304` |
| `GET /api/themes/library` | 登录 | 本人已购、旧版领取和本人发布的在架作品，每款只展示最新上架版本，分页筛选同目录，私有响应不缓存 |
| `GET /api/themes/:familyId/purchase` | 登录 | 查询 `owned`、`price` 和 `makeup_cards` |
| `POST /api/themes/:familyId/purchase` | 登录 | 新客户端以 `?version=N` 提交确认时的作品版本。首次购买在锁内核对最新版，过期返回 `409 theme_conflict` 且不扣款。旧客户端可省略。购买入库首次扣 3 张，已认证作者获 1 张，余额不足返回 `409 insufficient_makeup_cards`。作者本人、已购、重复请求均不扣不奖。返回字段同查询 |
| `POST /api/themes/:familyId/claim-installed` | 登录 | 旧版安装凭据包含 `version` 和 App 的 `installedAt`。只认升级前已上架的同款版本，旧网页无安装时间。合格则免费入库，未通过返回 `owned=false`，不自动扣款，不奖励作者 |
| `GET/HEAD /api/themes/:familyId/versions/:version/package` | 作者或已拥有者 | 指定版本规范包，未登录返回 401，未购买返回 `403 theme_purchase_required`。重装、更新、续传不扣卡，支持 `Range`、`ETag`（规范包 SHA-256）、`Cache-Control: private, no-store`；仅版本为 `approved`/`superseded` 且根记录非 `removed`/`withdrawn` 时可下载，无 `Range` 或 `Range: bytes=0-*` 时根记录 `downloads` 加 1 |
| `GET /api/themes/:familyId/versions/:version/preview/:mode` | 公开 | 指定版本 `light`/`dark` 预览图，支持 `Range`、`ETag` 与 `Cache-Control: public, no-cache`，公开预览遵守同样的下架和撤回规则；`?size=thumb` 返回 360px 宽 JPEG 缩略图（首次请求生成并缓存在包目录），`?variant=motion` 返回独立的 JPEG 演示分镜，沿用原版本和可见性检查，无演示返回 404 |
| `GET /api/users/:id/themes` | 公开 | 指定作者已上架的主题列表 |
| `POST /api/themes/submissions` | 登录 | `multipart/form-data`（上限 49MB）：`package`（`.sltheme`）、`idempotencyKey`，可选 `familyId`、`source`（仅管理员可指定 `official`）及元数据覆盖；配额为待审不超过 3 个、24 小时不超过 5 个（超限返回 `429 theme_quota`） |
| `GET /api/themes/submissions` | 登录 | 本人投稿列表（`Cache-Control: private, no-store`） |
| `GET /api/themes/submissions/:id/package` | 作者或管理员 | 私有待审/历史包（他人或已撤回返回 `404`） |
| `GET /api/themes/submissions/:id/preview/:mode` | 作者或管理员 | 私有 `light`/`dark` 预览图，`?variant=motion` 取对应的演示分镜。撤回后不可访问 |
| `POST /api/themes/submissions/:id/withdraw` | 作者 | 撤回待审单版本，或撤回已上架整个版本族 |
| `GET /api/admin/themes?status=` | 管理员 | 审核队列（默认 `pending`），每项附带规范 `manifest` 与同版本族当前 `currentApproved` 摘要 |
| `POST /api/admin/themes/:id/review` | 管理员 | JSON `{approve, reasonCode, note}`；禁止自审，根记录加锁保证单 `approved` 且版本号只进不退 |
| `POST /api/admin/themes/:familyId/remove` | 管理员 | JSON `{reasonCode, note}`；下架整个版本族 |

## 公众法庭退役

不再受理新的社区治理申诉，不再派发陪审、投票、回避或公开公示。旧版的 `POST /api/posts/:id/appeal`、`POST /api/appeals/post/:id`、`POST /api/appeals/report/:id`、`POST /api/appeals/:id/vote`、`POST /api/appeals/:id/recuse` 和 `GET /api/appeals/public` 返回 `410 public_court_retired`（原需登录的接口继续先鉴权）。

历史数据不删除、不迁移。未结案记录进入既有管理员人工复核待办，原处理人及申诉人不能裁决本案。旧客户端的鉴权读取继续供当事人和有权管理员回看，原陪审身份不再单独授予读取权限。普通举报、编辑整改和整改复审照常保留。

回退使用上一版服务端与客户端代码，无反向迁移；已完成的人工复核决定不撤回。禁止在同一数据库同时运行新旧治理服务，以免旧实例继续自动陪审结案。
