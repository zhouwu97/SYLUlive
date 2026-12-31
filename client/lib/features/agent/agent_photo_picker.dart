import 'package:timetable/campus_theme.dart' show AppSheetHandle;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_bottom_sheet.dart';
import 'agent_motion.dart';
import '../../widgets/app_card.dart';

part 'agent_photo_library.dart';
part 'agent_photo_preview.dart';

/// 面板的出口：选好的照片，或改用相机、系统选择器。
sealed class PhotoPick {
  const PhotoPick();
}

class PickedPhotos extends PhotoPick {
  const PickedPhotos(this.items);
  final List<PhotoItem> items;
}

class PickWithCamera extends PhotoPick {
  const PickWithCamera();
}

class PickWithSystem extends PhotoPick {
  const PickWithSystem();
}

Future<PhotoPick?> showAgentPhotoPicker(
        BuildContext context, PhotoLibrary library, int limit,
        {bool single = false, String? accessHint}) =>
    showAppModalBottomSheet<PhotoPick>(
        glass: false,
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        builder: (_) => AgentPhotoPicker(
            library: library, limit: limit, single: single, accessHint: accessHint));

class AgentPhotoPicker extends StatefulWidget {
  const AgentPhotoPicker(
      {super.key,
      required this.library,
      required this.limit,
      this.accessHint,
      this.single = false});
  final PhotoLibrary library;
  final int limit;

  /// 只在本机识别一张照片：点一下就返回，没有拍照格和多选。
  final bool single;
  final String? accessHint;

  @override
  State<AgentPhotoPicker> createState() => _AgentPhotoPickerState();
}

class _AgentPhotoPickerState extends State<AgentPhotoPicker> {
  static const pageSize = 80;
  PhotoAccess? access;
  List<PhotoAlbum> albums = const [];
  PhotoAlbum? album;
  final items = <PhotoItem>[];
  final picked = <PhotoItem>[];
  final thumbs = <String, Future<Uint8List?>>{};
  bool loading = false, end = false, choosing = false;
  int page = 0;

  /// 换相册或刷新后，之前还没返回的分页结果作废。
  int ticket = 0;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    // 只有真正离开过 App 才触发，系统授权弹窗不算。
    lifecycle = AppLifecycleListener(onShow: refresh);
    open();
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<Uint8List?> thumb(PhotoItem item) => thumbs.putIfAbsent(
      item.id,
      () => widget.library
          .image(item, 240, 240, 80)
          .catchError((Object _) => null));

  Future<void> open() async {
    try {
      final state = await widget.library.access();
      if (!mounted) return;
      setState(() => access = state);
      if (state == PhotoAccess.denied) return;
      final recent = await widget.library.recent();
      if (!mounted) return;
      if (albums.isEmpty && recent != null) albums = [recent];
      await select(album ?? recent);
    } catch (_) {
      if (mounted) setState(() => access = PhotoAccess.denied);
      return;
    }
    await loadAlbums();
  }

  Future<void> loadAlbums() async {
    try {
      final list = await widget.library.albums();
      if (mounted) setState(() => albums = list);
    } catch (_) {
      // 相册列表读不到不影响选“全部图片”，下次切回时会再读。
    }
  }

  Future<void> select(PhotoAlbum? value) async {
    setState(() {
      ticket++;
      album = value;
      choosing = false;
      items.clear();
      page = 0;
      end = value == null;
      loading = false;
    });
    await more();
  }

  Future<void> more() async {
    final from = album;
    if (loading || end || from == null) return;
    loading = true;
    final turn = ticket;
    List<PhotoItem>? next;
    try {
      next = await widget.library.page(from, page, pageSize);
    } catch (_) {
      // 读取失败不当作到底，继续滑动时重试这一页。
    }
    if (!mounted || turn != ticket) return;
    setState(() {
      loading = false;
      if (next == null) return;
      // 翻页期间有新照片入库时，后面的照片会顺移，可能重复读到。
      final shown = {for (final item in items) item.id};
      items.addAll(next.where((item) => shown.add(item.id)));
      page++;
      // 插件会跳过文件已不存在的记录，不足一页不代表到底。
      end = next.isEmpty;
    });
  }

