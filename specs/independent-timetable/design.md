# 技术与交互设计

更新于 2026-12-03。设计已确认，实施进度见[实施清单](tasks.md)。[需求与验收](requirements.md)

## 1. 工程与依赖方向

使用一个本地 Flutter 共享 package，两个独立 Flutter 壳工程。共享包内部保留核心与界面分层，不额外建立多层插件平台。

```text
client/                                  # 沈理校园：原工程、依赖、资源与数据
  pubspec.yaml
  pubspec.lock
apps/guga_schedule/                      # 咕嘎课程表：新移动端壳
  pubspec.yaml
  pubspec.lock
  lib/
    main.dart
    app.dart                             # 免注册启动与最小装配
    features/workspaces/                 # 本机课表与存储
    features/school_import/              # 学校目录、脚本、WebView 和预览流程
    platform/                            # 本地提醒与小组件桥接
  android/
  ios/                                   # 含独立 WidgetKit target
packages/timetable/                      # 两壳通过 path dependency 共用
  pubspec.yaml
  lib/
    timetable.dart
    src/core/                            # Course、Meeting、学期、Resolver、冲突、调课
    src/application/                     # 标准视图状态、导入草稿、必要宿主合同
    src/presentation/                    # 现有课表界面、设置、详情与编辑
  assets/                                # 课表必需展示资源的最小清单
  test/
```

路径关系为 `client -> ../packages/timetable`、`apps/guga_schedule -> ../../packages/timetable`。共享包不反向引用任一壳，两个壳不互相依赖；新壳不读取 `client/pubspec.yaml` 的依赖或资源清单。

沈理校园保留现有入口与完整功能；咕嘎使用自己工程内的 `lib/main.dart`。各壳拥有独立锁文件、原生配置、应用标识与发布产物，咕嘎不在 `client/` 中增加第二启动文件。

## 2. 提取边界与旧壳接入

| 内容 | 目标位置与处理 |
| --- | --- |
| 课程、排课、周次、调课、冲突、来源对账 | 从现有 [models/schedule](../../client/lib/models/schedule) 与 [services/schedule](../../client/lib/services/schedule)迁入共享包，保持一份算法与行为测试 |
| 周课表、今日概览、详情、编辑与预览 | 从现有 [course_schedule_screen.dart](../../client/lib/screens/course_schedule_screen.dart)按组件边界提取，保留布局和交互 |
| 课表设置 | 提取现有 [course_schedule_settings_screen.dart](../../client/lib/screens/course_schedule_settings_screen.dart)，沿用 Snapshot / Callbacks 设计 |
| 沈理账号、EduProvider、教务 HTTP、课程评价、AI 与扫码同步 | 留在 `client/`，由沈理壳提供数据和可选动作 |
| 沈理加密快照与会话清理 | 保留原 [ScheduleCacheStore](../../client/lib/features/campus_data/storage/schedule_cache_store.dart)和身份规则，通过宿主合同连接共享界面 |
| 咕嘎本机工作区、学校采集与凭据 | 留在新壳，使用本地 ID 和独立存储，不扩展沈理教务身份枚举 |
| 系统本地通知、Android Widget、iOS WidgetKit | 原生代码由各壳管理；课表投影和时间计算共用 |

迁移时用短期导出文件兼容旧 Dart 引用路径，逐步将调用方接到 package；不同时重写沈理存储格式。`CourseBlock` 保持显示模型角色，Course / Meeting 与 Resolver 是课程和排课规则来源，避免形成第二套可写事实。

共享界面接收课表视图状态、外观值和实际可用动作。存储、来源和原生能力确有两种宿主实现时才定义接口；其余使用具体类型或回调。共享代码不自行访问 App 账号或后台。

## 3. 最小依赖与资源

共享包只声明展示与课表逻辑真实需要的依赖，核心层保持纯 Dart 逻辑。学校 WebView、通知、文件、存储等原生插件由壳声明和装配，不为方便提取整套 `ThemeProvider`、账号模块或平台注册代码。

| 归属 | 依赖与资源策略 |
| --- | --- |
| 共享包 | Flutter、必要的课表状态 / 日期 / UI 工具，以及明确引用的课表展示资源；每项有实际调用 |
| 咕嘎壳 | 按需复用现有依赖版本中的 WebView、存储、安全存储、文件、分享和本地通知能力；先验证一个 WebView 实现可覆盖目标脚本，再决定是否需要其他实现 |
| 沈理壳 | 继续保留其现有推送、模型、扫码、校园资源和专属依赖；这些依赖不经过共享包传播 |

