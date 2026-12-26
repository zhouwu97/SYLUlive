import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_bottom_sheet.dart';
import 'device_art.dart';

bool compactLaundry(BuildContext c) =>
    MediaQuery.sizeOf(c).width < MediaQuery.textScalerOf(c).scale(350);

TextStyle laundryHeading(BuildContext c) => TextStyle(
    fontSize: compactLaundry(c) ? 18 : 22,
    fontWeight: FontWeight.w700,
    height: 1.3,
    color: AppThemeTokens.of(c).textPrimary);
TextStyle laundryNote(BuildContext c, {double size = 14}) => TextStyle(
    fontSize: size, height: 1.5, color: AppThemeTokens.of(c).textSecondary);

class LaundryCard extends StatelessWidget {
  const LaundryCard(this.children, {super.key, this.hero = false});
  final List<Widget> children;
  final bool hero;

  @override
  Widget build(BuildContext context) => AppCardMaterial(
      color: AppThemeTokens.of(context).card,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Padding(
          padding: EdgeInsets.all(hero ? 20 : 0),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: children)));
}

class DeviceHeader extends StatelessWidget {
  const DeviceHeader(this.title, this.subtitle,
      {super.key, this.dryer = false, this.timer});
  final String title, subtitle;
  final bool dryer;
  final Widget? timer;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: timer == null
                  ? laundryHeading(context)
                  : laundryNote(context)),
          if (timer != null) ...[const SizedBox(height: 4), timer!],
          const SizedBox(height: 4),
          Text(subtitle, style: laundryNote(context))
        ])),
        const SizedBox(width: 12),
        SizedBox.square(
            dimension: compactLaundry(context) ? 72 : 104,
            child: DeviceArt(dryer: dryer, running: timer != null))
      ]);
}

class LaundryButton extends StatelessWidget {
  const LaundryButton(this.label, this.press, {super.key, this.soft = false});
  final String label;
  final VoidCallback? press;
  final bool soft;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return FilledButton(
        onPressed: press,
        style: FilledButton.styleFrom(
            foregroundColor: soft ? t.textPrimary : t.onPrimaryFill,
            backgroundColor: soft ? t.surfaceMuted : t.primaryFill,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            minimumSize: const Size(0, 48),
            visualDensity: VisualDensity.standard,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(
                fontSize: 16, height: 1.35, fontWeight: FontWeight.w600)),
        child: Text(label, textAlign: TextAlign.center));
  }
}

class LaundryTitle extends StatelessWidget {
  const LaundryTitle(this.text, {super.key, this.actions = const []});
  final String text;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
      child: Row(children: [
        Expanded(
            child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(text,
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        height: 1.35,
                        color: AppThemeTokens.of(context).textPrimary)))),
        ...actions
      ]));
}

class LaundryRow extends StatelessWidget {
  const LaundryRow(this.label,
      {super.key, this.note, this.press, this.step, this.divider = false});
  final String label;
  final String? note;
  final VoidCallback? press;
  final int? step;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Column(children: [
      if (divider)
        Divider(height: 1, thickness: 1, indent: 16, color: t.divider),
      InkWell(
          onTap: press,
          child: Container(
              constraints: const BoxConstraints(minHeight: 60),
              padding: const EdgeInsets.fromLTRB(16, 9, 12, 9),
              child: Row(
                  crossAxisAlignment: step == null
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.start,
                  children: [
                    if (step != null) ...[
                      Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: CircleAvatar(
                              radius: 14,
                              backgroundColor: t.primaryContainer,
                              child: Text('$step',
                                  textScaler: TextScaler.noScaling,
                                  style: TextStyle(
                                      fontSize: 14,
                                      color: t.onPrimaryContainer,
                                      fontWeight: FontWeight.bold)))),
                      const SizedBox(width: 12)
                    ],
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                          Text(label,
                              style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                  height: 1.4,
                                  color: t.textPrimary)),
                          if (note != null)
                            Text(note!,
                                style: laundryNote(context, size: 13)
                                    .copyWith(height: 1.4)),
                        ])),
                    if (press != null) ...[
                      const SizedBox(width: 12),
                      Icon(Icons.chevron_right_rounded,
                          size: 20, color: t.chevron)
                    ]
                  ])))
    ]);
  }
}

class LaundryChoices extends StatelessWidget {
  const LaundryChoices(
      {super.key,
      required this.columns,
      required this.items,
      this.height = 52});
  final int columns;
  final List<Widget> items;
  final double height;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, bounds) {
        final width = (bounds.maxWidth - 8 * (columns - 1)) / columns;
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final item in items)
            SizedBox(width: width, height: height, child: item)
        ]);
      });
}

class LaundryChoice extends StatelessWidget {
  const LaundryChoice(this.label, this.selected, this.onTap,
      {super.key,
      this.tile = false,
      this.chip = false,
      this.position = false,
      this.semantics});
  final String label;
  final bool selected, tile, chip, position;
  final VoidCallback onTap;
  final String? semantics;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final soft = tile || chip;
    final color = selected
        ? (soft ? t.onPrimaryContainer : t.onPrimaryFill)
        : t.textPrimary;
    final radius = BorderRadius.circular(12);
    return Semantics(
        button: true,
        selected: selected,
        label: semantics ?? label,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
            color: selected
                ? (soft ? t.primaryContainer : t.primaryFill)
                : (soft ? t.surfaceMuted : t.card),
            borderRadius: radius,
            child: InkWell(
                onTap: onTap,
                borderRadius: radius,
                child: Center(
                    child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Text(label,
                            textScaler:
                                tile || position ? TextScaler.noScaling : null,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: position
                                    ? 17
                                    : tile
                                        ? 19
                                        : chip
                                            ? 14
                                            : 15,
                                height: 1.18,
                                color: color,
                                fontWeight: selected || tile
                                    ? FontWeight.w700
                                    : chip
                                        ? FontWeight.w500
                                        : FontWeight.w600)))))));
  }
}

Future<T?> laundryPanel<T>(BuildContext context, Widget content,
        {String name = 'panel', bool lock = false}) =>
    showAppModalBottomSheet<T>(
        context: context,
        routeSettings: RouteSettings(name: 'dorm/$name'),
        useSafeArea: true,
        glass: false,
        isScrollControlled: true,
        showDragHandle: false,
        enableDrag: !lock,
        isDismissible: !lock,
        barrierColor: Colors.black.withValues(alpha: .4),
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

class LaundryPanelBody extends StatelessWidget {
  const LaundryPanelBody(this.title, this.note, this.children,
      {super.key, this.footer, this.action, this.tight = false});
  final String title, note;
  final List<Widget> children;
  final Widget? footer, action;
  final bool tight;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
                child: Container(
                    height: 5,
                    width: 36,
                    decoration: BoxDecoration(
                        color: AppThemeTokens.of(context).chevron,
                        borderRadius: BorderRadius.circular(3)))),
            const SizedBox(height: 16),
            Flexible(
                child: SingleChildScrollView(
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                  Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(children: [
                        Expanded(
                            child: Text(title, style: laundryHeading(context))),
                        if (action != null) action!
                      ])),
                  Padding(
                      padding: EdgeInsets.fromLTRB(4, 4, 4, tight ? 0 : 16),
                      child: Text(note, style: laundryNote(context))),
                  ...children
                ]))),
            if (footer != null) ...[const SizedBox(height: 16), footer!]
          ]));
}
