<div align="center">
  <img src="./sylulive_site_v5/assets/sylulive-app-icon.png" width="104" alt="沈理校园 App 图标">

# 沈理校园 · SYLUlive

### 沈理学生自己的校园 App

课表、成绩、考试、学业、食堂、社区、竞赛和通知，都放在一个 App 里。

**目前已有近 500 名用户加入。**

<p>
  <a href="https://sylulive.online/"><b>官方网站</b></a>
  ·
  <a href="https://sylulive.online/download.html"><b>下载 Android</b></a>
  ·
  <a href="https://github.com/zhouwu97/SYLUlive/releases">版本发布</a>
  ·
  <a href="./docs/README.md">文档中心</a>
  ·
  <a href="./DEVELOPMENT_STANDARD.md">开发与交付规范</a>
  ·
  <a href="./DEPLOY.md">部署文档</a>
</p>

<p>
  <img src="https://img.shields.io/badge/用户-近%20500%20人-111827" alt="近 500 名用户">
  <img src="https://img.shields.io/badge/Android-正式版本-3DDC84?logo=android&logoColor=white" alt="Android 正式版本">
  <img src="https://img.shields.io/badge/Go-1.26.12+-00ADD8?logo=go&logoColor=white" alt="Go 1.26.12+">
  <img src="https://img.shields.io/badge/Flutter-3.41.8-02569B?logo=flutter&logoColor=white" alt="Flutter 3.41.8">
  <img src="https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?logo=githubactions&logoColor=white" alt="GitHub Actions CI">
  <img src="https://img.shields.io/badge/License-MITNC--1.0-red" alt="MITNC-1.0 License">
</p>
</div>

> [!NOTE]
> 沈理校园由学生开发和维护，是非官方校园应用，不代表沈阳理工大学官方立场。教务通知、考试安排、培养方案等重要信息请以学校官方渠道为准。

## 关于这个项目

沈理校园（SYLUlive）是一款由沈阳理工大学学生自主开发和维护的非官方校园 App，面向沈阳理工大学（Shenyang Ligong University）学生，提供课程表、成绩查询、GPA、考试安排、培养方案与学分、食堂评价、校园社区和竞赛组队。

从每天都会打开的课表，到成绩、考试和学业进度，再到食堂评价、校园社区、竞赛、组队和校园服务，我们希望把学生真正高频使用的功能放进一个 App。

不是把学校网站重新装进手机，而是重新整理校园信息和学生真正需要的使用方式。

## 界面预览

<table>
  <tr>
    <td align="center"><b>校园首页</b></td>
    <td align="center"><b>课程表</b></td>
    <td align="center"><b>成绩</b></td>
  </tr>
  <tr>
    <td><img src="./sylulive_site_v5/assets/campus.webp" alt="沈理校园首页"></td>
    <td><img src="./sylulive_site_v5/assets/schedule.webp" alt="沈理校园课程表"></td>
    <td><img src="./sylulive_site_v5/assets/grades.webp" alt="沈理校园成绩"></td>
  </tr>
  <tr>
    <td align="center"><b>学业总览</b></td>
    <td align="center"><b>校园食堂</b></td>
    <td align="center"><b>校园社区</b></td>
  </tr>
  <tr>
    <td><img src="./sylulive_site_v5/assets/credits.webp" alt="沈理校园学业总览"></td>
    <td><img src="./sylulive_site_v5/assets/canteen.webp" alt="沈理校园食堂"></td>
    <td><img src="./sylulive_site_v5/assets/community.webp" alt="沈理校园社区"></td>
  </tr>
</table>

## 现在可以用它做什么

| 模块 | 能力 |
| --- | --- |
| **课表** | 多学期、周次、课程详情、本地调课、课表存档、桌面小组件 |
| **成绩与学业** | 成绩、GPA、考试、学分要求、培养方案、二课、体测 |
| **食堂** | 店铺与菜品评价、用户实拍、评价历史、综合排行 |
| **校园社区** | 帖子、评论、关注、匿名、投票、二手、失物招领、曝光 |
| **竞赛与组队** | 赛事中心、赛事信息、个人竞赛中心、获奖记录、组队招募 |
| **校园工具** | 校历、校园地图、试卷库、签到、通知和其他公开校园信息 |
| **反馈与治理** | Bug / 建议工单、处理进度、管理员沟通、举报与申诉 |

不同端和教务类型的开放范围不同：App 私信目前暂停开放，Web 按服务端状态显示；研究生教务当前支持登录与课表，成绩、考试和 GPA 尚未接入。考试日程支持手动维护与 JSON 导入导出，当前不提供学校自动拉取入口。具体状态以功能页面和相应模块 README 为准。

## 下载与使用

目前主要面向 Android 用户提供正式版本。

