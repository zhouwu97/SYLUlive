import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:timetable/timetable.dart';

import 'accent.dart';
import 'features/workspaces/workspace.dart';
import 'ios.dart';
import 'wallpaper_tint.dart';

/// 课表纯色背景；「默认」跟随主题。深色模式下纯色不生效。
const scheduleBackgrounds = {
  '米白': Color(0xFFFEFDF9),
  '薄荷': Color(0xFFE6F1E9),
  '浅蓝': Color(0xFFE9F1FC),
  '樱粉': Color(0xFFFBEDEF),
  '暮紫': Color(0xFFEFEBFA),
};

/// 背景图放在 App 私有目录，课表里只记文件名。
Directory backgroundDir(WorkspaceStore store) =>
    Directory('${store.file.parent.path}/backgrounds');

/// 取色前（老版本选的图）没有平均色时的遮罩。
const defaultMask = .35;

/// 当前课表有背景图却还没取过色（取色上线前选的图）时补算一次。
Future<void> ensureWallpaperTint(WorkspaceStore store) async {
  final a = store.book.active.appearance, image = a['image'];
  if (image is! String || a['average'] != null) return;
  final tint = await extractWallpaper(
    File('${backgroundDir(store).path}/$image'),
  );
  await store.change((b) {
    // 取色期间换了课表或图片就不写，免得把旧图的颜色记到新图上。
    if (b.active.appearance['image'] != image) return;
    b.active.appearance
      ..['palette'] = tint.palette
      ..['average'] = tint.average;
  });
}

/// 课表文字的渲染方式：固定字色、同色深字，或跟随壁纸逐块挑对比度高的。
({Color? color, bool tinted, Color Function(Color, double)? readable})
scheduleText(LocalTerm term, Brightness brightness) {
  final tone = TextTone.of(term.appearance['text']);
  final tint = followsWallpaper(term, brightness, 'text');
  return (
    color: tone.color,
    tinted: tone == TextTone.tinted,
    readable: tint == null
        ? null
        : (card, opacity) =>
              readableText(card, opacity, tint.backdrop, tintedTextColor(card)),
  );
}

/// 文字颜色或课程块颜色（[key] 为 `text` / `color`）没手动选、或选了「跟随壁纸」时返回取色结果。
WallpaperTint? followsWallpaper(
  LocalTerm term,
  Brightness brightness,
  String key,
) {
  final stored = term.appearance[key];
  if (stored != null && stored != wallpaperChoice) return null;
  return WallpaperTint.of(term, brightness);
}

/// 「跟随壁纸」存进课表外观的值，文字颜色和课程块颜色共用。
const wallpaperChoice = 'auto';

/// 跟随壁纸时整套课程配色（周视图、单日视图、详情弹层一致），否则为空用默认配色。
List<Color>? wallpaperCoursePalette(LocalTerm? term, Brightness brightness) {
  if (term == null) return null;
  return followsWallpaper(
    term,
    brightness,
    'color',
  )?.harmonize(gugaCoursePalette);
}

/// 课表页背后的底：图片（叠一层遮罩）或纯色。
class ScheduleBackdrop extends StatelessWidget {
  const ScheduleBackdrop({
    super.key,
    required this.store,
    required this.term,
    required this.child,
    this.mask,
  });
  final WorkspaceStore store;
  final LocalTerm term;
  final Widget child;

  /// 拖动遮罩滑块时的临时值。
  final double? mask;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final kind = term.appearance['background'],
        image = term.appearance['image'];
    final base = Theme.of(context).scaffoldBackgroundColor;
    // 深色模式下背景固定为深色底，纯色和图片都不生效。
    if (dark || kind != '图片' || image is! String) {
      return ColoredBox(
        color: dark ? base : scheduleBackgrounds[kind] ?? base,
        child: child,
      );
    }
    final veil =
        mask ?? WallpaperTint.of(term, Brightness.light)?.mask ?? defaultMask;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: base,
        image: DecorationImage(
          image: FileImage(File('${backgroundDir(store).path}/$image')),
          fit: BoxFit.cover,
          colorFilter: ColorFilter.mode(
            Colors.white.withValues(alpha: veil),
            BlendMode.srcATop,
          ),
          onError: (_, _) {},
        ),
      ),
      child: child,
    );
  }
}

/// 「课表外观」：上方是缩小的真实课表，背景、颜色、字号、行高的改动都实时反映。
class AppearancePage extends StatefulWidget {
  const AppearancePage({
    super.key,
    required this.store,
    required this.timetable,
    required this.guard,
  });
  final WorkspaceStore store;