  /// 切出去存图再回来时重读已加载的部分，已选照片和滚动位置不变。
  Future<void> refresh() async {
    final from = album;
    if (from == null) return;
    final turn = ++ticket;
    loading = true;
    final pages = page == 0 ? 1 : page;
    List<PhotoItem>? next;
    try {
      next = await widget.library.page(from, 0, pages * pageSize);
    } catch (_) {
      // 保留原来的列表。
    }
    if (!mounted || turn != ticket) return;
    setState(() {
      loading = false;
      if (next == null) return;
      items
        ..clear()
        ..addAll(next);
      page = pages;
      end = next.isEmpty;
    });
    await loadAlbums();
  }

  void toggle(PhotoItem item) {
    if (widget.single) {
      Navigator.pop(context, PickedPhotos([item]));
      return;
    }
    final at = picked.indexWhere((p) => p.id == item.id);
    if (at < 0 && picked.length >= widget.limit) {
      HapticFeedback.heavyImpact();
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => at < 0 ? picked.add(item) : picked.removeAt(at));
  }

  void done() => Navigator.pop(context, PickedPhotos(List.of(picked)));

  Future<void> preview(int index) async {
    final finished = await Navigator.of(context).push<bool>(MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _PhotoPreview(
            items: List.of(items),
            start: index,
            library: widget.library,
            thumb: thumb,
            order: (item) => picked.indexWhere((p) => p.id == item.id),
            full: () => picked.length >= widget.limit,
            count: () => picked.length,
            toggle: toggle)));
    if (finished == true && mounted) done();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return DraggableScrollableSheet(
        expand: false,
        initialChildSize: widget.single ? .86 : .58,
        minChildSize: .3,
        snap: true,
        snapSizes: [widget.single ? .86 : .58],
        builder: (_, scroll) => Material(
            color: t.card,
            clipBehavior: Clip.antiAlias,
            shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
            child: Stack(children: [
              NotificationListener<ScrollUpdateNotification>(
                  onNotification: (n) {
                    if (n.metrics.extentAfter < 900) more();
                    return false;
                  },
                  child: CustomScrollView(controller: scroll, slivers: [
                    SliverPersistentHeader(
                        pinned: true, delegate: _Header(header(t))),
                    ...body(t),
                  ])),
              if (choosing) ...[
                Positioned.fill(
                    top: _Header.height,
                    child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => choosing = false))),
                Positioned(
                    top: _Header.height,
                    left: 12,
                    width: 248,
                    child: albumMenu(t)),
              ],
            ])));
  }

  Widget header(AppThemeTokens t) => ColoredBox(
      color: t.card,
      child: Column(children: [
        const SizedBox(height: 8),
        const AppSheetHandle(),
        Expanded(
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(children: [
                  Expanded(
                      child: album == null
                          ? Text('照片',
                              style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: t.textPrimary))
                          : Align(
                              alignment: Alignment.centerLeft,
                              child: AiPressable(
                                  tooltip: '切换相册',
                                  onTap: () =>
                                      setState(() => choosing = !choosing),
                                  child: SizedBox(
                                      height: 44,
                                      child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Flexible(
                                                child: Text(album!.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                        fontSize: 16,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: t.textPrimary))),
                                            const SizedBox(width: 2),
                                            Icon(
                                                Icons
                                                    .keyboard_arrow_down_rounded,
                                                size: 20,
                                                color: t.textSecondary)
                                          ]))))),
                  if (widget.single)
                    IconButton(
                        tooltip: '关闭相册',
                        style: IconButton.styleFrom(
                            backgroundColor: t.surfaceMuted,
                            foregroundColor: t.textSecondary,
                            minimumSize: const Size.square(36)),
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded, size: 20))
                  else if (access != PhotoAccess.denied) ...[
                    Text(
                        picked.length >= widget.limit
                            ? '已选满'
                            : '还能选 ${widget.limit - picked.length} 张',
                        style: TextStyle(fontSize: 13, color: t.textSecondary)),
                    const SizedBox(width: 12),
                    AiPressable(
                        tooltip: '添加所选照片',
                        onTap: picked.isEmpty ? null : done,
                        child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            height: 34,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                                color: picked.isEmpty
                                    ? t.surfaceMuted
                                    : t.primaryFill,
                                borderRadius: BorderRadius.circular(17)),
                            child: Text('添加',
                                style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: picked.isEmpty
                                        ? t.textTertiary
                                        : t.onPrimaryFill))))
                  ]
                ])))
      ]));

  Widget albumMenu(AppThemeTokens t) => AppCard(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 300),
          child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 6),
              children: [
                for (final a in albums)
                  AiPressable(
                      onTap: () => select(a),
                      child: Container(
                          height: 46,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          color: Colors.transparent,
                          child: Row(children: [
                            Expanded(
                                child: Text(a.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: a.id == album?.id
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        color: a.id == album?.id
                                            ? t.primary
                                            : t.textPrimary))),
                            const SizedBox(width: 8),
                            Text('${a.count}',
                                style: TextStyle(
                                    fontSize: 13, color: t.textSecondary))
                          ])))
              ])));

  List<Widget> body(AppThemeTokens t) {
    if (access == null) {
      return const [
        SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2.4)))
      ];
    }
    if (access == PhotoAccess.denied) {
      return [SliverFillRemaining(hasScrollBody: false, child: denied(t))];
    }
    final lead = widget.single ? 0 : 1;
    return [
      if (widget.single)
        SliverToBoxAdapter(
            child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text('选一张拍到二维码的照片，点一下就识别',
                    style: TextStyle(fontSize: 13, color: t.textSecondary)))),
      if (access == PhotoAccess.limited)
        SliverToBoxAdapter(
            child: AiPressable(
                onTap: () async {
                  await widget.library.manageLimited();
                  if (mounted) await open();
                },
                child: Container(
                    margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                        color: t.surfaceMuted,
                        borderRadius: BorderRadius.circular(12)),
                    child: Row(children: [
                      Expanded(
                          child: Text('只显示你允许访问的照片',
                              style: TextStyle(
                                  fontSize: 13, color: t.textSecondary))),
                      Text('添加更多',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: t.primary))
                    ])))),
      SliverPadding(
          padding: EdgeInsets.only(
              bottom: MediaQuery.viewPaddingOf(context).bottom + 24),
          sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: widget.single ? 3 : 4,
                  mainAxisSpacing: 2,
                  crossAxisSpacing: 2),
              itemCount: items.length + lead,
              itemBuilder: (_, i) {
                if (i < lead) return camera(t);
                final item = items[i - lead];
                final order = picked.indexWhere((p) => p.id == item.id);
                return _PhotoTile(
                    key: ValueKey(item.id),
                    thumb: thumb(item),
                    order: order,
                    dim: order < 0 && picked.length >= widget.limit,
                    tap: () => toggle(item),
                    single: widget.single,
                    preview: () => preview(i - 1));
              })),
      if (end && items.isEmpty)
        SliverToBoxAdapter(
            child: Text('这个相册里没有照片',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: t.textSecondary))),
    ];
  }

  Widget camera(AppThemeTokens t) => Semantics(
      button: true,
      child: GestureDetector(
          onTap: () => Navigator.pop(context, const PickWithCamera()),
          child: ColoredBox(
              color: t.surfaceMuted,
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.photo_camera_outlined,
                        size: 26, color: t.textPrimary),
                    const SizedBox(height: 4),
                    Text('拍照',
                        style: TextStyle(fontSize: 12, color: t.textSecondary))
                  ]))));

  Widget denied(AppThemeTokens t) => Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 32),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text('还不能读取照片',
            style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: t.textPrimary)),
        const SizedBox(height: 6),
        Text(widget.accessHint ?? (widget.single ? '照片只在本机识别，不会上传' : '只有你选中的照片会发给校园助手'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: t.textSecondary)),
        const SizedBox(height: 18),
        FilledButton(
            style: FilledButton.styleFrom(
                minimumSize: const Size(160, 44),
                shape: const StadiumBorder(),
                backgroundColor: t.primaryFill,
                foregroundColor: t.onPrimaryFill),
            onPressed: () async {
              await widget.library.openSettings();
              if (mounted) Navigator.pop(context);
            },
            child: const Text('去设置开启')),
        const SizedBox(height: 4),
        TextButton(
            style: TextButton.styleFrom(foregroundColor: t.textSecondary),
            onPressed: () => Navigator.pop(context, const PickWithSystem()),
            child: const Text('用系统相册选择'))
      ]));
}

class _Header extends SliverPersistentHeaderDelegate {
  const _Header(this.child);
  static const height = 62.0;
  final Widget child;
  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) =>
      child;
  @override
  bool shouldRebuild(_Header oldDelegate) => true;
}
