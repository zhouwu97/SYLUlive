# 咕嘎课程表

咕嘎是沈理校园课表的独立版：打开先看到「今天」，不需要校园账号，也没有远程 AI、评价和扫码入口。底栏分「今天」「课表」「导入」「设置」四页；右下角圆钮跟着页面换事做：在「今天」给选中的那天补一节课（只勾那一周），在「课表」添加课程，长按还能 AI 识别截图或新建课表；在「导入」是放大镜，点开拉长成底部搜索框，点左边小圆退出；在「设置」是深浅色开关，新配色从圆钮处圆形揭开，按住一整圈还能解锁「开发者」分组。离开「今天」时，底栏上方多一条「下一节」，显示正在上或接下来的一节课，点它回到今天。课表核心、周视图、编辑、调课和设置来自 [timetable](../../packages/timetable/README.md)。

## 本地使用

- 点课表右上角的学期按钮切换课表，或进入「课表存档与管理」新建、复制、删除课表和修改背景。「设置 → 断开学校连接」清理本表的网页登录会话，已导入课程继续可用。
- 「导入」可在底部搜索框里搜学校、教务类型或适配器编号，系统返回也会退出搜索。顶部「其他方式」、学校列表底部和搜索无结果时均有「用教务网址导入」，支持正方、强智、青果、乘方的 HTTPS 登录页。左滑自定义学校可编辑或删除。导入预览列出课程、排课、学期、作息、开学日期和解析问题，确认后写入当前表或新表。
- 「从文件导入」支持 UTF-8 JSON 备份、CSV、HTML 表格、ICS 和 WakeUp 本地导出文件。完整备份恢复为新表，包含来源课程、手动课程、调整和显示设置。也可导入含 `{"courses": [...]}` 或课程数组的旧式课程明细。CSV 和 HTML 使用「课程名称、星期、起始节、结束节、周次、教师、地点」列，前五列必填。周次示例为 `1-8单,10,12`。ICS 支持按次展开的定时事件，以北京时间或 UTC 表示，各事件与目标表作息对齐。WakeUp 以本地文件预览课程、作息、开学日及周数，无法解析的安排会列出。
- 「分享课表」提供完整备份、课程明细 JSON、CSV、ICS 和本周图片。与沈理校园交换时使用「课程明细 JSON」，在沈理校园的「课表存档 → 从文件导入」中选择文件，核对存档后再载入。沈理校园导出的 JSON 也可在咕嘎内预览后导入。两端各自管理学校会话。卸载前可先导出完整备份，恢复时文件预览会新建课表。
- 「设置 → 教学周与作息」可从另一张课表复制基础及分季作息，逐套确认分季方案生效日期后保存。顶部切换基础或分季作息，快速排课和逐节调整只修改当前方案的钟点。增删节次同步到各套方案，课程占用的节次不能删除。
- 教务课程详情的「修改课程信息」支持全课程更名，教师、教室可按当前安排的全部周次、当周或指定周次修改。刷新来源时保留已匹配的本机修改，预览提示教务与本机的字段冲突。详情可恢复教务原值。
- 在「设置」打开「同步到系统日历」并授权后，当前课表写入应用创建的「咕嘎课程表」日历。切换课表或保存后增量同步，关闭时删除这本日历。课程通知继续通过咕嘎的提醒设置管理。
- 「今天」页标题下标明教学周和日期，日期条列出本周七天，圆点数是当天课数。点日期条或周课表的星期栏切到那一天，左右滑动经过周末和学期相邻一周，非今天时右上角「回到今天」，重点底栏「今天」也回到今天。今天的主卡显示正在上的课（剩余分钟和进度）或下一节（倒计时）；课上完后改为当日小结，没课时给出两周内的下一节课。下方的时间轴在当前时刻画红线，标出半小时以上的空档；再往下是接下来六天的课程卡片，点卡片切到那天。还没有课程时引导去「导入」。
- 在课表设置开启本地提醒，可选提前分钟数。Android 申请通知权限，并在用户选择后打开精确闹钟授权入口。关闭精确闹钟时由系统弹性调度。Android 桌面可添加「今日课表」，iOS 可从小组件库添加主屏「今日课表」和锁屏「下一节课」。小组件点击回到课表。iOS 预排最近的 64 条通知，打开或切换课表会更新安排。设置页的常驻开关在 Android 是通知栏卡片，课前 15 分钟到下课升级为 Android 16 实时更新（状态栏胶囊倒计时，上课中带课程色进度条；更早的课按 Google 准则不升级）；在 iOS 是锁屏实时活动和灵动岛：系统只允许前台开始和更新，App 每次回到前台挂上今天正在上或下一节课，到上课时刻自动切成「上课中」，下课后要再打开 App 才换到下一节。

