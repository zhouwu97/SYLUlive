import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../timetable_core.dart';
import '../../timetable_theme.dart';
import '../theme/app_haptics.dart';
import '../theme/sheet_handle.dart';
import 'course_colors.dart';
import '../theme/app_icons.dart';

/// 节次对应的钟点；超出本校作息表时为空。
String sectionClock(int start, int end) =>
    start < 1 || end > scheduleSectionEnds.length
    ? ''
    : '${scheduleSectionStarts[start - 1]}–${scheduleSectionEnds[end - 1]}';

/// 按内容收放高度的底部面板：灰底上放分组卡片，主按钮固定在底部。
class SheetFrame extends StatelessWidget {
  const SheetFrame({
    super.key,
    this.header,
    required this.children,
    this.error,
    this.actions = const [],
    this.busy = false,
  });

  final Widget? header;
  final List<Widget> children;
  final String? error;
  final List<Widget> actions;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final media = MediaQuery.of(context);
    final bottom = media.viewInsets.bottom + media.viewPadding.bottom;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: media.size.height - media.viewPadding.top - 24,
      ),
      child: TimetableSurface(
        followCardOpacity: false,
        surfaceOpacity: 1,
        decoration: BoxDecoration(
          color: tokens.background,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(TimetableShape.of(context).sheet),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(
              child: AppSheetHandle(margin: EdgeInsets.only(top: 10)),
            ),
            if (header != null) header!,
            Flexible(
              child: AbsorbPointer(
                absorbing: busy,
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(
                    16,
                    12,
                    16,
                    actions.isEmpty ? bottom + 8 : 0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ),
            ),
            if (actions.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, bottom + 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            error!,
                            style: TextStyle(fontSize: 13, color: tokens.error),
                          ),
                        ),
                      ),
                    ...actions,
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 面板里通栏的主按钮。
class SheetPrimaryButton extends StatelessWidget {
  const SheetPrimaryButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.destructive = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final fill = destructive ? tokens.error : tokens.primaryFill;
    return FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        backgroundColor: fill,
        foregroundColor: TimetableColors.readableOn(tokens.onPrimaryFill, fill),
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

/// 课程名前带一条课程色，下面一行小字说明是哪次课。
class SheetCourseTitle extends StatelessWidget {
  const SheetCourseTitle(this.course, {super.key, required this.child});

  final CourseBlock course;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 5,
              decoration: BoxDecoration(
                color: getCourseColor(
                  course.name,
                  palette: tokens.coursePalette,
                  slots: CourseColorSlots.of(context),
                  courseCode: course.courseCode,
                  location: course.location,
                ).withValues(alpha: 1),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    course.name,
                    style: TextStyle(
                      fontSize: 20,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 5),
                  child,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 面板顶栏：取消 · 标题 · 确认。
class SheetHeader extends StatelessWidget {
  const SheetHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.cancelLabel = '取消',
    required this.onCancel,
    this.action,
    this.onAction,
    this.strongAction = true,
  });

  final String title;
  final String? subtitle;
  final String cancelLabel;
  final VoidCallback? onCancel;
  final String? action;
  final VoidCallback? onAction;
  final bool strongAction;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    Widget button(
      String label,
      VoidCallback? onPressed, {
      bool strong = false,
    }) => TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(72, 44),
        foregroundColor: strong ? tokens.primary : tokens.textSecondary,
        disabledForegroundColor: tokens.textDisabled,
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: 16,
          fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      child: Text(label),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(
        children: [
          button(cancelLabel, onCancel),
          Expanded(
            child: Column(
              children: [
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                  ),
              ],
            ),
          ),
          if (action case final action?)
            button(action, onAction, strong: strongAction)
          else
            const SizedBox(width: 72),
        ],
      ),
    );
  }
}

/// 一组圆角卡片行，组名在卡片上方，说明在下方。
class SheetGroup extends StatelessWidget {
  const SheetGroup({
    super.key,
    this.title,
    this.footer,
    required this.children,
  });

  final String? title;
  final String? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final small = TextStyle(fontSize: 13, color: tokens.textSecondary);
    final radius = BorderRadius.circular(TimetableShape.of(context).lg);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 7),
              child: Text(title!, style: small),
            ),
          Material(
            color: tokens.card,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, child) in children.indexed) ...[
                  if (index > 0)
                    Divider(
                      height: 1,
                      thickness: .5,
                      indent: 16,
                      color: tokens.divider,
                    ),
                  child,
                ],
              ],
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 7, 16, 0),
              child: Text(footer!, style: small),
            ),
        ],
      ),
    );
  }
}

