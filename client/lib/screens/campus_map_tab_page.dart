import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/campus_map_image.dart';

class CampusMapTabPage extends StatefulWidget {
  const CampusMapTabPage({super.key});

  @override
  State<CampusMapTabPage> createState() => _CampusMapTabPageState();
}

class _CampusMapTabPageState extends State<CampusMapTabPage> {
  late final TransformationController _mapController;
  bool _orientationOverridden = false;
  bool _changingOrientation = false;

  @override
  void initState() {
    super.initState();
    _mapController = TransformationController();
  }

  @override
  void dispose() {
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

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF111315) : const Color(0xFFFAF8F4);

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
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Icon(
                    Icons.pinch_rounded,
                    size: 18,
                    color: isDark ? Colors.white54 : Colors.black54,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '双指缩放 · 拖动查看',
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ),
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
                    boundaryMargin: const EdgeInsets.all(160),
                    child: const SizedBox.expand(
                      child: CampusMapImage(alignment: Alignment.topCenter),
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
}