## 数据与权限

本机快照写入应用私有目录的 `guga-workspaces-v1.json`，写成功后替换旧文件。读取错误保留原文件。学校 WebView 使用每个课表及学校连接的独立配置。Android 将随机配置标识保存在 Keystore 保护的安全存储，拥有多配置能力的 System WebView 使用对应配置。旧 WebView 在进入前清理默认 Cookie、缓存和网页存储。iOS 将配置标识放入本 App 的 Keychain，iOS 17 起使用命名 WK 存储，较早版本使用非持久化会话。

网页密码和 Cookie 由系统 WebView 管理。应用保存标准化的课程，不采集密码、验证码或原始网页，不向沈理校园的账号或身份表写入。分享文件含课程、地点及教师，系统分享面板只在用户选择后打开。Android 禁用应用自动备份，学校会话不进入课表导出。Widget 读取本应用的投影，iOS App Group 为 `group.app.guga.schedule`。内置学校列表会向各校官网请求网站图标，请求不带任何用户数据。

自定义学校的网址和用户确认的 HTTPS 认证域只记在本机工作簿，采集脚本只在原教务域运行。删除或更改网址及类型会清理相关 WebView 会话。系统日历只在开启同步时申请权限，操作范围由本机登记的日历 ID 确定。日历事件保存课程、地点、教师及按北京时间计算的起止钟点，不同步提醒，也不回写课表。Android 使用本地日历。iOS 按本地、iCloud、系统默认新建事件的账户顺序尝试创建可写日历。所选账户启用日历同步时，课程事件会随该账户同步。

## 学校导入

内置目录有 327 个入口、315 个不同的随包脚本。15 个入口已用合成课表核对解析结果，另有 312 个入口通过 Android 离线启动冒烟。可用「沈阳理工」「沈理」或「SYLU」搜到沈阳理工大学本科教务，沈理本科曾由用户在校外实测走通登录与导入。列表将本机自定义学校单独标为「自定义」。[逐项学校矩阵](../../specs/independent-timetable/school-matrix.md) · [逐脚本静态审计](../../specs/independent-timetable/adapter-audit.tsv)

- 脚本全部随包装载，Android 和 iOS 不从网络下发代码。拾光的课程、作息与按日期生效的组合作息，以及南哪的课程与校历，在预览确认后一次写入本机。教务没有返回开学日期时，预览要求核对日期。
- 超时、连接失败或 DNS 失败时，错误页提示连接校园网或学校 VPN，并提供重试按钮。部分学校只允许校内或国内网络访问。
- 103 个登记的 HTTP 主机按精确域名放行明文，其他主机沿用系统的加密传输默认值。沈阳理工、北京交通、河北经贸三所的教务只下发叶证书，Android 仅对这三个域补信签发它们的中间 CA（TrustAsia OV TLS RSA CA 2024、GeoTrust G2 TLS CN RSA4096 SHA256 2022 CA1），根证书、有效期和主机名照常校验。
- 菏泽学院入口为 IP 地址，学校证书只覆盖 `*.hezeu.edu.cn`，WebView 会因证书不匹配拒绝打开，需等学校改用域名入口。
- 采集期间，若教务页面改写了 Array、Object 等内置方法，桥接会临时换回浏览器原生实现，结束后还原。

## 来源与许可

本 App 代码以仓库根目录 [LICENSE](../../LICENSE)（MIT）发布。下列第三方内容沿用各自许可，许可全文随包放在 [assets/licenses](assets/licenses)，App 内「设置 → 第三方许可」可查看。

