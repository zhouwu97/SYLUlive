<div align="center">
  <img src="./sylulive_site_v5/assets/sylulive-app-icon.png" width="104" alt="沈理校园 App 图标">

# 沈理校园 · SYLUlive

沈阳理工大学学生开发的开源校园应用

查课表和学分，逛闲置集市，认认路上遇到的校园猫。

<p>
  <a href="https://sylulive.online/download.html"><b>下载 Android APK · iOS 自签 IPA</b></a>
  ·
  <a href="https://sylulive.online/web/"><b>打开 Web 版</b></a>
  ·
  <a href="https://sylulive.online/">官网</a>
  ·
  <a href="https://github.com/zhouwu97/SYLUlive/releases">版本发布</a>
  ·
  <a href="./docs/README.md">文档中心</a>
</p>

<p>
  <img src="https://img.shields.io/badge/Go-1.26.12+-00ADD8?logo=go&logoColor=white" alt="Go 1.26.12+">
  <img src="https://img.shields.io/badge/Flutter-3.41.8-02569B?logo=flutter&logoColor=white" alt="Flutter 3.41.8">
  <img src="https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?logo=githubactions&logoColor=white" alt="GitHub Actions CI">
  <img src="https://img.shields.io/badge/License-MITNC--1.0-red" alt="MITNC-1.0 License">
</p>
</div>

> [!NOTE]
> 沈理校园由学生开发和维护，是非官方校园应用，不代表沈阳理工大学官方立场。教务通知、考试安排、培养方案等重要信息请以学校官方渠道为准。

## 第一次使用

