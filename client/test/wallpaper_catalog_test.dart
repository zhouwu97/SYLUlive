import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/config/wallpaper_catalog.dart';
import 'package:shenliyuan/providers/theme_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('竖屏预设保留离线默认图和两张可下载壁纸', () {
    expect(
      phonePresetWallpaperAssets,
      const ['morenbeijing.jpeg', 'wallpaper_custom_01.png', 'bg-mobile.webp'],
    );
  });

  test('旧偏好和新预设使用本机预览，原图不进入应用资源清单', () async {
    final assets =
        (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets();
    for (final name in downloadableWallpapers) {
      final preview = ThemeProvider.resolveBundledAssetPath(name);
      expect(ThemeProvider.resolveBundledAssetPath('assets/images/$name'),
          preview);
      expect(assets, contains(preview));
      expect(assets, isNot(contains('assets/images/$name')));
    }
  });

  test('横屏内置壁纸不重复默认背景', () {
    expect(
      landscapePresetWallpaperAssets,
      const [
        'tablet_default_landscape.png',
        'tablet_landscape_01.png',
        'tablet_landscape_02.png',
        'tablet_landscape_03.png',
        'tablet_landscape_04.png',
        'tablet_landscape_05.png',
        'tablet_landscape_06.png',
        'tablet_landscape_08.png',
      ],
    );
  });
}
