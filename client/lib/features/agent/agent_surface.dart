import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timetable/timetable_week.dart'
    show CourseColorSlots, getCourseColorIndex;

import '../../theme/app_motion.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';
import '../../widgets/glass_capsule.dart';
import '../../widgets/motion/loading_motion.dart';
import 'agent_icon.dart';
import 'agent_motion.dart';

part 'agent_layout.dart';

// 中英文正文都使用项目自带的数学字体补足取整符号等字形。
const agentSymbolFonts = [
  'NotoSansCJKsc',
  'packages/flutter_math_fork/KaTeX_Main',
  'packages/flutter_math_fork/KaTeX_AMS',
  'Noto Sans Math',
  'Segoe UI Symbol',
  'Apple Symbols',
];

/// 助手页固定用黑白底色和黑色主按钮，不跟随壁纸与主题包，强调色仍取应用主色。
ThemeData agentTheme(BuildContext context) {
  final theme = Theme.of(context);
  final dark = theme.brightness == Brightness.dark;
  final page = dark ? const Color(0xff111214) : Colors.white;
  final ink = dark ? const Color(0xfff2f2f4) : const Color(0xff1c1c1e);
  final palette =
      theme.extension<AppPalette>() ?? AppPalette.defaults(theme.brightness);
  return theme.copyWith(scaffoldBackgroundColor: page, extensions: [
    ...theme.extensions.values.where((e) => e is! AppPalette),
    palette.copyWith(
      background: page,
      card: dark ? const Color(0xff1b1c1f) : Colors.white,
      surfaceMuted: dark ? const Color(0xff2c2d30) : const Color(0xfff2f2f2),
      textPrimary: ink,
      textSecondary: dark ? const Color(0xff9b9ba2) : const Color(0xff727278),
      divider: ink.withValues(alpha: dark ? .16 : .11),
      fill: ink,
      onFill: page,
    ),
  ]);
}

/// 课程在课表里的颜色，回答和欢迎页用同一种。
Color courseAccent(BuildContext context, String name) {
  final palette = AppThemeTokens.of(context).coursePalette;
  final slot = CourseColorSlots.of(context)[name] ??
      getCourseColorIndex(name, paletteLength: palette.length);
  return palette[slot % palette.length];
}

/// 助手卡片里的胶囊按钮：主操作实心，次要操作灰底。
ButtonStyle agentButton(BuildContext context, {bool muted = false}) {
  final t = AppThemeTokens.of(context);
  return FilledButton.styleFrom(
    backgroundColor:
        muted ? t.textPrimary.withValues(alpha: .08) : t.primaryFill,
    foregroundColor: muted ? t.textPrimary : t.onPrimaryFill,
    visualDensity: VisualDensity.standard,
    minimumSize: const Size(0, 46),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    shape: const StadiumBorder(),
    elevation: 0,
    textStyle: Theme.of(context)
        .textTheme
        .labelLarge
        ?.copyWith(fontSize: 15.5, height: 1.25, fontWeight: FontWeight.w600),
  );
}

/// 同组操作等宽，放大字号后整行换位，避免按钮文字被挤成一字一行。
class AgentActionPair extends StatelessWidget {
  const AgentActionPair(this.left, this.right,
      {super.key, this.labelChars = 4});
  final Widget left, right;
  final int labelChars;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final width =
            MediaQuery.textScalerOf(context).scale(15.5) * labelChars + 36;
        if (box.maxWidth < width * 2 + 10) {
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [left, right]);
        }
        return Row(spacing: 10, children: [
          Expanded(child: left),
          Expanded(child: right),
        ]);
      });
}

/// 对话里的卡片，细描边，不加阴影。
class AgentPanel extends StatelessWidget {
  const AgentPanel(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Material(
        color: t.card,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
            side: BorderSide(color: t.divider, width: .8),
            borderRadius: BorderRadius.circular(20)),
        child: Padding(padding: padding, child: child));
  }
}

/// 白底页面上的玻璃控件。底色加厚一层，菜单盖住正文时不透字，细描边勾出边缘。
class AgentGlass extends StatelessWidget {
  const AgentGlass(
      {super.key, required this.child, this.height = 44, this.radius = 22});
  final Widget child;
  final double? height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
                width: .6, color: t.textPrimary.withValues(alpha: .07))),
        child: GlassCapsule(
            height: height,
            radius: radius,
            child:
                ColoredBox(color: t.card.withValues(alpha: .6), child: child)));
  }
}

typedef AgentMenuItem = ({
  AgentIcons icon,
  String label,
  VoidCallback? onTap,
  bool danger
});

/// 附件菜单和对话菜单共用的一列操作。
class AgentMenuList extends StatelessWidget {
  const AgentMenuList(this.items, {super.key, required this.width});
  final List<AgentMenuItem> items;
  final double width;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return SizedBox(
        width: width * MediaQuery.textScalerOf(context).scale(16) / 16,
        child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final item in items) ...[
                if (item.danger)
                  Divider(height: 9, thickness: .5, color: t.divider),
                AiPressable(
                    onTap: item.onTap,
                    child: Opacity(
                        opacity: item.onTap == null ? .4 : 1,
                        child: Container(
                            constraints: const BoxConstraints(minHeight: 46),
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            child: Row(children: [
                              AgentIcon(item.icon,
                                  color: item.danger ? t.error : t.textPrimary),
                              const SizedBox(width: 13),
                              Expanded(
                                  child: Text(item.label,
                                      style: TextStyle(
                                          fontSize: 16,
                                          height: 1.35,
                                          color: item.danger
                                              ? t.error
                                              : t.textPrimary)))
                            ]))))
              ]
            ])));
  }
}

/// 需要用户决定的卡片标题，下面跟一句用途。
class AgentAskTitle extends StatelessWidget {
  const AgentAskTitle(this.title, this.note, {super.key});
  final String title, note;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title,
          style: TextStyle(
              fontSize: 18,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: t.textPrimary)),
      const SizedBox(height: 6),
      Text(note,
          style: TextStyle(
              fontSize: 14.5,
              height: 1.45,
              color: appContentSecondaryColor(context, t.textSecondary)))
    ]);
  }
}

/// 一条说明：图标、要点和可选的补充。
class AgentFact extends StatelessWidget {
  const AgentFact(this.icon, this.text, {super.key, this.note});
  final IconData icon;
  final String text;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final secondary = appContentSecondaryColor(context, t.textSecondary);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(children: [
          Icon(icon, size: 20, color: secondary),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(text,
                    style: TextStyle(
                        fontSize: 14.5, height: 1.4, color: t.textPrimary)),
                if (note != null) ...[
                  const SizedBox(height: 3),
                  Text(note!,
                      style: TextStyle(
                          fontSize: 13, height: 1.45, color: secondary))
                ],
              ]))
        ]));
  }
}

/// 回答下方的一行提醒：图标、一句话和右侧的操作。
class AgentNoteLine extends StatelessWidget {
  const AgentNoteLine(
      {super.key,
      required this.icon,
      required this.iconColor,
      required this.text,
      required this.textColor,
      this.trailing});
  final IconData icon;
  final Color iconColor, textColor;
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Row(children: [
        Icon(icon, size: 18, color: iconColor),
        const SizedBox(width: 6),
        Expanded(
            child: Text(text,
                style:
                    TextStyle(fontSize: 13.5, height: 1.45, color: textColor))),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!]
      ]));
}
