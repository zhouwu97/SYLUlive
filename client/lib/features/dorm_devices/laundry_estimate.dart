import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/settings/settings_section.dart';
import 'laundry_controller.dart';
import 'laundry_history.dart';
import 'laundry_widgets.dart';
import 'ujing_api.dart';

/// 照机身价格手动加一加，不查询也不下单。
class WashEstimate extends StatefulWidget {
  const WashEstimate(this.model, {super.key});
  final LaundryController model;

  @override
  State<WashEstimate> createState() => _WashEstimateState();
}

class _WashEstimateState extends State<WashEstimate> {
  static const _items = ['套餐', '洗衣液', '除菌液', '水温加价'];
  final _entered = <String, int?>{};

  @override
  Widget build(BuildContext context) {
    final invalid = _entered.containsValue(null);
    final total =
        _entered.values.fold<int>(0, (sum, value) => sum + (value ?? 0));
    final valid = !invalid && _entered.containsKey(_items.first);
    return LaundryPanelBody(
        '费用试算',
        '照着机身上的价格填，不会下单',
        [
          SettingsSection(children: [
            for (final name in _items)
              LaundryField(name,
                  hint: name == _items.first ? '必填' : '选填',
                  unit: ' 元',
                  money: true,
                  right: true,
                  onChanged: (value) => setState(() => value.isEmpty
                      ? _entered.remove(name)
                      : _entered[name] = parseWashFen(value))),
          ]),
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Row(children: [
                Text('合计', style: laundryHeading(context, size: 17)),
                const SizedBox(width: 12),
                Expanded(
                    child: Semantics(
                        liveRegion: true,
                        child: Text(
                            invalid
                                ? '金额最多两位小数'
                                : valid
                                    ? washPrice(total)
                                    : '—',
                            textAlign: TextAlign.end,
                            style: invalid
                                ? TextStyle(
                                    fontSize: 14,
                                    color: AppThemeTokens.of(context).error)
                                : laundryHeading(context, size: 28)))),
              ])),
        ],
        footer: LaundryButton(
            '洗完了，记一笔',
            !valid
                ? null
                : () async {
                    final saved = await recordWash(context, widget.model,
                        estimate: total);
                    if (!saved || !context.mounted || !widget.model.active) {
                      return;
                    }
                    Navigator.pop(context);
                    AppFeedback.success('已记入洗衣记录');
                  }));
  }
}
