import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import 'agent_surface.dart';
import 'dijkstra_lab.dart';

String _distance(int? d) => d?.toString() ?? '∞';

class DijkstraView extends StatefulWidget {
  const DijkstraView({super.key});

  @override
  State<DijkstraView> createState() => _DijkstraViewState();
}

class _DijkstraViewState extends State<DijkstraView> {
  final lab = DijkstraLab();
  final explanation = GlobalKey();
  final scroll = ScrollController();
  String edge = 'AB';

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void restart({bool restore = false}) {
    setState(restore ? lab.reset : lab.restart);
    scroll.jumpTo(0);
  }

  void advance() {
    setState(lab.advance);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 小屏上仅滚到本步判定，给图留出继续点选的空间。
      Scrollable.ensureVisible(explanation.currentContext!,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  @override
  Widget build(BuildContext context) => AgentPageTheme(builder: _page);

  Widget _page(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final compact = MediaQuery.sizeOf(context).height <= 680;
    final note = TextStyle(fontSize: 14, height: 1.45, color: t.textSecondary);
    final graph =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
            child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text('从 A 到 F',
                    style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: t.textPrimary)))),
        const SizedBox(width: 14),
        Text('第 ${lab.step} / 6 步', style: note),
      ]),
      const SizedBox(height: 6),
      Text('圆内距离，线上边权', style: note),
      SizedBox(height: compact ? 12 : 18),
      _Network(
          lab: lab,
          edge: edge,
          select: (value) => setState(() => edge = value),
          guess: (node) => setState(() => lab.predict(node))),
      SizedBox(height: compact ? 8 : 14),
      _weightControl(t),
      Text('点边权，滑动重算', style: note),
    ]);

    final controls =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!lab.done) ...[
        Text(lab.guess == null ? '可点空心圆猜下一点' : '猜 ${lab.guess}，再点取消',
            style: TextStyle(fontSize: 15, height: 1.5, color: t.textPrimary)),
        const SizedBox(height: 12),
      ],
      AgentActionPair(
        FilledButton(
            key: const ValueKey('dj-back'),
            style: agentButton(context, muted: true),
            onPressed: lab.step == 1
                ? null
                : () {
                    setState(lab.back);
                    scroll.jumpTo(0);
                  },
            child: const Text('上一步')),
        FilledButton(
            key: const ValueKey('dj-next'),
            style: agentButton(context),
            onPressed: lab.done ? restart : advance,
            child: Text(lab.done
                ? '再来一遍'
                : lab.guess == null
                    ? '下一步'
                    : '揭晓')),
        labelChars: lab.done ? 4 : 3,
      ),
      const SizedBox(height: 24),
      Semantics(
          liveRegion: true,
          child: _Explanation(lab.frame, done: lab.done, anchor: explanation)),
    ]);

    return Scaffold(
      appBar: AgentToolbar(
          title: 'Dijkstra 最短路',
          trailing: TextButton(
              key: const ValueKey('dj-restart'),
              onPressed: restart,
              style: TextButton.styleFrom(foregroundColor: t.textPrimary),
              child: const Text('重来'))),
      body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1040),
              child: SingleChildScrollView(
                controller: scroll,
                padding: EdgeInsets.fromLTRB(18, compact ? 8 : 16, 18, 32),
                child: LayoutBuilder(builder: (context, box) {
                  if (box.maxWidth >= 712) {
                    return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: graph),
                          const SizedBox(width: 36),
                          Expanded(child: controls)
                        ]);
                  }
                  return Center(
                      child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 510),
                          child: Column(children: [
                            graph,
                            Divider(
                                height: compact ? 24 : 36, color: t.divider),
                            controls
                          ])));
                }),
              ),
            ),
          )),
    );
  }

  Widget _weightControl(AppThemeTokens t) {
    final weight = lab.weights[edge]!;
    return Row(children: [
      SizedBox(
          width: MediaQuery.textScalerOf(context).scale(60).clamp(60, 84),
          child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text('$edge = $weight',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: t.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()])))),
      Expanded(
          child: Semantics(
              label: '$edge 的边权，0 至 12',
              child: Slider(
                key: const ValueKey('dj-slider'),
                value: weight.toDouble(),
                max: 12,
                divisions: 12,
                label: '$weight',
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                activeColor: t.primary,
                onChanged: (value) =>
                    setState(() => lab.setWeight(edge, value.round())),
              ))),
      Tooltip(
          message: '还原全部边权',
          child: TextButton(
              key: const ValueKey('dj-reset'),
              onPressed: () => restart(restore: true),
              style: TextButton.styleFrom(
                  foregroundColor: t.textPrimary,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(44, 44)),
              child: const Text('还原'))),
    ]);
  }
}

