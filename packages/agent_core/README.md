# agent_core

初次复制自咕嘎提交 `c5293154533d9b420842e6a27f7322293294972c`，最近同步对照 `main` 的 `c3eb8fac6e3586974b7ffd2b70543238b5f61f45`。本包提供端侧工具循环、模型传输、预算和提案确认。公共入口为 `package:agent_core/agent_core.dart`。

## 复制清单与一次性改动

下表源文件位于咕嘎 `lib/features/ai/`，目标位于本包 `lib/src/`。

| 来源 | 调整 |
| --- | --- |
| `agent_runtime.dart` | 保留 LangChain 调度、工具注册、操作去重、取消与轮数限制。删除按咕嘎工具名划分权限的分支，移除 AgentRun、AG-UI 和工作区断点依赖。由宿主注册 ReadTool、WriteTool 和每轮工具数上限。 |
| `agent_budget.dart` | 保留任务时限、模型请求、工具尝试、Token 与成本预算。去掉检索、读网页和 MCP 计数。 |
| `model_adapter.dart` | 保留参数兼容观测和回退，移除端点哈希及依赖报告和生成式界面的 ModelPlan。思考参数由宿主传入，宿主按端点和模型隔离观测状态。 |
| `model_exchange.dart`、`agent.dart` 的发包和计量片段 | 将通用发包、兼容回退与结算集中在 ModelExchange.complete。按任务预算、连接、首个有效输出、流式空闲分别计时。 |
| `completion.dart`、`token_usage.dart` | 保留普通 JSON、SSE、工具增量、错误和用量解析。去掉连接测试入口，使用宿主请求头，观测开关改为 AGENT_OBSERVE_USAGE。 |
| `session.dart` | 只取 Data 类型别名。 |

咕嘎 `lib/ai_endpoint.dart` 在此改为 AiEndpoint 接口，保留必要异常和错误分类。另从咕嘎 `4f6e2c5` 的同名文件移植模型强度选项、档位回退，复用已有参数拒绝识别，按模型名与偏好选择档位。新增 `proposal.dart`，参考 guga-card 和 `plans/plan_confirmation.dart` 的预览、有效期、修订检查与单次确认流程。

2026-12-22 从咕嘎 `c92dd7a` 同步 `model_exchange.dart` 的 send（繁忙、5xx、首字节前断连和工具增量中断时最多重试两次）、`completion.dart` 的 IncompleteCompletion 与繁忙识别、`ai_endpoint.dart` 的 modelBusy。同期 `agent_runtime.dart` 的改动服务于 MCP 目录、参考合批和 AgentRun 过程记录，本包没有这些功能，未同步。技能加载由宿主注册普通 ReadTool 实现。

2026-12-26 对照咕嘎 `3a738fa1bb73d5f923352b6b97617fad008ae556` 适配 `agent_runtime.dart` 和 `agent_budget.dart`。宿主可在工具循环中等待本人确认，返回操作回执后继续同一任务。连续两轮工具无有效结果或到达最后一次请求时收起工具，让模型依据已有信息作答。会话筛选、文档检索、复习计划和界面由沈理校园实现。

2026-12-27 对照咕嘎 `c3eb8fac` 同步下列行为。

- `model_exchange.dart`、`completion.dart`、`ai_endpoint.dart` 和 `agent.dart` 的聊天逻辑合入 `ModelExchange.chat`。保留 Chat Completions 协议和宿主发包前的授权复核。正文按原始字节检测停滞。断流、正文截断或成功空答共用一次纯正文补写机会，仍受本次任务剩余预算约束。宿主通过 `safeDraft` 排除自己的隐藏协议。拒答、内容过滤和残缺工具调用不能触发补写或执行。旧 `complete` 继续提供单包参数适配，截断时按原契约抛错。
- 明确的鉴权、额度和请求拒绝优先于繁忙提示。临时限流有有效 `Retry-After` 才重发，等待最多 30 秒并为下次连接保留时间。兼容重发和断连重试均占用任务模型次数，最后一包撤下工具。`model_adapter.dart` 记录兼容状态，用户设置的输出上限只允许换同义字段，不能撤掉上限重发。
- `agent_budget.dart`、`agent_runtime.dart` 对每次工具执行复核可用性和额度，向模型返回可修正的参数错误及重复查询提示。提案生成成功才登记防重，`proposal.dart` 的 `blockFurtherWrites` 由宿主按实际回执标记，拒绝或结果不明后阻止同类写入。工具轨迹与授权由宿主筛选，未引入咕嘎的图解、Live2D、联网、MCP 或后台任务。

