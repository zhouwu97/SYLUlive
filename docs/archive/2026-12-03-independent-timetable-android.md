# 咕嘎课程表 Android 首版交付记录

2026-12-03。基准为 `web-next` 的 `20ba70a1c9a7182b00be63330a15af17e0658fca`，风险等级 R3。本机产出两份可安装的 release 配置 APK，通用包已在 API 37 模拟器覆盖安装、冷启动并核对学校搜索页。322 个学校入口均有随包脚本，11 个完成合成课表验证，311 个仅通过启动冒烟。全部入口均待本人账号实测。未执行提交、推送或发布。[实施清单](../../specs/independent-timetable/tasks.md) · [第一阶段报告](2026-12-03-independent-timetable-phase-1.md) · [逐入口矩阵](../../specs/independent-timetable/school-matrix.md)

## 安装包与包内核验

| 构建物 | 实测大小 | ABI 与版本码 | 证据 |
| --- | --- | --- | --- |
| [通用 release APK](../../apps/guga_schedule/build/app/outputs/flutter-apk/app-release.apk) | **57,919,295 字节（55.24 MiB）** | armeabi-v7a、arm64-v8a、x86_64，versionCode 1 | [构建](../../_codex_evidence/independent-timetable-mobile/catalog-universal-build-verified.log) · [T10](../../_codex_evidence/independent-timetable-mobile/catalog-universal-audit.log) · [签名](../../_codex_evidence/independent-timetable-mobile/catalog-universal-signature.log) · [aapt](../../_codex_evidence/independent-timetable-mobile/catalog-universal-badging.txt) |
| [arm64-v8a release APK](../../apps/guga_schedule/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk) | **21,184,024 字节（20.20 MiB）** | arm64-v8a，Flutter 分 ABI 的 versionCode 2001 | [构建](../../_codex_evidence/independent-timetable-mobile/catalog-arm64-build-verified.log) · [T10](../../_codex_evidence/independent-timetable-mobile/catalog-arm64-audit.log) · [签名](../../_codex_evidence/independent-timetable-mobile/catalog-arm64-signature.log) · [aapt](../../_codex_evidence/independent-timetable-mobile/catalog-arm64-badging.txt) |

在 `apps/guga_schedule/` 分别执行 `flutter build apk --release --no-pub` 和 `flutter build apk --release --split-per-abi --target-platform android-arm64 --no-pub`。使用标准 Flutter 3.41.8、Dart 3.11.5 和 JDK 21。两包的应用 ID 为 `app.guga.schedule`，版本名 1.0.0，最低 API 24、目标 API 36，均使用本机 Android Debug 证书并通过 APK v2 签名校验。arm64 专包的设备安装待 arm64 物理设备核对。[通用包安装与界面](../../_codex_evidence/independent-timetable-mobile/catalog-install.txt)

两份产物均包含 317 项应用自带 Flutter 资源，解压后 4,614,162 字节。包括 311 个学校脚本、1 个桥接脚本、1 份目录、3 份许可和 1 份版本来源说明。两包逐项与工作区内容对照。各 ABI 的原生库均为 libapp、libdartjni、libflutter。`jpush_flutter`、`tflite_flutter`、`mobile_scanner` 在锁文件、依赖树、注册、DEX 和原生库中命中均为 0。严格资源清单排除了沈理专属字体、地图、贴纸、校园图片、校历、验证码模型与宿主着色器。Android 原图标及引用 18 件、iOS 原图标 16 件逐字节一致，自适应背景为 `#FFFFFF`。[依赖树](../../_codex_evidence/independent-timetable-mobile/catalog-pub-deps.txt) · [核验工具](../../apps/guga_schedule/tool/audit_apk.py) · [随包来源与许可](../../apps/guga_schedule/assets/licenses/adapter-sources.txt)

## 实现与数据归属

