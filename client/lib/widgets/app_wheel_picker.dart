import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:timetable/campus_theme.dart' show AppSheetHandle;

import '../theme/app_radius.dart';
import '../theme/app_theme_tokens.dart';
import 'app_bottom_sheet.dart';

const _weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

/// 选年月日。
Future<DateTime?> showAppDatePicker({
  required BuildContext context,
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  String title = '选择日期',
}) =>
    _show(context, _PickerMode.date, title, initialDate, firstDate, lastDate);

/// 选几月几日几点几分，日期和时间一次选完。
Future<DateTime?> showAppDateTimePicker({
  required BuildContext context,
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  String title = '选择时间',
}) =>
    _show(context, _PickerMode.dateTime, title, initialDate, firstDate,
        lastDate);

/// 选几点几分。
Future<TimeOfDay?> showAppTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  String title = '选择时间',
}) async {
  final day = DateTime.utc(2000);
  final value = await _show(
    context,
    _PickerMode.time,
    title,
    day.add(Duration(hours: initialTime.hour, minutes: initialTime.minute)),
    day,
    day.add(const Duration(hours: 23, minutes: 59)),
  );
  return value == null ? null : TimeOfDay.fromDateTime(value);
}

Future<DateTime?> _show(BuildContext context, _PickerMode mode, String title,
        DateTime initial, DateTime first, DateTime last) =>
    showAppModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppThemeTokens.of(context).surfaceElevated,
      builder: (_) => _WheelPicker(
        mode: mode,
        title: title,
        initial: initial,
        first: first,
        last: last,
      ),
    );

enum _PickerMode { date, dateTime, time }

class _WheelPicker extends StatefulWidget {
  const _WheelPicker({
    required this.mode,
    required this.title,
    required this.initial,
    required this.first,
    required this.last,
  });

  final _PickerMode mode;
  final String title;
  final DateTime initial;
  final DateTime first;
  final DateTime last;

  @override
  State<_WheelPicker> createState() => _WheelPickerState();
}

class _WheelPickerState extends State<_WheelPicker> {
  late DateTime _value = _clamp(widget.initial);

  // 日期滚轮的第一天。
  late final _firstDay = DateTime.utc(
      widget.first.year, widget.first.month, widget.first.day);

  late final List<FixedExtentScrollController> _wheels = [
    for (final index in _indexes(_value))
      FixedExtentScrollController(initialItem: index),
  ];

  @override
  void dispose() {
    for (final wheel in _wheels) {
      wheel.dispose();
    }
    super.dispose();
  }

  DateTime _clamp(DateTime value) => value.isBefore(widget.first)
      ? widget.first
      : value.isAfter(widget.last)
          ? widget.last
          : value;

  DateTime _make(int year, int month, int day, [int hour = 0, int minute = 0]) =>
      widget.initial.isUtc
          ? DateTime.utc(year, month, day, hour, minute)
          : DateTime(year, month, day, hour, minute);

  List<int> _indexes(DateTime value) => switch (widget.mode) {
        _PickerMode.date => [
            value.year - widget.first.year,
            value.month - 1,
            value.day - 1,
          ],
        _PickerMode.dateTime => [
            DateTime.utc(value.year, value.month, value.day)
                .difference(_firstDay)
                .inDays,
            value.hour,
            value.minute,
          ],
        _PickerMode.time => [value.hour, value.minute],
      };

  /// 滚轮停下的位置可能是 2 月 31 日或超出可选范围，换成最近的有效值。
  DateTime _read() {
    final at = [for (final wheel in _wheels) wheel.selectedItem];
    switch (widget.mode) {
      case _PickerMode.date:
        final year = widget.first.year + at[0];
        final days = DateUtils.getDaysInMonth(year, at[1] + 1);
        final day = at[2] + 1;
        return _clampDay(_make(year, at[1] + 1, day > days ? days : day));
      case _PickerMode.dateTime:
        final day = _firstDay.add(Duration(days: at[0]));
        return _clamp(_make(day.year, day.month, day.day, at[1], at[2]));
      case _PickerMode.time:
        return _make(2000, 1, 1, at[0], at[1]);
    }
  }

