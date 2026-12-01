# 校园猫 PostgreSQL 迁移与回退

已有沈理校园校园猫数据时，把 `campuscats.db` 和 `media/` 作为同一份备份迁移。首次接入原独立 CampusCats 图鉴时，先筛选已批准公开的档案，生成 SQLite 中转库。[模块说明](README.md)

## 存储和账号

在团队 PostgreSQL 实例中创建校园猫专用数据库及登录角色，使其拥有该数据库和其中的 `public` schema。Python 从 `CAMPUS_CATS_DATABASE_URL` 读取专库连接地址。沈理校园 Go 服务通过内部 HTTP 调用校园猫服务，并继续使用自己的数据库。

`actors.id` 的正数对应主站用户 ID，`0` 用于系统结算。迁移器通过旧集成版的 `campus-user-{id}@internal.invalid` 占位邮箱识别主站用户，保留其正数编号，将原独立账号映射为负数。确认源 SQLite 来自旧集成服务或筛选工具生成的中转库。导入范围为业务记录，旧登录凭据、会话及临时额度留在源备份。

公开图片继续使用 `/cats/media/{crop|thumb}/{sightingId}.jpg`。多台 Python 实例应挂载同一份媒体目录。投票与待审核照片使用带认证的接口，主站管理员权限由 Go 核实。

## 隔离演练

准备一份停写后生成的 SQLite 一致性快照及配套媒体、一个空的专用 PostgreSQL 数据库和单独的目标媒体目录。可在停写后用 SQLite 客户端的 `.backup` 命令生成快照。记录旧数据时区和版本。

在 `python-campus-cats` 下安装 `requirements.txt`，按团队方式在当前 shell 注入 `CAMPUS_CATS_DATABASE_URL`。示例假定旧记录中未带时区的时间使用北京时间。

```bash
python migrate_sqlite.py import \
  --source-db /backup/campus-cats/campuscats.db \
  --source-media /backup/campus-cats/media \
  --target-media /srv/team/campus-cats-pg/media \
  --source-timezone Asia/Shanghai
```

首次成功输出 `imported: true` 和逐表记录数，同一业务快照重跑返回 `imported: false`。工具校验外键、时间和媒体内容，保留业务与链接 ID，并推进序列。约束校验失败时业务行和导入记录一起回滚。已完整写入的媒体可以在重跑时复用。换一份来源时使用空目标库。

启动隔离服务，对照图鉴数量、猫档案和目击 ID、上海日期、照片及缩略图。用隔离主站账号验证上传、投票改选及审核，确认新记录的 ID 和关联正确。

迁移或上传中断后，可以在核对媒体目录与数据库对应关系后统计并清理未引用的照片。执行 `--apply` 前保留媒体备份。进程终止留下的 `.campus-photo-*` 文件可在停服后的维护窗口清理。

```bash
python migrate_sqlite.py prune --target-media /srv/team/campus-cats-pg/media
python migrate_sqlite.py prune --target-media /srv/team/campus-cats-pg/media --apply
```

## 生产切换与回退

1. 暂停校园猫上传、投票和审核，等识别队列结束，再停止旧 Python 服务。记录旧版本、网关配置和停写时间，同步备份 SQLite 与媒体。
2. 从备份导入空目标库。部署同一版本的 Go 和 Python，通过团队网关检查图鉴和媒体，再用隔离账号核验上传、投票和审核。
3. 记录校验结果、PostgreSQL 备份和配套媒体位置。验收通过后开放写入。
4. 开放写入前若回退，恢复旧代码、网关路径和配套的 SQLite 与媒体快照。
5. 开放写入后若回退，先暂停写入并排空任务，用 `pg_dump --format=custom` 与离线媒体快照保全当前数据。优先在同一套 PostgreSQL 与媒体上恢复已验证兼容的代码版本。若必须退到 SQLite 版本，校园猫保持停写，直到切换后新增的档案、目击、投票、审核与媒体在隔离环境完成回填和校验。本工具只提供正向迁移，切换前快照不能覆盖新的写入。

PostgreSQL 备份包含备份时尚在排队的原图。按私有数据保存备份。恢复业务数据时先在停服状态核对任务时效，再开放服务。
