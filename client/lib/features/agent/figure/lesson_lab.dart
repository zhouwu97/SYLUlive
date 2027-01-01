import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../theme/app_theme_tokens.dart';
import '../agent_surface.dart' show AgentPanel, agentButton;
import 'figure_view.dart'
    show figureDashedPath, figureDisplay, figureSeriesColor;
import 'package:shenliyuan/theme/app_icons.dart';

/// 教材中的物理模型由本机计算。参数只属于当前图解，不触发提问或网络请求。
class LessonLab extends StatefulWidget {
  const LessonLab(this.kind, {super.key});
  final String kind;

  @override
  State<LessonLab> createState() => _LessonLabState();
}

class _Parameter {
  const _Parameter(
      this.id, this.name, this.min, this.max, this.step, this.initial,
      {this.unit = ''});
  final String id, name, unit;
  final double min, max, step, initial;

  String get label => unit.isEmpty ? name : '$name（$unit）';
  String reading(double value) =>
      '$name = ${_n(value)}${unit.isEmpty ? '' : ' $unit'}';
}

const _controls = {
  'power': [_Parameter('power-out', '交流输出功率', 0, 10, .1, 8, unit: 'W')],
  'am': [_Parameter('am-m', '调幅深度 m', 0, 1.5, .01, .5)],
  'fm': [
    _Parameter('fm-df', '峰值频偏 Δf', 1, 100, 1, 75, unit: 'kHz'),
    _Parameter('fm-f', '调制频率 fm', 1, 20, .1, 15, unit: 'kHz'),
  ],
  'lc': [
    _Parameter('lc-l', '电感 L', .1, 10, .1, 1, unit: 'μH'),
    _Parameter('lc-c', '电容 C', 1, 200, 1, 20, unit: 'pF'),
    _Parameter('lc-q', '品质因数 Q', 10, 250, 1, 100),
  ],
};

String _n(num value, [int digits = 3]) => figureDisplay(value, digits: digits);

// 并联 RLC 两个半功率点关于 f0 不严格对称。图与读数都使用精确频率比。
(double, double) _halfPower(double q) {
  final half = 1 / (2 * q);
  final center = math.sqrt(1 + half * half);
  return (center - half, center + half);
}

class _LessonLabState extends State<LessonLab> {
  List<_Parameter> get controls => _controls[widget.kind]!;
  late List<double> values = [for (final p in controls) p.initial];
  Key form = UniqueKey();

  void _reset() {
    values = [for (final p in controls) p.initial];
    form = UniqueKey();
  }

