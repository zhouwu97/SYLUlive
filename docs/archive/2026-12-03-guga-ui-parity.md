# 咕嘎课程表界面对齐验收

2026-12-03。工作区基准为 `web-next` 的 `a349ea1b72e17df3f769c02d4ae78590d1cea2c5`，保留了沈理本科适配的本地变更。取证仅使用 Android API 37 x86_64 模拟器 `emulator-5586`，System WebView 145.0.7632.218，截图分辨率为 1080 × 2340。两壳共用一份含 8 门课的合成课表，包含长课名、连堂、单周和双周。两端屏幕时钟随取证时间变化。[合成课表](../../_codex_evidence/guga-ui-parity/fixture.json) · [逐页拼图](../../_codex_evidence/guga-ui-parity/comparison.png) · [本轮周视图对照](../../_codex_evidence/guga-ui-parity/header-comparison.png)

本轮重拍周视图、右上菜单、学期弹层、课程详情、编辑入口和课表设置。学校目录、登录、失败重试、预览与空课表沿用上一轮的设备截图。沈理校园的空课表原图与两壳预览原图用于核对各自的空状态和表单，最新周视图以本轮截图为准。

| 页面 | 沈理校园 | 咕嘎 | 实测对照 |
| --- | --- | --- | --- |
| 周视图 · 浅色 | [截图](../../_codex_evidence/guga-ui-parity/client-week-light.png) | [截图](../../_codex_evidence/guga-ui-parity/guga-week-light.png) | 背景、今天高亮、周次标题、学期胶囊、格线和课程块色一致。两端都显示「26 第一学期」与周起止日期，日期区直接衔接星期表头。 |
| 周视图 · 深色 | [截图](../../_codex_evidence/guga-ui-parity/client-week-dark.png) | [截图](../../_codex_evidence/guga-ui-parity/guga-week-dark.png) | 今日高亮、浅色标题、暗色网格线与课程块配色一致。长课名在网格中按共享组件的行数截断。 |
| 周视图 · 1.35 倍字号 | [截图](../../_codex_evidence/guga-ui-parity/client-week-large.png) | [截图](../../_codex_evidence/guga-ui-parity/guga-week-large.png) | 周次、胶囊、日期和七列星期均可读。咕嘎系统字体较宽，窄课程列中的短教室编号会折行。 |
| 右上菜单 | [截图](../../_codex_evidence/guga-ui-parity/client-menu.png) | [截图](../../_codex_evidence/guga-ui-parity/guga-menu.png) | 共用菜单项高度、图标、字体层级和菜单表面。 |
| 学期、存档 | [切换学期](../../_codex_evidence/guga-ui-parity/client-terms.png) | [课表与学期](../../_codex_evidence/guga-ui-parity/guga-terms.png) | 咕嘎将本机学期、存档和管理动作放入带标题的圆角卡片，当前学期显示选中标记。 |
| 课程详情 | [截图](../../_codex_evidence/guga-ui-parity/client-detail.png) | [截图](../../_codex_evidence/guga-ui-parity/guga-detail.png) | 共用详情弹层，教师、教室、连堂和周次有独立行。截图中的同一门课在咕嘎以手动课程录入，详情显示编辑操作。 |
| 添加、编辑 | [添加](../../_codex_evidence/guga-ui-parity/client-editor.png) | [编辑](../../_codex_evidence/guga-ui-parity/guga-editor.png) | 共用编辑器，核对输入框、星期、节次、周次与底部操作；咕嘎编辑页正确回填课程。 |
| 课表、提醒设置 | [截图](../../_codex_evidence/guga-ui-parity/client-settings.png) | [截图](../../_codex_evidence/guga-ui-parity/guga-settings.png) | 共用分组卡片、提醒开关与滑块。扫码、后台授权等条目按宿主能力显示。 |
| 学校列表、搜索 | 沈理校园使用固定学校绑定流程 | [目录](../../_codex_evidence/guga-ui-parity/guga-schools.png) · [搜索 SYLU](../../_codex_evidence/guga-ui-parity/guga-search.png) · [搜索沈理](../../_codex_evidence/guga-ui-parity/guga-search-cn.png) · [系统 1.35 倍字号](../../_codex_evidence/guga-ui-parity/guga-schools-large.png) | 实机以 `SYLU` 搜索，中文搜索以临时验证包预填「沈理」截图。验证状态和教务类型独立成标签，Widget 测试用三个关键词核对同一条记录。 |
| 学校网页登录、失败重试 | 沈理校园使用固定学校绑定流程 | [学校登录后夹具](../../_codex_evidence/guga-ui-parity/guga-school-login.png) · [连接拒绝](../../_codex_evidence/guga-ui-parity/guga-school-error.png) · [重试](../../_codex_evidence/guga-ui-parity/guga-school-error-retry.png) | 离线夹具在 WebView 触发真实连接拒绝，错误页显示 VPN 提示。Flutter 用例覆盖普通加载错误及重试调用。 |
| 导入预览 | [同一数据预览](../../_codex_evidence/guga-ui-parity/client-preview.png) | [预览](../../_codex_evidence/guga-ui-parity/guga-preview.png) · [课程明细](../../_codex_evidence/guga-ui-parity/guga-preview-rows.png) | 两端显示 8 门课。咕嘎按来源和目标、开学日与作息、核对项、课程明细排列，底部固定确认按钮。 |
| 空课表 | [沈理空状态](../../_codex_evidence/guga-ui-parity/client-empty.png) | [咕嘎空状态](../../_codex_evidence/guga-ui-parity/guga-empty.png) | 同类居中状态卡，咕嘎提供学校、文件和手动三条本地入口。 |

