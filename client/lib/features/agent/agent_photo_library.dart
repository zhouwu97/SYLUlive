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

  @override
  Future<List<PhotoAlbum>> albums() async => [
        for (final p
            in await PhotoManager.getAssetPathList(type: RequestType.image))
          (
            id: p.id,
            name: p.isAll
                ? '最近项目'
                : p.name.isEmpty
                    ? '其他'
                    : p.name,
            count: await p.assetCountAsync,
            raw: p
          ),
      ];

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