  @override
  void didUpdateWidget(LessonLab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind) _reset();
  }

  AppThemeTokens get tokens => AppThemeTokens.of(context);
  Color get blue => figureSeriesColor('blue', dark: tokens.isDark);
  Color get orange => figureSeriesColor('orange', dark: tokens.isDark);
  TextStyle get note => TextStyle(
        color: Color.lerp(tokens.textSecondary, tokens.textPrimary, .25),
        fontSize: 14,
        height: 1.5,
      );

  Widget _metrics(List<(String, String)> items) =>
      LayoutBuilder(builder: (context, constraints) {
        final compact = constraints.maxWidth <
            items.length * MediaQuery.textScalerOf(context).scale(100);
        final readingStyle = TextStyle(
            fontSize: compact ? 16 : 18,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()]);
        if (compact) {
          return Column(
              spacing: 8,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (label, reading) in items)
                  Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Text(label, style: note),
                        Text(reading, style: readingStyle),
                      ])
              ]);
        }
        return Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 10,
            children: [
              for (final (label, reading) in items)
                Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      Text(label, style: note),
                      Text(reading, style: readingStyle),
                    ])
            ]);
      });

  Widget _parameters() {
    // 导出使用已通过范围校验的值，不截入光标、键盘编辑中间态和按钮。
    if (!TickerMode.valuesOf(context).enabled) {
      return Wrap(spacing: 16, runSpacing: 8, children: [
        for (final (i, p) in controls.indexed)
          Text(p.reading(values[i]), style: note),
      ]);
    }
    return Column(
        key: form,
        spacing: 12,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, p) in controls.indexed)
            _Knob(p, values[i], (v) => setState(() => values[i] = v)),
        ]);
  }

  Widget _steps(List<(String, String)> lines) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Divider(color: tokens.divider, height: 1),
          for (final (index, line) in lines.indexed)
            Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 5,
                children: [
                  Text('${index + 1}  ${line.$1}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(line.$2,
                      style: note.copyWith(color: tokens.textPrimary)),
                ]),
        ],
      );

  Widget _plot(String label, _Graph graph, List<String> ticks,
      {required String description, bool centered = false}) {
    final gutter = MediaQuery.textScalerOf(context).scale(30).clamp(28.0, 54.0);
    final axis = switch (graph.kind) {
      'am' => const ['25', '0', '-25'],
      'fm' => [
          graph.limit.toStringAsFixed(0),
          '0',
          '-${graph.limit.toStringAsFixed(0)}'
        ],
      'spectrum' => const ['10', '5', '0'],
      _ => const ['1', '0.5', '0'],
    };
    return Semantics(
        image: true,
        label: '$label。$description',
        excludeSemantics: true,
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 5,
            children: [
              Text(label, style: note),
              SizedBox(
                  height: graph.kind == 'spectrum' ? 88 : 140,
                  child: Row(children: [
                    SizedBox(
                        width: gutter,
                        child: Padding(
                            padding: const EdgeInsets.only(right: 5),
                            child: Column(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  for (final mark in axis)
                                    Flexible(
                                        child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Text(mark,
                                                style: note.copyWith(
                                                    fontSize: 11))))
                                ]))),
                    Expanded(
                        child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: CustomPaint(
                                size: Size.infinite, painter: graph))),
                  ])),
              Padding(
                  padding: EdgeInsets.only(left: gutter),
                  child: Row(children: [
                    for (final (i, tick) in ticks.indexed)
                      Expanded(
                          child: Align(
                              alignment: centered
                                  ? Alignment.center
                                  : i == 0
                                      ? Alignment.centerLeft
                                      : i == ticks.length - 1
                                          ? Alignment.centerRight
                                          : Alignment.center,
                              child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(tick,
                                      style: note.copyWith(fontSize: 12))))),
                  ])),
            ]));
  }

  List<Widget> _power() {
    final out = values.first, loss = 10 - values.first;
    return [
      Text('10 W 直流输入分成 ${_n(out)} W 交流输出和 ${_n(loss)} W 损耗。'),
      Semantics(
          image: true,
          label: '每格代表 1 W，左侧输出，右侧损耗',
          child: SizedBox(
              height: 44,
              child: CustomPaint(
                  painter:
                      _Graph('power', out, 0, blue, orange, tokens.divider)))),
      Text('每格 1 W，左侧是输出，右侧是损耗。', style: note),
      _metrics([('效率 η', '${_n(out * 10)}%'), ('损耗', '${_n(loss)} W')]),
      _parameters(),
      _steps([
        (
          '认清功率符号',
          '直流输入 Pdc = 10 W\n交流输出 Po = ${_n(out)} W\n1 W = 1 J/s，功率表示每秒传递的能量。'
        ),
        (
          '算效率',
          'η = Po / Pdc × 100%\n= ${_n(out)} / 10 × 100% = ${_n(out * 10)}%'
        ),
        ('算损耗', 'P损 = Pdc - Po\n= 10 W - ${_n(out)} W = ${_n(loss)} W'),
      ]),
      Text('本例忽略信号源输入功率。100% 是无损耗的理想上限。', style: note),
    ];
  }

  List<Widget> _am() {
    final m = values.first,
        high = 10 * (1 + m),
        low = math.max(0.0, 10 * (1 - m)),
        side = 5 * m;
    final depth = _n(m);
    return [
      Text('载波峰值 Uc = 10 V，载频 fc = 10 kHz。调制信号是频率 fm = 1 kHz 的余弦波。',
          style: note),
      _metrics([
        ('调幅度', '${_n(100 * m)}%'),
        ('包络最大值', '${_n(high)} V'),
        ('包络最小值', '${_n(low)} V')
      ]),
      _plot(
          '电压（V）· 实线为波形，虚线为包络',
          _Graph('am', m, 0, blue, orange, tokens.divider),
          const ['0', '0.5', '1 ms'],
          description: '一个调制周期内包络从 ${_n(high)} V 变化到 ${_n(low)} V'),
      _parameters(),
      if (m > 1)
        Text('发生过调制。带符号的振幅最低为 ${_n(10 * (1 - m))} V，越过零点后载波反相，包络检波会失真。',
            style: TextStyle(color: tokens.warning))
      else
        Text(
            m == 0
                ? '此时只有载波，两个边频的幅度均为零。'
                : m == 1
                    ? '包络刚好触零，达到 100% 调幅。'
                    : '把 m 调到 1，观察包络的最低点。',
            style: note),
      _plot(
          '单边峰值谱（V）· 频率（kHz）',
          _Graph('spectrum', side, 0, blue, orange, tokens.divider),
          const ['9', '10', '11'],
          centered: true,
          description: '载频 10 kHz 处为 10 V，两个边频各 ${_n(side)} V'),
      Text('载波 10 V，两个边频各 ${_n(side)} V。', style: note),
      _steps([
        (
          '写出调幅波',
          '10 kHz = 10 000 Hz，1 kHz = 1 000 Hz。时间 t 用秒。\nu(t) = 10[1 + $depth cos(2π × 1000t)] cos(2π × 10000t) V'
        ),
        (
          '算包络极值',
          'Umax = Uc(1 + m) = 10(1 + $depth) = ${_n(high)} V\n'
              'Umin = max(0, Uc(1 - m))\n= max(0, 10(1 - $depth)) = ${_n(low)} V'
        ),
        if (m <= 1)
          (
            '用包络反算调制度',
            'm = (Umax - Umin) / (Umax + Umin)\n'
                '= (${_n(high)} - ${_n(low)}) / (${_n(high)} + ${_n(low)}) = $depth'
          ),
        (
          '把两个余弦的乘积展开',
          '边频为 fc ± fm = 10 ± 1 kHz。\n每个边频峰值 = mUc / 2\n= $depth × 10 / 2 = ${_n(side)} V'
        ),
      ]),
    ];
  }

  List<Widget> _fm() {
    final df = values[0], fm = values[1], beta = df / fm, bw = 2 * (df + fm);
    final duration = math.max(.2, 1 / fm);
    return [
      Text('同一个余弦信号、相同峰值频偏。比较调频 FM 与调相 PM 的瞬时频偏。', style: note),
      _metrics([('调频指数 β', _n(beta)), ('卡森带宽约', '${_n(bw)} kHz')]),
      _plot(
          '瞬时频偏（kHz）· FM 实线，PM 虚线',
          _Graph('fm', df, fm * duration, blue, orange, tokens.divider),
          ['0', _n(duration / 2), '${_n(duration)} ms'],
          description: '两条曲线振幅为 ${_n(df)} kHz，相差四分之一周期'),
      _parameters(),
      _steps([
        (
          '统一频率单位',
          'Δf = ${_n(df)} kHz = ${_n(1000 * df)} Hz\nfm = ${_n(fm)} kHz = ${_n(1000 * fm)} Hz'
        ),
        (
          '算单音调制指数',
          'β = Δf / fm = ${_n(df)} / ${_n(fm)} ≈ ${_n(beta)}\nPM 达到相同峰值频偏时，峰值相偏约为 ${_n(beta)} rad。'
        ),
        (
          '用卡森公式估算带宽',
          'B ≈ 2(Δf + fm)\n= 2 × (${_n(df)} + ${_n(fm)}) kHz = ${_n(bw)} kHz'
        ),
        (
          '对照两条曲线',
          '令 θ = 2πfmt。FM 的瞬时频偏为 Δf cos θ，PM 为 -Δf sin θ。固定 PM 的峰值相偏时，fm 加倍，峰值频偏也加倍。'
        ),
      ]),
    ];
  }

  List<Widget> _lc() {
    final l = values[0] * 1e-6, c = values[1] * 1e-12, q = values[2];
    final f = 1 / (2 * math.pi * math.sqrt(l * c)),
        r = q * math.sqrt(l / c),
        b = f / q;
    final hz = _n(f / 1e6, 2), ohm = _n(r / 1e3, 2), khz = _n(b / 1e3, 1);
    final span = math.max(.03, 1.4 / q);
    final (low, high) = _halfPower(q);
    final lSI = '${_n(values[0])} × 10^(-6)',
        cSI = '${_n(values[1])} × 10^(-12)';
    return [
      Text('把损耗等效成并联电阻 Rp，观察电流源驱动下的谐振峰。', style: note),
      _metrics([('谐振频率', '$hz MHz'), ('谐振电阻', '$ohm kΩ'), ('带宽', '$khz kHz')]),
      _plot(
          '相对阻抗 |Z| / Rp · 频率（MHz）',
          _Graph('lc', q, span, blue, orange, tokens.divider),
          [_n(f * (1 - span) / 1e6, 2), hz, _n(f * (1 + span) / 1e6, 2)],
          description: '峰值频率 $hz MHz，半功率带宽 $khz kHz'),
      Text(
          '虚线处为峰值的 1/√2。两个半功率点约为 ${_n(low * f / 1e6)} 和 ${_n(high * f / 1e6)} MHz。',
          style: note),
      _parameters(),
      _steps([
        ('换算成亨利和法拉', 'L = $lSI H\nC = $cSI F，Q = ${_n(q)}'),
        (
          '求谐振频率',
          'f0 = 1 / (2π√(LC))\n= 1 / (2π√(($lSI) × ($cSI))) Hz\n≈ $hz MHz'
        ),
        (
          '求等效并联电阻',
          'Rp = Q√(L/C)\n= ${_n(q)} × √(($lSI) / ($cSI)) Ω\n≈ $ohm kΩ'
        ),
        ('求半功率带宽', 'B = f0 / Q\n≈ ${_n(f / 1000)} kHz / ${_n(q)} ≈ $khz kHz'),
      ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final (title, body) = switch (widget.kind) {
      'power' => ('功放效率', _power()),
      'am' => ('AM 调幅', _am()),
      'fm' => ('FM 与 PM', _fm()),
      'lc' => ('LC 并联谐振', _lc()),
      _ => throw ArgumentError.value(widget.kind, 'kind'),
    };
    final interactive = TickerMode.valuesOf(context).enabled;
    return AgentPanel(
      child: DefaultTextStyle.merge(
          style:
              TextStyle(fontSize: 15, height: 1.5, color: tokens.textPrimary),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                LayoutBuilder(builder: (context, constraints) {
                  final compact = constraints.maxWidth <
                      MediaQuery.textScalerOf(context).scale(210);
                  return Row(spacing: 8, children: [
                    Expanded(
                        child: Text(title,
                            style: const TextStyle(
                                fontSize: 17, fontWeight: FontWeight.bold))),
                    if (interactive)
                      if (compact)
                        IconButton(
                            tooltip: '恢复默认',
                            style: IconButton.styleFrom(
                                minimumSize: const Size.square(44),
                                foregroundColor: tokens.textPrimary,
                                backgroundColor: tokens.surfaceMuted),
                            onPressed: () => setState(_reset),
                            icon: const Icon(AppIcons.restore))
                      else
                        FilledButton(
                            style: agentButton(context, muted: true),
                            onPressed: () => setState(_reset),
                            child: const Text('恢复默认')),
                  ]);
                }),
                ...body,
              ])),
    );
  }
}