  /// 只选日期时不比较时刻，今天始终可选。
  DateTime _clampDay(DateTime value) {
    DateTime day(DateTime date) => _make(date.year, date.month, date.day);
    final first = day(widget.first);
    final last = day(widget.last);
    return value.isBefore(first)
        ? first
        : value.isAfter(last)
            ? last
            : value;
  }

  bool _settle(ScrollEndNotification notification) {
    final value = _read();
    // 滚动结束的通知里不能立刻开始另一段滚动。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _value = value);
      for (final (i, index) in _indexes(value).indexed) {
        if (_wheels[i].selectedItem != index) {
          _wheels[i].animateToItem(index,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic);
        }
      }
    });
    return false;
  }

  String _dayLabel(int index) {
    final day = _firstDay.add(Duration(days: index));
    final year = day.year == widget.initial.year ? '' : '${day.year}年';
    return '$year${day.month}月${day.day}日 ${_weekdays[day.weekday - 1]}';
  }

  Widget _wheel(int at, int count, String Function(int) label,
      {int flex = 1}) {
    final tokens = AppThemeTokens.of(context);
    return Expanded(
      flex: flex,
      child: CupertinoPicker.builder(
        scrollController: _wheels[at],
        itemExtent: 42,
        diameterRatio: 1.5,
        squeeze: 1.1,
        selectionOverlay: null,
        backgroundColor: Colors.transparent,
        onSelectedItemChanged: (_) {},
        childCount: count,
        itemBuilder: (context, index) => Center(
          child: Text(
            label(index),
            maxLines: 1,
            style: TextStyle(
              fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
              fontSize: 19,
              height: 1.2,
              color: tokens.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    Widget textButton(String label, VoidCallback onPressed,
            {bool strong = false}) =>
        TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            minimumSize: const Size(64, 44),
            foregroundColor: strong ? tokens.primary : tokens.textSecondary,
            textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(
                fontSize: 16,
                fontWeight: strong ? FontWeight.w600 : FontWeight.w400),
          ),
          child: Text(label),
        );

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const AppSheetHandle(margin: EdgeInsets.only(top: 10)),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: Row(
              children: [
                textButton('取消', () => Navigator.pop(context)),
                Expanded(
                  child: Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                textButton('完成', () => Navigator.pop(context, _read()),
                    strong: true),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            child: SizedBox(
              height: 220,
              child: Stack(
                children: [
                  Center(
                    child: Container(
                      height: 44,
                      decoration: BoxDecoration(
                        color: tokens.surfaceMuted,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                    ),
                  ),
                  NotificationListener<ScrollEndNotification>(
                    onNotification: _settle,
                    child: Row(
                      children: switch (widget.mode) {
                        _PickerMode.date => [
                            _wheel(
                                0,
                                widget.last.year - widget.first.year + 1,
                                (i) => '${widget.first.year + i}年'),
                            _wheel(1, 12, (i) => '${i + 1}月'),
                            _wheel(
                                2,
                                DateUtils.getDaysInMonth(
                                    _value.year, _value.month),
                                (i) => '${i + 1}日'),
                          ],
                        _PickerMode.dateTime => [
                            _wheel(
                                0,
                                DateTime.utc(widget.last.year,
                                            widget.last.month, widget.last.day)
                                        .difference(_firstDay)
                                        .inDays +
                                    1,
                                _dayLabel,
                                flex: 3),
                            _wheel(1, 24, _two),
                            _wheel(2, 60, _two),
                          ],
                        _PickerMode.time => [
                            _wheel(0, 24, (i) => '${_two(i)}时'),
                            _wheel(1, 60, (i) => '${_two(i)}分'),
                          ],
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
