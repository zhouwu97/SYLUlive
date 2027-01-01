import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../../features/theme_pack/theme_navigation_images.dart';

import '../../theme/app_theme_tokens.dart';
import '../opacity_safe_backdrop_filter.dart';

import 'liquid_glass_runtime.dart';
import 'liquid_glass_scene.dart';
import 'package:shenliyuan/theme/app_icons.dart';

Future<ui.FragmentProgram>? _program;

/// Shared shader code, but each mounted navigation owns its mutable uniforms.
Future<ui.FragmentProgram> loadLiquidGlassProgram() {
  final existing = _program;
  if (existing != null) return existing;
  final future = ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
  _program = future;
  // 失败的 Future 不永久驻留缓存，允许后续重试恢复并避免测试间级联异常。
  future.then<void>(
    (_) {},
    onError: (Object _, StackTrace __) {
      if (identical(_program, future)) {
        _program = null;
      }
    },
  );
  return future;
}

class LiquidGlassRenderer extends StatefulWidget {
  const LiquidGlassRenderer({
    super.key,
    required this.lens,
    required this.press,
    this.bend = Offset.zero,
    this.stretch = 0,
    this.angle = 0,
    this.energy = 0,
    required this.pointer,
    required this.labels,
    required this.icons,
    required this.selectedIcons,
    required this.badges,
    required this.accent,
    this.compare = false,
    this.blur = 6,
    this.tint,
    this.enabled = true,
    this.axis = Axis.horizontal,
    this.themeImages = const {},
    this.originalIcons = false,
    this.feedbackIndex = -1,
    this.iconBounce = 0,
    this.iconGlow = 0,
  });

  final Rect lens;
  final double press;

  final Offset bend;
  final double stretch;
  final double angle;
  final double energy;
  final Offset pointer;
  final List<String> labels;
  final List<IconData> icons;

  /// 镜片里那一层（选中的标签）用的图标。
  final List<IconData> selectedIcons;
  final Map<int, bool> badges;
  final Color accent;
  final bool compare;
  final double blur;
  final double? tint;
  final bool enabled;
  final Axis axis;
  final ThemeNavigationImages themeImages;
  final bool originalIcons;
  final int feedbackIndex;
  final double iconBounce;
  final double iconGlow;

  @override
  State<LiquidGlassRenderer> createState() => _LiquidGlassRendererState();
}