本地工具循环在执行前检查已声明的字段、类型、枚举、范围和数组项。无效调用只向下一轮提供配对编号、占位工具与纠错信息。

沈理校园本地调整见 [运行时测试](test/ai_agent_runtime_test.dart)。只读工具默认逐次查询。宿主开启 `reuseWithinRun` 后，同一任务内按工具和规范化参数复用成功结果。写入缓存和再次读取时都检查 `canReuse`。默认有效期为 20 秒，宿主可用 `sourceAge` 提供底层数据已存续的时长，换筛选条件不会给同一份目录续期。未传该参数的宿主仍从执行完成时计时。超过 1,024 字节的结果只提示使用上文。命中仍占工具预算，展示写入提案前清空已有结果。

带 `status`、`partial` 或 `refresh_error` 的读取结果仍原样返回，每次执行都重新查询。只有状态、操作提示、来源、时间或空字段时，本轮不计进展。含业务数据时，按工具、规范化参数与数据内容判断是否出现新事实，零值和布尔值也有效。同批任一调用取得新事实即可重置连续无进展轮数。部分结果只为此判断保留任务内的整数摘要，展示写入提案前一并清除。已有完整结果的复用、确认与授权规则保持不变。

包内没有会话存储、咕嘎工作区、生成式 UI、长期记忆、联网检索、MCP、文档工具和平台界面。

## 宿主接入

- AiEndpoint 提供完整请求 URI、请求头和模型名。宿主按任务提供独立 HttpClient、AgentBudget 与 ModelAdapter。AgentRuntime 和 ModelExchange 共享同一个预算。将下发的 timeout_seconds、max_calls 分别传给 deadline、maxRequests，将 max_rounds、max_tools_per_round 传给 maxSteps、maxToolsPerRound。宿主结束任务时关闭客户端。传输依赖 dart:io。
- 在已获授权的工具中，按下发说明和本机参数 schema 调用 toolSchema 创建工具。ReadTool 返回 JSON 字符串。WriteTool 的 execute 只构造 Proposal，preview 只显示预览。宿主提供 `awaitReceipt` 时，循环暂停任务计时，等宿主回传确认、取消或失败结果，再把 `receipt` 交给模型。未提供回调的宿主沿用 `requires_confirmation`。模型不能调用确认入口。
- 宿主按提案类型调用 ProposalRegistry.register 注册当前修订号读取函数与执行回调。用户确认时传回预览的同一对象，调用 confirm。账号、会话或业务数据变更时宿主应更新修订号。过期、修订不一致、重复确认和未知类型均拒绝执行。
- 运行 `flutter pub get` 和 `flutter test`。测试从咕嘎 `test/` 的 `ai_agent_runtime_test.dart`、`ai_runtime_upgrade_test.dart`、`ai_usage_test.dart`、`ai_loopback.dart`、`ai_assistant_test.dart`、`ai_figure_delivery_test.dart`、`ai_lesson_test.dart`、`ai_model_flows.dart` 提取通用用例与回环夹具，合并为两份测试文件。新增的提案契约用例放在运行时测试中。

## 同步规则

从咕嘎同步修复时更新本文来源提交号，在提交说明中列出同步的文件。SYLUlive 专属逻辑放在 `client/lib/features/agent/`，在包外实现端点并注册工具与提案。共享运行时的行为变更须记录来源、兼容路径和测试。咕嘎继续使用自己的 `lib/features/ai/`，本仓库没有指向咕嘎工作目录的依赖。
