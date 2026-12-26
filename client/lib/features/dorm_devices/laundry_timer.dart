import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'laundry_widgets.dart';
import 'ujing_api.dart';

Future<void> updateLaundryAlarm(
    BuildContext context, LaundryController model, DateTime? time,
    {String? label}) async {
  try {
    await model.setAlarm(time, label: label);
  } catch (e) {
    if (context.mounted && model.active) {
      AppFeedback.error(e is UjingFailure ? e.message : '无法更新提醒，请检查系统权限后重试',
          context: context);
    }
  }
}

Future<void> chooseLaundryAlarm(BuildContext context, LaundryController model,
    {String? label, DateTime? finish}) async {
  final result = await laundrySheetTime(context, finish, model.alarm != null);
  if (context.mounted && model.active && result != null) {
    await updateLaundryAlarm(context, model,
        result == 0 ? null : DateTime.fromMillisecondsSinceEpoch(result),
        label: label);
  }
}

class LaundryTimer extends StatefulWidget {
  const LaundryTimer(this.model, {super.key});
  final LaundryController model;
  @override
  State<LaundryTimer> createState() => _LaundryTimerState();
}

class _LaundryTimerState extends State<LaundryTimer>
    with WidgetsBindingObserver {
  int _minutes = 45;
  Timer? _tick;
  DateTime? _end;
  Duration _left = Duration.zero;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  @override
  void didUpdateWidget(LaundryTimer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_end != widget.model.alarm) _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_schedule);
    if (state == AppLifecycleState.paused) _tick?.cancel();
  }

  void _schedule() {
    _tick?.cancel();
    _end = widget.model.alarm;
    _left = _end?.difference(DateTime.now()) ?? Duration.zero;
    if (_left > Duration.zero) {
      final delay = _left < const Duration(seconds: 1)
          ? _left
          : const Duration(seconds: 1);
      _tick = Timer(delay, () => setState(_schedule));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _choose() async {
    final value =
        await laundrySheetTime(context, null, false, chooseOnly: true);
    if (mounted && value != null) setState(() => _minutes = value);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final compact = compactLaundry(context);
    final model = widget.model;
    final busy = model.changingAlarm;
    final end = _end;
    if (end == null) {
      const choices = [30, 45, 60];
      final custom = !choices.contains(_minutes);
      return LaundryCard([
        const DeviceHeader('洗好了叫你', '衣服放好后选个时长，到点提醒你来取'),
        const SizedBox(height: 18),
        LaundryChoices(columns: compact ? 2 : 4, height: 44, items: [
          for (final min in choices)
            LaundryChoice('$min 分钟', min == _minutes,
                () => setState(() => _minutes = min),
                chip: true),
          LaundryChoice(custom ? '$_minutes 分钟' : '自定', custom, _choose,
              chip: true),
        ]),
        const SizedBox(height: 12),
        LaundryButton(
            busy ? '正在设置…' : '开始计时',
            busy
                ? null
                : () => updateLaundryAlarm(context, model,
                    DateTime.now().add(Duration(minutes: _minutes)))),
      ], hero: true);
    }
    final label = model.alarmLabel ?? '取衣提醒';
    void cancel() => updateLaundryAlarm(context, model, null);
    if (_left <= Duration.zero) {
      return LaundryCard([
        DeviceHeader('该取衣服了', '$label\n按你选的时长计时，以机器显示为准'),
        const SizedBox(height: 16),
        LaundryButton('取好了', busy ? null : cancel)
      ], hero: true);
    }
    final minutes = (_left.inMilliseconds / 60000).ceil();
    return LaundryCard([
      DeviceHeader(label, '预计 ${clockTime(end)} 洗完',
          timer: FittedBox(
              alignment: Alignment.centerLeft,
              fit: BoxFit.scaleDown,
              child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text('$minutes',
                        style: TextStyle(
                            fontSize: compact ? 31 : 40,
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            letterSpacing: -.8,
                            color: t.textPrimary)),
                    const SizedBox(width: 4),
                    Text('分钟',
                        style: TextStyle(
                            fontSize: 17,
                            height: 1.1,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary)),
                  ]))),
      const SizedBox(height: 18),
      LinearProgressIndicator(
          value: (1 - _left.inMilliseconds / (model.alarmMinutes * 60000))
              .clamp(0, 1),
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
          color: t.primary,
          backgroundColor: t.surfaceMuted),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(child: LaundryButton('取消', busy ? null : cancel, soft: true)),
        const SizedBox(width: 10),
        Expanded(
            child: LaundryButton(
                '改时间',
                busy
                    ? null
                    : () => chooseLaundryAlarm(context, model, label: label),
                soft: true)),
      ]),
    ], hero: true);
  }
}
