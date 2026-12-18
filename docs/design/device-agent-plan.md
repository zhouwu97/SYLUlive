# 端侧 Agent 方案

状态：提案，待批准。风险等级 R3（跨模块架构、生产配置、个人数据外发）。

## 1. 背景

SYLUlive 的「校园 Agent」和「个人助手」已在 `f5460eb3` 下线，客户端代码在 `2df73ce2` 删除。旧实现里个人助手已经运行在手机上（本机个人数据网关、技能、日历动作，公共数据走服务端），用户仍然认为它鸡肋，原因有三个：

1. 个人助手要求用户自己配置模型接口和 API Key，多数人停在第一步。
2. 校园 Agent 与个人助手两个入口，用户分不清用哪个。
3. 技能以查询为主，打开对应页面比提问更快。

服务端 Agent（`server/internal/ai` 的编排器，生产 `AI_AGENT_ENABLED=false`）拿不到本机教务数据，也不能操作本机日历、提醒和课表，只能回答问题。

本方案解决两件事：让 Agent 能在手机上读本机数据、办完本机操作；让用户不配置任何东西就能用。

## 2. 决策

| 编号 | 决策 |
|---|---|
| D1 | 编排循环运行在手机上。服务端只负责模型代理、额度、配置下发。 |
| D2 | 工具按数据归属划分，由模型选择，不做「本机查不到再查服务器」的固定回退。 |
| D3 | 运行时复用咕嘎的核心层，复制到本仓库 `packages/agent_core`，SYLUlive 在包外注册自己的工具。 |
| D4 | 模型请求经 Go 服务端转发到自有中转站，中转站密钥不进 App。 |
| D5 | 提示词、工具说明、开关、模型名、任务上限由服务端按客户端版本下发。 |
| D6 | 额度为每人每天固定 5 次，按北京时间零点重置，以「任务」计数。 |
| D9 | 只开放给已绑定教务的账号，服务端在配置和代理两个接口上都用现有校内准入判断 `models.HasAcademicConfig` 校验（不用 9 月已冻结的 `edu_authorized`）。 |
| D7 | 所有写操作先生成提案卡，用户确认后由现有业务代码执行。 |
| D8 | 只有一个入口，不再区分校园模式和个人模式。 |

## 3. 架构

```text
手机（SYLUlive App）
┌───────────────────────────────────────────────┐
│ 入口页 ─► agent_core 编排循环（预算、超时、适配）  │
│              │                                 │
│     ┌────────┴─────────┐                       │
│   本机工具            远端数据工具              │
│   课表/考试/成绩/      竞赛/帖子/集市/食堂/      │
│   二课/体测/日历/提醒   通知/校园日历            │
│   （读本机缓存）        （调现有 repository）     │
│              │                                 │
│   写操作 ─► 提案卡 ─► 用户确认 ─► 现有 service   │
└──────────────┬────────────────────────────────┘
               │ 用户登录态 + 任务 ID
               ▼
Go 服务端
  GET  /api/ai/agent/config        按版本下发配置
  POST /api/ai/agent/completions   鉴权 ─► 额度 ─► 透传
               │ 服务端持有中转站密钥
               ▼
自有中转站（gugaapi.online）─► 模型
```

远端数据工具调用的是 App 现有接口，用户本来就已登录。本方案不为 Agent 新增服务端数据接口。

## 4. 本地包 `packages/agent_core`

从咕嘎 `lib/features/ai/` 复制核心层到本仓库 `packages/agent_core`，客户端用 `path: ../packages/agent_core` 引用，方式与 `packages/timetable` 相同。这些文件只依赖 `ai_endpoint.dart` 和会话对象：

| 咕嘎文件 | 职责 |
|---|---|
| `agent_runtime.dart` | 工具调度循环 |
| `agent_budget.dart` | 时限、模型请求数、工具尝试数预算 |
| `model_adapter.dart` | 参数兼容观测与回退 |
| `model_exchange.dart`、`completion.dart` | 单次请求、四段超时、流解析 |
| `token_usage.dart` | 用量统计 |

复制时一次性做的改动（之后包内不再做功能改动）：

- `ai_endpoint.dart` 改为接口，SYLUlive 在包外实现为「服务端代理地址 + 登录令牌 + 任务 ID 请求头」。
- 新增工具接口：名称、说明、参数 schema、只读或写入标记、执行函数。写入工具的执行函数只返回提案，不直接落库。
- 新增提案卡契约：沿用咕嘎 `guga-card` 的「预览 → 确认 → 核对有效期与修订 → 执行」流程，卡片类型由宿主注册。