| 内容 | 来源 | 许可 | 本仓库位置 |
| --- | --- | --- | --- |
| 拾光课程表学校适配，310 个入口、299 个脚本 | [ShiGuangSchedule/shiguang_warehouse](https://github.com/ShiGuangSchedule/shiguang_warehouse/tree/a7d7dde8b8e853bae00b8488eabd5a56fe89a86e)，固定提交 `a7d7dde` | MIT | `assets/adapters/sg-*.js` |
| 南哪课程表 Android 解析脚本，13 个入口 | [WheretoSleepinNJU/NJU-Class-Shedule-Flutter](https://github.com/WheretoSleepinNJU/NJU-Class-Shedule-Flutter/tree/03ae14ef2799089248b930d8797e72869f8f9639)，固定提交 `03ae14e` | Apache-2.0 | `assets/adapters/nju-*.js` |
| 沈阳理工大学本科教务适配 | 本项目自有 | MIT | `assets/adapters/sylu.js` |
| 遵义医科大学乘方教务适配 | 本项目自有 | MIT | `assets/adapters/zmu.js` |
| 河南工学院青果教务适配 | 本项目，课表解析改编自拾光 `TSU/tsu_01.js` | MIT | `assets/adapters/hait.js` |
| 液态玻璃折射与光谱色散 | [Kyant0/AndroidLiquidGlass](https://github.com/Kyant0/AndroidLiquidGlass)，Copyright 2025 Kyant | Apache-2.0 | `shaders/guga_glass.frag`、`shaders/guga_switch.frag` |
| 果冻弹簧动效与方向性菲涅尔光照 | [ruiqichenbiec/design-systems](https://github.com/ruiqichenbiec/design-systems/tree/7a424c93b9be13cf835b91ea67495fec2ec0584e)，Copyright 2026 DayDreamInAReverie | MIT | `lib/glass/dynamics.dart`、上述两个着色器 |
| 课表核心、周视图、编辑与调课 | 本仓库共享包 [timetable](../../packages/timetable/README.md) | MIT | `packages/timetable` |
| App 图标「明风」形象 | 原作者明风OuO，授权本项目非商业使用 | 见[图标授权](../../ICON_LICENSE.md)，不随代码转授 | Android `mipmap*`、iOS `AppIcon.appiconset` |
| 沈阳理工大学校徽 | 沈阳理工大学 | 著作权归学校，仅用于标识学校 | `assets/badges/sylu.png` |

两份适配脚本都按固定提交逐项登记原入口、上游路径、本地脚本和允许的学校或认证来源，见[学校目录](assets/schools.json)。随包脚本为适配咕嘎的采集桥接做过本地修改：补齐异步入口的返回值、把结果交给预览草稿、部分脚本增加登录判断与空表区分。逐项说明见[随包版本与修改说明](assets/licenses/adapter-sources.txt)。两个着色器与动效代码的文件头写明了改编范围。

其他学校的校徽不随包分发。打开学校列表时，App 从该校官网 `www.<学校域名>` 首页读取网站图标，缓存在本机缓存目录；取不到时显示学校首字印章。

## 构建与验证

使用标准 Flutter 3.41.8、Dart 3.11.5、JDK 21。此壳有独立锁文件。两平台本地构建标识为 `app.guga.schedule`，Android 最低 API 24，版本 1.0.0+1。release APK 使用本机 Android 调试签名，只供安装验证，不能上架应用商店。

~~~sh
flutter pub get
flutter analyze
flutter test --reporter expanded
flutter pub deps --style=compact
flutter build apk --release
python tool/audit_apk.py
flutter build apk --release --split-per-abi --target-platform android-arm64
python tool/audit_apk.py build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
node tool/audit_adapters.cjs > ../../specs/independent-timetable/adapter-audit.tsv
~~~

产物在 `build/app/outputs/flutter-apk/`：`app-arm64-v8a-release.apk` 供手机安装，`app-release.apk` 含全部架构。`tool/audit_apk.py` 核对包内资源、学校目录数量、图标原件和禁用依赖。

Android 原生采集夹具使用 Android System WebView 和内存响应逐个启动学校入口。连接模拟器后，在 `android/` 下用 JDK 21 构建测试包，然后覆盖安装应用和测试包以保留设备中的课表。

~~~powershell
.\gradlew.bat :app:assembleDebug :app:assembleDebugAndroidTest
adb install -r -t ../build/app/outputs/apk/debug/app-debug.apk
adb install -r -t ../build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb shell am instrument -w -e class app.guga.schedule.SchoolCaptureTest app.guga.schedule.test/androidx.test.runner.AndroidJUnitRunner
~~~

同步上游适配时，把新脚本按 `sg-<目录小写>--<文件名>` 放入 `assets/adapters/`，在文件头注明本地适配并让入口返回导入流程的 Promise，然后在 `assets/schools.json` 登记，更新 `adapter-sources.txt` 的固定提交与数量、`tool/audit_apk.py` 和原生测试里的入口总数，再重新生成静态审计。

iOS 使用 `ios/Runner.xcworkspace`、Runner 与 CourseScheduleWidget 两个 target，为它们选择同一开发团队并启用上述 App Group。iOS 由 `.github/workflows/guga-ios.yml` 在 GitHub Actions（macOS 15）上编译：推送到 `codex/guga-ios-ipa` 分支即产出未签名 IPA，安装前需自行签名。iOS 真机尚未实测。
