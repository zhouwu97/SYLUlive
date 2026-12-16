# 独立课表第一阶段验收记录

2026-12-03，基准为 `web-next` 的 `20ba70a1c9a7182b00be63330a15af17e0658fca`。本次核对 T01–T04，风险等级 R3，交付物为本地共享包和沈理校园接入改动。按维护者补充授权，留存阶段证据后直接进入第二阶段。[实施清单](../../specs/independent-timetable/tasks.md)

## 源码与依赖归属

| 范围 | 本阶段改动 |
| --- | --- |
| 核心 | 原 `models/schedule/`、`services/schedule/` 中的 Course、Meeting、调课、Resolver、冲突与来源对账进入 `src/core/`。同处维护 CourseBlock 投影、教学周、标准作息、稳定 ID、周次格式、提醒时间与 Widget v2 课程行。原存取端保留旧字段和 ID 算法。 |
| 周视图与操作 | 周网格、星期表头、今日概览、菜单、冲突列表、手动编辑、预览、详情、调课、删除恢复与学期选择进入共享展示层。沈理传入可用操作和当前会话。扫码、课程评价和远程 AI 的业务实现留在原壳。 |
| 设置与主题 | 设置页沿用 Snapshot / Callbacks。共享颜色与卡片组件使用宿主的字体、材质、圆角和背景。沈理通过 `ClientTimetableTheme` 接回主题包、壁纸与毛玻璃。 |
| 沈理数据与原生桥接 | 原 Provider、学校协议、本科 `3/12` 与研究生学期 ID、账号隔离加密快照、存档、调课持久化、平台权限和原生通道继续由客户端管理。此次读取旧数据无需执行迁移。 |
| 入口与测试 | 客户端通过 `../packages/timetable` 引入共享包，旧路径转导出或保留宿主适配。纯逻辑用例随实现迁入，客户端继续验证装配与持久化。CI 的 Flutter 客户端作业增加包内分析和测试。 |

Dart 约束跟随客户端的 `>=3.0.0 <4.0.0`。标准 Flutter 3.41.8 和 OHOS Flutter 3.41.10-0.0.pre-7307 均使用 Dart 3.11.5。包的运行依赖为 Flutter SDK、`collection` 和 `crypto`。独立解析分别锁定后两者为 1.19.1 和 3.0.8，沈理原锁仍为 1.19.1 和 3.0.7。沈理锁文件仅增加本地 `timetable`。包内没有 `package.json`，根目录的 `pnpm list --recursive --depth -1 --json` 仍只列出原工作区项目。[共享包](../../packages/timetable/README.md)

## 资源剥离清单

共享包声明的图片、字体、着色器、模型和其他打包资源均为 **0 项、0 字节**。包内相对导入均指向包自身，源码与独立 `flutter pub deps --style=compact` 均已核对。依赖图中没有 `jpush_flutter`、`tflite_flutter`、`mobile_scanner` 或 `jiaowu_dart_poc`。沈理原有插件和资源照常由其 pubspec 装配。

以下大小为工作树源文件实测。独立壳包体在 T10 取产物测量。

| 留在沈理壳的内容 | 源文件字节数 | 用途 |
| --- | ---: | --- |
| `assets/fonts/NotoSansCJKsc-Regular.otf` | 16,437,364 | 宿主字体，课表继承当前字体 |
| `assets/images/` | 21,541,037 | 校园地图、明峰、二维码、校园人物、壁纸与平板背景，以及缩略图和两组贴纸。含目录中的占位文件 |
| `assets/data/` | 625,752 | 校历回退、体测百分位数据 |
| `assets/models/graduate_captcha_digit.tflite` | 115,816 | 沈理研究生验证码模型 |
| `assets/beta-theme/NOTICE.txt` | 93 | 沈理主题说明 |
| `shaders/liquid_glass.frag`、`liquid_glass_switch.frag` | 11,367 | 宿主玻璃效果与开关 |

另有源码目录中的 `assets/yongzhiyunkao.7z`（16,568 字节），两份 pubspec 均未声明。Android 与 iOS 应用图标留在各自原生工程，按第二阶段任务定向复用。

## 验证结果

