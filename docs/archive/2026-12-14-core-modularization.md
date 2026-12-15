# 核心模块整理与本地验收记录

2026-12-14 · R3 · 本地分支 `codex/modularize-core` · 基准 `33c478ec0024c565da8b255ea5fa5a522c88f35b`

本记录覆盖新工作树内的实现和本地验收。没有推送、生产变更、真实用户操作或正式签名。对照[专项方案](../design/core-modularization.md)、[开发标准](../../DEVELOPMENT_STANDARD.md)和[发布清单](../../RELEASE_CHECKLIST.md)核对。验收使用合成账号和隔离数据库。工作树同级的 `checks` 目录保存本机证据，截图索引为 `evidence/index.html`。原始日志、数据库和截图不随源码提交。

## 维护入口

| 原入口 | 基准行数 | 当前入口 | 新增源码文件数 | 最大新增文件行数 | 入口与拆出文件合计 |
| --- | ---: | ---: | ---: | ---: | ---: |
| [服务启动](../../server/cmd/main.go) | 3,297 | 144 | 30 | 383 | 3,639 |
| [教师治理服务](../../server/internal/services/teacher_governance_service.go) | 3,835 | 135 | 10 | 598 | 3,980 |
| [帖子详情](../../client/lib/screens/post_detail_screen.dart) | 5,849 | 716 | 17 | 522 | 5,714 |
| [课表页面](../../client/lib/screens/course_schedule_screen.dart) | 3,212 | 742 | 10 | 490 | 3,251 |
| [课表状态](../../client/lib/providers/course_schedule_provider.dart) | 3,135 | 463 | 9 | 430 | 2,834 |
| [教师治理页面](../../client/lib/screens/admin_teacher_governance_screen.dart) | 4,926 | 435 | 12 | 950 | 4,792 |

按文件物理行统计，六组从 24,254 行变为 24,210 行，六个入口合计 2,635 行。原入口保留生命周期与装配，拆出的文件分别维护业务规则。Go 仍用原包，启动使用 `go run ./cmd`。Flutter 页面保留原导航和公开类型，私有实现使用同一库的 `part` 文件。具体分工见[服务端](../../server/README.md)和[客户端](../../client/README.md)。

## 业务验收