截图取色在两壳一致。浅色的背景、今天高亮、网格实色依次为 `#FFFAF4`、`#EAF6F3`、`#F2EDE8`，深色为 `#111315`、`#162B28`、`#414244`。相同课程块在浅色截图取到 `#C986CF` 与 `#FF9E9B`，深色取到 `#5D1E6A` 与 `#943637`。用沈理首版的周视图和设置截图核对视觉口径，并检查了学校卡片换行和长课程名。本轮六张周视图中，学期按钮触控区底边和今天高亮起点均位于截图 y=379 与 y=389，间距相同。无障碍树确认两端都已移除同步文案。[沈理首版周视图](../../_codex_evidence/independent-timetable-phase-1/android/week.png) · [沈理首版设置](../../_codex_evidence/independent-timetable-phase-1/android/settings.png) · [沈理表头记录](../../_codex_evidence/guga-ui-parity/client-header-screenshot.log) · [咕嘎表头记录](../../_codex_evidence/guga-ui-parity/guga-header-screenshot.log)

## 修正清单

- 默认主题构建、配色、文字角色、圆角、间距和组件主题从客户端移入本地共享包，旧导入路径继续导出共享类型。咕嘎沿用系统字体，字形与原客户端字体有差异。周课表、详情、编辑、菜单、设置和提醒共用对应组件。
- 周视图学期胶囊使用短学期格式。两端移除「本地课表」、「今天已同步」和「N 天前同步」状态行以及仅为该行服务的读取和写入。旧版咕嘎工作区里的额外时间字段可直接读入并忽略；沈理快照时间仍供学业数据迁移使用。按浅色和深色共享调色板绘制今天、网格和课程卡片。
- 学校列表使用搜索填充色、圆角卡片与教务类型、验证状态标签。导入预览、学期管理和空课表加入分组卡片，保留导入确认与本机工作区操作。
- 去掉沈理入口和学校列表中的常驻 VPN 文案。Android 和 iOS 按主文档错误判断，超时、连接失败和 DNS 错误显示 VPN 提示与重试，其他加载失败只提示重试。错误页隐藏采集按钮，WebView 保留原会话以便重载。

## 构建与回归

| 验证 | 结果 |
| --- | --- |
| 咕嘎 Flutter | `flutter analyze --no-pub` 零问题，`flutter test --no-pub --reporter expanded` 12/12。[分析](../../_codex_evidence/guga-ui-parity/guga-analyze.log) · [测试](../../_codex_evidence/guga-ui-parity/guga-test.log) |
| 沈理、共享包 | 客户端课表定向 373/373，共享包分析零问题、测试 29/29。删除两条专测同步文案的用例。首轮客户端 Dart 编译器在 Windows 内存不足时退出，以 `--concurrency=1` 重跑后通过。[客户端用例](../../_codex_evidence/guga-ui-parity/client-targeted-header-retry.log) · [内存退出日志](../../_codex_evidence/guga-ui-parity/client-targeted.log) · [共享包分析](../../_codex_evidence/guga-ui-parity/timetable-analyze.log) · [共享包测试](../../_codex_evidence/guga-ui-parity/timetable-test.log) |
| 鸿蒙 Flutter | 用指定 SDK 执行 `flutter analyze --no-pub lib test`，零问题。按阶段一命令生成 `ohos-arm64` Dart 内核和资源，原生 HAP 停在 DevEco SDK 检查。全目录命令扫到 Git 忽略的 `client/tmp/pr85-pr87-smoke/main.dart`，产生 4 条过时的猫图鉴引用错误。[源码及测试分析](../../_codex_evidence/guga-ui-parity/client-ohos-source-analyze.log) · [全目录日志](../../_codex_evidence/guga-ui-parity/client-ohos-full-analyze.log) · [Flutter 构建](../../_codex_evidence/guga-ui-parity/client-ohos-assemble.log) · [内核产物](../../_codex_evidence/guga-ui-parity/client-ohos-assemble-artifact.txt) · [HAP 日志](../../_codex_evidence/guga-ui-parity/client-ohos-native-build.log) |
| Android System WebView | 19/19，其中逐目录脚本冒烟 323/323。本人教务账号验证范围沿用学校矩阵。[原生日志](../../_codex_evidence/guga-ui-parity/webview.log) · [逐入口记录](../../_codex_evidence/guga-ui-parity/webview-smoke.tsv) · [逐项矩阵](../../specs/independent-timetable/school-matrix.md) |
| 通用 release | 58,103,274 字节（55.41 MiB）。本地 APK v2 签名验证通过，覆盖安装并冷启动，设备 APK 与本机构建物逐字节一致。[构建](../../_codex_evidence/guga-ui-parity/universal-build.log) · [T10](../../_codex_evidence/guga-ui-parity/universal-audit.log) · [设备复核](../../_codex_evidence/guga-ui-parity/device-artifacts.txt) |
| arm64-v8a release | 21,253,315 字节（20.27 MiB）。使用 `--split-per-abi --target-platform android-arm64`，通过签名及 T10，待 arm64 真机安装。[构建](../../_codex_evidence/guga-ui-parity/arm64-build.log) · [T10](../../_codex_evidence/guga-ui-parity/arm64-audit.log) |

两份 APK 均为本机调试证书签名的 release 构建，含 318 项应用资源。禁用插件和沈理专属字体、壁纸、着色器均无残留，原图标逐字节匹配。学校错误页和预览使用设备端离线夹具，夹具未进入 release 包。iOS 的错误分类未在 macOS 编译验证。