| 范围 | 命令与实际结果 |
| --- | --- |
| 共享包 | 标准与鸿蒙 Flutter 的 `flutter analyze --no-pub` 均为 0 问题，`flutter test --no-pub` 各通过 29/29。 |
| 沈理静态检查 | 从 Git 管理的源文件和本次新增文件还原交付目录后，`flutter pub get --offline`、`flutter analyze --no-pub` 通过。原工作目录另有 4 个诊断，均来自 Git 忽略的 `client/tmp/pr85-pr87-smoke/main.dart` 引用已不存在的校园猫模块。同一文件置于抽取前基准也产生相同的 4 个诊断。 |
| 沈理定向回归 | 37 个测试文件，`flutter test --no-pub --reporter expanded` 通过 375/375。覆盖学期与旧数据恢复、存档导出、调课与隐藏恢复、账号切换、缓存、冷启动、显示设置及 Widget 桥接。 |
| 客户端全量测试 | 4,158 通过、8 跳过、31 失败。对抽取前提交复跑全部 5 个失败文件，31 个失败的文件与用例名称逐一匹配。涉及帖子回复点赞、排序、目标回复、主题应用和卡片可读性。 |
| Android 客户端 | 正常入口 `flutter build apk --debug --no-pub` 成功。另用同一客户端、合成旧快照与生产课表页面在 Android API 37 模拟器操作，记录如下。 |
| 鸿蒙客户端 | 用仓库指定的 OHOS Flutter 执行 `debug_ohos_application`，目标为 `main_ohos.dart`、`ohos-arm64`、`APP_PLATFORM=ohos`，Dart 内核和 Flutter 资源构建成功。本机配置的 DevEco SDK 目录不存在，原生 HAP 签名、安装和实机运行未验证。 |

### 操作与显示

- Android 模拟器使用只读 AVD、独立系统用户和合成身份，关闭网络。以旧课表缓存冷启动后出现「高等数学」，点开详情可见教师、地点、节次、周次和校园评价入口。返回横滑到第 2 周，经菜单打开设置，扫码同步与存档入口可见。Widget 原生共享数据写入记录为 schema v2、1 门课。
- 打开课程提醒、拒绝系统通知权限，返回设置仍显示关闭，原课表可用。再次授权通知与精确闹钟后设置显示「提前 5 分钟 · 已安排 19 个提醒」。实际到点投递及桌面放置 Widget 未在本轮计时验证。
- 抽取前后对照 15 张 Flutter 实际渲染 PNG。自定义设置、两种大字号主题和两个选色弹层共 5 张逐像素一致，其余 10 张的差异均局限于页头实时同步时刻的数字。另检查了深色大字调课确认、已删除课程和保存失败状态。
- 调课弹层实色断言的回归归属见下节。原版开启截图时另有一次嵌套 `runAsync` 失败，已分开截图和真实写入步骤。最终开启截图运行周视图与冷启动两文件通过 30/30。
- 施工中修复了主题颜色回调在菜单点击时监听 Provider、旧菜单类型接入及其冷启动测试的问题。另修复了未指定周次的课程在学期结束后补排提醒会产生负长度的问题，包内用例覆盖自定义作息和学期末边界。Git 忽略的本地课表缓存探针仅将默认学期调用切换到沈理的 `CourseTermCatalog`。

本机证据保存在 Git 已忽略的 `_codex_evidence/independent-timetable-phase-1/`，包含前后 PNG、模拟器截图、像素差异范围和运行汇总。模拟器资料均为夹具。iOS 设备上的系统通知、WidgetKit 与签名安装未在这台 Windows 主机执行。

## 恢复与阶段核对

回退这批代码和 path 依赖即可使用原沈理实现。同一存储命名空间、快照 schema 和本地调课字段继续可读，无需清库。此次没有发布、推送或生产写入。下一阶段从 T05 开始，适配目标为大部分学校，正方、强智、树维、URP 和青果按变体先验，其余按矩阵补证。


## 独立回归修复与切分责任

`git show 20ba70a1c` 的作者和提交者均为 **kangwu zhou**，时间为 **2026-12-02 15:43:20 +08:00**。该提交为调课等文字弹层增加 `followCardOpacity: false`，令底面使用 100% 实色，原测试仍要求 75%。本次由 sheets 在 2026-12-03 将 `course_adjustment_cross_week_test.dart` 的 `closeTo(0.75, 0.005)` 修为精确等于 `1`；详情测试也按实色契约验收。调课、取消、恢复和保存断言继续执行。这是 20ba70a1c 引入的测试回归，独立于抽包变更计列。

