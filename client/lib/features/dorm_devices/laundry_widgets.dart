import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:timetable/campus_theme.dart' show AppSheetHandle;

import '../../theme/app_colors.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_art_icon.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/app_card.dart';
import '../../widgets/settings/settings_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/state_placeholder.dart';
import 'device_art.dart';
import 'dorm_platform.dart';
import 'package:shenliyuan/theme/app_icons.dart';

bool compactLaundry(BuildContext c) =>
    MediaQuery.sizeOf(c).width < MediaQuery.textScalerOf(c).scale(350);

TextStyle laundryHeading(BuildContext c, {double size = 22}) => TextStyle(
    fontSize: compactLaundry(c) ? size * .82 : size,
    fontWeight: FontWeight.w700,
    height: 1.3,
    color: AppThemeTokens.of(c).textPrimary);
TextStyle laundryNote(BuildContext c, {double size = 14}) => TextStyle(
    fontSize: size,
    height: 1.5,
    color: appContentSecondaryColor(c, AppThemeTokens.of(c).textSecondary));

/// 剩余时间向上取整，1 分钟内也显示 1。
int laundryMinutes(DateTime end) =>
    (end.difference(DateTime.now()).inMilliseconds / 60000).ceil();

class LaundryCard extends StatelessWidget {
  const LaundryCard(this.children,
      {super.key, this.padding = const EdgeInsets.all(18)});
  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => SettingsSection(children: [
        Padding(
            padding: padding,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: children))
      ]);
}

/// 读取、失败和空状态，与其他卡片同宽同边距。
class LaundryState extends StatelessWidget {
  const LaundryState(
      {super.key,
      required this.title,
      this.icon,
      this.loading = false,
      this.subtitle,
      this.actionLabel,
      this.onAction});
  final String title;
  final IconData? icon;
  final bool loading;
  final String? subtitle, actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) =>
      LaundryCard(padding: const EdgeInsets.symmetric(vertical: 24), [
        StatePlaceholder(
            compact: true,
            title: title,
            icon: icon,
            loading: loading,
            subtitle: subtitle,
            actionLabel: actionLabel,
            onAction: onAction)
      ]);
}

/// 楼层加减。
class LaundryFloorStepper extends StatelessWidget {
  const LaundryFloorStepper(this.floor, this.onChanged, {super.key});
  final int floor;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    Widget step(IconData icon, String tip, int next) => IconButton(
        tooltip: tip,
        onPressed: onChanged == null || next < 1 || next > 99
            ? null
            : () => onChanged!(next),
        style: IconButton.styleFrom(
            backgroundColor: t.surfaceMuted,
            foregroundColor: t.textPrimary,
            minimumSize: const Size.square(40)),
        icon: Icon(icon, size: 20));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      step(AppIcons.minus, '低一层', floor - 1),
      ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 58),
          child: Text('$floor 层',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: t.textPrimary))),
      step(AppIcons.plus, '高一层', floor + 1),
    ]);
  }
}

/// 状态小标签：空闲用绿色，其余用灰色。
class LaundryTag extends StatelessWidget {
  const LaundryTag(this.text, {super.key, this.good = false});
  final String text;
  final bool good;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
            color: good ? laundryGreen(t) : t.surfaceMuted,
            borderRadius: BorderRadius.circular(14)),
        child: Text(text,
            style: TextStyle(
                fontSize: 13,
                height: 1.35,
                fontWeight: FontWeight.w600,
                color:
                    good ? AppColors.successText(t.isDark) : t.textSecondary)));
  }
}

/// 平台名，放在卡片右上角。
class BrandTag extends StatelessWidget {
  const BrandTag(this.brand, {super.key});
  final DormBrand brand;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
            color: t.surfaceMuted, borderRadius: BorderRadius.circular(12)),
        child: Text(brand.label,
            style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                fontWeight: FontWeight.w500,
                color: t.textSecondary)));
  }
}

/// 本楼还没有某类设备时的占位。
class EmptyDevices extends StatelessWidget {
  const EmptyDevices(this.title, this.note, this.action, this.press,
      {super.key, this.device = DormDevice.washer});
  final String title, action;
  final String? note;
  final VoidCallback press;
  final DormDevice device;

  @override
  Widget build(BuildContext context) => LaundryCard([
        Center(
            child: SizedBox.square(
                dimension: 72, child: DeviceArt(device: device))),
        const SizedBox(height: 12),
        Text(title,
            textAlign: TextAlign.center,
            style: laundryHeading(context, size: 17.5)),
        if (note != null) ...[
          const SizedBox(height: 4),
          Text(note!, textAlign: TextAlign.center, style: laundryNote(context)),
        ],
        const SizedBox(height: 16),
        Center(
            child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 220),
                child: LaundryButton(action, press))),
      ], padding: const EdgeInsets.fromLTRB(20, 24, 20, 20));
}

