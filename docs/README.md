# SYLUlive 文档中心

这里是仓库文档的导航入口。根目录 README 只介绍产品和最短的开发路径，部署、隐私、功能契约和专项方案在本目录维护。

## 安装与使用

- [Android 和 iOS 安装说明](https://sylulive.online/download.html) · [Web 版](https://sylulive.online/web/) · [已发布版本](https://github.com/zhouwu97/SYLUlive/releases)
- [用通知导入课表、管理考试和存档](../client/README.md#课表与考试存档) · [手机扫码同步到网页](../web/README.md#手机-app-扫码同步)
- [浏览器教务助手安装和本机查询](../web/README.md#扩展安装与本机查询)
- [主题商城与本机主题包](../client/lib/features/theme_pack/README.md) · [制作与审核主题](./design/theme-creation-guide.md)
- [校园猫目击地图](../client/README.md#校园猫原生目击地图) · [连接 AstrBot 与管理授权](./ai/astrbot-connection-guide.md)
- [反馈工单](../client/README.md#反馈工单) · [官网常见问题](https://sylulive.online/#faq)

模块说明覆盖当前源码，安装包功能以对应平台的版本说明为准。

## 开发与贡献

- [根 README](../README.md)：产品定位、下载、能力和仓库概览
- [开发与交付规范](../DEVELOPMENT_STANDARD.md)：任务、测试、验收、发布和回滚的统一流程
- [贡献指南](../CONTRIBUTING.md)：本地检查和提交约定
- [客户端说明](../client/README.md)：Flutter 运行、客户端边界和本地教务
- [服务端说明](../server/README.md)：Go 服务、配置、测试和架构边界
- [Web 应用](../web/README.md) · [教务助手扩展](../browser-extension/README.md) · [官网预览与截图](../sylulive_site_v5/README.md)
- [后端 API](../server/API.md)：接口总览、认证方式和迁移期路由状态

## 生产与运维

- [部署总入口](../DEPLOY.md) · [静态官网部署](./ops/website.md) · [Web 部署](../web/README.md#部署)
- [发布前回归清单](../RELEASE_CHECKLIST.md) · [Android 发布](./ops/app-release.md)
- [部署专项文档](./ops/)
- [部署配置与脚本](../deploy/)

## 隐私与安全

- [隐私数据台账](./privacy-data-inventory.md)
- [留存与备份清单](./retention-and-backup-inventory.md)
- [本地存储清单](./local-storage-inventory.md)
- [第三方服务清单](./third-party-service-inventory.md)
- [隐私发布检查](./privacy-release-checklist.md)

## 产品与算法

- [竞赛推荐产品契约](./plans/competition-recommendation-plan.md)
- [竞赛推荐算法契约](./plans/competition-recommendation-algorithm-plan.md)
- [架构决策记录](./design/adr/)

## 前端功能与验证

- [功能契约与决策记录](./design/README.md)
- [UI、无障碍与真实渲染验证](../DEVELOPMENT_STANDARD.md#42-flutter-与客户端)
- [Golden 基线维护](../client/test/goldens/README.md)

## AI、知识库与教务协议

- [端侧助手、权限与缓存](./design/device-agent-plan.md) · [互动推演契约与离线回退](./trace-contract-v1.md)
- [AI 文档](./ai/) · [AstrBot 插件](../astrbot_plugin_sylulive/README.md)
- [校园政策知识库](../knowledge-base/README.md)
- [RAG 服务](../python-rag-service/README.md)
- [MCP 适配器](../_mcp/README.md)
- [客户端教务协议库](../experiments/jiaowu_dart_poc/README.md)：正式客户端的本地依赖，保留源码、协议测试及夹具

## 历史记录

一次性任务计划、临时验收截图、诊断应用和构建产物不纳入软件源码。历史材料可从 Git 历史查阅；新的本地验收记录可放在已忽略的 `docs/reports/`，正式发布证据应随发布记录或 CI 产物保存。现有产品契约仍引用的报告继续保留，不作为当前生产状态的证明。
