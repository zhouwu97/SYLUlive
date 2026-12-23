# SYLUlive Server

server/ 是沈理校园的 Go 后端，负责 App 账号、社区、竞赛、通知、反馈、管理、安全中心和公共服务。它还保留迁移期教务兼容入口，但新版个人教务访问不应默认依赖该路径。

## 架构边界

- App API 通过 Gin 提供 HTTP 接口，业务状态和权限数据存储在 PostgreSQL / pgvector。
- Nginx 负责公网 HTTPS、反向代理、静态文件和边缘限流；Go 服务默认监听 0.0.0.0:8080，生产不应绕过 Nginx 暴露该端口。
- Python RAG 服务处理允许的校园公共知识；个人教务凭据、Cookie 和原始学校响应不得进入 RAG。
- python-edu-service 是迁移期兼容组件。SCHOOL_AUTHORITY_RETIRED、SCHOOL_ACADEMIC_ROUTES_RETIRED 和客户端能力探测共同决定旧链路状态。

### 服务启动与业务入口

从 `server/` 运行 `go run ./cmd` 或 `go build ./cmd`。整个 `cmd` 目录组成同一个入口包。启动顺序见 [main.go](cmd/main.go)。

| 维护目标 | 入口和边界 |
| --- | --- |
| 新库、老库和索引 | [数据库](cmd/database.go)、[迁移](cmd/migrations.go)、[索引](cmd/schema_indexes.go)。新库判断在自动建表前完成 |
| 登录种子 | [admin_seed.go](cmd/admin_seed.go) 在学校身份回填前核实账号、别名和绑定。冲突会中止启动，保留已有角色和密码。带旧学号标记的首次升级见[超管核验流程](../docs/ops/super-admin-handoff.md) |
| 接口和权限 | [全局中间件](cmd/router.go)、[路由依赖](cmd/routes.go) 和各业务的 `*_routes.go`。写入去重挂在权限检查之后。[幂等记录](internal/middleware/idempotency_store.go) 统一管理占位、配额与终态。资源正文重放前复核当前访问权，固定回执按路由权限返回，详见 [API 契约](API.md#身份与写入重试) |
| 任务和停服 | [任务](cmd/background_tasks.go)、[HTTP 服务](cmd/http_server.go)。停止信号触发任务取消，HTTP 排空、受管任务退出和延迟清理共用 10 秒上限。超时进程以非零状态退出 |
| 教师与课程治理 | [入口和错误码](internal/services/teacher_governance_service.go)、[预览快照](internal/services/teacher_governance_snapshot.go)、[教师合并](internal/services/teacher_governance_teacher_merge.go) 和 [课程合并](internal/services/teacher_governance_course_merge.go) |

跨进程撤权、旧幂等键和回退时的注意事项见[认证运维](../docs/ops/auth-security.md)。

## AstrBot 个人授权插件

逐账号后台运行由常驻 AstrBot 执行，Go 使用 `managed_bots.revision/runtime_json` 保存规则版本和最新非正文状态。`/api/connected-apps/bot/runtime` 只返回本人状态，集成心跳 `/api/integrations/v1/bot/runtime` 只接受有效绑定及公开阅读授权；执行占用与策略版本在发布事务中再次校验。新列为兼容新增，旧 bot 默认不获得写权限；接口与迁移／回滚顺序见 [API](API.md) 和[运维入口](../docs/ops/astrbot-integrations.md)。

新增集成以 AstrBot 为主助手，Go 提供限定 scope 的公开社区读取、草稿、本人确认发布与撤销。无需打开 Go AI 模型或 MCP 开关。安装、配置、准入限制与真实联调状态以 [插件 README](../astrbot_plugin_sylulive/README.md) 为入口。

`INTEGRATIONS_ENABLED`、`INTEGRATION_PROPOSALS_ENABLED`、`INTEGRATION_OWNER_PUBLISH_ENABLED` 默认全关；独立机器人自动评论开关 `INTEGRATION_AUTO_REPLY_ENABLED` 默认关闭，依赖集成及提案开关，采用新 `community:bot_reply` scope，不自动扩展旧授权。新增 `managed_bots` 表，App/Web 本人管理一个独立 bot 用户；创建、编辑、启用和暂停使用当前有效登录。后两项依次依赖前项。启用时必须配置 `INTEGRATION_PUBLIC_ORIGIN` 为官网 HTTPS origin（本地开发允许回环 HTTP）；该地址与插件 `server_origin` 保持一致。新增设备请求、授权、凭证摘要、草稿、审计与限流表及内容来源列；迁移需使用原有备份/发布流程，不能先开生产开关再补验收。

官方网页入口 `/web/connected-apps`；查看连接请求、预览本人草稿、拒绝及撤销使用当前 App 登录即可；批准新授权、修改现有权限、创建／编辑／启用机器人及确认发布均复用当前有效登录，不额外要求密码验证。`POST /api/auth/reauthenticate` 只校验当前登录用户的密码与预期账号，更新当前刷新会话族的近期认证；不新建登录、不更换Cookie、不延长令牌、不影响其他设备。失败限流和成功审计沿用现有安全设施，密码和令牌不进入日志。助手授权独立于 App 登录设备；QQ 平台实例和发送者白名单由插件本地检查，不作为后端身份。QQ 基础连接与签到不要求学校核验或学校登录；scope、账号状态及内容源版本由后端当前数据复核。成绩／二课按本人已同步资料、对应授权与隐私设置判断，缺资料只返回同步提示，不使连接失效。正常 App 的发帖/评论仍使用原规则，助手复用核心额度与评论统计事务。

## 本地运行

机器人管理通过 App/Web 共用的 `/api/connected-apps/bot` 提供。仅管理员和超级管理员可新建；已有机器人仍由本人管理，包括编辑名字、公开头像、社区权限、板块、屏蔽词、链接和限频规则。规则存入兼容新增列 `managed_bots.policy_json`，旧记录默认只读；认证 Reader 和最终发布事务均执行当前规则。公开作者仅显示服务端确认的AI标记及创建者公开ID／昵称。App内也能完成设备代码核对和scope授权，不必跳网页。详细契约及部署顺序见 [API](API.md) 和 [集成运维入口](../docs/ops/astrbot-integrations.md)。

准备 PostgreSQL 和环境变量后：

~~~bash
go run ./cmd
~~~

默认地址为 http://localhost:8080。也可以使用仓库根目录的 Docker Compose 运行完整依赖。

## 关键配置

生产启动前必须配置 JWT、数据库、安全中心和代理信任边界。安全相关变量包括：

- TRUSTED_PROXY_CIDRS
- SECURITY_EVENT_HMAC_SECRET
- SECURITY_BLOCK_ENABLED
- SECURITY_SOURCE_ATTRIBUTION_VALID_FROM
- SECURITY_IP_V4_DB_PATH、SECURITY_IP_V6_DB_PATH（离线 IP 归属地库）
- SCHOOL_AUTHORITY_RETIRED
- SCHOOL_ACADEMIC_ROUTES_RETIRED

以 .env.example、配置加载代码和部署文档为准，不要把开发默认值直接带入生产。

### 课表 AI 导入

在 Go 服务环境中设置 `AI_SCHEDULE_IMPORT_ENABLED=true` 和 `AI_SCHEDULE_IMPORT_API_KEY`。生产须显式配置 `AI_SCHEDULE_IMPORT_BASE_URL=https://gugaapi.online/v1` 和 `AI_SCHEDULE_IMPORT_MODEL=gpt-6.2-sol`；各通道网关入口见 [部署说明](../DEPLOY.md#ai-网关配置)。仅将密钥注入网关允许的服务器。将独立开关设回 `false` 并重启 Go 可关闭识别，用户已添加的本机课程可继续使用。请求契约见 [API](API.md#课表-ai-导入)。

考试识别 `/api/ai/exam-import` 复用上述开关、网关、密钥和模型，使用独立考试提取提示词和 JSON schema。接口仅返回待确认的考试，不写业务数据库或幂等缓存；App 核对预览后保存本机。课程接口仍排除考试，考试接口只提取考试，不改变旧客户端的响应字段。先部署服务端，再分发包含考试识别入口的 App；旧服务器返回 404 时 App 保留输入并显示服务不可用。

### 校园猫服务

`CAMPUS_CATS_ENABLED` 默认关闭。启用后 Go 在主站 PostgreSQL 中创建 `campus_cats`、`campus_cat_sightings`、`campus_cat_options`、`campus_cat_votes` 等校园猫业务表。识图单独配置 `AI_VISION_BASE_URL=https://gugaapi.online/v1` 和 `AI_VISION_API_KEY`，不读取主站聊天密钥，不要求启用沈理 AI、校园 Agent 或 RAG，视觉模型设为 `AI_VISION_MODEL=gpt-6.2-sol`。部署密钥仅从服务端环境读取。部署后先用独立测试账号检验图鉴、识别和投票，再开放客户端入口。识别队列在进程内运行，启用时按单 Go 实例联调。模块开启后，留空视觉模型配置只关闭新识别任务，图鉴和投票仍可访问。

网页地图入口为 `/cats/map`。Android、iOS 使用各自的高德原生 SDK，直接读取公开目击 API；原生 Key 由 Go 进程环境的 `CAMPUS_CATS_AMAP_ANDROID_KEY`、`CAMPUS_CATS_AMAP_IOS_KEY` 提供，经公开接口 `/cats/api/map-config` 下发给 App，换 Key 或清空后重启 Go 即生效，不必重新发版。原生 Key 在高德控制台按包名与签名证书（iOS 为 Bundle ID）绑定，不属于机密。本段 JS Key 仅用于网页版。已归档且授权公开近似地点的目击可按页查看；不依赖底图 Key。启用高德底图时，在 Go 进程环境注入 `CAMPUS_CATS_AMAP_JS_KEY` 与 `CAMPUS_CATS_AMAP_SECURITY_CODE`，为新 Web 端 JS Key 配置地图页域名白名单，同时使用站点中的 `/_AMapService/` 初始化和转换代理。不要使用公开展示过的密钥。清空地图配置并重启 Go 可单独关闭底图；已有地点列为可空的增量迁移，回退不删表或列。

回退时将 `CAMPUS_CATS_ENABLED` 设回 `false` 并重启 Go，保留新增表和数据。Compose 自带 `/cats/` 代理；systemd 部署使用已审核的 Nginx 站点片段。请求格式与留存见 [校园猫 API](API.md#校园猫图鉴识猫与投票) 和 [隐私数据台账](../docs/privacy-data-inventory.md#校园猫档案)。

识别接收范围固定为浑南校区（南屏中路 6 号），由 Go 在调用模型前核验。校界采用 [© OpenStreetMap 贡献者，way 53696355 v8](https://www.openstreetmap.org/way/53696355)，[ODbL 许可](https://www.openstreetmap.org/copyright)，不是地籍测绘成果。不能确认整个约百米网格及已知定位误差都在校内时拒绝。相册补传只取原图拍摄地并使用照片已有的水平误差，不能改用此刻设备位置。现场定位在相机打开前及返回后采集，超时、陈旧采样或明显移动不能事后补绑。来源和位置证据不等于防伪，管理员仍须核对照片。未核验的记录不纳入公开图鉴、投票或识别参考，不自动改写旧照片。

档案合并在同一事务内搬移重复选项的选票、保留旧编号到最终档案的映射。识别快照中的失效编号无法确定归属时须手动审核。下架列表通过目击时间和 ID 组合游标浏览全部记录。

管理员从网页管理中心的「内容审核 → 校园猫审核」检查投稿裁剪图。通过后由服务归档或开放待辨认投票，驳回需填写原因。服务启动时为旧表添加可空的目击时间和审核字段，旧档案按原提交时间显示。

### 社区 Agent 只读增量

`AI_COMMUNITY_READ_ENABLED=false` 默认不注册新增社区工具。隔离开发环境显式启用后，已有 Go Runtime 可用 `community.list_feed`、`community.search_posts`、`community.get_post`、`community.list_replies`、`community.get_reply_context`、`community.list_stickers`。同时需要已有 AI 配置和支持工具调用的模型；若使用 Agent 能力白名单，也需放行相应工具。关闭开关并重启后，新请求无法使用这些工具。

本增量只读取正常状态的普通水帖，不包含集市、投票、隐藏或删除帖子。工具只选择允许的文字与定位字段，不加载作者资料、联系方式列、图片或上传地址；不走会增加浏览量的 HTTP 详情流程。内置表情与现有评论校验使用同一资源目录。正文截断会明确标记，`source_version` 基于完整选定内容计算，不含浏览量、点赞数、回复数或 `UpdatedAt`。

帖子列表按 ID 降序，评论列表按 ID 升序，最多每页 20 条；响应包含 `items` 和 `next_after_id`，游标为 0 表示已到末页。表情目录按 ID 升序，使用字符串游标 `next_after_sticker_id`，空字符串表示末页。评论上下文包含所属帖子、当前评论及适用的根评论、精确回复目标；已删除根评论和目标仅返回墓碑。

创建 Run 可传 `post` 或 `reply` 引用，格式见 [API 说明](API.md#社区页面上下文只读增量)。服务端验证当前可见性，并在模型生成前通过已有审计工具读取；已缓存的社区结果在幂等重放前复核来源。帖子和评论文字仍可能包含用户自填个人信息；列白名单不是自动脱敏。外部模型接收范围、工具审计保存与尚未完成的撤回边界见 [隐私数据台账](../docs/privacy-data-inventory.md)。

本节描述 Go Runtime 的社区只读工具增量，不包含 AstrBot 集成的机器人、草稿与发布事务；后者按上文配置与插件 README 独立授权和验收。不得把只读工具增量视为 M1/M2 完整验收。生产开放前仍需完成来源删除传播、运行中授权代次、留存治理及专门验收；已经发给外部模型的数据无法由本地删除逆向撤回。

### 安全预警 IP 与离线归属地

异常预警和保留调查字段的自动限流记录保存 IP 密文；普通登录成功、单次失败和正常验证码流水仍只保存来源摘要。管理员安全接口可查看已记录的 IP 和国家／省市归属地，普通用户接口不返回这些字段。历史摘要不可逆，升级前的记录显示「未记录 IP」。

上述记录的账号／邮箱目标同时保存最长 320 字符的 AES-GCM 密文，管理员列表和详情可显示完整实际目标，包括未注册账号；单次失败等普通流水、邮件、日志及通用模型 JSON 继续脱敏。启动 AutoMigrate 添加默认空值的兼容密文列，回滚保留该列。历史无密文的登录邮箱仅在现有账号精确核对成功时恢复，否则显示「完整账号未记录，历史值无法还原」。分类降级为自动记录不删除原有调查字段，接口状态、留存和恢复边界见 [API](API.md#安全中心预警来源) 和 [登录安全运维](../docs/ops/auth-security.md)。

本地运行前在 `server/` 执行 `go run ./cmd/install_geoip`，安装并校验固定版本的 IPv4／IPv6 离线库。Docker 构建自动执行相同步骤并携带数据文件；运行期间不下载数据，也不会向第三方发送用户 IP。systemd／独立二进制发布须一并携带 `data/geoip/`，或用上述环境变量指定可读路径。缺失或损坏的库会在安全中心显示不可用／降级，其他安全采集与处置继续工作。来源、校验值、许可与更新方式见 [离线库说明](data/geoip/README.md)。

## 数据库与迁移

迁移由服务端启动流程和仓库迁移脚本共同维护。生产执行前先备份 PostgreSQL，并在独立环境验证升级、回滚和安全表清理。不要直接修改生产表结构绕过迁移。

全新空库启动一次即可完成建表：本次启动新建的 `ai_user_permissions` 会按 `sql/20260725_ai_user_permissions.sql`、`20260726_ai_external_model_permission.sql` 补齐命名 CHECK，新建的 `user_competition_calendar_items` 会直接执行竞赛计划去重迁移。已有库不受影响，仍按版本化 SQL 和 `cmd/migrate_competition_calendar` 维护，启动时只校验。AI/RAG 相关表依赖 pgvector，仍需按 `sql/20260719_ai_runtime_rag.sql` 单独执行。

食堂店名复合唯一索引随版本 `20261123_01_canteen_name_index` 一次性升级。首次启动会锁定店铺表，在同一事务中补齐旧位置、规范名和驳回占位名并切换索引。升级失败时原索引、数据和版本记录一并恢复。已提交的升级在后续启动时跳过；回退应用版本时保留复合索引。

资料“获赞”按当前有效点赞事实查询，与“收到的赞”明细保持同一口径，见 [API](API.md#6-消息与通知-messages)。用户/关联作者批量查询共用一次汇总；点赞表启动迁移增加 `idx_like_target(target_type,target_id)`，原唯一索引保留。数据库 `users.total_likes_received` 只保留兼容写入和校准快照，历史错值不影响新版接口。旧校准命令现在默认只预览，显式连接与写入步骤见 [运维入口](../docs/ops/backend.md#获赞兼容快照校准)。

签到补签卡规则见 [用户接口说明](API.md#2-用户与个人中心-user)。迁移 `20261025_04_checkin_makeup_card_schedule` 在启动时按历史签到事实重建「每段连续签到第 7 天首张、之后每隔 14 天再发一张」的汇总，保留额外发放数量并按补签事实保留已使用数量，不修改用户经验或经验流水。迁移 `20261109_05_checkin_streak_reconciliation` 在启动时自动校验全量账号的连续签到事实与汇总一致性，对不一致的账号重算修正并写入审计流水；也可通过超级管理员接口 `POST /api/admin/checkin/rebuild-all` 或命令行 `go run ./cmd/reconcile_checkin_streaks [--inspect|--apply]` 随时执行对账与修复。若旧规则或补签合并前已经发放的奖励多于重建结果，差额转入 `makeup_cards_granted` 保留，后续重建不重复补发。整批重建与迁移标记在同一事务内，可失败重试；也兼容已存在 `20261025_03_checkin_weekly_makeup_cards` 标记的数据。升级期间应停止旧版实例写入签到；回退旧版前应同步恢复备份中的签到事实和汇总，避免旧版周期与新版余额混用。

迁移 `20261118_06_checkin_compensation_streak` 为已领取补偿且缺少当日签到记录的用户补写零经验事实，重算连续天数和补签卡汇总，保留既有签到和经验流水。迁移只回填升级时已经到达的业务日，与版本标记在同一事务内。新请求从补偿日当天起可领取。发布前将 `INTEGRATION_TEST_POSTGRES_DSN` 指向本机回环地址上的可丢弃库 `sylulive_integration_test`，运行 `go test ./internal/services -run 'TestCheckInCompensationRestoresStreak|TestIntegrationCheckIn'`，核对领取、重复运行和已有签到。单独回退本次版本时，旧版沿用已补齐的签到记录，补偿标记需要新版接口返回。

迁移 `20261118_07_checkin_makeup_card_expiry` 新增 `check_in_makeup_card_grants`，根据近期签到奖励日和累计已用量回填仍有效的卡。缺少发放日的历史保留额度从升级业务日计一个月。迁移标记和账本在同一事务中写入，重试或重建签到汇总不会续期。升级时停止旧版签到写入。旧版 Go 服务只维护累计数量，回退期间暂停签到、补签和补偿写入，保留批次表与迁移标记。恢复新版 Go 服务后再恢复写入。

迁移 `20261216_08_checkin_weekly_permanent_cards` 在上海业务日将仍有效的批次改为永久有效，按今天或昨天仍连续的签到事实补齐已认证用户的周奖励差额，标记与发卡同事务提交。`makeup_cards_skipped` 记录不应补发的历史周数。更早按周版本仅能根据切换日期及留存额度推算已发数量。启动同步新增 `theme_purchases`、`lottery_participants.card_boost` 与 `posts.featured_card_settled`。迁移 `20261216_09_featured_card_settlements` 将已有精华、曾通过首页精华审核或有版块加精记录的帖子标为已结算，不追发旧帖奖励。发布前备份数据库及私有主题卷，停止旧实例写入，客户端、Web 和服务端一起升级。回退时先停相关写入并阻断旧版公开下载，保留新交易和迁移标记，修复后向前恢复。仅在未发生新交易时可整批恢复升级前备份。购买接口及旧版安装限制见 [主题商城](API.md#主题商城投稿与审核)。

## 测试

~~~bash
go test ./...
go vet ./...
go build ./...
~~~

涉及认证、教务边界、上传、MCP、安全事件和管理员接口的修改，需要同时运行对应的集成测试。

## 接口文档

公开 `/terms`、`/privacy` 从 App 的 `client/lib/legal/legal_documents.dart` 导出并嵌入 Go 二进制，二进制和容器部署不再依赖当前工作目录的 HTML 文件。文档确认版本必须与 `models.LegalDocumentVersion` 一致，旧版本同意记录保留并按现有门禁重新确认，不自动改写为新同意。正文维护、网关路由、验证与回退见 [公开法律文档运维](../docs/ops/public-legal-documents.md)。

表情包投稿使用新增的 `community_emoji_packs` / `community_emoji_pack_assets` 表和现有上传卷内的私有 `.emoji-submissions` 目录；启动 AutoMigrate 创建新表，维护任务清理过期孤儿目录。不得把该目录单独暴露为静态文件。配套接口、审核和额度见 [API](API.md#表情包导入投稿与审核)，备份、验证和回退见 [运维说明](../docs/ops/emoji-packs.md)。

免费商城增加 `emoji_creators` 独立创作者申请/权限表及作品版本、封面、图标、公开标签等兼容列。新投稿在入口及提交事务复核 active 权限，管理员通过新作品时再次复核；历史投稿不自动赋予作者权限。派生图片继续存于私有上传子目录，经过授权接口读取，不改变旧 Manifest Hash。版本与发布门禁见 [实施方案](../docs/design/emoji-creator-store-plan.md)。

- [API 总览与路由状态](./API.md)
- [仓库部署总入口](../DEPLOY.md)
- [隐私数据台账](../docs/privacy-data-inventory.md)

## 教务绑定自动登记

原客户端绑定链路通过 `/api/student-identity/verify-session` 临时使用学校会话核对真实学号，仍受既有身份写入开关约束。配置／本机声明不直接授予资格；最终事务复核配置版本、账号、协议和在途尝试，解绑同时撤销匹配配置。完整契约与失败恢复见 [API 教务章节](API.md#3-教务系统-edu)。需同时部署 Python 内部核验接口，不批量手填可信身份。

## 食堂展示标签

新版 App 在「食堂管理 → 编辑商家」统一维护名称、区域、楼层及展示标签，`PATCH /api/canteens/:id` 同一事务保存并审计；旧 `PUT /display-tags` 保留。区域包含「其他」（食堂外商家，楼层可空），无需新增数据库字段。客户端通过 `/canteens/meta` 的 `supports_unified_management` 确认服务能力，部署与回退顺序见 [商家管理与区域](API.md#商家管理与区域)。

管理员在食堂运营中设置位置和展示标签。手动标签保存在 `canteens.display_tags`（可空文本列），NULL 使用评价自动汇总，JSON 空数组隐藏展示标签；原始评价不变。服务启动的 AutoMigrate 添加该向后兼容列；旧数据默认为 NULL。回退代码会忽略手动标签并继续自动汇总，保留该列可在重新升级后恢复设置。发布前在隔离数据库验证升级、权限、榜单缓存和回退，生产迁移遵循备份与部署流程。