Color laundryGreen(AppThemeTokens t) =>
    AppColors.success.withValues(alpha: t.isDark ? .22 : .12);

/// 顶部大卡：左边状态文字，右边机器。
class LaundryHero extends StatelessWidget {
  const LaundryHero(
      {super.key,
      this.tag,
      this.eyebrow,
      required this.title,
      this.note,
      this.unit,
      this.titleSize = 23,
      this.device = DormDevice.washer,
      this.brand,
      this.brands,
      this.running = false,
      this.children = const []});
  final Widget? tag;
  final String? eyebrow, note, unit;
  final String title;
  final double titleSize;
  final DormDevice device;
  final DormBrand? brand;
  final List<DormBrand>? brands;
  final bool running;
  final List<Widget> children;

  List<DormBrand> get _brands =>
      brands ?? (brand == null ? const [] : [brand!]);

  @override
  Widget build(BuildContext context) {
    final heading = laundryHeading(context, size: titleSize);
    // 窄屏大字时平台名改放标题上方，给标题和余额让出宽度。
    final compact = compactLaundry(context);
    final shown = _brands;
    return LaundryCard([
      Row(children: [
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (compact && shown.isNotEmpty) ...[
            Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final item in shown) BrandTag(item)]),
            const SizedBox(height: 6)
          ],
          if (tag != null) ...[tag!, const SizedBox(height: 6)],
          if (eyebrow?.isNotEmpty == true)
            Text(eyebrow!, style: laundryNote(context)),
          Text.rich(
              TextSpan(text: title, children: [
                if (unit != null)
                  TextSpan(
                      text: ' $unit', style: laundryHeading(context, size: 17))
              ]),
              style: heading.copyWith(
                  height: unit == null ? 1.3 : 1.15,
                  fontFeatures: const [FontFeature.tabularFigures()])),
          if (note?.isNotEmpty == true) ...[
            const SizedBox(height: 3),
            Text(note!, style: laundryNote(context)),
          ]
        ])),
        const SizedBox(width: 12),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (!compact && shown.isNotEmpty) ...[
            Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.end,
                children: [for (final item in shown) BrandTag(item)]),
            const SizedBox(height: 6)
          ],
          SizedBox.square(
              dimension: compact
                  ? 68
                  : shown.isEmpty
                      ? 96
                      : 76,
              child: DeviceArt(device: device, running: running))
        ])
      ]),
      ...children,
    ]);
  }
}

class LaundryButton extends StatelessWidget {
  const LaundryButton(this.label, this.press,
      {super.key, this.soft = false, this.icon});
  final String label;
  final VoidCallback? press;
  final bool soft;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final text = Text(label, textAlign: TextAlign.center);
    return FilledButton(
        onPressed: press,
        style: FilledButton.styleFrom(
            foregroundColor: soft ? t.textPrimary : t.onPrimaryFill,
            backgroundColor: soft ? t.surfaceMuted : t.primaryFill,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            minimumSize: const Size(0, 48),
            visualDensity: VisualDensity.standard,
            shape: const StadiumBorder(),
            textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(
                fontSize: 16, height: 1.35, fontWeight: FontWeight.w600)),
        child: icon == null
            ? text
            : Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 20),
                const SizedBox(width: 8),
                Flexible(child: text)
              ]));
  }
}

/// 并排的两三个按钮，窄屏大字时改为上下排。
class LaundryButtons extends StatelessWidget {
  const LaundryButtons(this.children, {super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final column = compactLaundry(context);
    return Flex(
        direction: column ? Axis.vertical : Axis.horizontal,
        mainAxisSize: column ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment:
            column ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) const SizedBox.square(dimension: 10),
            column ? child : Expanded(child: child),
          ]
        ]);
  }
}

class LaundryLink extends StatelessWidget {
  const LaundryLink(this.label, this.press, {super.key, this.muted = false});
  final String label;
  final VoidCallback? press;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return TextButton(
        style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(44, 44),
            foregroundColor: muted ? t.textSecondary : t.primary,
            visualDensity: VisualDensity.standard,
            textStyle: Theme.of(context)
                .textTheme
                .labelLarge!
                .copyWith(fontSize: 14.5, fontWeight: FontWeight.w500)),
        onPressed: press,
        child: Text(label, textAlign: TextAlign.center));
  }
}