class _Knob extends StatefulWidget {
  const _Knob(this.parameter, this.value, this.changed);
  final _Parameter parameter;
  final double value;
  final ValueChanged<double> changed;

  @override
  State<_Knob> createState() => _KnobState();
}

class _KnobState extends State<_Knob> {
  late final text = TextEditingController(text: _n(widget.value));
  bool invalid = false;

  void _edit(String raw) {
    final p = widget.parameter;
    final decimal = raw.replaceAll(',', '.');
    final parsed = double.tryParse(decimal);
    if (parsed == null ||
        !parsed.isFinite ||
        parsed < p.min ||
        parsed > p.max ||
        !RegExp(r'^\d*(?:\.\d{0,3})?$').hasMatch(decimal)) {
      setState(() => invalid = true);
      return;
    }
    invalid = false;
    widget.changed(parsed);
  }

  void _slide(double raw) {
    final p = widget.parameter;
    final v = _n(p.min + ((raw - p.min) / p.step).round() * p.step);
    text.value = TextEditingValue(
        text: v, selection: TextSelection.collapsed(offset: v.length));
    invalid = false;
    widget.changed(double.parse(v));
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.parameter;
    final t = AppThemeTokens.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, constraints) {
        final width = math.min(MediaQuery.textScalerOf(context).scale(88),
            constraints.maxWidth * .45);
        return Row(spacing: 10, children: [
          Expanded(
              child: Text(p.label,
                  style: const TextStyle(fontWeight: FontWeight.w500))),
          SizedBox(
              width: width,
              child: Semantics(
                  label: '精确输入${p.label}',
                  child: TextField(
                      key: ValueKey('${p.id}-input'),
                      controller: text,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      textAlign: TextAlign.center,
                      autocorrect: false,
                      enableSuggestions: false,
                      onTapOutside: (_) => FocusScope.of(context).unfocus(),
                      style: TextStyle(
                          color: invalid ? t.error : t.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()]),
                      decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          constraints: const BoxConstraints(minHeight: 44),
                          fillColor: t.surfaceMuted,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 11),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none)),
                      onChanged: _edit))),
        ]);
      }),
      if (invalid)
        Semantics(
            liveRegion: true,
            child: Text(
                '请输入 ${_n(p.min)} 到 ${_n(p.max)}，最多三位小数。仍按 ${_n(widget.value)} 计算。',
                style: TextStyle(color: t.error, fontSize: 13))),
      Semantics(
          label: p.label,
          child: Slider(
              key: ValueKey(p.id),
              min: p.min,
              max: p.max,
              value: widget.value,
              semanticFormatterCallback: (v) => _n(v),
              onChanged: _slide)),
    ]);
  }
}

