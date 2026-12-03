import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:timetable/timetable.dart';

import 'accent.dart';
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
    required this.widgets,
  });
  final Future<void> Function() manage, startDate, share, removed, widgets;
  final Future<void> Function(bool) toggleReminder;
}

/// 「设置」标签：iOS 设置的分组写法，顶部一张学期概览卡。
class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    required this.store,
    required this.currentWeek,
    required this.actions,
    required this.guard,
    required this.bottomInset,
  });
  final WorkspaceStore store;
  final int currentWeek;
  final SettingsActions actions;
  final Future<void> Function(Future<void> Function()) guard;
  final double bottomInset;

  LocalTerm get term => store.book.active;

  Future<void> edit(void Function(LocalTerm) change) =>
      guard(() => store.change((b) => change(b.active)));

  Future<void> pickColor(BuildContext context, String key) async {
    final current = ScheduleColorOption.fromStorage(
      term.appearance[key] as String?,
    );
    String label(ScheduleColorOption o) => o == ScheduleColorOption.theme
        ? (key == 'text' ? '默认（跟随主题）' : '默认（按课程配色）')
        : o.label;
    final picked = await showIosActions(
      context,
      title: key == 'text' ? '课表文字颜色' : '课程块颜色',
      actions: [for (final o in ScheduleColorOption.values) label(o)],
      selected: label(current),
    );
    final option = ScheduleColorOption.values
        .where((o) => label(o) == picked)
        .firstOrNull;
    if (option != null) await edit((t) => t.appearance[key] = option.name);
  }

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
    final ios = IosColors.of(context), scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    double value(String key, double fallback) =>
        (term.appearance[key] as num?)?.toDouble() ?? fallback;
    String colorLabel(String key) {
      final o = ScheduleColorOption.fromStorage(
        term.appearance[key] as String?,
      );
      return o == ScheduleColorOption.theme ? '默认' : o.label;
    }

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
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      const _MiniTimetable(),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              term.headerTerm,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${term.courses.length} 门课 · 第 $currentWeek 周 · '
                              '提醒${term.reminders ? '已开启' : '未开启'}',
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
                value: '${store.book.tables.length} 份',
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
                icon: Icons.ios_share_rounded,
                tint: const Color(0xFF30C15B),
                title: '分享课表',
                chevron: true,
                onTap: () => guard(actions.share),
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
                trailing: CupertinoSwitch(
                  key: const ValueKey('guga-reminder-switch'),
                  value: term.reminders,
                  activeTrackColor: const Color(0xFF34C759),
                  onChanged: (v) => guard(() => actions.toggleReminder(v)),
                ),
              ),
              IosRow(
                icon: Icons.schedule_rounded,
                tint: const Color(0xFFAF52DE),
                title: '提醒时间',
                value: '提前 ${term.advance} 分钟',
                chevron: true,
                onTap: () => pickAdvance(context),
              ),
            ],
          ),
          IosGroup(
            header: '显示',
            children: [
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
              IosSliderRow(
                title: '课表字体大小',
                value: value('font', 1),
                min: .8,
                max: 1.5,
                divisions: 14,
                label: (v) => '${(v * 100).round()}%',
                onChangeEnd: (v) => edit((t) => t.appearance['font'] = v),
              ),
              IosRow(
                title: '课表文字颜色',
                value: colorLabel('text'),
                chevron: true,
                onTap: () => pickColor(context, 'text'),
              ),
              IosRow(
                title: '课程块颜色',
                value: colorLabel('color'),
                chevron: true,
                onTap: () => pickColor(context, 'color'),
              ),
              IosSliderRow(
                title: '课程块透明度',
                value: value('opacity', .55),
                min: .1,
                max: 1,
                divisions: 18,
                label: (v) => '${(v * 100).round()}%',
                onChangeEnd: (v) => edit((t) => t.appearance['opacity'] = v),
              ),
              IosSliderRow(
                title: '每节课高度',
                value: value('height', defaultSlotHeight),
                min: 55,
                max: 120,
                divisions: 65,
                label: (v) => '${v.round()}',
                onChangeEnd: (v) => edit((t) => t.appearance['height'] = v),
              ),
              IosRow(
                title: '恢复显示默认值',
                titleColor: scheme.primary,
                onTap: () => guard(
                  () => store.change((b) {
                    b.active.appearance.clear();
                    b.accent = GugaAccent.blue.name;
                  }),
                ),
                chevron: false,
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

/// 学期卡的图标：一张迷你课表——顶部星期条，下面几块彩色课程，有的占两节。
class _MiniTimetable extends StatelessWidget {
  const _MiniTimetable();

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF3A3A3C), Color(0xFF2C2C2E)]
              : const [Colors.white, Color(0xFFF1F4FA)],
        ),
        border: Border.all(
          color: dark ? const Color(0x1FFFFFFF) : const Color(0x14000000),
          width: .5,
        ),
      ),
      child: CustomPaint(painter: _MiniTimetablePainter(dark)),
    );
  }
}

class _MiniTimetablePainter extends CustomPainter {
  const _MiniTimetablePainter(this.dark);
  final bool dark;

  static const _colors = [
    Color(0xFF5B8DEF),
    Color(0xFFF2994A),
    Color(0xFF4CC38A),
    Color(0xFFB07CEB),
    Color(0xFFEF6A8A),
    Color(0xFF2CB5C9),
  ];

  /// (列, 起始节, 占几节, 颜色)
  static const _blocks = [
    (0, 0, 2, 0),
    (1, 1, 2, 1),
    (2, 0, 1, 2),
    (3, 2, 2, 3),
    (0, 3, 1, 4),
    (2, 2, 2, 5),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 9.0, gap = 2.2, head = 3.0;
    final w = (size.width - pad * 2 - gap * 3) / 4;
    const top = pad + head + gap;
    final h = (size.height - pad - top - gap * 3) / 4;
    final paint = Paint();
    for (var c = 0; c < 4; c++) {
      paint.color = dark ? const Color(0xFF5A5A5E) : const Color(0xFFC9D2E0);
      canvas.drawRRect(
        RRect.fromLTRBR(
          pad + c * (w + gap),
          pad,
          pad + c * (w + gap) + w,
          pad + head,
          const Radius.circular(1.5),
        ),
        paint,
      );
    }
    for (final (c, r, span, i) in _blocks) {
      paint.color = _colors[i];
      final x = pad + c * (w + gap), y = top + r * (h + gap);
      canvas.drawRRect(
        RRect.fromLTRBR(
          x,
          y,
          x + w,
          y + h * span + gap * (span - 1),
          const Radius.circular(2.5),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_MiniTimetablePainter old) => old.dark != dark;
}