class LaundryTitle extends StatelessWidget {
  const LaundryTitle(this.text, {super.key, this.actions = const []});
  final String text;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 0, 2),
      child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(children: [
            Expanded(
                child: Text(text, style: laundryHeading(context, size: 18))),
            ...actions
          ])));
}

/// 分组卡片里的一行输入：左侧名称，右侧直接填写。
class LaundryField extends StatelessWidget {
  const LaundryField(this.label,
      {super.key,
      this.controller,
      this.initial,
      this.hint,
      this.unit,
      this.suffix,
      this.money = false,
      this.digits = false,
      this.right = false,
      this.obscure = false,
      this.enabled = true,
      this.autofocus = false,
      this.limit,
      this.onChanged});
  final String label;
  final TextEditingController? controller;
  final String? initial, hint, unit;
  final Widget? suffix;
  final bool money, digits, right, obscure, enabled, autofocus;
  final int? limit;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final style = TextStyle(fontSize: 16, height: 1.35, color: t.textPrimary);
    return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 10, 4),
        child: Row(children: [
          ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 72),
              child: Text(label, style: style)),
          const SizedBox(width: 8),
          Expanded(
              child: TextFormField(
                  controller: controller,
                  initialValue: initial,
                  enabled: enabled,
                  autofocus: autofocus,
                  obscureText: obscure,
                  autocorrect: false,
                  enableSuggestions: !obscure,
                  textAlign: right ? TextAlign.end : TextAlign.start,
                  keyboardType: money
                      ? const TextInputType.numberWithOptions(decimal: true)
                      : digits
                          ? TextInputType.number
                          : null,
                  inputFormatters: [
                    if (digits) FilteringTextInputFormatter.digitsOnly,
                    if (limit != null) LengthLimitingTextInputFormatter(limit)
                  ],
                  style: style.copyWith(fontWeight: FontWeight.w500),
                  onChanged: onChanged,
                  decoration: InputDecoration(
                      hintText: hint,
                      suffixText: unit,
                      suffixStyle: style,
                      hintStyle: style.copyWith(color: t.textTertiary),
                      filled: false,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          vertical: 13, horizontal: 6),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none))),
          if (suffix != null) suffix!,
        ]));
  }
}

class LaundryChoices extends StatelessWidget {
  const LaundryChoices(
      {super.key,
      required this.columns,
      required this.items,
      this.height = 50});
  final int columns;
  final List<Widget> items;
  final double height;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, bounds) {
        final width =
            ((bounds.maxWidth - 8 * (columns - 1)) / columns).floorToDouble();
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final item in items)
            SizedBox(width: width, height: height, child: item)
        ]);
      });
}

/// 弹层里的选项块：选中为主题色实底，禁用的变灰。
class LaundryChoice extends StatelessWidget {
  const LaundryChoice(this.label, this.selected, this.onTap,
      {super.key, this.size = 15, this.semantics});
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final double size;
  final String? semantics;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final radius = BorderRadius.circular(14);
    return Semantics(
        button: true,
        enabled: onTap != null,
        selected: selected,
        label: semantics ?? label,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
            color: selected
                ? t.primaryFill
                : onTap == null
                    ? t.surfaceMuted
                    : t.card,
            borderRadius: radius,
            child: InkWell(
                onTap: onTap,
                borderRadius: radius,
                child: Center(
                    child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Text(label,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: size,
                                height: 1.18,
                                color: selected
                                    ? t.onPrimaryFill
                                    : onTap == null
                                        ? t.textTertiary
                                        : t.textPrimary,
                                fontWeight: FontWeight.w600)))))));
  }
}

/// 图标在上、文字在下的入口，一排平分。
class LaundryShortcuts extends StatelessWidget {
  const LaundryShortcuts(this.items, {super.key});
  final List<({Widget icon, String label, VoidCallback? press})> items;

  static ({Widget icon, String label, VoidCallback? press}) art(
          AppArt art, String label, VoidCallback press,
          {int badge = 0}) =>
      (
        icon: Badge.count(
            count: badge, isLabelVisible: badge > 0, child: AppArtIcon(art)),
        label: label,
        press: press
      );

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return SettingsSection(children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final item in items)
          Expanded(
              child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                      onTap: item.press,
                      child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 14),
                          child: Column(children: [
                            SizedBox(height: 32, child: item.icon),
                            const SizedBox(height: 7),
                            Text(item.label,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                style: TextStyle(
                                    fontSize: 13,
                                    height: 1.35,
                                    color: item.press == null
                                        ? t.textTertiary
                                        : t.textPrimary))
                          ])))))
      ])
    ]);
  }
}

