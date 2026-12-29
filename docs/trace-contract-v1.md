# SYLUlive 互动推演契约 v1

## 维护与来源

客户端 AI 模块维护者负责本仓版本、测试和回退。两端共同改动先约定输入和可观察结果，再由各自维护者审核采用。试点以 SYLUlive `f653fcd5` 和咕嘎 `f77d462e` 的 `trace_lesson.dart` 为基线。两端版权均为 SYLUlive，沿用[仓库许可](../LICENSE) `LicenseRef-MITNC-1.0`。

[推演入口](../client/lib/features/agent/trace_lesson.dart)与[内核](../client/lib/features/agent/trace_core_v1.dart)组成一个只依赖 `dart:convert` 的 Dart 库。通过 `part` 保留原有类型和导入路径。入口保留本端提示词和渲染能力，内核只解析有限状态、生成只读题面并管理每个播放器自己的进度。宿主负责[绘图](../client/lib/features/agent/trace_diagram.dart)、交互、授权、历史和版本发布。内核没有 Flutter、图解表达式、工具、存储或传输依赖。

## 输入与回放

- 旧记录可不带 `version`，显式版本仅接受整数 `1`。单组可省略 `cases`，解析后与一组列表相同。禁止混用两种格式、引入未知字段或覆盖冲突列数。
- 输入最多 32768 个 UTF-16 代码单元，1 至 8 组，每组 1 至 40 步，合计最多 80 步。数组最多 24 格。表格最多 8 列、64 格，按行铺满。图最多 10 个点、24 条边。
- 双端现有绘图组件支持自环。缺少该能力的宿主应在 `TraceLesson.parse` 传入 `supportsSelfLoops: false`。不支持的版本、自环或无效数据返回 `null`，调用方保留相邻正文并显示原降级提示。禁止展示原始答案和损坏的推演内容。
- 单个正确下标和多个正确下标都可用。预测只设置待选值。揭晓后才显示本步解释和高亮。回退重现上一已揭晓步的判定，重新开始、换组或换题清除旧预测。重复边、反向边及自环按输入下标选中。

## 版本锁与独立回退

本仓保存 `1.0.0` 源码和[合成样例](../client/test/features/agent/trace_samples_v1.dart)，不从另一仓库加载文件，也不发布公共包。[本地契约测试](../client/test/features/agent/trace_lesson_test.dart)按 UTF-8 读取、将 CRLF 统一为 LF 后检查 SHA-256。

| 文件 | SHA-256 |
| --- | --- |
| `trace_core_v1.dart` | `feb9cd86deea974592e7f23f6552062417a1726a72f3d8fc022041f3cc34883b` |
| `trace_samples_v1.dart` | `779071f599445c806f675623f85d5738897e1b3e120da7a01769c8c0a935edae` |

变更先在旧实现对照样例，核对接受、拒绝原因及操作序列，再更新本端快照。已发布的版本号和摘要不重用。升级时连同源码、样例、测试锁和说明一起评审。只需回退本端时一并恢复本端上个已验证版本的入口、内核、配套测试及绘图能力。首次试点之前的入口为单文件，可直接恢复本端基线。旧端遇到无法展示的记录保留正文，无须迁移历史或同时回退另一端。

在 `client/` 执行以下定向检查。

```shell
flutter test --no-pub test/features/agent/trace_lesson_test.dart test/features/agent/figure_test.dart
```

## 图解边界

宿主在工具登记前从已授权范围选列。旧图可能带有完整的本地数据声明，禁止将原件交给推演内核。图表节点只接收已归一化的 `FigureChartData`。 校验列失败只指出问题字段，不枚举整张表的列名。普通文字中除数为零会得到定位到表达式的图解错误。 图表拒绝非有限值，求值步数上限为 100000。两个图解运行时分别维护。

样例中的 `HIDDEN_COLUMN` 只标记合成数据。测试核对选区、绑定、旧图恢复、错误提示、读屏和图表 PNG。像素检查比较加入隐藏列前后同一次测试里生成的图。宿主的追问、授权及再次发包仍由各自会话测试覆盖。