| 实施方 | 写入范围 |
| --- | --- |
| core | 共享 `lib/src/core/`，含 `course.dart`、`meeting.dart`、`resolved_meeting.dart`、`schedule_override.dart`、`schedule_resolver.dart`、`meeting_reconciler.dart` 和 `schedule_conflict_service.dart`。客户端接回点包括原模型和服务的兼容导出、`course_schedule_provider.dart`，以及相应的核心行为测试。 |
| settings | 共享的 `settings/course_schedule_settings_screen.dart`、`schedule_color_option.dart`、`timetable_theme.dart`。宿主接入文件为 `client/lib/screens/course_schedule_settings_screen.dart` 和 `client_timetable_theme.dart`，另负责对应设置测试。 |
| sheets | 共享 `src/presentation/sheets/` 中的课程详情、取消、调整、换教室、确认、选节次、选周次、预览、学期及开学日期组件。客户端接回点在 `screens/schedule/` 和 `widgets/course/` 的同名弹层。对应测试包括 `screens/course_adjustment_cross_week_test.dart` 和 `screens/course_detail_surface_test.dart`。 |
| 主线程 | 独自按组件边界切分 `client/lib/screens/course_schedule_screen.dart`、周视图、表头、编辑器、动作菜单和宿主装配；合并验证与基线比较 |

三个子代理均未写入主页面源文件，没有与主线程同时按行号切分同一文件。

## 固定输入的渲染对照

保留首轮 15 对原图，另用同一份合成课表和同一截图夹具，将内存商店的同步时间固定为 `2026-12-03T01:15:00Z`。夹具分别运行于基准提交的客户端及迁移后的客户端，截图用例前后各通过 28/28。按全部 RGBA 通道逐像素比较，15 对图片每对差异均为 **0 像素**，未遮盖同步时刻。包括普通周视图、深浅色大字、设置、选色、采集和恢复界面。[逐图清单](../../_codex_evidence/independent-timetable-phase-1/fixed-pixel-comparison.txt) · [基准图](../../_codex_evidence/independent-timetable-phase-1/fixed-before) · [迁移后图](../../_codex_evidence/independent-timetable-phase-1/fixed-after)

## 鸿蒙命令与阶段附件

使用完整交付源码独立目录，包含原生工程、全部测试及本次新增文件。仓库指定的 Flutter 位于 `D:\kaifa\Flutter-OHOS\flutter`。执行 `./tool/use_ohos_deps.ps1` 后，`flutter pub get --offline` 已生成鸿蒙依赖配置，在原生插件配置步骤报 `No Hmos SDK found`。使用该配置执行以下命令。

| 鸿蒙 Flutter 操作 | 实际结果 |
| --- | --- |
| `flutter analyze --no-pub`（client 全交付目录） | 退出 0，No issues found，49.0 秒。[日志](../../_codex_evidence/independent-timetable-phase-1/ohos-full-client-analyze.log) |
| `flutter test --no-pub --reporter expanded @cases`（client，cases 为附件的 37 个文件） | 375/375 通过。[全部用例](../../_codex_evidence/independent-timetable-phase-1/ohos-full-client-targeted.log) |
| `flutter assemble --output=build/ohos_flutter_bundle -dTargetPlatform=ohos-arm64 -dBuildMode=debug -dTargetFile=lib/main_ohos.dart -dDartDefines=QVBQX1BMQVRGT1JNPW9ob3M= debug_ohos_application` | 编译鸿蒙 Dart 入口与 Flutter 资源，定义为 `APP_PLATFORM=ohos`。[日志](../../_codex_evidence/independent-timetable-phase-1/ohos-assemble.log) |
| `./tool/build_harmony.ps1 -Mode debug -TargetPlatform ohos-arm64 -SkipTests` | 原生构建停在 DevEco SDK 缺失，本机无 ohpm、hvigor CLI。历史 HAP 未计入本次交付。[原生构建日志](../../_codex_evidence/independent-timetable-phase-1/ohos-native-build.log) |

本次按[鸿蒙基线](../harmony/00-baseline.md)中改动的分析与目标测试完成最低验证。原生 HAP 构建与签名安装仍待有 DevEco API 24 的环境执行。

标准 Flutter 的客户端 375 项与共享包 29 项、鸿蒙 Flutter 的共享包 29 项均保留逐项结果。[37 个测试文件](../../_codex_evidence/independent-timetable-phase-1/client-targets.txt) · [标准 client](../../_codex_evidence/independent-timetable-phase-1/client-targeted-full.log) · [标准共享包](../../_codex_evidence/independent-timetable-phase-1/package-tests-full.log) · [鸿蒙共享包](../../_codex_evidence/independent-timetable-phase-1/ohos-package-tests-full.log) · [全量回归及基准失败明细](../../_codex_evidence/independent-timetable-phase-1/verification.txt)

阶段快照 `git diff --stat` 为 **49 files changed, 709 insertions(+), 9627 deletions(-)**。Git 在该命令中仅统计受跟踪文件，新包和其他新增文件另附逐项清单。[完整 diff --stat](../../_codex_evidence/independent-timetable-phase-1/git-diff-stat.txt) · [未跟踪文件](../../_codex_evidence/independent-timetable-phase-1/git-untracked-files.txt)