- 沈理校园与咕嘎分别使用自己的 Flutter 工程和锁文件，通过本地 path 依赖共享课程模型、Resolver、周视图、详情、调课和设置。共享包的 Dart 约束与沈理一致，包内没有 `package.json`。沈理账号、教务接口、原生能力、原加密快照与校园资源仍由其客户端管理。[第一阶段改动与资源剥离清单](2026-12-03-independent-timetable-phase-1.md)
- 咕嘎直接打开本机课表，支持多表多学期、自定义作息、手动课程、调课、删除恢复、存档与离线重开。可以分享完整备份、通用课程明细 JSON、CSV、ICS 或本周图片，也能导入支持的 HTML 表格。课程明细使用沈理原有的存档行格式，备份、私有设置和学校会话各有明确归属。[操作说明](../../apps/guga_schedule/README.md)
- 新壳按用途选择 `path_provider` 保存快照，`file_picker` 读取用户选择的文件，`share_plus` 打开系统分享面板，`flutter_secure_storage` 记录学校 WebView 的配置标识，`uuid` 生成本地 ID，`html` 解析表格。AndroidX WebKit 提供每表每校独立的 WebView 配置，旧 WebView 在会话之间清理默认存储。iOS 17 起使用命名 WKWebsiteDataStore，旧版使用非持久化会话。[独立壳依赖](../../apps/guga_schedule/pubspec.yaml)
- 网页采集只生成草稿。预览显示目标、学期、开学日、作息、课程和问题。用户确认后一次替换本机快照，保留手动课程和可对账的调整。取消、过期响应和保存失败均有回归用例。新壳与共享代码不写入沈理的 `academic_account_configs`、`academic_identity_bindings`。[导入用例](../../apps/guga_schedule/test/widget_test.dart)
- 拾光固定版 3011 个入口对应 298 份 MIT 脚本，南哪 13 个入口对应 13 份 Apache-2.0 Android 解析脚本。已追踪别名、动态方法名、输入校验器、浏览器和学校页面全局，补入 `saveComboSchedule` 的前置顺序、日期边界和节次继承，以及南哪的预处理、校历及双层 JSON。13 份树维脚本以数据方式读取学期对象字面量，支持单引号、裸键和尾逗号。三档状态由每条入口的验证证据确定。[静态逐项审计](../../specs/independent-timetable/adapter-audit.tsv) · [上游版本核对](../../_codex_evidence/independent-timetable-mobile/catalog-provenance.log)

## 回归与设备证据

| 验证 | 命令或操作与实际结果 |
| --- | --- |
| 咕嘎 | `flutter analyze --no-pub` 0 问题，`flutter test --no-pub --reporter expanded` **11/11**。覆盖草稿一次写入、失效、部分解析、重试、备份、组合作息与自定义钟点，以及搜索三档状态、禁用原因和等待登录期间的采集时限。[分析](../../_codex_evidence/independent-timetable-mobile/catalog-analyze-final.log) · [完整用例](../../_codex_evidence/independent-timetable-mobile/catalog-tests-verified.log) |
| Android System WebView | API 37、WebView 145.0.7632.218。`adb -s emulator-5586 shell am instrument -w app.guga.schedule.test/androidx.test.runner.AndroidJUnitRunner` **17/17**。其中一项逐个实际启动 **322/322** 个入口，另对 11 个入口核对合成课表结果。[原生结果](../../_codex_evidence/independent-timetable-mobile/catalog-instrument-verified.log) · [逐入口启动结果](../../_codex_evidence/independent-timetable-mobile/catalog-smoke-verified.tsv) · [矩阵](../../specs/independent-timetable/school-matrix.md) |
| 本轮安装 | 本机 Debug 证书签署的通用 release 覆盖模拟器中的调试构建，设备 base.apk 与本机文件逐字节一致。冷启动后按目录 ID 搜索，成都信息工程大学旧教务显示「已合成验证」，北部湾大学显示「有适配脚本·待实测」。[安装记录](../../_codex_evidence/independent-timetable-mobile/catalog-install.txt) · [成都信息工程大学](../../_codex_evidence/independent-timetable-mobile/catalog-search-synthetic.png) · [北部湾大学](../../_codex_evidence/independent-timetable-mobile/catalog-search.png) |
| 首版采集到写盘 | 离线模拟器中，从加号选择马鞍山学院，采集合成青果页面。预览时磁盘仍为 0 门课、12 节默认作息。点确认后为 1 门课、11 节学校作息，来源记录为 `sg/MASU_01`。[前后状态](../../_codex_evidence/independent-timetable-mobile/android-import.txt) · [预览截图](../../_codex_evidence/independent-timetable-mobile/school-preview.png) |
| 首版 Android 本地提醒 | 拒绝系统通知权限后仍能查课。重新授权后安排 19 条提醒。另经系统文件选择器导入到点课程，系统实际投递「即将上课 · 合成提醒课」，渠道为 `course_reminders`。[拒绝权限](../../_codex_evidence/independent-timetable-mobile/permission-denied.png) · [恢复授权](../../_codex_evidence/independent-timetable-mobile/reminders-restored.png) · [到点通知](../../_codex_evidence/independent-timetable-mobile/actual-notification.txt) |
| 首版覆盖安装与小组件 | 在同一 Android 用户中保留沈理校园，执行 `adb install --user 10 -r`。从设备读回的 base.apk 与首版构建物逐字节一致。强制停止后离线冷启恢复原学期与课程，通知授权保留，Launcher 显示今日课程，点组件返回该表。[安装记录](../../_codex_evidence/independent-timetable-mobile/final-install.txt) · [冷启动](../../_codex_evidence/independent-timetable-mobile/final-cold-start.png) · [桌面组件](../../_codex_evidence/independent-timetable-mobile/final-launcher.png) |
| 共享包与沈理定向 | 标准和仓库指定的鸿蒙 Flutter 各通过共享包 **29/29**、客户端 **375/375**。本轮再次通过标准 Flutter 共享包 29 项、沈理客户端 375 项。阶段一已验证旧快照、权限、存档和校园入口。[末轮共享包](../../_codex_evidence/independent-timetable-mobile/catalog-shared-regression.log) · [末轮客户端](../../_codex_evidence/independent-timetable-mobile/catalog-client-regression.log) |
| 沈理渲染 | 固定同一份课程及同步时刻，基准和迁移后周视图、设置等 15 对图均为 **0 个差异像素**。调课弹层实色断言独立登记为提交 `20ba70a1c` 引入的回归修复。[逐图对照](../../_codex_evidence/independent-timetable-phase-1/fixed-pixel-comparison.txt) · [作者、时间与切分分工](2026-12-03-independent-timetable-phase-1.md) |
| 鸿蒙 | 仓库指定的 OHOS Flutter 对客户端完整交付源码执行 `flutter analyze --no-pub`，退出 0，本轮在同一份交付客户端源码和鸿蒙依赖上再次通过。[本轮鸿蒙分析](../../_codex_evidence/independent-timetable-mobile/catalog-ohos-analyze.log) 。按鸿蒙基线执行定向测试，另成功编译 `main_ohos.dart` 的 ohos-arm64 内核和 Flutter 资源。原生 HAP 构建缺少 DevEco API 24 SDK、ohpm 和 hvigor。[分析](../../_codex_evidence/independent-timetable-phase-1/ohos-full-client-analyze.log) · [编译与原生命令](2026-12-03-independent-timetable-phase-1.md) |
| 沈理全量 | 4,158 通过、8 跳过、31 失败。五个失败文件中的 31 个用例在抽取前提交逐一复现，涉及帖子交互、主题应用和卡片可读性。[全量和基准失败清单](../../_codex_evidence/independent-timetable-phase-1/verification.txt) |
| iOS | 已写 WKWebView、Keychain、本地通知、独立 WidgetKit target、App Group、时间线和回到课表的深链接。Windows 上解析了 Xcode 工程，核对两个 target 的三套配置、源文件、嵌入、隐私清单、App Group 和 URL。**未在 macOS 上编译验证**，Pods、Frameworks、IPA 与真机能力尚待验证。[静态检查](../../_codex_evidence/independent-timetable-mobile/ios-static.log) |