不进入共享包：Guga Lang 生成式 UI、长期记忆、联网检索、MCP、文档工具、咕嘎工作区。SYLUlive 在第二阶段视验证结果决定是否引入其中某项。

复制规则：

- `packages/agent_core/README.md` 记录来源的咕嘎提交号。以后从咕嘎同步修复时，更新这个提交号，并在提交说明里列出同步了哪些文件。
- SYLUlive 专属的逻辑放在包外的 `client/lib/features/agent/`，不直接改包内文件，免得以后无法从咕嘎同步。包内只修复缺陷，修复同时回报咕嘎。
- `packages/timetable` 两份副本已有 7 个文件分叉（包括 `schedule_resolver.dart`），这正是要避免的情况。

咕嘎仓库本身不改动，继续使用它自己的 `lib/features/ai/`。

## 5. 客户端（SYLUlive）

新模块 `client/lib/features/agent/`：入口页、会话、工具注册、提案卡渲染、配置拉取与缓存。

### 5.1 本机工具（只读）

| 工具 | 数据来源 |
|---|---|
| 课表查询、空闲时段 | `ScheduleCacheStore`、`CourseScheduleProvider` |
| 考试安排 | `ExamScheduleRepository` |
| 成绩与学分 | `AcademicCacheStore`、`EduProvider` |
| 二课 | `ErkeRepository`、`ErkeCacheStore` |
| 体测 | `PhysicalCacheStore` |
| 个人日历 | `UserCalendarService` |

确定性计算从 `2df73ce2^` 恢复后接入：`graduation_requirement_engine`、`academic_calculation_engine`、`campus_availability_engine`。绩点、学分缺口、空闲时段由这些代码计算，模型只负责解释结果。

### 5.2 远端数据工具（只读）

调用现有 repository，不新增服务端接口：`CompetitionRepository`、`PostRepository`、食堂接口、`CampusArticleService`、`CampusCalendarService`。

工具返回的帖子、评论等用户生成内容一律视为不可信数据，不能据此触发写操作。

### 5.3 写操作（提案卡）

| 提案 | 确认后执行者 |
|---|---|
| 添加日历事件、设置提醒 | `UserCalendarService`、`CourseReminderService` |
| 从图片或文字导入考试 | `ExamNoticeImportService` 现有的预览与确认流程 |
| 二手帖草稿 | `PostDraftService` 生成草稿，用户在发布页自己点发布 |

### 5.4 配置拉取

启动入口页时请求 `/api/ai/agent/config`，带上客户端版本和本版本支持的工具名列表。成功后覆盖本地缓存；失败时使用最后一份缓存；没有缓存时入口页提示暂不可用。

## 6. 服务端

### 6.1 `POST /api/ai/agent/completions`

- OpenAI 兼容 `chat/completions` 格式，流式透传中转站响应。
- 依次执行：登录鉴权 → 模型名白名单（只允许配置里的模型）→ 请求体大小上限 → 额度检查 → 单任务调用次数检查 → 转发。
- 请求头 `X-Agent-Task-Id`（UUID）标识一次任务。同一任务的多次模型调用只扣一次额度。
- 不保存请求和响应正文，每次模型调用写一条现有的 `AIUsageRecord`：`RunID` 填本次调用的 ID，`Purpose` 记为 `device_agent`，同时记录用户哈希、模型、Token 数、耗时、错误类型。任务与调用的对应关系只保存在额度表里。

### 6.2 额度

- 复用 `ai_quota_entries` 与 `Runtime.Quota`，把滚动一小时窗口改为按北京时间自然日计数。
- 新配置 `AI_AGENT_DAILY_TASK_LIMIT`，默认 5；`AI_AGENT_TASK_MAX_CALLS`，默认 12。
- 任务的第一次调用占用额度。该任务在产生任何输出前失败时释放额度，沿用现有释放逻辑。
- 免额度名单沿用 `AI_QUOTA_EXEMPT_USER_IDS`。
- 配置接口返回今日剩余次数，入口页显示「今天还能问 N 次」。

### 6.3 `GET /api/ai/agent/config`

