import 'dart:io';

import 'package:flutter/material.dart';

import 'accent.dart';
import 'developer_page.dart';
import 'features/workspaces/workspace.dart';
import 'ios.dart';

/// 设置页里要回到课表页处理的操作（弹窗、权限、分享都依赖课表页状态）。
class SettingsActions {
  const SettingsActions({
    required this.manage,
    required this.startDate,
    required this.share,
    required this.removed,
    required this.toggleReminder,
    this.toggleCalendar,
    required this.testReminder,
    required this.reminderSetup,
    this.toggleKeepAlive,
    required this.widgets,
    required this.periods,
    required this.appearance,
    required this.disconnect,
    required this.licenses,
  });
  final Future<void> Function() manage, startDate, share, removed, widgets;
  final Future<void> Function() periods, appearance, disconnect, licenses;
  final Future<void> Function() testReminder, reminderSetup;
  final Future<void> Function(bool) toggleReminder;
  final Future<void> Function(bool)? toggleCalendar;
  final Future<void> Function(bool)? toggleKeepAlive;
}

/// 「设置」标签：iOS 设置的分组写法，顶部一张学期概览卡。
class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    required this.store,
    required this.currentWeek,
    required this.today,
    required this.actions,
    required this.guard,
    required this.bottomInset,
  });
  final WorkspaceStore store;
  final int currentWeek;

  /// 「今天还有 N 节课」等，不在学期内时为空。
  final String today;
  final SettingsActions actions;
  final Future<void> Function(Future<void> Function()) guard;
  final double bottomInset;

  LocalTerm get term => store.book.active;

  Future<void> edit(void Function(LocalTerm) change) =>
      guard(() => store.change((b) => change(b.active)));

  Future<void> pickAdvance(BuildContext context) async {
    final picked = await showIosActions(
      context,
      title: '提醒时间',
      actions: [
        for (final m in const [5, 10, 15, 20, 30]) '提前 $m 分钟',
      ],
      selected: '提前 ${term.advance} 分钟',
    );
    final minutes = int.tryParse(picked?.replaceAll(RegExp(r'\D'), '') ?? '');
    if (minutes != null) await edit((t) => t.advance = minutes);
  }

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = GugaAccent.parse(store.book.accent);
    return ColoredBox(
      color: ios.page,
      child: ListView(
        padding: EdgeInsets.only(bottom: bottomInset + 24),
        children: [
          const IosLargeTitle('设置'),
          const SizedBox(height: 10),
          IosGroup(
            children: [
              IosPressable(
                key: const ValueKey('guga-settings-term'),
                onTap: () => guard(actions.manage),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          _WeekBadge(currentWeek),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  term.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  term.fullTerm,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: ios.secondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const IosChevron(),
                        ],
                      ),
                      const SizedBox(height: 16),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: currentWeek / term.weeks,
                          minHeight: 6,
                          backgroundColor: Theme.of(
                            context,
                          ).colorScheme.primary.withValues(alpha: .12),
                        ),
                      ),
                      const SizedBox(height: 8),
                      DefaultTextStyle.merge(
                        style: TextStyle(fontSize: 13, color: ios.secondary),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                [
                                  '${term.courses.length} 门课',
                                  if (today.isNotEmpty) today,
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              currentWeek < term.weeks
                                  ? '还剩 ${term.weeks - currentWeek} 周'
                                  : '最后一周',
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          IosGroup(
            header: '课表',
            children: [
              IosRow(
                icon: Icons.inventory_2_rounded,
                tint: const Color(0xFF3478F6),
                title: '课表存档',
                value: '${store.book.tables.length} 张课表',
                chevron: true,
                onTap: () => guard(actions.manage),
              ),
              IosRow(
                icon: Icons.event_rounded,
                tint: const Color(0xFFFF453A),
                title: '开学第一周',
                value: '${term.start.month}月${term.start.day}日',
                chevron: true,
                onTap: () => guard(actions.startDate),
              ),
              IosRow(
                icon: Icons.schedule_rounded,
                tint: const Color(0xFFFF9F0A),
                title: '教学周与作息',
                value: '${term.weeks} 周 · ${term.starts.length} 节',
                chevron: true,
                onTap: () => guard(actions.periods),
              ),
              IosRow(
                icon: Icons.ios_share_rounded,
                tint: const Color(0xFF30C15B),
                title: '分享课表',
                chevron: true,
                onTap: () => guard(actions.share),
              ),
              IosRow(
                icon: Icons.calendar_month_rounded,
                tint: const Color(0xFFFF453A),
                title: '同步到系统日历',
                trailing: IosSwitch(
                  key: const ValueKey('guga-calendar-switch'),
                  value: store.book.calendarEnabled,
                  onChanged: actions.toggleCalendar == null
                      ? null
                      : (value) => guard(() => actions.toggleCalendar!(value)),
                ),
              ),
              IosRow(
                icon: Icons.restore_rounded,
                tint: const Color(0xFF8E8E93),
                title: '已删除的课程',
                chevron: true,
                onTap: () => guard(actions.removed),
              ),
            ],
          ),
          IosGroup(
            header: '课程提醒',
            children: [
              IosRow(
                icon: Icons.notifications_rounded,
                tint: const Color(0xFFFF9F0A),
                title: '课程提醒',
                trailing: IosSwitch(
                  key: const ValueKey('guga-reminder-switch'),
                  value: term.reminders,
                  onChanged: (v) => guard(() => actions.toggleReminder(v)),
                ),
              ),
              IosRow(
                icon: Icons.alarm_rounded,
                tint: const Color(0xFFAF52DE),
                title: '提醒时间',
                value: '提前 ${term.advance} 分钟',
                chevron: true,
                onTap: () => pickAdvance(context),
              ),
              // 同一个开关：Android 是通知栏常驻卡片，iOS 是锁屏实时活动和灵动岛。
              IosRow(
                icon: Platform.isIOS
                    ? Icons.lock_clock_rounded
                    : Icons.push_pin_rounded,
                tint: const Color(0xFFFF453A),
                title: Platform.isIOS ? '锁屏实时活动' : '常驻通知栏',
                subtitle: Platform.isIOS
                    ? '锁屏和灵动岛显示正在上或下一节课，打开 App 时更新'
                    : '显示下一节课，清理后台后提醒照常送达',
                trailing: IosSwitch(
                  key: const ValueKey('guga-keepalive-switch'),
                  value: store.book.keepAlive,
                  onChanged: actions.toggleKeepAlive == null
                      ? null
                      : (v) => guard(() => actions.toggleKeepAlive!(v)),
                ),
              ),
              // 测试与系统设置入口只在 Android 有原生实现。
              if (Platform.isAndroid) ...[
                IosRow(
                  key: const ValueKey('guga-reminder-test'),
                  icon: Icons.notifications_active_rounded,
                  tint: const Color(0xFF30C15B),
                  title: '测试提醒',
                  subtitle: '5 秒后弹出，可先回到桌面',
                  chevron: true,
                  onTap: () => guard(actions.testReminder),
                ),
                IosRow(
                  key: const ValueKey('guga-reminder-setup'),
                  icon: Icons.verified_user_rounded,
                  tint: const Color(0xFF3478F6),
                  title: '横幅与后台运行',
                  chevron: true,
                  onTap: () => guard(actions.reminderSetup),
                ),
              ],
            ],
          ),
          IosGroup(
            header: '外观',
            children: [
              IosRow(
                icon: Icons.brightness_auto_rounded,
                tint: const Color(0xFF8E8E93),
                title: '跟随手机',
                subtitle: '深浅色随系统设置切换',
                trailing: IosSwitch(
                  key: const ValueKey('guga-theme-system'),
                  value: store.book.theme == 'system',
                  // 关闭时保留当前看到的深浅色，不突然跳变。
                  onChanged: (v) => guard(
                    () => store.change(
                      (b) => b.theme = v
                          ? 'system'
                          : dark
                          ? 'dark'
                          : 'light',
                    ),
                  ),
                ),
              ),
              IosRow(
                icon: Icons.dark_mode_rounded,
                tint: const Color(0xFF5856D6),
                title: '深色模式',
                // 跟随手机时由系统决定，开关只显示当前状态、不能点。
                enabled: store.book.theme != 'system',
                trailing: IosSwitch(
                  key: const ValueKey('guga-theme-dark'),
                  value: dark,
                  onChanged: store.book.theme == 'system'
                      ? null
                      : (v) => guard(
                          () => store.change(
                            (b) => b.theme = v ? 'dark' : 'light',
                          ),
                        ),
                ),
              ),
              IosRow(
                icon: Icons.palette_rounded,
                tint: const Color(0xFF5E5CE6),
                title: '界面主色',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final a in GugaAccent.values)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Semantics(
                          button: true,
                          selected: a == accent,
                          label: a.label,
                          child: IosPressable(
                            key: ValueKey('guga-accent-${a.name}'),
                            pressedScale: .84,
                            onTap: a == accent
                                ? null
                                : () => guard(
                                    () =>
                                        store.change((b) => b.accent = a.name),
                                  ),
                            child: _Swatch(
                              color: dark ? a.dark : a.light,
                              mark: dark ? a.onDark : Colors.white,
                              selected: a == accent,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              IosRow(
                key: const ValueKey('guga-settings-appearance'),
                icon: Icons.wallpaper_rounded,
                tint: const Color(0xFF32ADE6),
                title: '课表外观',
                subtitle: '背景、课程块颜色、文字和行高',
                chevron: true,
                onTap: () => guard(actions.appearance),
              ),
            ],
          ),
          IosGroup(
            header: '桌面小组件',
            children: [
              IosRow(
                icon: Icons.widgets_rounded,
                tint: const Color(0xFF32ADE6),
                title: '添加到桌面',
                chevron: true,
                onTap: () => guard(actions.widgets),
              ),
            ],
          ),
          IosGroup(
            header: '关于',
            children: [
              if (term.school != null)
                IosRow(
                  icon: Icons.link_off_rounded,
                  tint: const Color(0xFFFF453A),
                  title: '断开学校连接',
                  chevron: true,
                  onTap: () => guard(actions.disconnect),
                ),
              IosRow(
                icon: Icons.description_rounded,
                tint: const Color(0xFF8E8E93),
                title: '第三方许可',
                chevron: true,
                onTap: () => guard(actions.licenses),
              ),
            ],
          ),
          // 在设置页按住右下圆钮 1.3 秒解锁。
          if (store.book.developer)
            IosGroup(
              header: '开发者',
              children: [
                IosRow(
                  icon: Icons.data_object_rounded,
                  tint: const Color(0xFF5E5CE6),
                  title: '本机数据',
                  subtitle: '只读查看课表文件，可整段复制',
                  chevron: true,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DeveloperDataPage(store.book.toJson()),
                    ),
                  ),
                ),
                IosRow(
                  key: const ValueKey('guga-developer-off'),
                  icon: Icons.code_off_rounded,
                  tint: const Color(0xFF8E8E93),
                  title: '退出开发者模式',
                  onTap: () =>
                      guard(() => store.change((b) => b.developer = false)),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.color,
    required this.mark,
    required this.selected,
  });
  final Color color, mark;
  final bool selected;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 180),
    width: 34,
    height: 34,
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(
        color: selected ? color : Colors.transparent,
        width: 2,
      ),
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: selected ? Icon(Icons.check_rounded, size: 16, color: mark) : null,
    ),
  );
}

/// 学期卡左侧的「第 N 周」数字块，用界面主色。
class _WeekBadge extends StatelessWidget {
  const _WeekBadge(this.week);
  final int week;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    const small = TextStyle(
      fontSize: 10.5,
      height: 1.15,
      color: Color(0xD9FFFFFF),
    );
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.lerp(primary, Colors.white, .2)!, primary],
        ),
        border: const Border(
          top: BorderSide(color: Color(0x59FFFFFF), width: .5),
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text('第', style: small),
          Text(
            '$week',
            style: const TextStyle(
              fontSize: 23,
              height: 1.05,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const Text('周', style: small),
        ],
      ),
    );
  }
}
