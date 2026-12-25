part of 'course_schedule_settings_screen.dart';

/// 没有单独选文字颜色时的字色：自选了课程块颜色就按底色挑看得清的，
/// 「同色深字」用课程块自己的深色。用主题默认配色时返回 null。
Color Function(Color card, double opacity)? scheduleReadableText(
  TimetableColors tokens, {
  required ScheduleColorOption textColor,
  required ScheduleColorOption courseColor,
}) {
  final tinted = textColor == ScheduleColorOption.tinted;
  if (!tinted && courseColor.color == null) return null;
  return (card, opacity) => readableCourseText(
        tokens,
        tinted ? tintedTextColor(card) : tokens.courseCardText,
        card,
        opacity,
      );
}

/// 「课表外观」：上方固定一块真实课表，颜色、字号、行高的改动立刻看到。
class _ScheduleAppearanceScreen extends StatefulWidget {
  const _ScheduleAppearanceScreen({
    required this.settings,
    required this.initialSnapshot,
  });

  final CourseScheduleSettingsScreen settings;
  final CourseScheduleSettingsSnapshot initialSnapshot;

  @override
  State<_ScheduleAppearanceScreen> createState() =>
      _ScheduleAppearanceScreenState();
}

class _ScheduleAppearanceScreenState extends State<_ScheduleAppearanceScreen> {
  late CourseScheduleSettingsSnapshot _snapshot = widget.initialSnapshot;

  /// 拖动中还没保存的值。
  double? _fontScale, _slotHeight, _opacity;
  ScheduleColorOption? _textColor, _courseColor;

  /// 原地展开的颜色行，同一时间只开一个。
  bool? _openForText;

  static String _percent(double value) => '${(value * 100).round()}%';

  CourseScheduleSettingsCallbacks get _callbacks => widget.settings.callbacks;

  Widget _icon(TimetableSettingsIcon icon) =>
      widget.settings.iconBuilder?.call(icon) ?? _DefaultIcon(icon);

  ScheduleColorOption _savedColor({required bool forText}) =>
      widget.settings.readDisplayColor?.call(context, forText: forText) ??
      (forText ? _snapshot.scheduleTextColor : _snapshot.scheduleCourseColor);

  /// 保存后重读；成功与否，界面都以实际存下的值为准。
  Future<void> _save(Future<void> Function() save, VoidCallback clear) async {
    var failed = false;
    try {
      await save();
    } catch (_) {
      failed = true;
    }
    try {
      final next = await _callbacks.reloadSnapshot();
      if (!mounted) return;
      setState(() {
        _snapshot = next;
        clear();
      });
    } catch (_) {
      failed = true;
    }
    if (failed && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没有保存成功，请重试')));
    }
  }

  void _pickColor(ScheduleColorOption value, {required bool forText}) {
    setState(() => forText ? _textColor = value : _courseColor = value);
    _save(
      () => forText
          ? _callbacks.updateScheduleTextColor(value)
          : _callbacks.updateScheduleCourseColor(value),
      () {
        // 等待保存时又选了别的，留着新选的。
        if (forText && _textColor == value) _textColor = null;
        if (!forText && _courseColor == value) _courseColor = null;
      },
    );
  }

  static final _coursePresets = [
    // 同一明度上按色相铺开。
    for (final (index, name) in const [
      '珊瑚粉',
      '杏橙',
      '麦黄',
      '橄榄绿',
      '嫩绿',
      '薄荷青',
      '湖蓝',
      '天蓝',
      '雾蓝紫',
      '丁香紫',
      '樱粉',
    ].indexed)
      ScheduleSwatch(
        ScheduleColorOption.of(fromOklch(.8, .1, (15 + index * 33) % 360)),
        name,
      ),
    for (final (color, name) in const [
      (Color(0xFFFFFFFF), '白色'),
      (Color(0xFF8E98A8), '石板灰'),
      (Color(0xFF1F2937), '深色'),
    ])
      ScheduleSwatch(ScheduleColorOption.of(color), name),
  ];

