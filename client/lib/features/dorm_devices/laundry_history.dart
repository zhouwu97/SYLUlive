import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_choice_chip.dart';
import '../../widgets/settings/settings_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import 'laundry_controller.dart';
import 'laundry_widgets.dart';
import 'ujing_api.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 记一笔实付。[estimate] 只作灰字参考，实付仍要自己填。
Future<bool> recordWash(BuildContext context, LaundryController model,
        {String program = '', int? estimate}) async =>
    await laundryPanel<bool>(context, _RecordPanel(model, program, estimate),
        name: 'record') ==
    true;

class _RecordPanel extends StatefulWidget {
  const _RecordPanel(this.model, this.program, this.estimate);
  final LaundryController model;
  final String program;
  final int? estimate;
  @override
  State<_RecordPanel> createState() => _RecordPanelState();
}

class _RecordPanelState extends State<_RecordPanel> {
  late final _names = {
    if (widget.program.isNotEmpty) widget.program,
    ...widget.model.history.map((e) => e.program),
    ...['超强洗', '标准洗', '单脱水'],
  }.take(4).toList();
  late String _name = widget.program.isEmpty ? _names.first : widget.program;
  bool _other = false, _saving = false;
  String _amount = '';
  String? _error;

  Future<void> _save() async {
    final model = widget.model;
    final fen = parseWashFen(_amount);
    if (fen == null) {
      setState(() => _error = '请输入实付金额，最多两位小数');
      return;
    }
    setState(() => _saving = true);
    final name = _name.trim();
    try {
      await model.saveHistory([
        (at: DateTime.now(), program: name.isEmpty ? '洗衣' : name, paidFen: fen),
        ...model.history,
      ]);
      if (mounted && model.active) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '没有保存成功，请重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final big = laundryHeading(context, size: 38).copyWith(height: 1.2);
    return LaundryPanelBody(
        '记一笔',
        '只记在本机，不会付款',
        [
          LaundryCard([
            TextFormField(
                autofocus: true,
                enabled: !_saving,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                style: big,
                decoration: InputDecoration(
                    prefixText: '¥ ',
                    prefixStyle: big.copyWith(
                        fontSize: big.fontSize! * .65, color: t.textSecondary),
                    hintText: washPrice(widget.estimate ?? 0).substring(1),
                    hintStyle: big.copyWith(color: t.textTertiary),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none),
                onChanged: (value) => setState(() {
                      _amount = value;
                      _error = null;
                    })),
          ], padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10)),
          if (_error != null)
            Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Text(_error!,
                    style:
                        TextStyle(fontSize: 14, height: 1.4, color: t.error))),
          Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
              child: Text('程序', style: laundryNote(context, size: 13))),
          Wrap(spacing: 8, children: [
            for (final name in _names)
              AppChoiceChip(
                  showCheckmark: false,
                  label: Text(name),
                  selected: !_other && _name == name,
                  onSelected: (_) => setState(() {
                        _name = name;
                        _other = false;
                      })),
            AppChoiceChip(
                showCheckmark: false,
                label: const Text('其他'),
                selected: _other,
                onSelected: (_) => setState(() {
                      _other = true;
                      _name = '';
                    })),
          ]),
          const SizedBox(height: 12),
          if (_other)
            SettingsSection(children: [
              LaundryField('程序名',
                  hint: '选填',
                  limit: 32,
                  enabled: !_saving,
                  onChanged: (value) => _name = value)
            ]),
        ],
        footer: LaundryButton(_saving ? '保存中…' : '保存', _saving ? null : _save));
  }
}

void showWashHistory(BuildContext context, LaundryController model) {
  Navigator.push(
      context,
      MaterialPageRoute<void>(
          settings: const RouteSettings(name: 'dorm/history'),
          builder: (_) => ListenableBuilder(
              listenable: model,
              builder: (context, _) => _historyPage(context, model))));
}

String _when(DateTime at, DateTime now) {
  final day = DateUtils.isSameDay(at, now)
      ? '今天'
      : DateUtils.isSameDay(at, now.subtract(const Duration(days: 1)))
          ? '昨天'
          : '${at.month} 月 ${at.day} 日';
  return '$day ${clockTime(at)}';
}

Widget _historyPage(BuildContext context, LaundryController model) {
  if (!model.active) return const SizedBox.shrink();
  final entries = model.history;
  final now = DateTime.now();
  final months = <(int, int), List<WashEntry>>{};
  for (final entry in entries) {
    (months[(entry.at.year, entry.at.month)] ??= []).add(entry);
  }
  int sum(Iterable<WashEntry> list) =>
      list.fold(0, (total, entry) => total + entry.paidFen);
  final month = months[(now.year, now.month)] ?? const <WashEntry>[];
  final today = sum(month.where((e) => DateUtils.isSameDay(e.at, now)));

  Future<void> save(List<WashEntry> next) async {
    try {
      await model.saveHistory(next);
    } catch (_) {
      if (context.mounted) {
        AppFeedback.error('没有删除成功，请重试', context: context);
      }
    }
  }

  Future<void> clear() async {
    final ok = await AppFeedback.confirmDanger(context,
        title: '清空洗衣记录？', message: '只删除本机记录，U净 订单不受影响。', confirmText: '清空');
    if (ok && context.mounted && model.active) await save([]);
  }

  final t = AppThemeTokens.of(context);
  final record = model.savingHistory ? null : () => recordWash(context, model);
  return SettingsPageScaffold(title: '洗衣记录', actions: [
    LaundryAction('记一笔', AppIcons.plus, record)
  ], children: [
    LaundryCard([
      Row(children: [
        Expanded(child: Text('${now.month} 月已花', style: laundryNote(context))),
        Text('${month.length} 次', style: laundryNote(context)),
      ]),
      const SizedBox(height: 4),
      Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            Text(washPrice(sum(month)),
                style: laundryHeading(context, size: 32).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()])),
            if (today > 0)
              Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('今天 ${washPrice(today)}',
                      style: laundryNote(context))),
          ]),
    ]),
    if (entries.isEmpty)
      LaundryState(
          icon: AppIcons.receipt,
          title: '还没有记录',
          subtitle: '洗完衣服回来记一笔，能看到每个月花了多少',
          actionLabel: '记一笔',
          onAction: record)
    else
      for (final group in months.entries) ...[
        LaundryTitle(
            '${group.key.$1 == now.year ? '' : '${group.key.$1} 年 '}${group.key.$2} 月',
            actions: [
              if (group.key != (now.year, now.month))
                Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text(washPrice(sum(group.value)),
                        style: laundryNote(context))),
              if (group.key == months.keys.first)
                LaundryLink('清空', model.savingHistory ? null : clear,
                    muted: true),
            ]),
        SettingsSection(
            footer: group.key == months.keys.last ? '只保存在本机，左滑可以删除一条' : null,
            children: [
              for (final entry in group.value)
                LaundrySwipe(
                    key: ObjectKey(entry),
                    delete: () => save([
                          for (final e in model.history)
                            if (!identical(e, entry)) e
                        ]),
                    child: SettingsTile(
                        title: entry.program,
                        subtitle: _when(entry.at, now),
                        trailing: Text(washPrice(entry.paidFen),
                            style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: t.textPrimary)))),
            ]),
      ],
  ]);
}
