# 咕嘎课程表

咕嘎是沈理校园课表的独立版：打开即是本机周课表，不需要校园账号，也没有远程 AI、评价和扫码入口。底栏分「课表」「导入」「设置」三页，右下角加号手动添加课程。课表核心、周视图、编辑、调课和设置来自 [timetable](../../packages/timetable/README.md)。

## 本地使用

- 点课表右上角的学期按钮切换课表，或进入「课表存档与管理」新建、复制、删除课表和修改背景。「设置 → 断开学校连接」清理本表的网页登录会话，已导入课程继续可用。
- 「导入 → 学校与教务」可搜索学校、教务类型或适配器编号。登录与验证码在学校网页完成。课表显示课程与排课数量、学期、作息、开学日及解析问题，确认后一次写入本机。部分解析或空表需要额外核对。可选择更新当前表或新建。
- 文件可用 UTF-8 JSON 备份、CSV、HTML 表格、ICS。完整备份恢复为新表，包含来源课程、手动课程、调整和显示设置。也可导入含 `{"courses": [...]}` 或课程数组的旧式课程明细。CSV 和 HTML 使用「课程名称、星期、起始节、结束节、周次、教师、地点」列，前五列必填。周次示例为 `1-8单,10,12`。ICS 支持按次展开的定时事件，以北京时间或 UTC 表示，各事件与目标表作息对齐。二进制 Excel 和未展开的重复日历不在首版文件格式内。
- 「分享课表」提供完整备份、课程明细 JSON、CSV、ICS 和本周图片。与沈理校园交换时使用「课程明细 JSON」，在沈理校园的「课表存档 → 从文件导入」中选择文件，核对存档后再载入。沈理校园导出的 JSON 也可在咕嘎内预览后导入。两端各自管理学校会话。卸载前可先导出完整备份，恢复时文件预览会新建课表。
- 「设置 → 教学周与作息」顶部用一天概览时间轴显示全天节次。快速排课按每节时长、课间、上午第 2 节后的大课间，以及上午、下午、晚上各自的开始时间和节数排出全天节次；也可逐节用滚轮改上下课时间，并选择后面的节次一起平移。课程排到的节次不能删除，修改节次后学校导入的分季作息改用统一作息。
- 在课表设置开启本地提醒，可选提前分钟数。Android 申请通知权限，并在用户选择后打开精确闹钟授权入口。关闭精确闹钟时由系统弹性调度。Android 桌面可添加「今日课表」，iOS 可从小组件库添加。小组件点击回到课表。iOS 预排最近的 64 条通知，打开或切换课表会更新安排。

## 数据与权限

本机快照写入应用私有目录的 `guga-workspaces-v1.json`，写成功后替换旧文件。读取错误保留原文件。学校 WebView 使用每个课表及学校连接的独立配置。Android 将随机配置标识保存在 Keystore 保护的安全存储，拥有多配置能力的 System WebView 使用对应配置。旧 WebView 在进入前清理默认 Cookie、缓存和网页存储。iOS 将配置标识放入本 App 的 Keychain，iOS 17 起使用命名 WK 存储，较早版本使用非持久化会话。

网页密码和 Cookie 由系统 WebView 管理。应用保存标准化的课程，不采集密码、验证码或原始网页，不向沈理校园的账号或身份表写入。分享文件含课程、地点及教师，系统分享面板只在用户选择后打开。Android 禁用应用自动备份，学校会话不进入课表导出。Widget 读取本应用的投影，iOS App Group 为 `group.app.guga.schedule`。学校列表会向各校官网请求网站图标，请求不带任何用户数据。

## 学校导入

「学校与教务」逐项标出「已合成验证」「有适配脚本·待实测」或「暂不支持」，最后一档写明原因。目前 327 个入口全部内置脚本：15 个已用合成课表核对解析结果，312 个通过 Android 离线启动冒烟、待本人登录实测。可用「沈阳理工」「沈理」或「SYLU」搜到沈阳理工大学本科教务，沈理本科已由用户在校外实测走通登录与导入。遵义医科大学（乘方）、河南工学院（青果）和湖北师范大学文理学院（正方，可搜「黄石文理学院」）为本项目新增入口，已用合成课表核对，待本人账号实测。[逐项学校矩阵](../../specs/independent-timetable/school-matrix.md) · [逐脚本静态审计](../../specs/independent-timetable/adapter-audit.tsv)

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

Android 原生采集夹具在 `android/app/src/androidTest/`，使用 Android System WebView 和内存生成的学校响应，并逐个启动全部学校入口。连接模拟器后，在 `android/` 下以 JDK 21 执行 `gradlew :app:connectedDebugAndroidTest`（系统默认 JDK 更高时先设 `JAVA_HOME`）。该任务会卸载并重装 App，模拟器里的课表会被清空。首次构建需要下载 AndroidX 测试依赖。

同步上游适配时，把新脚本按 `sg-<目录小写>--<文件名>` 放入 `assets/adapters/`，在文件头注明本地适配并让入口返回导入流程的 Promise，然后在 `assets/schools.json` 登记，更新 `adapter-sources.txt` 的固定提交与数量、`tool/audit_apk.py` 和原生测试里的入口总数，再重新生成静态审计。

iOS 使用 `ios/Runner.xcworkspace`、Runner 与 CourseScheduleWidget 两个 target，为它们选择同一开发团队并启用上述 App Group。iOS 由 `.github/workflows/guga-ios.yml` 在 GitHub Actions（macOS 15）上编译：推送到 `codex/guga-ios-ipa` 分支即产出未签名 IPA，安装前需自行签名。iOS 真机尚未实测。