class _Graph extends CustomPainter {
  const _Graph(this.kind, this.a, this.b, this.blue, this.orange, this.grid);
  final String kind;
  final double a, b;
  final Color blue, orange, grid;
  double get limit => a <= 20 ? 20 : 100;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final pen = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void line(Offset p, Offset q, Color color, [double stroke = 1]) {
      canvas.drawLine(
          p,
          q,
          pen
            ..color = color
            ..strokeWidth = stroke);
    }

    if (kind == 'power') {
      for (var i = 0; i < 10; i++) {
        final cell = Rect.fromLTWH(i * w / 10, 0, w * .09, h);
        final r = RRect.fromRectAndRadius(cell, const Radius.circular(5));
        canvas.drawRRect(r, pen..color = orange);
        canvas.save();
        canvas.clipRect(
            Rect.fromLTWH(cell.left, 0, cell.width * (a - i).clamp(0, 1), h));
        canvas.drawRRect(r, pen..color = blue);
        canvas.restore();
      }
      return;
    }
    for (var i = 0; i <= 4; i++) {
      line(Offset(0, h * i / 4), Offset(w, h * i / 4), grid, i == 2 ? 1.5 : 1);
      if (kind != 'spectrum') {
        line(Offset(w * i / 4, 0), Offset(w * i / 4, h), grid);
      }
    }
    if (kind == 'spectrum') {
      for (var i = 0; i < 3; i++) {
        final value = i == 1 ? 10 : a;
        if (value == 0) continue;
        final x = w * (i + .5) / 3, color = i == 1 ? blue : orange;
        final head = Offset(x, h * (1 - value / 10));
        line(Offset(x, h), head, color, 3);
        canvas.drawCircle(head, 4, pen..color = color);
      }
      return;
    }
    void curve(double Function(double) fn, Color color, {bool dashed = false}) {
      final path = Path()..moveTo(0, h * (1 - fn(0)));
      for (var i = 1; i <= 600; i++) {
        final x = i / 600;
        path.lineTo(w * x, h * (1 - fn(x)));
      }
      canvas.drawPath(
          dashed ? figureDashedPath(path) : path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..strokeJoin = StrokeJoin.round
            ..color = color);
    }