`jpush_flutter`、`tflite_flutter`、`mobile_scanner` 在共享包和咕嘎壳的直接 / 传递依赖中均排除。未接入扫码同步或验证码模型时，不以“将来需要”为由加入相关插件。

现有设置依赖 [ThemeProvider](../../client/lib/providers/theme_provider.dart)、卡片、背景和主题 Token；提取时仅把课表所需的中性组件与外观值迁入 package，沈理主题值由旧壳映射。字体、着色器和默认背景按真实渲染需要逐文件列入共享资源，路径改为 package 资源路径；不引用 `client/assets/` 整目录。

用户指出的约 37MB 沈理专属资源作为拆分问题记录，不能直接视为新包的预期减少量。实施时记录实际资源清单、各类体积和产物组成；不设未经构建验证的包体数字。

## 4. 界面、设置和图标

咕嘎打开即现有课表主界面。继续通过现有菜单打开设置、存档、分享、删除恢复与导入，不新建多页导航。

保留开学日期、学期、刷新、课前提醒及提前时间、小组件、字号、文字色、课程色、格高、透明度、背景和重置。新增“学校与教务”入口，完成学校搜索、教务选择、网页登录、拉取 / 更新和断开连接。

依赖沈理后台的动作由可选回调控制：沈理壳提供，咕嘎壳不提供且界面隐藏。具体包括扫码同步到沈理网页、课程评价、校园跳转与现有远程 AI。咕嘎加号显示本地添加 / 导入，不留下需要沈理登录才能继续的死入口。

图标从现有 Android [资源目录](../../client/android/app/src/main/res)和 iOS [AppIcon](../../client/ios/Runner/Assets.xcassets/AppIcon.appiconset)定向同步到新壳，保持原文件内容和所需引用资源，不生成变体、不调色、不重新绘制。Android 自适应图标的前景 / 背景 / XML 引用一并核对。用文件内容比较确认一致，不新增图标哈希清单。

## 5. 本机课表与导入数据

| 实体 | 必需职责 |
| --- | --- |
| Workspace | 稳定本地 ID、名称、可空学校、当前学期与作息；不依赖 App 账号 |
| SchoolEntry / AdapterSpec | 学校、校区、本研入口、登录地址、适配器版本、来源许可与允许域 |
| SchoolConnection | 本地连接 ID 与该学校会话归属；凭据与普通课表数据分开保存 |
| Term / PeriodScheme | 本地学期 ID、学校原始学期 ID、开学日期、周数、节次与钟点 |
| Course / Meeting / Override | 共用现有课程、排课与本地调整语义 |
| ImportDraft | 本次目标、课程、作息、学期、解析问题及用户确认前的临时状态 |
| WorkspaceSnapshot | 同一次写入保存来源课程、手动课程、调整、作息、设置和活动存档 |

操作绑定 `workspaceId + connectionId + termId + generation`，提交前复核当前归属。手动表不要求学校；学校学期 ID 原样保存，沈理 `3/12` 转换留在沈理壳。教学日期与学校作息不随设备旅行时区改变。

原始来源、手动课程、本地调整分开维护，共用 Resolver 生成页面、提醒和小组件数据。刷新只更新对应来源，保留手动课程及仍有效的调整；无法匹配的调整要求核对。

新壳用自己的存储命名空间和安全存储。断开连接清会话，保留本地课表；删除工作区同时清该表提醒与 Widget 快照。读取失败保留原数据，写入失败保留旧表和导入草稿，不增加额外同步队列。

## 6. 多校教务采集