class _LiquidGlassRendererState extends State<LiquidGlassRenderer> {
  final _paintKey = GlobalKey();
  final _resources = _GlassResources();
  ui.FragmentShader? _shader;
  final List<(ImageStream, ImageStreamListener)> _iconStreams = [];
  List<ImageProvider?> _iconProviders = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveIcons();
  }

  @override
  void didUpdateWidget(LiquidGlassRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _resolveIcons();
  }

  void _resolveIcons() {
    final providers = <ImageProvider?>[
      for (var i = 0; i < widget.icons.length; i++) ...[
        widget.themeImages[i]?.$1,
        widget.themeImages[i]?.$2,
      ]
    ];
    if (listEquals(providers, _iconProviders)) return;
    _iconProviders = providers;
    for (final (stream, listener) in _iconStreams) {
      stream.removeListener(listener);
    }
    _iconStreams.clear();
    for (final icon in _resources.icons.values) {
      icon.dispose();
    }
    _resources.icons.clear();
    _resources.failedIcons.clear();
    _resources.atlasSignature = null;
    for (final (key, provider) in providers.indexed) {
      if (provider == null) continue;
      final stream = provider.resolve(createLocalImageConfiguration(context));
      final listener = ImageStreamListener((image, synchronous) {
        _resources.icons.remove(key)?.dispose();
        _resources.icons[key] = image;
        _resources.failedIcons.remove(key);
        _resources.atlasSignature = null;
        if (mounted) setState(() {});
      }, onError: (Object _, StackTrace? __) {
        _resources.failedIcons.add(key);
        _resources.atlasSignature = null;
        if (mounted) setState(() {});
      });
      _iconStreams.add((stream, listener));
      stream.addListener(listener);
    }
  }

  @override
  void initState() {
    super.initState();
    loadLiquidGlassProgram().then(
      (program) {
        if (mounted) setState(() => _shader = program.fragmentShader());
      },
      onError: (Object error) {
        updateLiquidGlassRuntimeStatus(
          tier: LiquidGlassTier.c,
          shaderSupported: false,
          detail: 'Shader unavailable: $error',
        );
      },
    );
  }

  @override
  void dispose() {
    for (final (stream, listener) in _iconStreams) {
      stream.removeListener(listener);
    }
    _shader?.dispose();
    _resources.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = LiquidGlassScene.maybeOf(context);
    final themeData = Theme.of(context);
    final dark = themeData.brightness == Brightness.dark;
    final tokens = AppThemeTokens.of(context);
    final labelStyle = themeData.textTheme.labelSmall;
    final fallback = !widget.enabled || _shader == null || source == null;
    if (!widget.enabled) {
      updateLiquidGlassRuntimeStatus(
          tier: LiquidGlassTier.c,
          shaderSupported: _shader != null,
          detail: '性能设置：基础模糊材质');
    }
    final paint = CustomPaint(
      key: _paintKey,
      painter: _GlassPainter(
        source: source,
        paintKey: _paintKey,
        resources: _resources,
        shader: widget.enabled ? _shader : null,
        settings: widget,
        dark: dark,
        background: tokens.navBackground,
        unselected: tokens.navUnselected,
        dpr: MediaQuery.devicePixelRatioOf(context),
        textScale: MediaQuery.textScalerOf(context).scale(12) / 12,
        highContrast: MediaQuery.highContrastOf(context),
        fontFamily: labelStyle?.fontFamily,
        fontFamilyFallback: labelStyle?.fontFamilyFallback,
      ),
      child: const SizedBox.expand(),
    );
    return fallback
        ? ClipRRect(
            borderRadius: BorderRadius.circular(32),
            child: OpacitySafeBackdropFilter(
              filter:
                  ui.ImageFilter.blur(sigmaX: widget.blur, sigmaY: widget.blur),
              child: paint,
            ),
          )
        : paint;
  }
}

class _GlassResources {
  final Map<int, ImageInfo> icons = {};
  final Set<int> failedIcons = {};
  ui.Image? atlas;
  ui.Image? capture;
  ui.Image? blurred;
  Object? atlasSignature;

  void dispose() {
    for (final icon in icons.values) {
      icon.dispose();
    }
    atlas?.dispose();
    capture?.dispose();
    blurred?.dispose();
  }
}

class _GlassPainter extends CustomPainter {
  _GlassPainter({
    required this.source,
    required this.paintKey,
    required this.resources,
    required this.shader,
    required this.settings,
    required this.dark,
    required this.background,
    required this.unselected,
    required this.dpr,
    required this.textScale,
    required this.highContrast,
    this.fontFamily,
    this.fontFamilyFallback,
  }) : super(repaint: source);

