import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/theme_provider.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';
import 'theme_motion.dart';
import 'theme_store_repository.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 审核页仅供应已鉴权的内存图，公开页传入独立的低清分镜。
class ThemeMotionPreview extends StatefulWidget {
  const ThemeMotionPreview(
      {super.key,
      required this.info,
      required this.imageFor,
      this.review = false,
      this.onReload});

  final ThemeMotionInfo info;
  final ImageProvider? Function(String mode) imageFor;
  final bool review;
  final VoidCallback? onReload;

  @override
  State<ThemeMotionPreview> createState() => _ThemeMotionPreviewState();
}

class _ThemeMotionPreviewState extends State<ThemeMotionPreview> {
  String? _mode;
  bool _paused = false;
  int _offset = 0;
  int _generation = 0;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final level =
        context.watch<ThemeProvider?>()?.playback ?? ThemePlayback.off;
    final mode = _mode;
    final image = mode == null ? null : widget.imageFor(mode);
    final modes = widget.info.modes;
    final continuous =
        widget.info.effects.any((f) => f == 'ambient' || f == 'sticker');
    final message = reduced
        ? '系统已减少动态效果，演示可逐帧查看'
        : level == ThemePlayback.off
            ? '本机默认静态显示。可在「界面 → 动态效果」开启播放。'
            : level == ThemePlayback.light && continuous
                ? '本机为轻量模式，背景与贴纸静止。可在界面设置中开启完整效果。'
                : null;
    return AppCardSurface(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: tokens.card, borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.info.summary,
            style: TextStyle(
                color: tokens.textPrimary, fontWeight: FontWeight.w600)),
        if (message != null)
          Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(message,
                  style:
                      TextStyle(fontSize: 12.5, color: tokens.textSecondary))),
        if (widget.review)
          const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('逐帧核对演示与私有包，检查闪烁、遮挡和虚假控件。')),
        if (modes.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final key in modes)
                  TextButton.icon(
                    key: ValueKey('motion-preview-$key'),
                    onPressed: () => setState(() {
                      _mode = key;
                      _offset = 0;
                      _generation++;
                      _paused = false;
                    }),
                    icon: Icon(mode == key
                        ? AppIcons.restore
                        : AppIcons.playCircle),
                    label: Text(key == 'light' ? '浅色演示' : '深色演示'),
                  ),
                if (mode != null)
                  IconButton(
                      tooltip: '收起演示',
                      icon: const Icon(AppIcons.close),
                      onPressed: () => setState(() => _mode = null)),
              ]),
        ],
        if (mode != null && image == null)
          TextButton(
              onPressed: widget.onReload, child: const Text('演示未就绪，重新加载')),
        if (image != null)
          Image(
            key: ValueKey((mode, _generation)),
            image: image,
            fit: BoxFit.fill,
            excludeFromSemantics: true,
            errorBuilder: (_, __, ___) => TextButton.icon(
              onPressed: () {
                widget.onReload?.call();
                setState(() => _mode = null);
              },
              icon: const Icon(AppIcons.refresh),
              label: const Text('加载失败，重新选择演示'),
            ),
            // 首帧就绪再注册时钟，网络等待和加载失败均不消耗播放帧。
            frameBuilder: (_, decoded, frame, __) {
              if (frame == null) {
                return const AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Center(child: Text('正在加载演示…')),
                );
              }
              return ThemeMotionScene(
                playback: ThemePlayback.full,
                paused: _paused || reduced,
                child: ThemeMotionBuilder(
                  fallback: _player(decoded, 0, reduced: true),
                  builder: (_, ms, __) =>
                      _player(decoded, ms * 6 ~/ 1000, reduced: false),
                ),
              );
            },
          ),
      ]),
    );
  }

  Widget _player(Widget image, int elapsed, {required bool reduced}) {
    final frame = (elapsed + _offset) % 12;
    return Column(children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: ThemeAtlas.crop(image, frame, preview: true),
        ),
      ),
      Row(children: [
        if (!reduced)
          IconButton(
            tooltip: _paused ? '继续播放' : '暂停播放',
            onPressed: () => setState(() => _paused = !_paused),
            icon:
                Icon(_paused ? AppIcons.play : AppIcons.pause),
          ),
        Expanded(
            child: Slider(
          semanticFormatterCallback: (v) => '第 ${v.round() + 1} 帧，共 12 帧',
          value: frame.toDouble(),
          max: 11,
          divisions: 11,
          onChangeStart: (_) => setState(() => _paused = true),
          onChanged: (value) => setState(() {
            _paused = true;
            _offset = value.round() - elapsed;
          }),
        )),
        Text(_paused || reduced ? '${frame + 1}/12' : '2 秒片段'),
      ]),
    ]);
  }
}