| 前置条件 | 操作 | 预期 | 实际 | 证据 |
| --- | --- | --- | --- | --- |
| 本地 Git 多包索引损坏 | 备份后重建索引，移出 3 个没有数据包的孤立索引 | 历史、工作树和改动完整 | 24 个数据包保留。修复时比对 332 条引用、39 个工作树的 HEAD、56,264 个可达对象及原工作树内容。完整检查通过 | `midx-final.log`、`fsck-final.log` 和独立备份说明 |
| PostgreSQL 空库、已启动过的库、两组功能开关 | 新旧二进制启动、重启，探测健康、版本、特权及匿名访问，发退出信号 | 首次启动可登录，旧库可复用，接口与关闭顺序稳定 | 默认 672 条、扩展开关 773 条，逐项比较方法、路径、注册顺序及处理器数量一致。两组均正常退出，退出码 0 | `flags-fixed-status.log`、[启动测试](../../server/cmd/main_test.go) |
| 两个独立 Go 进程共用同一主库，模拟两台设备 | A 退出单设备、降权、封禁、修改密码或撤销同意，B 立即请求和重试 | 已撤销身份不能取得旧响应，允许的设备与隐私入口继续可用 | 旧身份 401，已降权新身份访问管理接口 403，封禁和强制协议限制 403。另一设备、重新授权、密码变更后登录及两种管理路由前缀均按预期工作 | `dual-fixed-status.log`、[认证](../../server/internal/middleware/auth_test.go)、[幂等](../../server/internal/middleware/idempotency_test.go) |
| 有登录会话和成功写入的幂等记录 | 同库执行旧版 → 新版 → 旧版，分别重放新旧写入键。另注入撤销会话写入错误 | 有效会话保留，跨版本键不重复执行，撤销失败不提交部分账号变更 | 同版本原键正常重放，跨版本已登录写入的旧指纹双向均返回 409。注入错误后角色、版本及原会话一起保留 | `replay-matrix.log`、[角色事务测试](../../server/internal/services/user_role_test.go) |
| 帖子存在分页和楼中楼 | 切换排序、同账号重新登录、注入请求乱序及失败、重试、对补拉的子回复点赞再取消 | 旧请求不覆盖当前列表，不重复插入，重试保持草稿与正确身份 | 列表、重试、楼中楼及投票共用回复路径通过。旧会话中的附件上传和发送不转交新会话 | [列表测试](../../client/test/screens/post_detail_sort_race_test.dart)、[点赞测试](../../client/test/screens/post_detail_reply_like_test.dart)、[提交测试](../../client/test/services/post_reply_service_test.dart)、截图组“帖子与楼中楼” |
| 本地有多学期课程、存档、调课和自定义课程 | 切号、恢复、选择学期、加载存档、写入中退出、粘贴无效或离散周 JSON、模拟保存失败再重试 | 失败保留原有状态，切换后旧操作不得覆盖新账号或学期 | 空态、读取失败、取消、重试、重复导入、离散周与冲突确认通过。确认覆盖会移除重叠旧课程的全部周次 | [切换测试](../../client/test/course_schedule_provider_term_switch_failure_test.dart)、[课表交互](../../client/test/course_week_swipe_test.dart)、截图组“学期存档” |
| 深色背景、小屏大字，原提醒提前 5 分钟 | 自选深色文字并改变课程块透明度。存储拒绝更新后原页重选 15 分钟 | 标签可读，不改用户存储颜色，失败后允许重试 | 360 × 800 下系统字号 1.3 倍、课表字号 1.5 倍无溢出，单节窄格显示摘要。提醒失败保留 5 分钟并提示，重试后显示和存储均为 15 分钟 | [共享周视图](../../packages/timetable/lib/src/presentation/week_view.dart)、`reminder-red.log`、`reminder-red2.log`、`reminder-shots.log` 和两组渲染截图 |
| 真实本机 Web、Flutter 客户端及 Go 内存中转 | 创建扫码会话、加密上传、重复发同一密文、网页解密并导入 | 重传不损坏数据，导入后中转清空 | 完整链路通过，外部请求为 0，服务端会话数及密文字节均归零 | `qr-chain.log`、[跨端测试](../../server/internal/handlers/academic_transfer_chain_test.go) |
| 两页来源教师及管理员账号 | 搜索期间更换关键词、重试、撤权、预览合并、改名后再提交，注入数据库写入失败 | 仅当前预览生效，越权拒绝，合并、投稿和审计一起回滚 | 1 位独立迁入、1 对合并，按预览提交。修改姓名但保留时间戳也会拒绝旧快照。失败后重试仅有 1 条审计，投稿规范姓名和去重键正确 | `gov-fixed-status.log`、[治理测试](../../server/internal/services/teacher_governance_test.go)、[管理页面](../../client/test/screens/admin_recent_feature_flow_test.dart) |
| 回环 TLS API、临时上传目录和合成角色 | 表情导入、申请、审批、制作、投稿、上架、下载、评论、下架 | 权限与文件状态同步，评论成功 | 真实上传通过，评论返回 201，下架后不再可下载。脚本完成后销毁测试登录文件 | `emoji-final/flutter.log`、[联调脚本](../../scripts/verify-emoji-chain.ps1) |
| 回环 Web、Go 与 AstrBot 4.29.3 SDK | 两个合成账号授权、发布和回复，暂停其中一个 | 账号彼此隔离，发帖和回复分别记账 | 两个机器人身份不同，各有一条发帖、一条回复及对应每日经验。复测无时区报错 | `web-chain-final.log`、[跨运行时测试](../../server/internal/handlers/integration_cross_runtime_test.go) |

## 运行代价与兼容边界

