/// 预设壁纸目录配置
const List<String> phonePresetWallpaperAssets = [
  'morenbeijing.jpeg',
  'wallpaper_custom_01.png',
  'bg-mobile.webp',
];

// 旧版本将原图文件名写进了本机偏好，升级后仍能离线显示对应预览。
const downloadableWallpapers = {
  'wallpaper_custom_01.png',
  'tablet_default_landscape.png',
  'bg-mobile.webp',
};

String wallpaperThumbnail(String name) =>
    'assets/images/wallpaper_thumbs/${name.substring(0, name.lastIndexOf('.'))}.jpg';

const List<String> landscapePresetWallpaperAssets = [
  'tablet_default_landscape.png',
  'tablet_landscape_01.png',
  'tablet_landscape_02.png',
  'tablet_landscape_03.png',
  'tablet_landscape_04.png',
  'tablet_landscape_05.png',
  'tablet_landscape_06.png',
  'tablet_landscape_08.png',
];