    const tau = 2 * math.pi;
    switch (kind) {
      case 'am':
        double envelope(double x) => (1 + a * math.cos(tau * x)) * .2;
        curve((x) => .5 + envelope(x) * math.cos(10 * tau * x), blue);
        curve((x) => .5 + envelope(x).abs(), orange, dashed: true);
        curve((x) => .5 - envelope(x).abs(), orange, dashed: true);
      case 'fm':
        curve((x) => .5 + .5 * a / limit * math.cos(tau * x * b), blue);
        curve((x) => .5 - .5 * a / limit * math.sin(tau * x * b), orange,
            dashed: true);
      case 'lc':
        final (low, high) = _halfPower(a);
        double xOf(double ratio) => w * (.5 + (ratio - 1) / (2 * b));
        final left = xOf(low), right = xOf(high);
        final y = h * (1 - 1 / math.sqrt2);
        canvas.drawRect(Rect.fromLTRB(left, 0, right, h),
            pen..color = blue.withValues(alpha: .1));
        curve((_) => 1 / math.sqrt2, orange, dashed: true);
        curve((x) {
          final ratio = 1 + b * (2 * x - 1);
          final d = a * (ratio - 1 / ratio);
          return 1 / math.sqrt(1 + d * d);
        }, blue);
        for (final x in [left, right]) {
          line(Offset(x, y), Offset(x, h), orange);
          canvas.drawCircle(Offset(x, y), 3.5, pen..color = orange);
        }
    }
  }

  @override
  bool shouldRepaint(_Graph old) =>
      old.kind != kind ||
      old.a != a ||
      old.b != b ||
      old.blue != blue ||
      old.orange != orange ||
      old.grid != grid;
}
