import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../utils/campus_asset_preloader.dart';

class CampusMapTabPage extends StatefulWidget {
  const CampusMapTabPage({super.key});

  @override
  State<CampusMapTabPage> createState() => _CampusMapTabPageState();
}

class _CampusMapTabPageState extends State<CampusMapTabPage> {
  static const _locationChannel = MethodChannel('shenliyuan/campus_location');
  static const _mapAspectRatio = 2132 / 1274;
  static const _markerSize = 18.0;
  // 校园手绘图与卫星底图上可以对应的地标。坐标为 GCJ-02。
  static const _landmarks = [
    (name: '北门', latitude: 41.729891, longitude: 123.490127),
    (name: '图书馆', latitude: 41.726731, longitude: 123.491369),
    (name: '南门', latitude: 41.723752, longitude: 123.492242),
    (name: '龙翔体育场', latitude: 41.726671, longitude: 123.496093),
    (name: '琴湖', latitude: 41.728608, longitude: 123.495357),
    (name: '艺帆馆', latitude: 41.728014, longitude: 123.498794),
  ];
  // 1600 × 956 校准图的校园边界，遮罩排除图例和校园外插画。
  static final _campusOutline = Path()
    ..addPolygon(const [
      Offset(18, 160),
      Offset(908, 160),
      Offset(913, 257),
      Offset(1008, 257),
      Offset(1010, 158),
      Offset(1578, 158),
      Offset(1580, 365),
      Offset(596, 706),
      Offset(440, 766),
      Offset(309, 708),
      Offset(312, 449),
      Offset(247, 398),
      Offset(166, 388),
      Offset(119, 277),
    ], true);
  late final TransformationController _mapController;
  bool _orientationOverridden = false;
  bool _changingOrientation = false;
  bool _locating = false;
  String? _locationMessage;
  ({double latitude, double longitude, double accuracy})? _location;