- 身份只在当前请求内共享。账号与设备会话在一条查询内核验，协议门禁沿用业务开关。即时撤权的前提是新节点全部读取同一主库，且撤销事务在鉴权查询前已提交。在途请求沿用已完成的鉴权结论。没有新增 Redis、缓存服务或消息总线。
- 同一回环未读数接口，旧版和新版各串行请求 160 次。每请求 SQL 从 2 条变为 3 条，中位耗时 2.236 → 2.007 ms，P95 为 4.134 → 2.583 ms。两轮观测连接数为 3 和 5。该样本仅能量化本机查询代价，不能推断生产容量或提速。上线前在目标并发下核对数据库连接池、P95 和鉴权 503。
- 升级时旧的已登录请求指纹与新增的角色字段不兼容。原记录有效期 24 小时，实际删除由清理任务完成。遇到 409 `idempotency_key_reused`，先查业务结果和审计，禁止自动换键重发。治理快照升级到 v2，旧预览或配对失效后返回 409 `GOVERNANCE_SNAPSHOT_STALE`，需重新预览。接口见[API 契约](../../server/API.md)。
- 沿用账号、登录别名、会话、同意记录、幂等记录、教师、课程、评价、投稿、别名与审计表。无新增数据库迁移版本。新库将固定超管登录别名与种子账号一起提交。旧库补别名要求原账号为活动超管，密码符合配置且没有其他别名和已验证邮箱。登录别名不授予教务身份，重启不覆盖已改密码。
- 保留本地加密课表的原有字段。深色、小屏实测发现自选深色字与课程底色接近。自选字色在最终叠加底色上对比度低于 3 时切换黑白字，保留原偏好。延续冲突色、大字单节课摘要和共享课表原有行为。本次没有做全产品无障碍认证。
- 删除站点未引用的 `mingfeng.png`，与保留的 `brand-mascot.png` 逐字节相同，工作树少 1,057,313 字节。独立交付所需的地图和字体保留。历史对象未删除，两个不可达大对象合计约 5.03 GiB，备份与验证副本合计约 12.73 GiB。工作树删除重复图片不会释放旧历史占用。
- Go 最低版本调至 1.26.12，已同步 [部署要求](../../DEPLOY.md)、Dockerfile 和部署脚本。`x/net` 升至 0.64.0，关联 Go 模块按依赖图更新。前端锁文件将 `css-what` 从 8.0.0 调到 8.1.0。未增加运行时服务。版本依据见 [Go 发布记录](https://go.dev/doc/devel/release#go1.26.0) 和 [GO-2026-7052](https://pkg.go.dev/vuln/GO-2026-7052)。
- [增量检查](../../scripts/check_change_size.py)在本地包含未跟踪文件，在 CI 按事件基准比较。既有超长文件只在净增长时提示，新增文件超过 10 MiB 提醒。阈值用于审查，不阻断构建。CI 保留全客户端分析，去掉同一次构建中重复的页面子集分析。

## 首轮检查记录

本机 Windows，Flutter 3.41.8，Go 1.26.12，PostgreSQL 15.20，pgvector 0.8.2，pnpm 12.4.2。所有数据库写入均针对回环专用库或临时 SQLite。下表中命令从对应模块目录运行，Go 隔离库用例按 [CI](../../.github/workflows/ci.yml) 的用例分组选择。

| 范围 | 命令与结果 | 本地证据 |
| --- | --- | --- |
| Go | `go vet -mod=readonly ./...`、增加 `-tags=integration` 的 vet、`go build -mod=readonly ./...` 和 `go test -mod=readonly -count=1 -timeout=20m -p 2 ./...`。28 个含测试包通过，2,173 个顶层用例通过，25 个包无测试文件 | `go-vet-final.log`、`go-tagvet-final.log`、`go-build-final.log`、`go-all5.log` |
| 并发 | `go test -race` 定向覆盖启动、认证与重放、服务和处理器，另跑校园猫 4 项，均通过 | `race-final.log`、`race-cats.log` |
| PostgreSQL | 共 128 个顶层用例通过。原有 6 组 114 项，分别为幂等 5、处理器与服务 30、集成与二次验证 75、校园猫 1、食堂并发 1、迁移 2。补测旧账号、竞赛索引、组队、AI 权限、食堂、点赞、抽奖、举报和主题包共 14 项。另在独立实例执行 `TestPGVectorMigrationIntegration` 通过 | `pg-final.log`、`extra-pg-final.log`、`extra-theme.log`、`extra-locks.log`、`vector-fixed.log` |
| 客户端 | `flutter analyze --no-pub` 无问题。`flutter test --no-pub --reporter expanded --concurrency=4 --timeout=6m`，4,207 项通过，8 项跳过。`dart run tool/export_legal_documents.dart --check` 通过 | `fan5.log`、`client-all3.log`、`legal.log` |
| 显式联调 | `TestAcademicTransferWebAppChain`、`scripts/verify-emoji-chain.ps1` 和 `TestIntegrationWebAstrBotCrossRuntime` 均独立运行通过 | 见业务验收表 |
| 平台与配套检查 | Linux 下证书、部署脚本、权限和符号链接检查 7 项通过。`TestRealStdioContractIntegration` 使用本机 Python MCP 和测试样例通过，`TestOfflineSecurityIPRealDatabase` 使用项目固定版本的离线库通过 | `linux-config-shm.log`、`linux-services-shm.log`、`mcp-run.log`、`geoip-smoke.log` |
| 共享课表和教务协议 | `packages/timetable` 下 `flutter analyze --no-pub` 无问题、`flutter test --no-pub` 30 项通过。`experiments/jiaowu_dart_poc` 下 `dart test` 118 项通过，`dart analyze` 在原测试 `credit_requirement_api_test.dart` 第 1、7 行报告两条冗余导入提示 | `tt-fan.log`、`tt-test.log`、`proto-test.log`、`proto-an.log` |
| Web、扩展和站点 | `pnpm install --frozen-lockfile`、`pnpm -r check`、`pnpm test` 259 项、`pnpm -r build`、`pnpm test:e2e:local` 452 项、`node --test sylulive_site_v5/tests/*.test.cjs` 28 项均通过。Vite 保留入口包大于 500 kB 的构建提醒 | `web-frozen.log`、`web-check.log`、`web-test.log`、`web-build.log`、`web-final.log`、`site-final.log` |
| Android 和发布脚本 | 按 CI 参数执行 `flutter build apk --release --no-pub`，使用无效测试 API 地址和一次性测试密钥。ARM64 APK 构建成功，`apksigner verify --verbose` 通过，已移除临时签名文件。Android 工具链报告 SDK XML 版本差异。`python -m unittest client/scripts/test_build_release.py` 在临时仓库运行 15 项通过 | `apk-final.log`、`apk-final-verify.log`、`release-scripts.log` |
| 依赖与凭据 | `govulncheck ./...` 从 5 项变为 0，`pnpm audit` 从 3 项变为 0。Python 3.11 环境中对教务、RAG 两份依赖运行 `pip-audit` 均未报告已知问题。Gitleaks 8.28.0 配置回归 5 项通过，对当前新增和修改文件的脱敏扫描未检出泄漏 | `govuln2.log`、`web-audit2.log`、`python-edu-service-audit.log`、`python-rag-service-audit.log`、`gitleaks-changed.log` |
| 变更范围 | `actionlint`、部署脚本 `bash -n`、新增体积检查单元测试、工作区及模拟 PR 和分支推送基准检查通过。变更的 81 个 Go 文件均符合 gofmt。68 个 Dart 文件中 65 个符合全文格式，另 3 个仅有原有格式差异，新增或修改行与格式差异无交集 | `actionlint.log`、`size-test.log`、`size-local.log`、`size-ci.log`、`size-push.log`、`fmt-final.log` |

保留 `teacher_governance.dart`、`course_week_swipe_test.dart`、`course_reminder_service.dart` 未触及段落的原有格式。`poll_detail_reply_thread_test.dart` 在基准和工作树均为 CRLF。默认 `git diff --check` 对该文件新增的 10 行报告行尾 CR，按原换行约定运行 `git -c core.whitespace=cr-at-eol diff --check` 通过。新增文件另查行尾空白和末尾换行。

## 首轮失败和处理

| 现象 | 原因与处理 | 复测证据 |
| --- | --- | --- |
| 撤权、封禁、协议失效等 7 个用例拿到原 201 响应，撤销会话失败后仍有账号变更 | 去掉跨请求的 60 秒身份缓存，先核验当前状态再查已登录用户的重放记录，角色加入原请求指纹。账号更新和撤销会话在同一事务完成 | `revocation-before.log`、`dual-fixed-status.log`、`replay-matrix.log` |
| 新库首次登录 401。部分原测试把降权后的旧身份判为 403 | 补种子登录别名。过期身份先返回 401，换成新的普通用户身份返回 403，保留在途请求的处理器拒绝断言 | `cmd-1.log`、`go-all1.log`、`go-all5.log` |
| 相同头像路径连续更新时版本偶尔相同。食堂并发用例遇到既有测试账号记录 | 头像版本取当前时钟与上一版本加一中的较大值。食堂夹具同步清理原合成账号记录 | `go-all2.log` 后头像回归 50 次通过，食堂连续 5 次通过，见 `avatar-run.log`、`pg-canteen-fixed.log` |
| 治理合并后的原始投稿姓名与去重键不一致，模拟写入失败未回滚 | 由实际配对结果确定投稿归属，更新与审计同一事务提交。预览覆盖姓名、归属和确认意图 | `gov-red.log`、`gov-green.log`、`gov-fixed-status.log` |
| 首轮客户端全量有 2 项楼中楼渲染失败，补拉的子回复无法独立取消点赞 | 弹层复用页面会话，补拉与主列表共享点赞结果。保留失败草稿与原有透明度断言 | `client-all1.log`、`like-green.log`、`client-all3.log` |
| 提醒时间写入失败时没有提示，补上失败检测后复测发现入口未恢复 | 检查存储返回值，在操作结束时解除忙碌状态，由设置页统一重读。大字号深色课表另做实际渲染比对，保留原手动配色 | `reminder-red.log`、`reminder-red2.log`、`reminder-shots.log`、截图组“课表字色复测” |
| Web 首轮 450 通过、2 失败。表情联调首次等待投稿回执超时。跨端 SDK 首次虽通过但缺 4 条经验 | 构建本地扩展开发包后重跑全部 Web 用例。表情联调记录响应状态后按原脚本单独复测，未调整断言或超时，首次超时未稳定复现。SDK 测试补齐启动时区与经验表，逐账号核对记账 | `web-all.log`、`web-final.log`、`emoji-smoke/flutter.log`、`emoji-final/flutter.log`、`web-chain-final.log` |
| 补测的点赞快照测试首次连接失败，Linux 部署测试无法创建临时目录 | 夹具会拼接 `search_path`，改用键值式本机连接串并整组重跑。WSL 原临时盘已满，使用 `/dev/shm` 存放测试文件，非特权运行，未改系统配置 | `extra-pg-final.log`、`linux-config-shm.log`、`linux-services-shm.log` |

## 第二轮独立验收

同一基准和分支，在独立的本机 PostgreSQL 15.20、pgvector 0.8.2 和 Android 15 模拟器复验。以下证据在工作树同级的 `checks/acceptance-1738/` 中，详细清单见本机 `完整验收报告.md` 和 `evidence/index.html`。前文数字保留首轮记录。

| 前置条件 | 操作与预期 | 实际结果 | 证据 |
| --- | --- | --- | --- |
| 两个 Go 进程共享主库，8 个并发客户端 | 使用相同写入键，封禁及降权后拒绝访问，存储故障时阻止写入 | 首次发现竞争请求释放占位后误报 500。修复后正常、封禁、解封、降权各 48 次，分别全部返回 200、403、200、401。存储故障保留 500，业务写入 0 次。旧版 → 新版 → 旧版的双向重放冲突均为 409 | [中间件测试](../../server/internal/middleware/idempotency_test.go)、`check-fanout.log`、`check-rollback.log` |
| Android 15，基准版与本轮同版本号测试 APK | 保留登录覆盖安装，断网加载帖子与发送楼中楼。重连后连点发送 | 登录和首装时间保留。点赞重开可取消。断网草稿保留、未入库，重试仅新增 1 条回复，父子关系正确。未绑定课表的入口已改为“打开教务系统” | `device-upgrade.log`、`device-unlike.log`、`device-submit.log`、截图 03、18–20、25 |
| 管理员有两门合成课程，含同名教师 | 断网检索、键盘展开重试、选择教师、预览和提交，复查审计。管理页内撤权并冷启动 | 修复过期选项、弹窗布局、同名配对误报别名、课程归属缺失与窄屏溢出。1 位独立迁入，1 对合并，新增 1 个课程别名和 0 个教师别名。两条审计同批。撤权后查询和刷新均 401，管理入口消失 | [页面回归](../../client/test/screens/admin_recent_feature_flow_test.dart)、`device-verify-audit.log`、`device-revoked-cold.log`、截图 26–27、42–49 |
| 课程和教师同时改名，测试库保留上轮数据 | 核验预览、实际新增与审计，重挂已有别名不增加计数。注入投稿写入故障 | HTTP 和数据库各核对 2 个课程、2 个教师别名。写入异常时回滚，原预览重试仅记一次。多源课程改名只记录一次目标旧名 | [治理服务测试](../../server/internal/services/teacher_governance_test.go)、`check-gov.log` |
| PostgreSQL 固定账号、两种连接串 | 重复运行迁移和多连接并发测试，保留既有公共表 | 修复同库重跑时主题包测试账号冲突。5 次常规和 3 次竞态测试通过，前后保留 4 个账号和 13 个主题包，无测试 schema 残留。专用库共 129 个不同顶层用例，含重复共 140 次 | [隔离夹具](../../server/internal/services/theme_pack_service_test.go)、`theme-isolation.log`、`check-pg-*.log` |
| 测试调用真实本机 MCP，后台服务输出日志 | 运行带集成标签的 stdio 握手、Go 竞态检测与独立模块扫描 | 测试改用正式工具契约核验握手，修正测试时钟写入全局时区的竞态。独立 MCP 对齐 Go 1.26.12，扫描纳入 [安全工作流](../../.github/workflows/security.yml)，Go 服务与 MCP 的源码及 Linux 二进制扫描均未报告可达问题 | `mcp-final.log`、`race-timezone.log`、`goaudit-linux-audit.log`、`adapter-linux-audit.log` |

本轮 Go 普通与竞态全量各通过 2,176 个顶层用例，Flutter 主应用通过 4,209 项，Android 单元测试 32 项通过。最新主库回环未读数复验仍为每次 2 → 3 条 SQL，各 160 次串行请求的 P95 为 1.211 → 1.755 ms。85 个 Go 文件符合 gofmt。70 个 Dart 文件中有 4 个保留原有格式差异，与本次改动行无交集。除首轮三个文件外，还包括只修改按钮文字的 `course_empty_state_card.dart`。

原工作区同时存在独立的考试导入开发。临时副本把请求体限制移到 [router.go](../../server/cmd/router.go)，注册入口移到 [ai_routes.go](../../server/cmd/ai_routes.go)，在合并后的依赖图上验证 `go mod tidy -diff`、构建、39 项 Go 用例和 26 项 Flutter 用例。没有将考试导入改动带入本分支。恢复或合并时须保留这两处独立改动，复核 `server/go.mod` 和 `server/go.sum`。

## 跳过项和发布边界

- Flutter 默认跳过 8 项。扫码与表情两项已单独通过。其余 6 项为产品已暂停的私聊测试，在恢复私聊开关前补测。
- Go 默认运行跳过 32 个顶层用例，另有 2 个锁顺序子用例。对照具体测试名，31 个顶层用例及两个子用例已在专用库、跨端环境、真实离线库、MCP 本地样例及 Linux 中通过。7 个仅面向 Unix 的检查在 WSL Ubuntu 24.04 下用临时文件执行。唯一未跑的顶层用例 `TestIntegrationRealAIManagedBotRuntime` 要求显式启用真实付费模型。本次仅运行合成账号、真实本机协议和 SDK。真实模型联调需在获得授权且已隔离配置的环境内补测。
- 安全检查针对本地依赖和当前工作区差异，不覆盖历史秘密扫描或远端 CodeQL。远程 CI 和安全工作流均未触发，`workflow_conclusion` 与 `security_workflow_status` 为 `unknown`，没有工作流运行编号。本地证据与远端发布证据分开。`release_decision` 为 `blocked`，本记录未作生产放行。
- 未使用真实学校凭据、外部模型或正式签名，未连接生产数据库。未执行真机安装升级、系统闹钟投递、iOS 或鸿蒙原生构建。正式发布前由维护者在目标平台完成适用的设备与并发验收，在固定提交上核验 CI、安全矩阵、构建物、签名及回滚入口并明确批准。

## 恢复

同一个本地数据库已完成旧版 → 新版 → 旧版演练。撤回 Go 实现时恢复配套工具链与旧二进制，避免新旧节点混合承接写请求。旧实例恢复 60 秒缓存窗口，不能保证跨实例实时撤权。按[认证运维](../ops/auth-security.md)处理重放冲突和观测异常。客户端回退保留原缓存、学期和存档。已经提交的教师合并须按审计记录处置，回退二进制不会撤销数据。Git 修复保留原始备份，不对后续新增工作树或未提交文件执行整仓恢复。