class _Explanation extends StatelessWidget {
  const _Explanation(this.frame, {required this.done, required this.anchor});
  final DijkstraFrame frame;
  final bool done;
  final Key anchor;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final node = frame.node;
    final d = frame.before[node]!;
    final guess = frame.prediction;
    final title = TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        height: 1.4,
        color: t.textPrimary);
    final detail = TextStyle(fontSize: 15, height: 1.55, color: t.textPrimary);
    final tied = frame.candidates.length > 1;
    final reason = node == 'A'
        ? '从 A 出发，先更新相邻点。∞ 表示还没找到路径。每次从空心圆中选距离最小的点。'
        : tied
            ? '${frame.candidates.join('、')} 的距离同为最小值 $d，选谁都对。'
            : '未确定点中，$node 的距离 $d 最小。';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (done) ...[
        Text('最短距离 ${frame.distance['F']}',
            style: title.copyWith(color: t.success)),
        Text(frame.pathTo('F').join(' → '), style: title),
        const SizedBox(height: 16),
      ],
      Wrap(key: anchor, spacing: 10, runSpacing: 4, children: [
        Text('确定 $node', style: title),
        if (guess != null)
          Text(frame.correct! ? '猜对了' : '猜错了',
              style:
                  title.copyWith(color: frame.correct! ? t.success : t.error)),
      ]),
      const SizedBox(height: 6),
      Text(
          [
            if (frame.correct == false)
              '$guess 原本距离为 ${_distance(frame.before[guess])}。',
            reason,
          ].join(),
          style: detail),
      if (frame.improved.isEmpty)
        Text('这一步没有更短的路径。', style: detail.copyWith(color: t.textSecondary)),
      for (final target in frame.improved)
        Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(spacing: 18, runSpacing: 3, children: [
              ConstrainedBox(
                  constraints: BoxConstraints(
                      minWidth: MediaQuery.textScalerOf(context).scale(76)),
                  child: Text(
                      '$target   ${_distance(frame.before[target])} → ${frame.distance[target]}',
                      style: detail.copyWith(
                          fontWeight: FontWeight.w600, color: t.primary))),
              Text(frame.pathTo(target).join(' → '), style: detail),
            ])),
    ]);
  }
}

class _Network extends StatelessWidget {
  const _Network(
      {required this.lab,
      required this.edge,
      required this.select,
      required this.guess});
  final DijkstraLab lab;
  final String edge;
  final ValueChanged<String> select, guess;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final frame = lab.frame;
    final path = lab.done ? frame.pathTo('F') : const <String>[];
    final highlighted = <String>{
      if (lab.done)
        for (int i = 1; i < path.length; i++) '${path[i - 1]}${path[i]}'
      else
        for (final node in frame.improved) '${frame.node}$node'
    };
    // 只标记已经发生的松弛。候选点在下一步揭晓之前保持同一种外观。
    final accent = lab.done ? t.success : t.primary;
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth;
      final h = (width * .62).clamp(204.0, 278.0);
      final points = {
        'A': Offset(24, h / 2),
        'B': Offset(width * .34, 24),
        'C': Offset(width * .34, h - 24),
        'D': Offset(width * .66, 24),
        'E': Offset(width * .66, h - 24),
        'F': Offset(width - 24, h / 2)
      };
      Widget place(String key, Offset p, double size, String label,
              bool selected, VoidCallback? tap, Widget child) =>
          Positioned(
              left: p.dx - size / 2,
              top: p.dy - size / 2,
              width: size,
              height: size,
              child: Semantics(
                  label: label,
                  button: tap != null,
                  selected: selected,
                  excludeSemantics: true,
                  onTap: tap,
                  child: InkResponse(
                      key: ValueKey(key),
                      onTap: tap,
                      radius: size / 2,
                      child: Center(child: child))));

      Widget vertex(String node) {
        final distance = _distance(frame.distance[node]);
        final fixed = frame.settled.contains(node);
        final picked = lab.guess == node;
        final current = !lab.done && frame.node == node;
        final route = path.contains(node);
        final color = route
            ? t.success
            : picked || current
                ? t.primary
                : t.textPrimary;
        final ink = current
            ? t.onPrimary
            : fixed
                ? t.background
                : color;
        return place(
            'dj-node-$node',
            points[node]!,
            48,
            '$node，距离$distance，${fixed ? "已确定" : "猜下一点"}',
            picked,
            fixed ? null : () => guess(node),
            Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: fixed ? color : t.background,
                    border: Border.all(
                        width: picked ? 3 : 1.5,
                        color: fixed || picked ? color : t.textSecondary)),
                child: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(node,
                      style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          height: 1.05,
                          color: ink)),
                  Text(distance,
                      style: TextStyle(fontSize: 14, height: 1.1, color: ink)),
                ]))));
      }

      Widget weight(String id) {
        final chosen = id == edge;
        final value = lab.weights[id]!;
        return place(
            'dj-edge-$id',
            (points[id[0]]! + points[id[1]]!) / 2,
            42,
            '边 $id，权重 $value',
            chosen,
            () => select(id),
            Container(
                width: 28,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    color: chosen ? t.primary : t.surfaceMuted,
                    border: Border.all(color: chosen ? t.primary : t.divider)),
                child: Text('$value',
                    style: TextStyle(
                        fontSize: 14,
                        height: 1,
                        fontWeight: FontWeight.w600,
                        color: chosen ? t.onPrimary : t.textPrimary))));
      }

      // 点和边权的几何间距固定。保留完整语义，图外讲解和路径遵循系统字号。
      return MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.12,
          child: SizedBox(
              height: h,
              child: Stack(children: [
                Positioned.fill(
                    child: CustomPaint(
                        painter: _Edges(points, highlighted, accent,
                            t.textSecondary.withValues(alpha: .5)))),
                for (final id in DijkstraLab.edges) weight(id),
                for (final n in DijkstraLab.nodes) vertex(n),
              ])));
    });
  }
}

class _Edges extends CustomPainter {
  _Edges(this.points, this.highlighted, this.accent, this.line);
  final Map<String, Offset> points;
  final Set<String> highlighted;
  final Color accent, line;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (final id in DijkstraLab.edges) {
      final active =
          highlighted.contains(id) || highlighted.contains('${id[1]}${id[0]}');
      paint
        ..color = active ? accent : line
        ..strokeWidth = active ? 3.2 : 1.6;
      canvas.drawLine(points[id[0]]!, points[id[1]]!, paint);
    }
  }

  @override
  bool shouldRepaint(_Edges oldDelegate) => true;
}