/// 列表里左滑删除的一行，读屏可用自定义操作删除。
class LaundrySwipe extends StatelessWidget {
  const LaundrySwipe(
      {required super.key,
      this.confirm,
      required this.delete,
      required this.child});
  final Future<bool> Function()? confirm;
  final Future<void> Function() delete;
  final Widget child;

  // 数据删掉后由列表移除这一行，失败时滑回原位。
  Future<bool> _delete() async {
    if (confirm == null || await confirm!()) await delete();
    return false;
  }

  @override
  Widget build(BuildContext context) => Semantics(
          customSemanticsActions: {
            const CustomSemanticsAction(label: '删除'): _delete
          },
          child: Dismissible(
              key: key!,
              direction: DismissDirection.endToStart,
              background: Container(
                  color: AppColors.dangerFill,
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 24),
                  child: const Icon(AppIcons.trash,
                      size: 22, color: Colors.white)),
              confirmDismiss: (_) => _delete(),
              child: child));
}

Future<T?> laundryPanel<T>(BuildContext context, Widget content,
        {String name = 'panel', bool lock = false}) =>
    showAppModalBottomSheet<T>(
        context: context,
        routeSettings: RouteSettings(name: 'dorm/$name'),
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: false,
        enableDrag: !lock,
        isDismissible: !lock,
        backgroundColor: AppThemeTokens.of(context).background,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        clipBehavior: Clip.antiAlias,
        builder: (context) => SafeArea(
            top: false,
            child: Padding(
                padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(context).bottom),
                child: ConstrainedBox(
                    constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(context).height * .94),
                    child: content))));

/// 洗衣弹层的统一版式：标题、说明、可滚动内容和固定在底部的操作。
class LaundryPanelBody extends StatelessWidget {
  const LaundryPanelBody(this.title, this.note, this.children,
      {super.key, this.footer, this.action, this.tag});
  final String title;
  final String? note;
  final List<Widget> children;
  final Widget? footer, action, tag;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(child: AppSheetHandle()),
            const SizedBox(height: 14),
            Flexible(
                child: SingleChildScrollView(
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                  Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                      child: Row(children: [
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Wrap(
                                  spacing: 10,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(title, style: laundryHeading(context)),
                                    if (tag != null) tag!
                                  ]),
                              if (note?.isNotEmpty == true) ...[
                                const SizedBox(height: 2),
                                Text(note!, style: laundryNote(context)),
                              ]
                            ])),
                        if (action != null) ...[
                          const SizedBox(width: 10),
                          action!
                        ]
                      ])),
                  ...children
                ]))),
            if (footer != null) footer!
          ]));
}

/// 顶栏右侧的圆形按钮，与返回键同样大小。
class LaundryAction extends StatelessWidget {
  const LaundryAction(this.label, this.icon, this.press,
      {super.key, this.color});
  final String label;
  final IconData icon;
  final VoidCallback? press;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Padding(
        padding: const EdgeInsets.only(right: 16),
        child: IconButton(
            tooltip: label,
            style: IconButton.styleFrom(
                backgroundColor: t.card,
                foregroundColor: color ?? t.textPrimary,
                fixedSize: const Size.square(44)),
            onPressed: press,
            icon: Icon(icon, size: 22)));
  }
}

/// 二级页加固定在底部的操作区。
class LaundryPage extends StatelessWidget {
  const LaundryPage(
      {super.key,
      required this.title,
      required this.children,
      this.actions,
      this.bar});
  final String title;
  final List<Widget> children;
  final List<Widget>? actions;
  final Widget? bar;

  @override
  Widget build(BuildContext context) {
    final page = SettingsPageScaffold(
        title: title, actions: actions, children: children);
    if (bar == null) return page;
    final t = AppThemeTokens.of(context);
    // 底栏叠在页面背景上，内容仍止于底栏上方，壁纸和毛玻璃不会断开。
    return Scaffold(
        extendBody: true,
        backgroundColor: Colors.transparent,
        body: page,
        bottomNavigationBar: AppCardSurface(
            applyCardStyle: false,
            decoration: BoxDecoration(
                color: t.card,
                border: Border(
                    top: BorderSide(
                        color: appCardDividerColor(context, t.divider),
                        width: .5))),
            child: SafeArea(
                top: false,
                child: Center(
                    heightFactor: 1,
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
                            child: SizedBox(
                                width: double.infinity, child: bar)))))));
  }
}
