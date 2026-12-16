# 功能契约与决策记录

2026-11-06 按维护者要求撤下旧版全局前端设计规范、专用设计 skill 和一次性视觉验收记录；旧品牌 ADR 的冻结约束已明确撤销。此目录不再约束全局配色、圆角、排版、布局或动效数值，具体设计以当前任务要求为准。

- [核心模块整理与验收方案](./core-modularization.md)
- [AI 能力与权限管理](./adr/006-ai-permission-management.md)
- [Emoji 资源契约](./emoji-resource-contract.md)
- [Web 图文发帖与草稿契约](./post-composer-contract.md)
- [正式版更新与 Beta 下载通道契约](./app-update-channels.md)
- [表情导入与投稿初版背景](./emoji-import-review-plan.md)
- [免费表情商城与创作者流程](./emoji-creator-store-plan.md)
- [主题商城实施计划](./theme-store-plan.md)、[主题包格式契约](./theme-pack-contract.md)、[主题制作与审核细则](./theme-creation-guide.md)（决策见 [ADR-005](./adr/005-theme-package-and-store.md)）
- [决策记录](./adr/)：竞赛排序授权和表情创作者权限等仍有效的业务决策继续适用；已撤销的品牌记录仅用于追溯。

UI 状态、异步竞态、真实渲染和无障碍验证统一见 [开发与交付规范](../../DEVELOPMENT_STANDARD.md#42-flutter-与客户端)。Golden 更新规则见 [基线维护说明](../../client/test/goldens/README.md)。撤下文档不改变现有界面实现和测试。
