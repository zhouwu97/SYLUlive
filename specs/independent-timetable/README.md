# 沈理校园与咕嘎课程表：移动端方案

> 2026-12-04 起咕嘎课程表迁出到独立仓库 [zhouwu97/guga-class](https://github.com/zhouwu97/guga-class)，`apps/guga_schedule/` 已从本仓库删除，学校矩阵与适配脚本审计改在新仓库 `docs/` 维护。本目录保留拆分时的方案与实施记录；`packages/timetable/` 仍由沈理校园使用，新仓库保留一份同源副本。

更新：2026-12-03。代码基准：`web-next` / `20ba70a1c9a7182b00be63330a15af17e0658fca`。

两壳已接入共享课表，咕嘎 Android 已产出可安装的本地验证包。适配目标为大部分学校，324 个入口的脚本已内置，12 个变体已走通 Android 合成采集，312 个仅通过启动冒烟。全部入口均待本人账号实测。逐入口记录见新仓库的[学校矩阵](https://github.com/zhouwu97/guga-class/blob/main/docs/school-matrix.md)。iOS 已完成原生接入，未在 macOS 上编译验证。[实施清单](tasks.md) · [交付记录](../../docs/archive/2026-12-03-independent-timetable-android.md)

## 已确定范围

- **沈理校园**：保留 `client/` 独立 Flutter 工程、现有完整功能、账号、教务身份规则和数据。
- **咕嘎课程表**：新增 `apps/guga_schedule/` 独立 Flutter 壳工程，使用自己的 `pubspec.yaml`、锁文件、Android / iOS 工程和应用标识。
- **共享实现**：将现有课表核心、界面和设置抽到仓库内 `packages/timetable/`，两个壳通过本地 path dependency 引用同一份代码。
- **功能**：免注册本地可用，打开直接进入现有课表界面，保留课表相关设置；隐藏依赖沈理后台的入口，新增学校选择和多校教务拉取。
- **平台**：咕嘎课程表只做 Android 和 iOS，使用内置学校 WebView、本地提醒、Android 原生小组件与 iOS WidgetKit。
- **图标**：直接复用沈理校园现有图标文件，保持原样，不微调或重新设计；名称固定为“咕嘎课程表”。
- **学校**：优先接入拾光 MIT、南哪 Apache-2.0 等许可允许的适配资源。采集结果先预览确认再写入，不写沈理教务身份表。

独立依赖与资源清单是工程边界：咕嘎壳和共享包均不引入 `jpush_flutter`、`tflite_flutter`、`mobile_scanner`，也不整体继承用户指出的约 37MB 沈理专属资源。最终包体组成在实施后的构建产物中核验。

## 工程结构

```text
client/                    # 沈理校园壳，独立 pubspec.yaml
apps/guga_schedule/        # 咕嘎课程表壳，独立 pubspec.yaml
packages/timetable/       # 共用课表核心、界面、设置与必要展示资源
```

```mermaid
flowchart TB
  S[沈理校园 client/] --> P[本地共享 package：timetable]
  G[咕嘎课程表 apps/guga_schedule/] --> P
  S --> C[沈理账号、教务与校园服务]
  G --> L[本机课表、存储、提醒与小组件]
  G --> A[学校选择与内置 WebView 采集]
  A --> I[导入草稿与预览确认]
  I --> P
```

## 文档入口

- [需求与验收](requirements.md)：9 组需求，定义独立工程、移动端功能和隔离要求。
- [技术与交互设计](design.md)：共享包边界、最小依赖与资源、学校导入、原生能力和兼容。
- [实施清单](tasks.md)：12 项任务，按抽离、接回旧壳、新壳与移动端验收的依赖顺序推进。

本轮不安排桌面端、鸿蒙、Web/PWA 或独立浏览器采集插件，也不修改沈理校园已有其他端。具体云服务未确定前不新增云功能；本地课表始终免注册使用。

资料入口：[开发规范](../../DEVELOPMENT_STANDARD.md)、[客户端说明](../../client/README.md)、[现有依赖与资源](../../client/pubspec.yaml)。学校来源和验证口径在设计文档中列明，不依赖临时调研文件才能实施。

## 待确认

- 正式发布主体、Android applicationId、iOS bundleId 与签名：在上架前确定，不阻塞本地工程开发。
- 对应学校的真实验收参与者：由本人在设备上登录并核对，不向开发者集中提供密码。
