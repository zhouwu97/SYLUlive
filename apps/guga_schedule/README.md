# 咕嘎课程表

咕嘎直接打开本机周课表。点右上角加号可手动添加、选择学校或导入文件。省略校园账号、远程 AI、评价和扫码入口。课表核心、周视图、编辑、调课和设置来自 [timetable](../../packages/timetable/README.md)。

## 本地使用

- 在菜单的「切换学期」或「课表存档」中创建工作区、添加学期、复制存档、修改背景和删除学期。选择「断开学校连接」清理本表的网页登录会话，已导入课程继续可用。
- 「学校与教务」可搜索学校、教务类型或适配器编号。登录与验证码在学校网页完成。课表显示课程与排课数量、学期、作息、开学日及解析问题，确认后一次写入本机。部分解析或空表需要额外核对。可选择更新当前表或新建。
- 文件可用 UTF-8 JSON 备份、CSV、HTML 表格、ICS。完整备份恢复为新表，包含来源课程、手动课程、调整和显示设置。也可导入含 `{"courses": [...]}` 或课程数组的旧式课程明细。CSV 和 HTML 使用「课程名称、星期、起始节、结束节、周次、教师、地点」列，前五列必填。周次示例为 `1-8单,10,12`。ICS 支持按次展开的定时事件，以北京时间或 UTC 表示，各事件与目标表作息对齐。二进制 Excel 和未展开的重复日历不在首版文件格式内。
- 「分享课表」提供完整备份、课程明细 JSON、CSV、ICS 和本周图片。与沈理校园交换时使用「课程明细 JSON」，在沈理校园的「课表存档 → 从文件导入」中选择文件，核对存档后再载入。沈理校园导出的 JSON 也可在咕嘎内预览后导入。两端各自管理学校会话。
- 在课表设置开启本地提醒，可选提前分钟数。Android 申请通知权限，并在用户选择后打开精确闹钟授权入口。关闭精确闹钟时由系统弹性调度。Android 桌面可添加「今日课表」，iOS 可从小组件库添加。小组件点击回到课表。iOS 预排最近的 64 条通知，打开或切换课表会更新安排。

## 数据与权限

本机快照写入应用私有目录的 `guga-workspaces-v1.json`，写成功后替换旧文件。读取错误保留原文件。学校 WebView 使用每个课表及学校连接的独立配置。Android 将随机配置标识保存在 Keystore 保护的安全存储，拥有多配置能力的 System WebView 使用对应配置。旧 WebView 在进入前清理默认 Cookie、缓存和网页存储。iOS 将配置标识放入本 App 的 Keychain，iOS 17 起使用命名 WK 存储，较早版本使用非持久化会话。

网页密码和 Cookie 由系统 WebView 管理。应用保存标准化的课程，不采集密码、验证码或原始网页，不向沈理校园的账号或身份表写入。分享文件含课程、地点及教师，系统分享面板只在用户选择后打开。Android 禁用应用自动备份，学校会话不进入课表导出。Widget 读取本应用的投影，iOS App Group 为 `group.app.guga.schedule`。

## 学校资源与许可

随包内置拾光 MIT 固定版的 309 个目录入口和南哪 Apache-2.0 固定版的 13 个 Android 解析入口，另有沈阳理工大学本科自有适配。11 个入口复用同一路径，APK 内有 312 个不同学校脚本。每条记录保留原入口、上游路径、本地脚本和允许的学校或认证来源。102 个登记的 HTTP 主机有精确域名例外，其他主机沿用平台的加密传输默认值。[目录](assets/schools.json) · [随包版本与许可](assets/licenses/adapter-sources.txt)

学校搜索逐项显示「已合成验证」「有适配脚本·待实测」或「暂不支持」，最后一档显示具体原因。12 个入口已用合成课表核对解析结果，311 个入口通过 Android 离线启动冒烟、待本人登录实测。可用「沈阳理工」「沈理」或「SYLU」搜索沈阳理工大学本科教务。沈理本科可在校外直接打开登录页，此结果来自用户实测。超时、连接失败或 DNS 失败时，错误页提供校园网或学校 VPN 提示和重试按钮。教务未返回开学日期时，导入预览要求核对日期。Android 和 iOS 均从包内装载脚本。拾光的课程、作息与按日期生效的组合作息，以及南哪的课程与校历，在预览后一次写入本机。[逐项学校矩阵](../../specs/independent-timetable/school-matrix.md) · [逐脚本静态审计](../../specs/independent-timetable/adapter-audit.tsv)

Android 和 iOS 原图标沿用沈理校园的明风图标，仓库授权限本项目非商业用途。[拾光源码](https://github.com/ShiGuangSchedule/shiguang_warehouse/tree/30a1a156cb7bc26d2693da5a4c89150ac48ef892) · [南哪源码](https://github.com/WheretoSleepinNJU/NJU-Class-Shedule-Flutter/tree/03ae14ef2799089248b930d8797e72869f8f9639) · [许可文件](assets/licenses) · [图标授权](../../ICON_LICENSE.md)

## 构建与验证

使用标准 Flutter 3.41.8、Dart 3.11.5、JDK 21。此壳有独立锁文件。两平台本地构建标识为 `app.guga.schedule`，Android 最低 API 24。版本 1.0.0+1。标准 APK 使用本机 Android 调试签名供安装验证。

~~~sh
flutter pub get
flutter analyze
flutter test --reporter expanded
flutter pub deps --style=compact
flutter build apk --release
python tool/audit_apk.py
flutter build apk --release --split-per-abi --target-platform android-arm64
python tool/audit_apk.py build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
node tool/audit_adapters.cjs
~~~

Android 原生采集夹具在 `android/app/src/androidTest/`，使用 Android System WebView 和内存生成的学校响应，可在连接测试模拟器后从 `android/` 执行 `gradlew :app:connectedDebugAndroidTest`。首次构建需要下载 AndroidX 测试依赖。iOS 使用 `ios/Runner.xcworkspace`、Runner 与 CourseScheduleWidget 两个 target，为它们选择同一开发团队并启用上述 App Group。Windows 交付环境 **未在 macOS 上编译验证**。卸载前可从分享面板备份课表，恢复时文件预览会新建课表。
