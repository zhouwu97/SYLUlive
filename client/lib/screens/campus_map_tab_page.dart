import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme_tokens.dart';
import '../widgets/app_page_background.dart';
import '../widgets/campus_map_image.dart';

class CampusMapTabPage extends StatefulWidget {
  const CampusMapTabPage({super.key});

  @override
  State<CampusMapTabPage> createState() => _CampusMapTabPageState();
}

class _CampusMapTabPageState extends State<CampusMapTabPage> {
  final _mapController = TransformationController();
  bool _orientationOverridden = false;
  bool _fullScreen = false;
  bool _changingOrientation = false;

  @override
  void dispose() {
    if (_orientationOverridden) {
      SystemChrome.setPreferredOrientations(const []);
    }
    if (_fullScreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _toggleLandscape() async {
    if (_changingOrientation) return;
    final landscape = !_orientationOverridden;
    final phone = MediaQuery.sizeOf(context).shortestSide < 600;
    final changeBars = _fullScreen || (landscape && phone);
    setState(() {
      _changingOrientation = true;
      _orientationOverridden = landscape;
      _fullScreen = landscape && phone;
    });
    _resetMap();
    try {
      await Future.wait([
        SystemChrome.setPreferredOrientations(
          landscape
              ? const [
                  DeviceOrientation.landscapeLeft,
                  DeviceOrientation.landscapeRight,
                ]
              : const [],
        ),
        if (changeBars)
          SystemChrome.setEnabledSystemUIMode(
            _fullScreen
                ? SystemUiMode.immersiveSticky
                : SystemUiMode.edgeToEdge,
          ),
      ]);
    } finally {
      if (mounted) setState(() => _changingOrientation = false);
    }
  }

  void _resetMap() => _mapController.value = Matrix4.identity();

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_fullScreen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _fullScreen) _toggleLandscape();
        },
        child: AppPageBackground(builder: _buildPage),
      );

  Widget _buildPage(BuildContext context) {
    final colors = AppThemeTokens.of(context);
    final phone = MediaQuery.sizeOf(context).shortestSide < 600;
    final reset = IconButton(
      tooltip: '复位地图',
      onPressed: _resetMap,
      icon: const Icon(Icons.restart_alt_rounded),
    );
    return Scaffold(
      backgroundColor: _fullScreen
          ? Colors.black
          : AppPageBackground.color(context, colors.background),
      appBar: _fullScreen
          ? null
          : AppBar(
              leading: const BackButton(),
              title: const Text('校园地图'),
              centerTitle: true,
              backgroundColor: Colors.transparent,
              foregroundColor: colors.appBarForeground,
              surfaceTintColor: Colors.transparent,
            ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            top: false,
            bottom: !_fullScreen,
            left: !_fullScreen,
            right: !_fullScreen,
            child: Column(
              children: [
                if (!_fullScreen)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Icon(Icons.pinch_rounded,
                            size: 18, color: colors.textSecondary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text('双指缩放 · 拖动查看',
                              style: TextStyle(
                                  fontSize: 13, color: colors.textSecondary)),
                        ),
                        reset,
                        IconButton(
                          tooltip: _orientationOverridden
                              ? '跟随系统旋转'
                              : phone
                                  ? '全屏查看'
                                  : '横屏查看',
                          onPressed:
                              _changingOrientation ? null : _toggleLandscape,
                          icon: Icon(_orientationOverridden
                              ? Icons.stay_current_portrait_rounded
                              : phone
                                  ? Icons.fullscreen_rounded
                                  : Icons.stay_current_landscape_rounded),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: InteractiveViewer(
                    transformationController: _mapController,
                    maxScale: 5,
                    boundaryMargin: const EdgeInsets.all(160),
                    child: const SizedBox.expand(child: CampusMapImage()),
                  ),
                ),
              ],
            ),
          ),
          if (_fullScreen)
            SafeArea(
              minimum: const EdgeInsets.all(8),
              child: Align(
                alignment: Alignment.topLeft,
                child: Material(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(24),
                  child: IconTheme(
                    data: const IconThemeData(color: Colors.white),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: '退出全屏',
                          onPressed:
                              _changingOrientation ? null : _toggleLandscape,
                          icon: const Icon(Icons.fullscreen_exit_rounded),
                        ),
                        reset,
                      ],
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
