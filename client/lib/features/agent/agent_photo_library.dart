part of 'agent_photo_picker.dart';

enum PhotoAccess { granted, limited, denied }

typedef PhotoAlbum = ({String id, String name, int count, Object? raw});

class PhotoItem {
  const PhotoItem(this.id, this.width, this.height, [this.raw]);
  final String id;
  final int width, height;
  final Object? raw;
}

/// 选图面板只依赖这层，测试可换成内存相册。
abstract class PhotoLibrary {
  Future<PhotoAccess> access();
  Future<void> openSettings();
  Future<void> manageLimited();

  /// 全部图片。单独查询，不必等所有相册统计完才显示照片。
  Future<PhotoAlbum?> recent();
  Future<List<PhotoAlbum>> albums();
  Future<List<PhotoItem>> page(PhotoAlbum album, int page, int size);

  /// 重新编码为 JPEG，不带拍摄地点等元数据。
  Future<Uint8List?> image(PhotoItem item, int width, int height, int quality);
}

class SystemPhotoLibrary implements PhotoLibrary {
  const SystemPhotoLibrary();

  @override
  Future<PhotoAccess> access() async =>
      switch (await PhotoManager.requestPermissionExtend(
          requestOption: const PermissionRequestOption(
              androidPermission: AndroidPermission(
                  type: RequestType.image, mediaLocation: false)))) {
        PermissionState.authorized => PhotoAccess.granted,
        PermissionState.limited => PhotoAccess.limited,
        _ => PhotoAccess.denied,
      };

  @override
  Future<void> openSettings() => PhotoManager.openSetting();

  @override
  Future<void> manageLimited() =>
      PhotoManager.presentLimited(type: RequestType.image);

  /// 安卓不传条件时插件不排序，最新的照片会落在最后。迁移来的旧照片入库时间相同，再按修改时间排。
  /// 传条件后默认会排除查询之后入库和没有宽高的图片，两项都要关掉。iOS 不传条件就是最新在前。
  static final _newestFirst = FilterOptionGroup(
      imageOption: const FilterOption(
          sizeConstraint: SizeConstraint(ignoreSize: true)),
      createTimeCond: DateTimeCond.def().copyWith(ignore: true),
      orders: const [
        OrderOption(type: OrderOptionType.createDate),
        OrderOption(type: OrderOptionType.updateDate),
      ]);

  Future<List<AssetPathEntity>> _paths({bool onlyAll = false}) =>
      PhotoManager.getAssetPathList(
          type: RequestType.image,
          onlyAll: onlyAll,
          filterOption: defaultTargetPlatform == TargetPlatform.android
              ? _newestFirst
              : null);

  Future<PhotoAlbum> _album(AssetPathEntity p) async => (
        id: p.id,
        name: p.isAll
            ? '全部图片'
            : p.name.isEmpty
                ? '其他'
                : p.name,
        count: await p.assetCountAsync,
        raw: p
      );

  @override
  Future<PhotoAlbum?> recent() async {
    final all = (await _paths(onlyAll: true)).firstOrNull;
    return all == null ? null : _album(all);
  }

  @override
  Future<List<PhotoAlbum>> albums() async =>
      [for (final p in await _paths()) await _album(p)];

  @override
  Future<List<PhotoItem>> page(PhotoAlbum album, int page, int size) async => [
        for (final a in await (album.raw as AssetPathEntity)
            .getAssetListPaged(page: page, size: size))
          PhotoItem(a.id, a.orientatedWidth, a.orientatedHeight, a),
      ];

  @override
  Future<Uint8List?> image(
          PhotoItem item, int width, int height, int quality) =>
      (item.raw as AssetEntity).thumbnailDataWithSize(
          ThumbnailSize(width, height),
          quality: quality);
}

/// 普通照片长边 1280。手机截图和长图保留到 2400，避免通知里的小字糊掉。
({int width, int height}) photoSendSize(int width, int height) {
  final long = width > height ? width : height;
  final short = width > height ? height : width;
  final limit = short > 0 && long / short >= 1.9 ? 2400 : 1280;
  if (long <= limit) return (width: width, height: height);
  return (
    width: (width * limit / long).round(),
    height: (height * limit / long).round()
  );
}
