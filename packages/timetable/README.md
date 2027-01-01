# 共享课表

这个本地 Flutter 包提供课程、排课、视图和设置。沈理校园从 `../packages/timetable` 引用它。Dart 版本范围跟随客户端的 `>=3.0.0 <4.0.0`。该目录只使用 Pub。

| 入口 | 职责 |
| --- | --- |
| `lib/timetable.dart` | Flutter 宿主的统一入口 |
| `lib/timetable_core.dart` | 纯 Dart 模型、来源对账、Resolver、冲突与调课、作息、教学周、展示和提醒投影 |
| `lib/timetable_week.dart` | 周分页、今日概览、菜单、冲突列表、自定义课程表单 |
| `lib/timetable_sheets.dart` | 课程详情、调整与删除恢复、预览、学期及开学日期选择 |
| `lib/timetable_settings.dart`、`lib/timetable_theme.dart` | 设置快照和回调、颜色选项、课表材质与宿主主题映射 |

沈理校园通过 campus_theme.dart 使用默认配色、排版、圆角、间距和组件主题。咕嘎课程表已迁出到独立仓库，保留本包的同源副本。

宿主提供已解析的 `CourseBlock`、当前学期、作息和可用操作。设置、详情和编辑通过回调调用宿主。未传入扫码同步或课程评价回调时，界面隐藏对应入口。账号、读写课表、事务与会话归属、提醒调度、Widget 原生通道归各壳管理。

运行依赖为 Flutter SDK、用于集合比较的 `collection`、用于既有身份和快照计算的 `crypto`。周网格和材质按 Flutter 组件绘制，字体与背景继承宿主。共享包自带的展示资源只有图标字体 `lib/fonts/AppIcons.ttf`，宿主和本包都通过 `AppIcons` 使用。

AppIcons 为项目自绘图标，随[仓库许可证](../../LICENSE)发布。

新增或修改图标：在 `tool/app_icons/icons.cjs` 里改（新图标加在末尾），再运行 `python tool/app_icons/build_font.py`，字体和 `app_icons.dart` 会一起重新生成。需要 node，以及 Python 包 `fonttools`、`shapely`。

在本目录验证共享实现，宿主装配验证见[客户端说明](../../client/README.md#课表与考试存档)。

```sh
flutter pub get
flutter analyze
flutter test
flutter pub deps --style=compact
```