  final LiquidGlassSceneSource? source;
  final GlobalKey paintKey;
  final _GlassResources resources;
  final ui.FragmentShader? shader;
  final LiquidGlassRenderer settings;
  final bool dark;
  final Color background;
  final Color unselected;
  final double dpr;
  final double textScale;
  final bool highContrast;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final dock = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(32),
    );
    canvas.drawShadow(
      Path()..addRRect(dock),
      Colors.black.withValues(alpha: dark ? .5 : .22),
      10,
      true,
    );
    final shader = this.shader;
    final box = paintKey.currentContext?.findRenderObject();
    LiquidGlassCapture? capture;
    if (shader != null && box is RenderBox && source != null) {
      try {
        // Only rasterize the band behind the control. The 48px guard includes
        // Gaussian blur, displaced samples, and the expanded 78px lens.
        capture = source!.capture(box, (Offset.zero & size).inflate(48), dpr);
      } catch (error) {
        updateLiquidGlassRuntimeStatus(
          tier: LiquidGlassTier.c,
          shaderSupported: true,
          detail: 'Background capture unavailable: $error',
        );
      }
    }
    if (shader == null || capture == null) {
      _fallback(canvas, size, dock);
      if (source == null) {
        updateLiquidGlassRuntimeStatus(
          tier: LiquidGlassTier.c,
          shaderSupported: shader != null,
          detail: 'Wrap the page in LiquidGlassScene',
        );
      }
      return;
    }

    final oldCapture = resources.capture;
    final oldBlurred = resources.blurred;
    resources.capture = capture.image;
    // 清透材质直接采样原图，避免每一帧为零半径滤镜再创建整条底栏的纹理。
    resources.blurred = null;
    if (settings.blur > 0) {
      final sigma = settings.blur * capture.image.width / capture.rect.width;
      final recorder = ui.PictureRecorder();
      final blurCanvas = Canvas(recorder);
      blurCanvas.saveLayer(
        null,
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: TileMode.clamp,
          ),
      );
      blurCanvas.drawImage(capture.image, Offset.zero, Paint());
      blurCanvas.restore();
      final picture = recorder.endRecording();
      resources.blurred = picture.toImageSync(
        capture.image.width,
        capture.image.height,
      );
      picture.dispose();
    }
    _ensureAtlas(size);
    shader.setImageSampler(0, resources.blurred ?? capture.image);
    shader.setImageSampler(1, resources.atlas!);
    // 云考导航透镜使用原始背景，底座继续使用用户选择的磨砂材质。
    shader.setImageSampler(2, capture.image);
    // Inverse of reference jellyMatrix: stretch along velocity, compress across
    // it. Determinant is one, so moving faster does not inflate the glass volume.
    final along = 1 + settings.stretch;
    final across = 1 / along;
    final c = math.cos(settings.angle), s = math.sin(settings.angle);
    final a = along * c * c + across * s * s;
    final b = (along - across) * c * s;
    final d = along * s * s + across * c * c;
    final values = <double>[
      size.width,
      size.height,
      capture.rect.left,
      capture.rect.top,
      capture.rect.width,
      capture.rect.height,
      settings.lens.left,
      settings.lens.top,
      settings.lens.width,
      settings.lens.height,
      settings.pointer.dx,
      settings.pointer.dy,
      settings.press,
      dark ? 1 : 0,
      24,
      24,
      14,
      10,
      .5,
      ((settings.tint ?? (dark ? .52 : .58)) + (highContrast ? .12 : 0))
          .clamp(0.0, 1.0),
      settings.compare ? 1 : 0,
      dpr,
      settings.bend.dx,
      settings.bend.dy,
      d,
      -b,
      -b,
      a,
      settings.energy,
      settings.axis == Axis.vertical ? 1 : 0,
      background.r,
      background.g,
      background.b,
      settings.feedbackIndex.toDouble(),
      settings.iconBounce,
      settings.iconGlow,
    ];
    for (var i = 0; i < values.length; i++) {
      shader.setFloat(i, values[i]);
    }
    canvas.drawRect((Offset.zero & size).inflate(48), Paint()..shader = shader);
    oldCapture?.dispose();
    oldBlurred?.dispose();
    updateLiquidGlassRuntimeStatus(
      tier: LiquidGlassTier.a,
      shaderSupported: true,
      detail: 'Live scene + tab atlas · GPU refraction',
    );
  }

  void _ensureAtlas(Size size) {
    final signature = Object.hash(
      size,
      dark,
      textScale,
      dpr,
      settings.accent,
      unselected,
      settings.axis,
      Object.hashAll(
        settings.badges.entries.map((e) => Object.hash(e.key, e.value)),
      ),
      Object.hashAll(settings.labels),
      Object.hashAll(settings.icons),
      settings.originalIcons,
    );
    if (resources.atlasSignature == signature) return;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dpr.clamp(1.0, 3.0));
    _drawTabs(canvas, size, false);
    canvas.translate(0, size.height);
    _drawTabs(canvas, size, true);
    final picture = recorder.endRecording();
    final previous = resources.atlas;
    resources.atlas = picture.toImageSync(
      (size.width * dpr.clamp(1.0, 3.0)).ceil(),
      (size.height * 2 * dpr.clamp(1.0, 3.0)).ceil(),
    );
    resources.atlasSignature = signature;
    picture.dispose();
    previous?.dispose();
  }

  void _drawTabs(Canvas canvas, Size size, bool accent) {
    final color = accent ? settings.accent : unselected;
    final vertical = settings.axis == Axis.vertical;
    final item =
        ((vertical ? size.height : size.width) - 8) / settings.labels.length;
    for (var i = 0; i < settings.labels.length; i++) {
      final position = 4 + (i + .5) * item;
      final center = vertical ? size.width / 2 : position;
      final top = vertical ? position - 32 : 0.0;
      final artworkOnly =
          settings.originalIcons && settings.themeImages.containsKey(i);
      final iconSize = artworkOnly ? originalThemeNavigationIconSize : 24.0;
      final iconTop = artworkOnly
          ? (vertical ? position : size.height / 2) - iconSize / 2
          : top + 12;
      final image = resources.icons[i * 2 + (accent ? 1 : 0)]?.image;
      canvas.save();
      if (accent && i == settings.feedbackIndex) {
        canvas.translate(0, -3 * settings.iconBounce);
        if (settings.iconGlow > .001) {
          canvas.drawCircle(
              Offset(center, iconTop + iconSize / 2),
              iconSize * .66,
              Paint()
                ..color = color.withValues(alpha: settings.iconGlow * .24));
        }
      }
      if (image != null) {
        paintImage(
            canvas: canvas,
            rect: Rect.fromLTWH(
                center - iconSize / 2, iconTop, iconSize, iconSize),
            image: image,
            fit: BoxFit.contain,
            colorFilter: settings.originalIcons
                ? null
                : ColorFilter.mode(color, BlendMode.srcIn));
      } else {
        final icon = resources.failedIcons.contains(i * 2 + (accent ? 1 : 0))
            ? AppIcons.imageOff
            : (accent ? settings.selectedIcons : settings.icons)[i];
        final iconPainter = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(icon.codePoint),
            style: TextStyle(
              fontFamily: icon.fontFamily,
              package: icon.fontPackage,
              fontSize: iconSize,
              color: color,
              height: 1,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        iconPainter.paint(
            canvas, Offset(center - iconPainter.width / 2, iconTop));
        iconPainter.dispose();
      }
      canvas.restore();
      if (!artworkOnly) {
        final label = TextPainter(
          text: TextSpan(
            text: settings.labels[i],
            style: TextStyle(
              fontFamily: fontFamily,
              fontFamilyFallback: fontFamilyFallback,
              fontSize: 11 * textScale.clamp(1.0, 1.6),
              fontWeight: FontWeight.w600,
              color: color,
              height: 1.1,
            ),
          ),
          maxLines: 1,
          ellipsis: '…',
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: vertical ? size.width - 8 : item - 4);
        label.paint(canvas, Offset(center - label.width / 2, top + 39));
        label.dispose();
      }
      if (settings.badges[i] == true) {
        canvas.drawCircle(
          Offset(center + iconSize / 2, iconTop + 1),
          4,
          Paint()..color = const Color(0xffff4d58), // theme: fixed 未读消息状态色
        );
      }
    }
  }

  void _fallback(Canvas canvas, Size size, RRect dock) {
    canvas.drawRRect(
      dock,
      Paint()..color = background,
    );
    _drawTabs(canvas, size, false);
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(settings.lens, const Radius.circular(40)),
    );
    canvas.drawRRect(
      dock,
      Paint()
        ..color = Color.alphaBlend(
          settings.accent.withValues(alpha: .12),
          background.withValues(alpha: 1),
        ),
    );
    _drawTabs(canvas, size, true);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassPainter oldDelegate) => true;
}