- [官网下载](https://sylulive.online/download.html)
- [GitHub Releases](https://github.com/zhouwu97/SYLUlive/releases)
- App 内版本更新

安装和更新遇到问题，可以直接在 App 内提交反馈工单。

## 教务数据与隐私

新版客户端的个人教务访问正在转向设备侧完成，课表、成绩等个人数据优先在本地获取和保存。仓库仍保留迁移期兼容能力；具体数据处理范围以当前版本的隐私说明和生产配置为准。

```text
账号 / 社区 / 通知 / 竞赛 / 公共服务
                    │
                    ▼
              SYLUlive Server

个人教务访问 ──► 客户端本地安全存储与缓存 ──► 学校系统
```

学校密码、Cookie 和个人教务会话不应进入日志、AI、MCP、队列或备份。迁移期兼容服务是否启用由 `SCHOOL_AUTHORITY_RETIRED`、`SCHOOL_ACADEMIC_ROUTES_RETIRED` 等生产开关控制，不能仅依据 README 判断。

- [隐私数据台账](./docs/privacy-data-inventory.md)
- [本地存储清单](./docs/local-storage-inventory.md)
- [隐私发布检查](./docs/privacy-release-checklist.md)
- [留存与备份清单](./docs/retention-and-backup-inventory.md)
- [第三方服务清单](./docs/third-party-service-inventory.md)

## 技术实现

| 部分 | 技术 |
| --- | --- |
| 客户端 | Flutter / Dart / Kotlin |
| 服务端 | Go / Gin / GORM |
| 数据 | PostgreSQL 15 / pgvector |
| 校园 AI | Python / LangChain / RAG |
| 网关 | Nginx |
| 部署 | systemd / Docker Compose / Shell |

```text
                         ┌─ PostgreSQL / pgvector
Flutter ── HTTPS ────────┤
                         └─ Go Server ── Python RAG ── 公共知识库

Flutter ── 本地教务客户端 ── 学校个人系统
```

## 仓库结构

```text
client/               Flutter 客户端
server/               Go 服务端
python-rag-service/   校园公共知识 RAG
python-edu-service/   迁移期教务兼容服务
knowledge-base/       校园政策知识库
web/                  Web 应用
browser-extension/    浏览器教务助手
packages/             Web 与扩展共享契约
_mcp/                 MCP 能力适配服务
experiments/jiaowu_dart_poc/  正式客户端依赖的教务协议库
deploy/、nginx/        部署脚本与网关配置
docs/                 项目文档
sylulive_site_v5/     官方网站
```

功能回归测试、测试夹具、CI 和构建脚本属于可维护的软件项目，应与源码一起保留。一次性 AI 任务计划、源码替换脚本、独立诊断应用、截图和本地发布产物不纳入源码；历史材料可从 Git 历史查阅。`experiments/jiaowu_dart_poc/` 虽沿用实验目录名，已是客户端的正式依赖，不能作为临时文件删除。

## 本地运行

### Flutter 客户端

```bash
cd client
flutter pub get
flutter run
```

### Go 服务端

```bash
cd server
go run ./cmd
```

默认监听 `http://localhost:8080`。数据库、认证、邮件和安全中心配置请参考 [服务端说明](./server/README.md) 与 [环境变量示例](./.env.example)。

### RAG 服务

```bash
cd python-rag-service
uvicorn app.main:app --host 127.0.0.1 --port 8001
```

生产部署请阅读 [部署总入口](./DEPLOY.md)。

## 文档入口

- [文档中心](./docs/README.md)
- [部署与运维](./DEPLOY.md)
- [服务端说明](./server/README.md)
- [后端 API](./server/API.md)
- [校园政策知识库](./knowledge-base/README.md)
- [功能契约与决策记录](./docs/design/README.md)
- [独立 SYLUlive MCP](https://github.com/zhouwu97/SYLUlive_MCP)

## 贡献与许可证

开发环境、测试命令和提交规范见 [贡献指南](./CONTRIBUTING.md)。项目源代码采用 [MITNC-1.0（MIT + NO CLAUDE）](./LICENSE)，此前已发布的版本仍按 MIT 许可。App 图标使用的「明风」形象经原作者授权仅供本项目非商业使用，不随 MITNC-1.0 许可转授，Fork 或二次分发请替换图标，详见 [图标授权说明](./ICON_LICENSE.md)。

## 相关项目

- [咕嘎课程表 Guga Class](https://github.com/zhouwu97/guga-class)：作者的另一个项目，面向全国高校的本机课程表与 AI 学习助手。[官网](https://zhouwu97.github.io/guga-class/)

## 致谢

- [syluinfo - atopos31](https://github.com/atopos31/syluinfo)：教务系统接入参考。

<p align="center"><i>Make campus life better.</i></p>