- 配置放在 `server/config/agent/*.json`，随服务端部署生效。修改提示词或工具说明只需部署服务端，不需要发 App。
- 每份配置包含：`min_client_version`、系统提示词、工具说明（按工具名索引）、启用的工具、模型名、任务预算（时限、轮数、每轮工具数）。
- 服务端返回「客户端声明支持的工具」与「配置启用的工具」的交集。
- 总开关 `AI_AGENT_DEVICE_ENABLED`，另有灰度名单 `AI_AGENT_DEVICE_USER_IDS`，名单为空表示对所有人开放。

### 6.4 退役旧服务端 Agent

新入口发布并稳定后，下线 `/api/ai/runs`、`/api/ai/conversations`、`/api/ai/local-analysis`、`/api/device/jobs`、`/api/ai/action-drafts/*` 及其编排器代码。`/api/ai/schedule-import`、`/api/ai/exam-import`、`/api/ai/capabilities`、`/api/ai/permissions/overview` 保留。

## 7. 隐私

- 个人数据（成绩、课表、考试等）会经服务端转发到中转站和模型。首次使用 Agent 时告知并取得同意，设置里可以随时关闭；关闭后只保留远端数据工具。
- 服务端与中转站都不保存请求正文。中转站的日志策略需要核实，见「待确认」。
- 同步更新 `docs/local-storage-inventory.md` 与隐私政策。
- 本机会话记录只存在手机上，退出登录或切换账号时清除，沿用现有账号切换清理协调。

## 8. 分阶段

### 阶段 1：验证

1. 从咕嘎复制核心层到 `packages/agent_core`，连同对应的咕嘎单元测试一起复制并通过。
2. 服务端代理、额度、配置三个接口。
3. 客户端入口页，以及下面 5 个任务需要的工具和提案卡。
4. 只对灰度名单开放，每个任务用真实账号各跑 10 次。

| 验证任务 | 用到的工具 |
|---|---|
| 「群里这张考试通知导进来，提前一天提醒我」 | 考试导入提案、提醒提案 |
| 「下周没课的时候有哪些二课活动能报」 | 空闲时段、二课、校园日历 |
| 「绩点想到 3.0，剩下几门各要考多少」 | 成绩、学业计算 |
| 「拍张照帮我发个二手帖」 | 二手帖草稿提案 |
| 「这条通知跟我有没有关系」 | 校园通知、成绩/专业信息 |

通过标准：每个任务成功率不低于 8/10；与手动操作相比，完成步骤数减少一半以上；不出现未经确认的写入，也不出现虚假完成（声称完成、实际没有执行）。未达标的任务不对外开放。

### 阶段 2：开放

1. 灰度名单清空，对全部用户开放。
2. 按使用数据决定是否引入长期记忆或生成式 UI。
3. 旧服务端 Agent 退役（6.4）。

## 9. 测试

- 服务端：在现有 AI handler 测试文件里补表格用例，覆盖额度扣减、同一任务只扣一次、超过单任务调用次数、产生输出前失败释放额度、免额度名单、模型白名单、配置按版本取交集。
- `agent_core`：复制咕嘎中覆盖这几个文件的现有测试，不另写新测试。
- 客户端：工具层只测确定性计算和提案卡的确认、过期；本机工具逐个包装现有 repository，不重复测这些 repository。
- 验证任务的执行结果写进验收记录，不提交录屏或样例文件。

## 10. 风险

| 风险 | 处理 |
|---|---|
| 逻辑在手机上，改动需要发版 | 提示词、工具说明、开关、预算由服务端下发；只有新增工具需要发版 |
| Web 版拿不到本机数据 | Web 版只开放远端数据工具，或者不开放，见「待确认」 |
| 用户生成内容中的提示注入 | 写操作一律提案确认；远端内容不能触发写入 |
| 模型成本与中转站容量 | 每日固定次数加单任务调用上限，并在服务端强制 |
| 复制后与咕嘎分叉 | README 记录来源提交号；SYLUlive 专属逻辑放在包外；包内只修缺陷并回报咕嘎 |

## 11. 待确认

已定（2026-12-18）：共享方式为复制到 `packages/agent_core`；每日 5 次；只开放给已绑定教务的账号。

1. 中转站是否记录请求正文？若记录，能否对代理请求关闭？
2. Web 版开放「只有远端工具」的版本，还是暂不开放？
3. 旧服务端 Agent 路由在新入口全量开放多久后下线？