学校资源优先来自[拾光适配仓库 MIT](https://github.com/ShiGuangSchedule/shiguang_warehouse)和[南哪课表 Apache-2.0](https://github.com/WheretoSleepinNJU/NJU-Class-Shedule-Flutter)。实施时固定版本，登记全部拟采用合法资源的学校、入口、文件来源和声明；许可缺失或不兼容的内容形成具体缺口。

学校目录与执行实现分开；同校的本科、研究生、校区、CAS 或页面差异保留。覆盖范围以固定资源清单为准，逐项接入，不把学校名称数量当作可用证明。

两端均在内置 WebView 完成学校登录。核对全部目标脚本使用的桥接 API、iframe、编码和库依赖；兼容拾光提示 / 输入 / 选择 / 课程 / 作息 / 学期回调及南哪采集结果。仅实现示例学校不能代表整套脚本已兼容。

执行链为：**学校选择 → 学校网页登录 → 采集与解析 → 导入草稿 → 预览 → 用户确认 → 一次快照提交**。脚本的保存类回调只写草稿，多批结果统一预览，最终“已保存”由宿主提交结果产生。

预览核对课程与排课数量、目标学期、开学日期、作息和问题。合法空表需确认替换；未登录、请求失败、页面变化和部分解析分别提示。取消、离页或目标变化使旧操作失效；保存失败回到保留草稿的预览。

脚本随应用版本内置发布，保留来源和许可，不增加任意远程 JS 热执行。桥接只提供本次导入所需操作，不暴露 App Token、文件系统或通用 Cookie 导出；网络范围限定在学校和实际 CAS 域。验证码和额外认证在学校页面由本人完成。

## 7. Android 与 iOS 原生能力

| 能力 | Android | iOS |
| --- | --- | --- |
| 登录采集 | 内置 WebView，独立会话上下文 | WKWebView，独立会话上下文 |
| 凭据保护 | 新壳自己的 Keystore / 安全存储 | 新壳自己的 Keychain 归属 |
| 提醒 | 系统本地通知；按功能申请通知和精确提醒权限 | 本地通知与系统授权；遵守调度限制 |
| 课表展示 | 原生小组件与点击回到课表 | 独立 WidgetKit target、App Group、时间线与深链接 |

共享包生成规范化 Widget / 提醒投影，两个壳分别持有原生接收器、渠道、扩展、App Group 和清理逻辑，不共享另一 App 的沙盒。iOS 后台刷新不视为可固定周期执行的学校脚本，手动更新始终可用。

两端验证通知拒绝、系统回收、冷启动、学校会话过期、页面取消、小组件数据恢复和空课表显示；Dart 层成功不代替原生真机验收。

## 8. 身份与兼容

咕嘎本机课表与学校会话不进入沈理 `academic_account_configs`、`academic_identity_bindings`，也不接入沈理后台身份补登记链路。共享包不携带学校密码、Cookie、原始网页或沈理 Token。

沈理校园继续使用原身份、账号隔离快照、学校协议与安全恢复。迁出共享实现时保持旧存储地址和格式，旧路径可暂用导出兼容；不批量迁移个人数据。源码依据：[课表装配](../../client/lib/app_bootstrap.dart)、[Provider](../../client/lib/providers/course_schedule_provider.dart)、[身份类型](../../client/lib/features/academic/domain/academic_provider.dart)。

现有评价、QQ、主题业务 ADR 保持有效。共享显示样式与资源不引入主题商城或其他后台功能。两产品之间的课表转移仅走用户主动导出的文件与导入确认。

云功能不是本轮实施项。未来明确具体服务后在新壳设计对应登录与授权，本地课表不随云登录失败而停用。

## 9. 验证、包体与交付

- **共享行为**：将原有周次、Resolver、冲突、调课测试随逻辑迁入 package，复用测试文件，内存生成夹具；不在两壳重复同一算法测试。
- **两壳装配**：沈理验证原数据、会话与校园入口；咕嘎验证免注册启动、学校导入、本机存储和隐藏后台入口。
- **真实界面**：两端查看现有课表与设置的真实渲染，覆盖加载、空、错误、重试、权限、取消、异步竞态、深色、大字号和键盘。
- **学校证据**：按学校变体、适配器版本、Android / iOS 分别记录实现、合同验证与本人实测；账号由本人在设备使用，不放入夹具或 CI。
- **包体证据**：检查新壳依赖图、插件生成注册、Android APK / AAB 原生库与资源，以及 iOS Pods、Frameworks、App 资源；确认三个禁止插件与沈理专属资源均未进入产物。
- **图标与共存**：原文件内容比较、两产品实际安装、独立应用名、升级、小组件和数据归属验证。

原有 [Resolver 测试](../../client/test/schedule_resolver_and_override_test.dart)、[课表装配测试](../../client/test/academic_schedule_app_wiring_test.dart)和[生命周期测试](../../client/test/features/academic/academic_schedule_lifecycle_test.dart)作为迁移基线。共享包修改触发两壳定向回归，不扩大为全校园重构。

跨模块抽离和新产品按 R3 分阶段验收，学校会话相关单项至少按 R2 验证。两壳分别构建、签名和发布。实际运行记录见[实施清单](tasks.md)。[开发规范](../../DEVELOPMENT_STANDARD.md)

## 待确认

发布主体、应用标识、签名和学校验收参与者见 [README](README.md#待确认)。名称、原图标、独立壳与 Android / iOS 范围已确定。
