import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'features/workspaces/workspace.dart';
import 'ios.dart';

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
    final veil = mask ?? (term.appearance['mask'] as num?)?.toDouble() ?? .35;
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

/// 「课表背景」：上方是缩小的真实课表，选色、换图、拖滑块都实时反映。
class BackgroundPage extends StatefulWidget {
  const BackgroundPage({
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
  State<BackgroundPage> createState() => _BackgroundPageState();
}

class _BackgroundPageState extends State<BackgroundPage> {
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
    await File(path).copy('${dir.path}/$name');
    final old = term.appearance['image'] as String?;
    await edit((a) {
      a['image'] = name;
      a['background'] = '图片';
    });
    dropImage(old);
  }

  Future<void> removeImage() async {
    final old = term.appearance['image'] as String?;
    await edit((a) {
      a.remove('image');
      a.remove('mask');
      a.remove('background');
    });
    dropImage(old);
  }

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context), scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final a = term.appearance;
        final image = a['image'] as String?;
        final selected = a['background'] == '图片' && image != null
            ? '图片'
            : scheduleBackgrounds.containsKey(a['background'])
            ? a['background'] as String
            : '默认';
        final size = MediaQuery.sizeOf(context);
        final width = size.width - 32;
        return Scaffold(
          backgroundColor: ios.page,
          appBar: AppBar(
            title: const Text('课表背景'),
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
                children: [
                  Padding(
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
                                  File('${backgroundDir(store).path}/$image'),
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
                            onTap: () => edit((a) => a['background'] = e.key),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              IosGroup(
                header: '图片',
                footer: image == null ? '图片会复制到咕嘎自己的目录，不依赖相册里的原图。' : null,
                children: [
                  IosRow(
                    icon: Icons.photo_rounded,
                    tint: const Color(0xFF30C15B),
                    title: image == null ? '从相册选择' : '更换图片',
                    chevron: true,
                    onTap: () => widget.guard(pickImage),
                  ),
                  if (image != null) ...[
                    IosSliderRow(
                      title: '图片遮罩',
                      value: (a['mask'] as num?)?.toDouble() ?? .35,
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
              ),
              IosGroup(
                header: '课程块',
                children: [
                  IosSliderRow(
                    title: '课程块透明度',
                    value: (a['opacity'] as num?)?.toDouble() ?? .55,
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
                ],
              ),
            ],
          ),
        );
      },
    );
  }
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