/// 卡片里的一行。能点的行尾有箭头，[destructive] 用于删除。
class SheetRow extends StatelessWidget {
  const SheetRow({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.value,
    this.valueNote,
    this.valueColor,
    this.destructive = false,
    this.onTap,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final String? value;

  /// 值下面的一行小字，如节次对应的钟点。
  final String? valueNote;
  final Color? valueColor;
  final bool destructive;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final note = TextStyle(
      fontSize: 13,
      height: 1.5,
      color: tokens.textSecondary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 16,
            color: destructive ? tokens.error : tokens.textPrimary,
          ),
        ),
        if (subtitle != null) Text(subtitle!, style: note),
      ],
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 13, onTap == null ? 16 : 12, 13),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 20,
                color: destructive ? tokens.error : tokens.textSecondary,
              ),
              const SizedBox(width: 12),
            ],
            if (value == null)
              Expanded(child: label)
            else ...[
              label,
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      value!,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 15,
                        // 只读的行值就是内容，可点的行值是当前选择。
                        color:
                            valueColor ??
                            (onTap == null
                                ? tokens.textPrimary
                                : tokens.textSecondary),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (valueNote?.isNotEmpty == true)
                      Text(valueNote!, textAlign: TextAlign.end, style: note),
                  ],
                ),
              ),
            ],
            if (onTap != null && !destructive) ...[
              const SizedBox(width: 3),
              Icon(
                AppIcons.right,
                size: 21,
                color: tokens.chevron,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 弹出滚轮；点「完成」返回每列选中的序号，取消返回 null。
Future<List<int>?> showSheetWheel(
  BuildContext context,
  String title, {
  required List<List<String>> columns,
  required List<int> initial,
}) {
  FocusScope.of(context).unfocus();
  return showTimetableSheet<List<int>>(
    context: context,
    isScrollControlled: true,
    builder: (_) =>
        _WheelSheet(title: title, columns: columns, initial: initial),
  );
}

/// 选开始和结束节次，结束早于开始时按开始那一节算。
Future<({int start, int end})?> showSectionWheel(
  BuildContext context, {
  required int maxSection,
  required int start,
  required int end,
}) async {
  final sections = [
    for (var s = 1; s <= math.max(maxSection, end); s++) '第 $s 节',
  ];
  final picked = await showSheetWheel(
    context,
    '开始和结束节次',
    columns: [sections, sections],
    initial: [start - 1, end - 1],
  );
  if (picked == null) return null;
  return (
    start: picked.first + 1,
    end: math.max(picked.first, picked.last) + 1,
  );
}

/// 滚轮选择：取消 · 标题 · 完成，点「完成」才生效，每过一格轻震一下。
class _WheelSheet extends StatefulWidget {
  const _WheelSheet({
    required this.title,
    required this.columns,
    required this.initial,
  });

  final String title;
  final List<List<String>> columns;
  final List<int> initial;

  @override
  State<_WheelSheet> createState() => _WheelSheetState();
}

class _WheelSheetState extends State<_WheelSheet> {
  late final _wheels = [
    for (final index in widget.initial)
      FixedExtentScrollController(initialItem: index),
  ];

  @override
  void dispose() {
    for (final wheel in _wheels) {
      wheel.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return Material(
      color: tokens.surface,
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(TimetableShape.of(context).sheet),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppSheetHandle(margin: EdgeInsets.only(top: 10)),
            SheetHeader(
              title: widget.title,
              onCancel: () => Navigator.pop(context),
              action: '完成',
              onAction: () => Navigator.pop(context, [
                for (final wheel in _wheels) wheel.selectedItem,
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: SizedBox(
                height: 210,
                child: Stack(
                  children: [
                    Center(
                      child: Container(
                        height: 42,
                        decoration: BoxDecoration(
                          color: tokens.surfaceMuted,
                          borderRadius: BorderRadius.circular(
                            TimetableShape.of(context).md,
                          ),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        for (final (index, labels) in widget.columns.indexed)
                          Expanded(
                            child: CupertinoPicker(
                              scrollController: _wheels[index],
                              itemExtent: 42,
                              diameterRatio: 1.5,
                              squeeze: 1.1,
                              selectionOverlay: null,
                              backgroundColor: Colors.transparent,
                              // iOS 的滚轮自带震动。
                              onSelectedItemChanged: (_) {
                                if (defaultTargetPlatform !=
                                    TargetPlatform.iOS) {
                                  AppHaptics.tick();
                                }
                              },
                              children: [
                                for (final label in labels)
                                  Center(
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        fontFamily: Theme.of(
                                          context,
                                        ).textTheme.bodyMedium?.fontFamily,
                                        fontSize: 19,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