  /// 课表页提供的课表本体（不含背景），opacity 为拖动中的透明度。
  final Widget Function(PageController controller, double? opacity) timetable;
  final Future<void> Function(Future<void> Function()) guard;

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  WorkspaceStore get store => widget.store;
  LocalTerm get term => store.book.active;
  double? mask, opacity;
  late final pages = PageController(
    initialPage: () {
      final start = term.start, today = schoolToday();
      final days = DateTime.utc(
        today.year,
        today.month,
        today.day,
      ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
      return (days ~/ 7).clamp(0, term.weeks - 1);
    }(),
  );

  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  Future<void> edit(void Function(Json) change) =>
      widget.guard(() => store.change((b) => change(b.active.appearance)));

  /// 其他课表（含存档）还用着这张图时不删文件。
  void dropImage(String? name) {
    if (name == null ||
        store.book.tables.any((t) => t.appearance['image'] == name)) {
      return;
    }
    File('${backgroundDir(store).path}/$name').delete().ignore();
  }

  Future<void> pickImage() async {
    final pick = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = pick?.files.single.path;
    if (path == null || !mounted) return;
    final dir = await backgroundDir(store).create(recursive: true);
    final dot = path.lastIndexOf('.');
    final name = '${localId()}${dot < 0 ? '' : path.substring(dot)}';
    final copy = await File(path).copy('${dir.path}/$name');
    final tint = await extractWallpaper(copy);
    final old = term.appearance['image'] as String?;
    // 换图后遮罩和文字颜色回到跟随新图，旧图下手选的字色在新图上不一定读得清；
    // 课程块颜色是审美选择，保留。
    await edit((a) {
      a['image'] = name;
      a['background'] = '图片';
      a['palette'] = tint.palette;
      a['average'] = tint.average;
      a.remove('mask');
      a.remove('text');
    });
    dropImage(old);
  }

  Future<void> removeImage() async {
    final old = term.appearance['image'] as String?;
    await edit((a) {
      for (final k in const [
        'image',
        'mask',
        'background',
        'palette',
        'average',
      ]) {
        a.remove(k);
      }
    });
    dropImage(old);
  }

  /// 有壁纸时多一个「跟随壁纸」；没手动选过就算选中它。
  Future<void> pick(
    BuildContext context, {
    required String key,
    required String title,
    required List<(String label, String value, Widget? dot)> options,
  }) async {
    final tint = WallpaperTint.of(term, Brightness.light);
    final all = [
      if (tint != null) ('跟随壁纸（自动）', wallpaperChoice, _PaletteDot(tint)),
      ...options,
    ];
    final stored = term.appearance[key] as String?;
    final current = all
        .where((o) => o.$2 == (stored ?? all.first.$2))
        .firstOrNull;
    final picked = await showIosActions(
      context,
      title: title,
      actions: [for (final o in all) o.$1],
      selected: current?.$1,
      leading: {
        for (final o in all)
          if (o.$3 != null) o.$1: o.$3!,
      },
    );
    final option = all.where((o) => o.$1 == picked).firstOrNull;
    if (option != null) await edit((a) => a[key] = option.$2);
  }

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context), scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final a = term.appearance;
        double value(String key, double fallback) =>
            (a[key] as num?)?.toDouble() ?? fallback;
        final image = a['image'] as String?;
        final tint = WallpaperTint.of(term, Brightness.light);
        final selected = a['background'] == '图片' && image != null
            ? '图片'
            : scheduleBackgrounds.containsKey(a['background'])
            ? a['background'] as String
            : '默认';
        final tone = TextTone.of(a['text']);
        final color = ScheduleColorOption.fromStorage(a['color'] as String?);
        final size = MediaQuery.sizeOf(context);
        final width = size.width - 32;
        return Scaffold(
          backgroundColor: ios.page,
          appBar: AppBar(
            title: const Text('课表外观'),
            backgroundColor: ios.page,
            scrolledUnderElevation: 0,
          ),
          body: ListView(
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom + 24,
            ),
            children: [
              const IosHeader('实时预览'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: SizedBox(
                    width: width,
                    height: width * .95,
                    // 按整屏尺寸排版后整体缩小、只露上半部分，背景图取景和课表页一致。
                    child: FittedBox(
                      fit: BoxFit.fitWidth,
                      alignment: Alignment.topCenter,
                      clipBehavior: Clip.hardEdge,
                      child: SizedBox(
                        width: size.width,
                        height: size.height,
                        child: IgnorePointer(
                          child: MediaQuery.removePadding(
                            context: context,
                            removeTop: true,
                            removeBottom: true,
                            child: ScheduleBackdrop(
                              store: store,
                              term: term,
                              mask: mask,
                              child: widget.timetable(pages, opacity),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              IosGroup(
                header: '背景',
                footer: dark
                    ? '深色模式下背景固定为深色，颜色不跟随壁纸。'
                    : image == null
                    ? '图片会复制到咕嘎自己的目录，不依赖相册里的原图。'
                    : '课程块和文字默认跟随壁纸取色，也可以在下面手动指定。',
                children: [
                  IgnorePointer(
                    ignoring: dark,
                    child: Opacity(
                      opacity: dark ? .4 : 1,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(6, 14, 6, 12),
                        child: Row(
                          children: [
                            _Choice(
                              label: '图片',
                              selected: selected == '图片',
                              onTap: image == null
                                  ? () => widget.guard(pickImage)
                                  : () => edit((a) => a['background'] = '图片'),
                              child: image == null
                                  ? Icon(
                                      Icons.add_photo_alternate_rounded,
                                      color: ios.secondary,
                                      size: 20,
                                    )
                                  : Image.file(
                                      File(
                                        '${backgroundDir(store).path}/$image',
                                      ),
                                      fit: BoxFit.cover,
                                      cacheWidth: 120,
                                      errorBuilder: (_, _, _) =>
                                          const SizedBox.shrink(),
                                    ),
                            ),
                            _Choice(
                              label: '默认',
                              selected: selected == '默认',
                              color: Theme.of(context).scaffoldBackgroundColor,
                              onTap: () => edit((a) => a.remove('background')),
                            ),
                            for (final e in scheduleBackgrounds.entries)
                              _Choice(
                                label: e.key,
                                selected: selected == e.key,
                                color: e.value,
                                onTap: () =>
                                    edit((a) => a['background'] = e.key),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (!dark) ...[
                    IosRow(
                      icon: Icons.photo_rounded,
                      tint: const Color(0xFF30C15B),
                      title: image == null ? '从相册选择图片' : '更换图片',
                      chevron: true,
                      onTap: () => widget.guard(pickImage),
                    ),
                    if (tint != null)
                      IosRow(
                        key: const ValueKey('guga-wallpaper-palette'),
                        title: '壁纸取色',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final c in tint.swatches)
                              Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: _Dot(color: c, size: 20),
                              ),
                          ],
                        ),
                      ),
                    if (image != null) ...[
                      IosSliderRow(
                        title: '图片遮罩',
                        value: tint?.mask ?? value('mask', defaultMask),
                        min: 0,
                        max: .8,
                        divisions: 16,
                        label: (v) => '${(v * 100).round()}%',
                        onChanged: (v) => setState(() => mask = v),
                        onChangeEnd: (v) async {
                          await edit((a) => a['mask'] = v);
                          if (mounted) setState(() => mask = null);
                        },
                      ),
                      IosRow(
                        title: '移除图片',
                        titleColor: scheme.error,
                        chevron: false,
                        onTap: removeImage,
                      ),
                    ],
                  ],
                ],
              ),
              IosGroup(
                header: '课程块',
                children: [
                  IosRow(
                    key: const ValueKey('guga-appearance-color'),
                    title: '课程块颜色',
                    value:
                        followsWallpaper(term, Brightness.light, 'color') !=
                            null
                        ? '跟随壁纸'
                        : color == ScheduleColorOption.theme
                        ? '默认'
                        : color.label,
                    chevron: true,
                    onTap: () => pick(
                      context,
                      key: 'color',
                      title: '课程块颜色',
                      options: [
                        for (final o in ScheduleColorOption.values)
                          (
                            o == ScheduleColorOption.theme
                                ? '默认（按课程配色）'
                                : o.label,
                            o.name,
                            null,
                          ),
                      ],
                    ),
                  ),
                  IosSliderRow(
                    title: '课程块透明度',
                    value: value('opacity', .55),
                    min: .1,
                    max: 1,
                    divisions: 18,
                    label: (v) => '${(v * 100).round()}%',
                    onChanged: (v) => setState(() => opacity = v),
                    onChangeEnd: (v) async {
                      await edit((a) => a['opacity'] = v);
                      if (mounted) setState(() => opacity = null);
                    },
                  ),
                  IosSliderRow(
                    title: '每节课高度',
                    value: value('height', defaultSlotHeight),
                    min: 55,
                    max: 120,
                    divisions: 65,
                    label: (v) => '${v.round()}',
                    onChangeEnd: (v) => edit((a) => a['height'] = v),
                  ),
                ],
              ),
              IosGroup(
                header: '文字',
                children: [
                  IosRow(
                    key: const ValueKey('guga-appearance-text'),
                    title: '课表文字颜色',
                    value:
                        followsWallpaper(term, Brightness.light, 'text') != null
                        ? '跟随壁纸'
                        : tone == TextTone.auto
                        ? TextTone.white.short
                        : tone.short,
                    chevron: true,
                    onTap: () => pick(
                      context,
                      key: 'text',
                      title: '课表文字颜色',
                      options: [
                        for (final t in TextTone.values)
                          if (t != TextTone.auto) (t.label, t.name, t.dot),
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
                    onChangeEnd: (v) => edit((a) => a['font'] = v),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              IosGroup(
                children: [
                  IosRow(
                    title: '恢复显示默认值',
                    titleColor: scheme.primary,
                    chevron: false,
                    // 只还原颜色、字号和尺寸，背景图和取色结果保留。
                    onTap: () => edit((a) {
                      for (final k in const [
                        'font',
                        'height',
                        'text',
                        'color',
                        'opacity',
                        'mask',
                      ]) {
                        a.remove(k);
                      }
                    }),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 课表文字颜色。深色彩字压在各色课程块上会打架，彩色只留浅色系；
/// 旧版存的橙 / 蓝 / 绿 / 紫换成对应的浅色，「深色」即深灰。
/// [auto] 跟随壁纸，没有壁纸时按白色显示；没选过时有壁纸就跟随，没有就是白色。
enum TextTone {
  white('白色', '白色', null),
  auto('跟随壁纸（自动）', '跟随壁纸', null),
  tinted('同色深字', '同色深字', null),
  dark('深灰', '深灰', Color(0xFF1F2937)),
  cream('奶黄', '奶黄', Color(0xFFFFF1CC)),
  sky('浅蓝', '浅蓝', Color(0xFFD6E8FF)),
  mint('薄荷', '薄荷', Color(0xFFD3F5E3)),
  lilac('浅紫', '浅紫', Color(0xFFECE3FF));

  const TextTone(this.label, this.short, this.color);
  final String label, short;

  /// 固定字色；白色交给课表默认，同色深字和跟随壁纸由课表按每门课计算。
  final Color? color;

  static TextTone of(Object? stored) => switch (stored) {
    'orange' => cream,
    'blue' => sky,
    'green' => mint,
    'purple' => lilac,
    final String name =>
      values.where((t) => t.name == name).firstOrNull ?? white,
    _ => white,
  };

  Widget get dot => this == tinted
      ? const _Dot(
          gradient: SweepGradient(
            colors: [
              Color(0xFF1C3A6B),
              Color(0xFF6B3F00),
              Color(0xFF0B5A2A),
              Color(0xFF5A1E3B),
              Color(0xFF1C3A6B),
            ],
          ),
        )
      : _Dot(color: color ?? Colors.white);
}

/// 选项前的小圆点。
class _Dot extends StatelessWidget {
  const _Dot({this.color, this.gradient, this.size = 18});
  final Color? color;
  final Gradient? gradient;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color,
      gradient: gradient,
      border: Border.all(color: const Color(0x26000000)),
    ),
  );
}

/// 「跟随壁纸」选项的圆点：壁纸主色拼成一圈。
class _PaletteDot extends StatelessWidget {
  const _PaletteDot(this.tint);
  final WallpaperTint tint;

  @override
  Widget build(BuildContext context) => tint.swatches.length == 1
      ? _Dot(color: tint.swatches.single)
      : _Dot(
          gradient: SweepGradient(
            colors: [...tint.swatches, tint.swatches.first],
          ),
        );
}

/// 一个圆形选项：纯色或图片缩略图，选中时外圈描主色。
class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
    this.color,
    this.child,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? color;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context),
        primary = Theme.of(context).colorScheme.primary;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: IosPressable(
          pressedScale: .9,
          onTap: onTap,
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 44,
                height: 44,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? primary : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color ?? ios.page,
                    border: Border.all(color: ios.separator, width: .5),
                  ),
                  child: child == null ? null : SizedBox.expand(child: child),
                ),
              ),
              const SizedBox(height: 6),
              ExcludeSemantics(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : null,
                    color: selected ? primary : ios.secondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