## 工作区与恢复

受跟踪文件和未跟踪的新壳、共享包、学校脚本分别保留工作区快照。构建输出和本机设备证据在 Git 忽略目录。[本轮 git diff --stat](../../_codex_evidence/independent-timetable-mobile/catalog-git-stat.txt) · [未跟踪文件](../../_codex_evidence/independent-timetable-mobile/catalog-untracked.txt)

本轮首次设备测试发现命名校验器作用域、南哪登录页与空结果处理、两种等页脚本的测试时限问题。加强对错误提示的检查后，又修正河南职业技术学院未登录的学年接口和大连交通大学缺少课表节点时的处理。首次 release 构建的 Android lint 要求 HTTP 域名例外显式声明 `includeSubdomains`，已逐项设为 `false`。学校搜索的 Widget 夹具改为使用实际目录条目与内存资源，避免大资源的异步解码与虚拟测试时钟相互等待。[首次设备运行](../../_codex_evidence/independent-timetable-mobile/catalog-instrument-first.log) · [强化检查的失败记录](../../_codex_evidence/independent-timetable-mobile/catalog-instrument-final.log) · [首次 release 构建](../../_codex_evidence/independent-timetable-mobile/catalog-universal-build.log)

复核启动记录时，成都信息工程大学旧教务和云南财经大学在教务响应尚未放行时，已把进度消息作为错误结果返回。固定延迟的原生回归复现后，按语法树检查 311 份脚本，为 26 份脚本补齐嵌套异步调用、定时器或页面就绪分支的返回。成都信息工程大学旧教务现能在响应放行后选择学期并生成课程和 12 节作息。福建信息职业技术学院在同一页等待登录后能返回两周排课，未登录满五分钟会提示重新登录。Flutter 用例也覆盖等待本人登录超过普通取数期限，再恢复普通请求超时和重试。上述两个正例已列入合成验证。[修复前设备失败](../../_codex_evidence/independent-timetable-mobile/catalog-async-red.log) · [延迟与登录回归](../../_codex_evidence/independent-timetable-mobile/catalog-async-green.log) · [原生全套](../../_codex_evidence/independent-timetable-mobile/catalog-instrument-verified.log)

咕嘎可从「分享课表 → 课表备份 JSON」保存当前表，再通过文件导入恢复为一张新表。沈理校园继续读取原账号隔离快照及调课数据。断开学校连接可清理咕嘎的网页会话并保留课表。本次只执行了本地构建、测试及模拟器安装。

## 待确认

- 本人学校账号在物理设备上的登录、验证码、校园网或 VPN 分支与实际课程核对。补证对象按学校矩阵登记。
- macOS 上的 iOS 构建、签名、安装、通知和 WidgetKit 时间线，以及具备 DevEco SDK 的环境中的原生 HAP。
- 正式发布主体、渠道和发行签名。本次使用本地应用标识和调试证书，未执行发布流程。
