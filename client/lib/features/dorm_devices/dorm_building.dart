import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';
import 'device_art.dart';
import 'dorm_platform.dart';
import 'laundry_repository.dart';
import 'laundry_widgets.dart';

/// 选楼。[bind] 为真时选自己住的楼，返回 0 表示清除。
Future<int?> pickBuilding(BuildContext context, LaundryHome home,
    {int? current, bool bind = false, bool clearable = false}) {
  final options = home.buildings.where((b) => b.active).toList();
  int? selection = options.any((b) => b.id == current) ? current : null;
  return laundryPanel<int>(context, StatefulBuilder(builder: (context, update) {
    final chosen = options.where((b) => b.id == selection).firstOrNull;
    return LaundryPanelBody(
        bind ? '你住几号楼？' : '机器在几号楼？',
        bind ? '只有你自己能看到，搬宿舍随时换' : '只改这台机器的位置，不影响你住的楼',
        [
          if (options.isEmpty) const Text('暂无可选楼栋'),
          LaundryChoices(columns: compactLaundry(context) ? 3 : 5, items: [
            for (final option in options)
              _choice(option, selection == option.id,
                  () => update(() => selection = option.id))
          ]),
          const SizedBox(height: 16),
          if (bind && chosen != null) ..._brands(context, home, chosen),
        ],
        action: (bind || clearable) && home.homeId != null
            ? LaundryLink('清除', () => Navigator.pop(context, 0), muted: true)
            : null,
        footer: LaundryButton(chosen == null ? '选一栋楼' : '选 ${chosen.name}',
            chosen == null ? null : () => Navigator.pop(context, chosen.id)));
  }), name: 'buildings');
}

// 「8 号楼」在格子里只写 8，有名字的楼照常写名字。
Widget _choice(Dorm building, bool selected, VoidCallback press) {
  final number = RegExp(r'^(\d+) ?号楼$').firstMatch(building.name)?[1];
  return LaundryChoice(number ?? building.name, selected, press,
      size: number == null ? 15 : 18, semantics: building.name);
}

List<Widget> _brands(BuildContext context, LaundryHome home, Dorm building) {
  // 服务端没给别的楼的平台时不猜。
  if (building.brands == null && building.id != home.homeId) return const [];
  return [
    Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text('${building.name}用的是', style: laundryNote(context))),
    LaundryCard([
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final device in DormDevice.values)
          Expanded(
              child: Column(children: [
            SizedBox.square(dimension: 38, child: DeviceArt(device: device)),
            const SizedBox(height: 6),
            Text(device.tab,
                style: TextStyle(
                    fontSize: 15,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: AppThemeTokens.of(context).textPrimary)),
            Text(
                home.brands(building.id, device).isEmpty
                    ? '还没登记'
                    : home
                        .brands(building.id, device)
                        .map((b) => b.label)
                        .join('、'),
                textAlign: TextAlign.center,
                style: laundryNote(context, size: 13)),
          ])),
      ])
    ], padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8)),
  ];
}

/// 还没选楼时的首页。
class FirstVisit extends StatelessWidget {
  const FirstVisit(this.onPick, this.onScan, {super.key});
  final VoidCallback? onPick, onScan;

  @override
  Widget build(BuildContext context) => Padding(
      padding: EdgeInsets.only(top: MediaQuery.sizeOf(context).height * .12),
      child: Column(children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (final device in DormDevice.values)
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9),
                child: AppCardSurface(
                    width: 70,
                    height: 70,
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                        color: AppThemeTokens.of(context).card,
                        borderRadius: BorderRadius.circular(22)),
                    child: DeviceArt(device: device)))
        ]),
        const SizedBox(height: 34),
        Text('你住几号楼？', style: laundryHeading(context, size: 24)),
        const SizedBox(height: 8),
        Text('选好楼，洗衣、吹风、热水就都配好了，\n不用管是哪家的机器',
            textAlign: TextAlign.center, style: laundryNote(context)),
        const SizedBox(height: 26),
        ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 240),
            child: LaundryButton('选择楼栋', onPick)),
        const SizedBox(height: 6),
        LaundryLink('直接扫码', onScan),
      ]));
}
