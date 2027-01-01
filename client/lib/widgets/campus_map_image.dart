import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../config/api_constants.dart';
import '../services/wallpaper_prefetch_service.dart';
import 'package:shenliyuan/theme/app_icons.dart';

Future<ImageProvider> _loadMap() async {
  final url = '${ApiConstants.appAssets}/map.png';
  if (kIsWeb) return NetworkImage(url);

  final dir = await getApplicationSupportDirectory();
  final file = File(path.join(dir.path, 'campus-map-v1.png'));
  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    followRedirects: false,
  ));
  try {
    // 和壁纸共用已验证文件、下载去重和临时文件清理，已缓存时不发请求。
    await WallpaperPrefetchService.downloadAndVerifyImage(dio, url, file.path);
    return FileImage(file);
  } finally {
    dio.close();
  }
}

class CampusMapImage extends StatefulWidget {
  const CampusMapImage({
    super.key,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.load = _loadMap,
  });

  final BoxFit fit;
  final Alignment alignment;
  final Future<ImageProvider> Function() load;

  @override
  State<CampusMapImage> createState() => _CampusMapImageState();
}

class _CampusMapImageState extends State<CampusMapImage> {
  late Future<ImageProvider> _image = widget.load();

  Widget _retry() => Center(
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('校园地图加载失败，请检查网络后重试', textAlign: TextAlign.center),
                FilledButton.icon(
                  onPressed: () => setState(() {
                    _image = widget.load();
                  }),
                  icon: const Icon(AppIcons.refresh),
                  label: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    const loading = Center(
      child: CircularProgressIndicator(semanticsLabel: '正在加载校园地图'),
    );
    return FutureBuilder<ImageProvider>(
      future: _image,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return loading;
        if (snapshot.hasError) return _retry();
        return Image(
          image: snapshot.requireData,
          semanticLabel: '沈阳理工大学校园平面图',
          fit: widget.fit,
          alignment: widget.alignment,
          filterQuality: FilterQuality.medium,
          frameBuilder: (_, child, frame, __) =>
              frame == null ? loading : child,
          errorBuilder: (_, __, ___) => _retry(),
        );
      },
    );
  }
}