  bool get _supportsLocation =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    _mapController = TransformationController();
  }

  @override
  void dispose() {
    if (_locating) unawaited(_locationChannel.invokeMethod<void>('cancel'));
    if (_orientationOverridden) {
      SystemChrome.setPreferredOrientations(const []);
    }
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _toggleLandscape() async {
    if (_changingOrientation) return;
    final useLandscape = !_orientationOverridden;
    setState(() {
      _changingOrientation = true;
      // 在请求完成前离开页面也必须恢复 App 默认的系统旋转策略。
      _orientationOverridden = useLandscape;
    });
    try {
      await SystemChrome.setPreferredOrientations(
        useLandscape
            ? const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]
            : const [],
      );
    } finally {
      if (mounted) setState(() => _changingOrientation = false);
    }
  }

  void _resetMap() => _mapController.value = Matrix4.identity();

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _location = null;
      _locationMessage = null;
    });
    try {
      final result = await _locationChannel.invokeMapMethod<String, double>(
        'locate',
      );
      if (!mounted) return;
      final latitude = result?['latitude'];
      final longitude = result?['longitude'];
      final accuracy = result?['accuracy'];
      if (latitude == null ||
          longitude == null ||
          accuracy == null ||
          !latitude.isFinite ||
          !longitude.isFinite ||
          !accuracy.isFinite ||
          accuracy < 0) {
        setState(() => _locationMessage = '暂时无法取得位置，请重试。');
      } else {
        setState(() {
          _location =
              (latitude: latitude, longitude: longitude, accuracy: accuracy);
        });
        _resetMap();
      }
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() => _locationMessage = switch (error.code) {
            'denied' => '请在系统设置中允许沈理校园访问位置信息。',
            'disabled' => '请开启手机的定位服务，再点一次我的位置。',
            'cancelled' => '定位已取消，点我的位置重试。',
            _ => '暂时无法取得位置，请到开阔处重试。',
          });
    } on MissingPluginException {
      if (mounted) setState(() => _locationMessage = '当前版本无法获取位置。');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  ({Offset position, String? landmark})? _projectLocation(
    double latitude,
    double longitude,
    double accuracy,
  ) {
    if (accuracy > 100 ||
        (latitude - 41.728).abs() > .02 ||
        (longitude - 123.494).abs() > .02) {
      return null;
    }
    // 校准使用 GCJ-02，原始 WGS84 坐标用于打开高德链接。
    final x = longitude - 105;
    final y = latitude - 35;
    final wave =
        (20 * math.sin(6 * x * math.pi) + 20 * math.sin(2 * x * math.pi)) *
            2 /
            3;
    final latOffset = -100 +
        2 * x +
        3 * y +
        .2 * y * y +
        .1 * x * y +
        .2 * math.sqrt(x.abs()) +
        wave +
        (20 * math.sin(y * math.pi) + 40 * math.sin(y * math.pi / 3)) * 2 / 3 +
        (160 * math.sin(y * math.pi / 12) + 320 * math.sin(y * math.pi / 30)) *
            2 /
            3;
    final lonOffset = 300 +
        x +
        2 * y +
        .1 * x * x +
        .1 * x * y +
        .1 * math.sqrt(x.abs()) +
        wave +
        (20 * math.sin(x * math.pi) + 40 * math.sin(x * math.pi / 3)) * 2 / 3 +
        (150 * math.sin(x * math.pi / 12) + 300 * math.sin(x * math.pi / 30)) *
            2 /
            3;
    final radians = latitude * math.pi / 180;
    final sin = math.sin(radians);
    const radius = 6378245.0;
    const eccentricitySquared = .006693421622965943;
    final magic = 1 - eccentricitySquared * sin * sin;
    final root = math.sqrt(magic);
    final gcjLatitude = latitude +
        latOffset *
            180 /
            (radius * (1 - eccentricitySquared) / (magic * root) * math.pi);
    final gcjLongitude = longitude +
        lonOffset * 180 / (radius / root * math.cos(radians) * math.pi);

    // 用六个地标拟合卫星底图到手绘图的仿射变换，保留校区朝向。
    final eastPixels = (gcjLongitude - 123.493886) * 87000;
    final southPixels = (41.727829 - gcjLatitude) * 116150;
    final mapPoint = Offset(
      780.09 + .73677 * eastPixels - .18295 * southPixels,
      378.74 + .15389 * eastPixels + .70735 * southPixels,
    );
    if (!_campusOutline.contains(mapPoint)) return null;

    String? nearby;
    var nearest = 160.0 * 160;
    for (final landmark in _landmarks) {
      final north = (gcjLatitude - landmark.latitude) * 111200;
      final east =
          (gcjLongitude - landmark.longitude) * 111200 * math.cos(radians);
      final squaredDistance = north * north + east * east;
      if (squaredDistance < nearest) {
        nearest = squaredDistance;
        nearby = landmark.name;
      }
    }
    return (
      position: Offset(mapPoint.dx / 1600, mapPoint.dy / 956),
      landmark: nearby,
    );
  }

  Future<void> _openLocationInAmap(double longitude, double latitude) async {
    final uri = Uri.https('uri.amap.com', '/marker', {
      'position': '$longitude,$latitude',
      'name': '我的位置',
      'coordinate': 'wgs84',
      'callnative': '1',
      'src': 'sylulive',
    });
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } on PlatformException {
      // The in-app position remains available if Android cannot open the link.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('暂时无法打开高德地图。')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF111315) : const Color(0xFFFAF8F4);
    final location = _location;
    final projected = location == null
        ? null
        : _projectLocation(
            location.latitude, location.longitude, location.accuracy);
    final nearby = projected?.landmark;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        leading: const BackButton(),
        title: const Text('校园地图'),
        centerTitle: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: bgColor,
        surfaceTintColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : const Color(0xFF20212B),
        actions: [
          if (_supportsLocation)
            IconButton(
              tooltip: '我的位置',
              icon: const Icon(Icons.my_location),
              onPressed: _locating ? null : _locate,
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            children: [
              if (_locating)
                const LinearProgressIndicator(semanticsLabel: '正在定位')
              else if (_locationMessage case final String message)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Semantics(liveRegion: true, child: Text(message)),
                )
              else if (location != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (nearby != null)
                        Text('附近地标 · $nearby',
                            style: Theme.of(context).textTheme.titleSmall),
                      Text(
                        projected != null
                            ? '蓝点表示校园图上的估算位置'
                            : location.accuracy > 100
                                ? '定位精度较低，暂不在图上标点'
                                : '当前位置超出校园图定位范围',
                      ),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          '纬度 ${location.latitude.toStringAsFixed(5)}，'
                          '经度 ${location.longitude.toStringAsFixed(5)}'
                          ' · 精度约 ${location.accuracy.ceil()} 米',
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => _openLocationInAmap(
                            location.longitude,
                            location.latitude,
                          ),
                          child: const Text('在高德查看当前位置'),
                        ),
                      ),
                    ],
                  ),
                ),
              Row(
                children: [
                  Icon(
                    Icons.pinch_rounded,
                    size: 18,
                    color: isDark ? Colors.white54 : Colors.black54,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '双指缩放 · 拖动查看',
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                  const Spacer(),
                  Tooltip(
                    message: '复位地图',
                    child: IconButton(
                      onPressed: _resetMap,
                      icon: const Icon(Icons.restart_alt_rounded),
                    ),
                  ),
                  Tooltip(
                    message: _orientationOverridden ? '跟随系统旋转' : '横屏查看',
                    child: IconButton(
                      onPressed: _changingOrientation ? null : _toggleLandscape,
                      icon: Icon(
                        _orientationOverridden
                            ? Icons.stay_current_portrait_rounded
                            : Icons.stay_current_landscape_rounded,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E2226) : Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : const Color(0xFFE2EFEA),
                    ),
                  ),
                  child: InteractiveViewer(
                    transformationController: _mapController,
                    minScale: 1,
                    maxScale: 5,
                    panEnabled: true,
                    scaleEnabled: true,
                    boundaryMargin: const EdgeInsets.all(160),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: AspectRatio(
                        aspectRatio: _mapAspectRatio,
                        child: Image(
                          image: CampusAssetPreloader.mapImage,
                          fit: BoxFit.contain,
                          gaplessPlayback: true,
                          filterQuality: FilterQuality.medium,
                          frameBuilder: (context, child, frame, wasSync) {
                            if (!wasSync && frame == null) {
                              return _MapLoadingPlaceholder(isDark: isDark);
                            }
                            return _mapWithMarker(
                              AnimatedOpacity(
                                opacity: 1,
                                duration: const Duration(milliseconds: 180),
                                child: child,
                              ),
                              projected?.position,
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _mapWithMarker(Widget image, Offset? marker) {
    if (marker == null) return image;

    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        fit: StackFit.expand,
        children: [
          image,
          Positioned(
            left: marker.dx * constraints.maxWidth - _markerSize / 2,
            top: marker.dy * constraints.maxHeight - _markerSize / 2,
            child: IgnorePointer(
              child: Semantics(
                label: '我的位置（校园图估算）',
                child: AnimatedBuilder(
                  animation: _mapController,
                  builder: (context, child) => Transform.scale(
                    scale: 1 / _mapController.value.getMaxScaleOnAxis(),
                    child: child,
                  ),
                  child: Container(
                    width: _markerSize,
                    height: _markerSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF1565C0),
                      border: Border.all(color: Colors.white, width: 2.5),
                      boxShadow: const [
                        BoxShadow(color: Colors.black54, blurRadius: 4),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MapLoadingPlaceholder extends StatelessWidget {
  const _MapLoadingPlaceholder({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 2132 / 1274,
      child: ColoredBox(
        color: isDark ? const Color(0xFF202529) : const Color(0xFFF1F5F3),
        child: const Center(child: CircularProgressIndicator()),
      ),
    );
  }
}