  static final _textPresets = [
    for (final (color, name) in const [
      (Color(0xFFFFFFFF), '白色'),
      (Color(0xFF1F2937), '深色'),
      (Color(0xFFFFF1CC), '奶黄'),
      (Color(0xFFD6E8FF), '浅蓝'),
      (Color(0xFFD3F5E3), '薄荷'),
      (Color(0xFFECE3FF), '浅紫'),
      (Color(0xFFFFE0E8), '樱粉'),
      (Color(0xFF1E3A5F), '藏青'),
      (Color(0xFF1F4D3A), '墨绿'),
      (Color(0xFF4A2547), '梅色'),
      (Color(0xFF4A3426), '可可'),
      (Color(0xFF5B1F1F), '酒红'),
      (Color(0xFF000000), '黑色'),
    ])
      ScheduleSwatch(ScheduleColorOption.of(color), name),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final transparent =
        widget.settings.scaffoldBackgroundColor == Colors.transparent;
    final textColor = _textColor ?? _savedColor(forText: true);
    final courseColor = _courseColor ?? _savedColor(forText: false);
    final ScheduleAppearance appearance = (
      fontScale: _fontScale ?? _snapshot.scheduleFontScale,
      slotHeight: _slotHeight ?? _snapshot.scheduleSlotHeight,
      opacity: _opacity ?? _snapshot.scheduleCardOpacity,
      textColor: textColor,
      courseColor: courseColor,
    );
    final palette = tokens.coursePalette;
    final cards = [
      for (var i = 0; i < 4; i++)
        courseColor.color ?? palette[i % palette.length],
    ];
    final readable = scheduleReadableText(tokens,
        textColor: textColor, courseColor: courseColor);
    final background = transparent ? Colors.transparent : tokens.background;

    return Theme(
      data: tokens.withAccent(Theme.of(context)),
      child: Scaffold(
        backgroundColor: background,
        appBar: AppBar(
          title: const Text('课表外观'),
          backgroundColor: background,
          foregroundColor: tokens.textPrimary,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: LayoutBuilder(
              builder: (context, constraints) => Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: SizedBox(
                      height: (constraints.maxHeight * .38).clamp(120, 320),
                      child: _preview(tokens, appearance, transparent),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(
                          16, 4, 16, 28 + MediaQuery.paddingOf(context).bottom),
                      children: [
                        _CourseSettingsSection(
                          title: '课程块',
                          children: [
                            _colorRow(
                              forText: false,
                              icon: TimetableSettingsIcon.swatch,
                              title: '课程块颜色',
                              summary: _BlockDots(cards),
                              picker: ScheduleColorPicker(
                                swatches: [
                                  ScheduleSwatch(
                                    ScheduleColorOption.theme,
                                    '按课程配色，每门课一种颜色',
                                    colors: palette.take(6).toList(),
                                  ),
                                  ..._coursePresets,
                                ],
                                selected: courseColor,
                                chroma: .12,
                                fallback: palette.first,
                                onPreview: (value) =>
                                    setState(() => _courseColor = value),
                                onPick: (value) =>
                                    _pickColor(value, forText: false),
                              ),
                            ),
                            _CourseDisplaySliderTile(
                              icon: _icon(TimetableSettingsIcon.opacity),
                              title: '课程块不透明度',
                              value: appearance.opacity,
                              min: .1,
                              max: 1,
                              divisions: 18,
                              format: _percent,
                              onChanged: (value) =>
                                  setState(() => _opacity = value),
                              onChangeEnd: (value) => _save(
                                () => _callbacks.updateScheduleOpacity(value),
                                () => _opacity = null,
                              ),
                            ),
                            _CourseDisplaySliderTile(
                              icon: _icon(TimetableSettingsIcon.height),
                              title: '每节课高度',
                              value: appearance.slotHeight,
                              min: _snapshot.minimumSlotHeight,
                              max: _snapshot.maximumSlotHeight,
                              divisions: (_snapshot.maximumSlotHeight -
                                      _snapshot.minimumSlotHeight)
                                  .round(),
                              format: (value) =>
                                  _percent(value / _snapshot.defaultSlotHeight),
                              onChanged: (value) =>
                                  setState(() => _slotHeight = value),
                              onChangeEnd: (value) => _save(
                                () =>
                                    _callbacks.updateScheduleSlotHeight(value),
                                () => _slotHeight = null,
                              ),
                            ),
                          ],
                        ),
                        _CourseSettingsSection(
                          title: '文字',
                          children: [
                            _colorRow(
                              forText: true,
                              icon: TimetableSettingsIcon.textcolor,
                              title: '文字颜色',
                              summary: _TextChips([
                                for (final card in cards.take(3))
                                  (
                                    Color.alphaBlend(
                                      card.withValues(
                                          alpha: appearance.opacity),
                                      tokens.background,
                                    ),
                                    textColor.color == null
                                        ? readable?.call(
                                                card, appearance.opacity) ??
                                            tokens.courseCardText
                                        : readableCourseText(
                                            tokens,
                                            textColor.color!,
                                            card,
                                            appearance.opacity,
                                          ),
                                  ),
                              ]),
                              picker: ScheduleColorPicker(
                                swatches: [
                                  ScheduleSwatch(
                                    ScheduleColorOption.theme,
                                    '默认，跟随主题',
                                    colors: [
                                      tokens.courseCardText,
                                      tokens.surfaceMuted,
                                    ],
                                  ),
                                  ScheduleSwatch(
                                    ScheduleColorOption.tinted,
                                    '同色深字，每块用自己的深色',
                                    colors: [
                                      for (final color in palette.take(6))
                                        tintedTextColor(color),
                                    ],
                                  ),
                                  ..._textPresets,
                                ],
                                selected: textColor,
                                chroma: .1,
                                fallback: const Color(0xFF1E3A5F),
                                onPreview: (value) =>
                                    setState(() => _textColor = value),
                                onPick: (value) =>
                                    _pickColor(value, forText: true),
                              ),
                            ),
                            _CourseDisplaySliderTile(
                              icon: _icon(TimetableSettingsIcon.fontsize),
                              title: '字体大小',
                              value: appearance.fontScale,
                              min: .8,
                              max: 1.5,
                              divisions: 14,
                              format: _percent,
                              onChanged: (value) =>
                                  setState(() => _fontScale = value),
                              onChangeEnd: (value) => _save(
                                () => _callbacks.updateScheduleFontScale(value),
                                () => _fontScale = null,
                              ),
                            ),
                          ],
                        ),
                        _CourseSettingsSection(
                          title: '',
                          children: [
                            _CourseSettingsTile(
                              icon: _icon(TimetableSettingsIcon.reset),
                              title: '恢复默认显示',
                              showChevron: false,
                              onTap: () => _save(
                                _callbacks.resetScheduleDisplay,
                                () => _textColor = _courseColor = null,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 预览可以上下滚、左右翻周；铺在和课表页一样的底色上。
  Widget _preview(
      TimetableColors tokens, ScheduleAppearance appearance, bool transparent) {
    final radius = BorderRadius.circular(TimetableShape.of(context).lg);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: tokens.divider, width: .5),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(
          color: transparent ? Colors.transparent : tokens.card,
          child: widget.settings.previewBuilder?.call(context, appearance) ??
              _SchedulePreview(
                slotHeight: appearance.slotHeight,
                fontScale: appearance.fontScale,
                opacity: appearance.opacity,
                textColor: appearance.textColor,
                courseColor: appearance.courseColor,
              ),
        ),
      ),
    );
  }

  Widget _colorRow({
    required bool forText,
    required TimetableSettingsIcon icon,
    required String title,
    required Widget summary,
    required Widget picker,
  }) {
    final open = _openForText == forText;
    return Column(
      children: [
        Semantics(
          expanded: open,
          child: _CourseSettingsTile(
            icon: _icon(icon),
            title: title,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                summary,
                const SizedBox(width: 3),
                AnimatedRotation(
                  turns: open ? .25 : 0,
                  duration: ScheduleReveal.duration(context),
                  curve: Curves.easeOutCubic,
                  child: Icon(Icons.chevron_right_rounded,
                      size: 21, color: TimetableColors.of(context).chevron),
                ),
              ],
            ),
            onTap: () => setState(() => _openForText = open ? null : forText),
          ),
        ),
        ScheduleReveal(open: open, child: picker),
      ],
    );
  }
}

/// 课程块颜色行右侧：前几门课的颜色叠成一排小圆点。
class _BlockDots extends StatelessWidget {
  const _BlockDots(this.colors);

  final List<Color> colors;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 16.0 + (colors.length - 1) * 11,
        height: 16,
        child: Stack(
          children: [
            for (final (index, color) in colors.indexed)
              Positioned(
                left: index * 11,
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                    border: Border.all(
                        color: TimetableColors.of(context).card, width: 1.5),
                  ),
                ),
              ),
          ],
        ),
      );
}

/// 文字颜色行右侧：几个小课程块，上面写一个「文」。
class _TextChips extends StatelessWidget {
  const _TextChips(this.chips);

  final List<(Color card, Color text)> chips;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (card, text) in chips)
              Container(
                margin: const EdgeInsets.only(left: 3),
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: card,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  '文',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    color: text,
                  ),
                ),
              ),
          ],
        ),
      );
}