| 设备 | 从哪里开始 |
| --- | --- |
| Android | 在[下载页](https://sylulive.online/download.html)获取稳定版 APK。已安装的用户也可以在 App 内检查更新。 |
| iPhone / iPad | 在[下载页](https://sylulive.online/download.html)获取未签名 IPA，需自行签名安装。小组件和主 App 需要使用同一个 App Group。 |
| 电脑 / 手机浏览器 | 直接打开 [Web 版](https://sylulive.online/web/)。查看个人教务资料时，可用手机 App 扫码同步，或按网页提示安装[教务助手](./web/README.md#扩展安装与本机查询)。 |

在手机上登录后，按教务页面提示连接学校系统。已有课表的同学可以在网页打开「手机 App 扫码同步」，再从手机课表设置扫码。核对两端账号并选择资料后确认发送。网页刷新后需重新同步。[查看同步说明](./web/README.md#手机-app-扫码同步)

## 界面预览

以下为当前开发版 Flutter 界面，使用演示数据。各平台发布进度不同，已发布功能请看[版本说明](https://github.com/zhouwu97/SYLUlive/releases)。

| 校园首页 | 周课表 | 考试日程 |
| :---: | :---: | :---: |
| ![校园首页](./sylulive_site_v5/assets/campus.webp) | ![周课表](./sylulive_site_v5/assets/schedule.webp) | ![考试日程](./sylulive_site_v5/assets/exams.webp) |

| 学期成绩 | 学业总览 | 外观与主题 |
| :---: | :---: | :---: |
| ![学期成绩](./sylulive_site_v5/assets/grades.webp) | ![学业总览](./sylulive_site_v5/assets/credits.webp) | ![外观与主题](./sylulive_site_v5/assets/appearance.webp) |

| 校园社区 | 闲置集市 | 食堂排行 |
| :---: | :---: | :---: |
| ![校园社区](./sylulive_site_v5/assets/community.webp) | ![闲置集市](./sylulive_site_v5/assets/market.webp) | ![食堂排行](./sylulive_site_v5/assets/canteen.webp) |

## 在校园里能做什么

| 场景 | 功能 |
| --- | --- |
| 课程与考试 | 切换学期和周次、本地调课、桌面小组件、课表存档。用通知文字或图片导入课程，核对预览后再保存。考试日程可手动添加或导入导出 JSON。 |
| 成绩与学业 | 查看成绩、GPA、学分要求、培养方案、二课和体测。研究生教务目前支持登录与课表，尚未接入成绩、考试和 GPA。 |
| 校园猫 | 在图鉴里认猫，查目击动态，拍照识猫并补充资料。识别和地图功能以服务开放情况为准。 |
| 个性主题 | 从主题商城试用主题，搭配壁纸、卡片和液态玻璃底栏，导入或导出 `.sltheme` 主题包。[主题制作指南](./docs/design/theme-creation-guide.md) |
| 食堂与集市 | 看商家排行、菜品实拍和评价，发布或搜索二手、求购和失物招领信息。 |
| 社区与活动 | 发帖、评论、投票、抽奖、关注、查看竞赛和招募队友。App 私信暂停开放，Web 以服务端状态为准。 |
| 更多服务 | 校历、校园地图、试卷库、签到、通知、反馈工单和申诉。[AstrBot 连接与权限](./docs/ai/astrbot-connection-guide.md) |

**开发版说明**　仓库已支持[考试通知图文导入](./client/README.md#课表与考试存档)，需配套服务端。Android 1.7.21 未包含此入口。考试日程不会自动从学校拉取，请按学校通知核对时间和地点。

## 教务数据与隐私

新版客户端的个人教务访问正在转向设备侧完成，课表、成绩等个人数据优先在本地获取和保存。仓库仍保留迁移期兼容能力；具体数据处理范围以当前版本的隐私说明和生产配置为准。

在 App 使用 AI 导入时，提交的通知文字和图片会经服务端发送给配置的模型服务。请先移除无关的个人信息，核对识别结果后再保存。[查看第三方服务清单](./docs/third-party-service-inventory.md)

学校密码、Cookie 和个人教务会话不应进入日志、AI、MCP、队列或备份。迁移期兼容服务是否启用由 `SCHOOL_AUTHORITY_RETIRED`、`SCHOOL_ACADEMIC_ROUTES_RETIRED` 等生产开关控制，不能仅依据 README 判断。

- [隐私数据台账](./docs/privacy-data-inventory.md)
- [本地存储清单](./docs/local-storage-inventory.md)
- [隐私发布检查](./docs/privacy-release-checklist.md)
- [留存与备份清单](./docs/retention-and-backup-inventory.md)

## 技术实现

| 部分 | 技术 |
| --- | --- |
| 客户端 | Flutter / Dart / Kotlin |
| 服务端 | Go / Gin / GORM |
| 数据 | PostgreSQL 15 / pgvector |
| Web 与扩展 | React / TypeScript / Manifest V3 |
| 公共知识检索 | Python / RAG |
| 网关 | Nginx |
| 部署 | systemd / Docker Compose / Shell |

```mermaid
flowchart LR
    app[Flutter App] -->|HTTPS| api[Go 服务端]
    web[Web 版] -->|HTTPS| api
    api --> db[(PostgreSQL / pgvector)]
    api -->|公共知识检索| rag[Python RAG]
    api -->|用户提交的导入材料| model[模型服务]
    app -->|本机教务访问| school[学校系统]
    web <-->|本机消息| ext[浏览器教务助手]
    ext --> school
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
astrbot_plugin_sylulive/  AstrBot 插件
experiments/jiaowu_dart_poc/  正式客户端依赖的教务协议库
deploy/、nginx/        部署脚本与网关配置
docs/                 项目文档
sylulive_site_v5/     官方网站
```

## 本地运行

开发前先读[开发与交付规范](./DEVELOPMENT_STANDARD.md)和[贡献指南](./CONTRIBUTING.md)。按需选择模块，官网可以独立预览。

| 模块 | 运行入口 |
| --- | --- |
| [Flutter 客户端](./client/README.md#运行) | 在 `client/` 运行 `flutter pub get` 和 `flutter run`。Windows 本地联调可用[一键配置](./一键配置本地环境.bat)。 |
| [Go 服务端](./server/README.md) | 按[环境变量示例](./.env.example)配置数据库和认证，在 `server/` 运行 `go run ./cmd`，默认端口 8080。 |
| [Web](./web/README.md#运行) 与[教务助手](./browser-extension/README.md) | 在仓库根目录运行 `pnpm install --frozen-lockfile`，再按模块说明启动。 |
| [静态官网](./sylulive_site_v5/README.md) | 在仓库根目录运行 `python -m http.server 8000 --bind 127.0.0.1 --directory sylulive_site_v5`，打开 [本地首页](http://127.0.0.1:8000/)。 |
| [RAG 服务](./python-rag-service/README.md) | 在 `python-rag-service/` 按模块说明安装依赖并启动。 |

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

## 致谢

- [syluinfo - atopos31](https://github.com/atopos31/syluinfo)：教务系统接入参考。

<p align="center"><i>Make campus life better.</i></p>