class _CourseDisplaySliderTile extends StatelessWidget {
  const _CourseDisplaySliderTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.format,
    required this.onChanged,
    required this.onChangeEnd,
  });

  static const double _thumbRadius = 11;

  final Widget icon;
  final String title;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String Function(double value) format;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 11, bottom: 5),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                SizedBox.square(dimension: 30, child: icon),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(title,
                      style: TextStyle(
                          fontSize: 16,
                          height: 1.35,
                          color: tokens.textPrimary)),
                ),
                const SizedBox(width: 12),
                Text(
                  format(value),
                  style: TextStyle(
                    fontSize: 15,
                    color: tokens.contentSecondary,
                    // 等宽数字，拖动时不左右跳。
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          // 轨道两端各内缩一个圆钮半径，往外让出来后正好对齐标题和数值。
          Padding(
            padding: const EdgeInsets.only(
              left: _titleInset - _thumbRadius,
              right: 16 - _thumbRadius,
            ),
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                activeTrackColor: tokens.primary,
                inactiveTrackColor: tokens.surfaceMuted,
                activeTickMarkColor: Colors.transparent,
                inactiveTickMarkColor: Colors.transparent,
                thumbColor: Colors.white,
                thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: _thumbRadius, elevation: 3),
                overlayColor: Colors.transparent,
                overlayShape:
                    const RoundSliderOverlayShape(overlayRadius: _thumbRadius),
              ),
              child: SizedBox(
                height: 36,
                child: Slider(
                  value: value,
                  min: min,
                  max: max,
                  divisions: divisions,
                  semanticFormatterCallback: (value) =>
                      '$title ${format(value)}',
                  onChanged: onChanged,
                  onChangeEnd: onChangeEnd,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 还没有课程时的示例课表，按真实大小画。
class _SchedulePreview extends StatelessWidget {
  const _SchedulePreview({
    required this.slotHeight,
    required this.fontScale,
    required this.opacity,
    required this.textColor,
    required this.courseColor,
  });

  static const double _top = 10;

  static const _samples = [
    (day: 0, start: 0, span: 2, name: '高等数学', location: 'A-310', color: 0),
    (day: 1, start: 0, span: 1, name: '大学英语', location: 'B-204', color: 1),
    (day: 2, start: 1, span: 1, name: '体育', location: '体育馆', color: 4),
    (day: 3, start: 0, span: 2, name: '程序设计', location: 'C-105', color: 2),
    (day: 5, start: 0, span: 2, name: '大学物理', location: 'A-118', color: 5),
  ];

  final double slotHeight;
  final double fontScale;
  final double opacity;
  final ScheduleColorOption textColor;
  final ScheduleColorOption courseColor;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return Semantics(
      label: '课表预览',
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: ClipRect(
            child: SizedBox.expand(
              child: LayoutBuilder(builder: (context, constraints) {
                final column = (constraints.maxWidth - timeColumnWidth) / 7;
                return Stack(
                  children: [
                    for (var i = 0;
                        i < scheduleSectionStarts.length &&
                            _top + i * slotHeight < constraints.maxHeight;
                        i++) ...[
                      Positioned(
                        left: 0,
                        top: _top + i * slotHeight,
                        width: timeColumnWidth,
                        height: slotHeight,
                        child: Center(
                          child: Text(
                            '${i + 1}\n${scheduleSectionStarts[i]}\n${scheduleSectionEnds[i]}',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 11,
                                height: 1.3,
                                color: tokens.textSecondary),
                          ),
                        ),
                      ),
                      if (i > 0)
                        Positioned(
                          left: timeColumnWidth,
                          right: 0,
                          top: _top + i * slotHeight - .5,
                          height: .5,
                          child: ColoredBox(color: tokens.timetableGrid),
                        ),
                    ],
                    for (final sample in _samples)
                      Positioned(
                        left: timeColumnWidth + sample.day * column + 1.5,
                        width: column - 3,
                        top: _top + sample.start * slotHeight,
                        height: sample.span * slotHeight - 2,
                        child: _card(tokens, sample, column),
                      ),
                  ],
                );
              }),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(
    TimetableColors tokens,
    ({
      int day,
      int start,
      int span,
      String name,
      String location,
      int color
    }) sample,
    double column,
  ) {
    final palette = tokens.coursePalette;
    final color = courseColor.color ?? palette[sample.color % palette.length];
    return TimetableCourseCard(
      columnWidth: column,
      height: sample.span * slotHeight - 2,
      name: sample.name,
      location: sample.location,
      color: color,
      opacity: opacity,
      textColor: textColor.color == null
          ? scheduleReadableText(tokens,
                      textColor: textColor, courseColor: courseColor)
                  ?.call(color, opacity) ??
              tokens.courseCardText
          : readableCourseText(tokens, textColor.color!, color, opacity),
      fontScale: fontScale,
    );
  }
}
