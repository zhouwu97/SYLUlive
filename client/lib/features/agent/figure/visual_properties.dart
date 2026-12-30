part of 'language.dart';

// 在表达式求值后校验。首帧和交互更新共用组件契约。
extension _VisualProperties on _Runtime {
  void _validateVisual(String type, Map<String, Object?> p, int at) {
    Never invalid(String field, String reason) =>
        fail(at, '<$type> $field $reason');

    void icon(Object? name) {
      if (name is! String || !figureIconPaths.containsKey(name)) {
        invalid('图标名', '无效，请用内置名称，如 cpu、globe、check-circle');
      }
    }

    void boolean(String key) {
      if (p.containsKey(key) && p[key] is! bool) invalid(key, '应为布尔值');
    }

    void text(String key) {
      if (p.containsKey(key) && p[key] is! String) invalid(key, '应为字符串');
    }

    num? maximum() {
      if (!p.containsKey('max')) return null;
      final v = p['max'];
      if (v is! num || !v.isFinite || v <= 0) invalid('max', '应为正的有限数');
      return v;
    }

    void check(String field, Object? value, num? max) {
      if (value is! num ||
          !value.isFinite ||
          value < 0 ||
          max != null && value > max) {
        invalid(field, '须为非负有限数且不超过 max');
      }
    }

    // 显示项只收单值。误绑定整条工具记录时，不能把未选字段一起格式化出来。
    void cell(Object? value) {
      if (value is Map || value is List || value is num && !value.isFinite) {
        invalid('值', '请指定单个字段');
      }
    }

    if (const {'text', 'title', 'caption', 'metric', 'callout', 'math'}
        .contains(type)) {
      cell(p['value']);
    }
    switch (type) {
      case 'lab':
        tick(at, 20000);
        if (!const {'power', 'am', 'fm', 'lc'}.contains(p['kind'])) {
          invalid('kind', '仅支持 power、am、fm、lc');
        }
      case 'plan':
        final tasks = _list(p['tasks'], at, 12, 1);
        tick(at, 6000 + tasks.length * 500);
        if (tasks.toSet().length != tasks.length ||
            tasks.any(
                (v) => v is! String || v.trim().isEmpty || v.length > 100)) {
          invalid('tasks', '每项须为 1 到 100 字的文本');
        }
      case 'quiz':
        tick(at, 12000);
        if (p.containsKey('mode') && p['mode'] != 'exam') {
          invalid('mode', '整卷测验用 exam，逐题反馈时省略');
        }
        try {
          p['items'] =
              _list(p['items'], at, 10, 1).map(LessonQuestion.parse).toList();
        } on FormatException catch (e) {
          invalid('items', e.message);
        }
      case 'chart':
        try {
          final chart = FigureChartData.read(p);
          tick(at, 200 + chart.labels.length * chart.series.length * 4);
          // 舍弃原始行及未选列。读图、复制、切表都使用同一份可见数据。
          p
            ..clear()
            ..['chart'] = chart;
        } on FormatException catch (e) {
          fail(at, '<chart> ${e.message}');
        }
      case 'image':
        final index = p['index'];
        if (index is! num || index < 1 || index % 1 != 0) {
          invalid('index', '应为从 1 起的照片编号');
        }
        text('alt');
      case 'input':
        final mode = p['type'] ?? 'text';
        if (mode != 'text' && mode != 'number') {
          invalid('type', '应为 text 或 number');
        }
        final v = p['value'];
        if (v != null &&
            (mode == 'number'
                ? v is! num || !v.isFinite
                : v is! String || v.length > 200)) {
          invalid('value', '需要与输入类型匹配，文本最多 200 字');
        }
      case 'date':
        for (final key in ['value', 'min', 'max']) {
          final raw = p[key];
          if (raw == null || raw == '') continue;
          final date = figureDate(raw);
          if (date == null || date.year < 2000 || date.year > 2100) {
            invalid(key, '应为 2000 至 2100 年间的 YYYY-MM-DD');
          }
        }
        final min = figureDate(p['min']), max = figureDate(p['max']);
        if (min != null && max != null && min.isAfter(max)) {
          invalid('min', '不能晚于 max');
        }
      case 'timer':
        final minutes = p['minutes'] ?? 0, seconds = p['seconds'] ?? 0;
        if (minutes is! num ||
            seconds is! num ||
            !minutes.isFinite ||
            !seconds.isFinite ||
            minutes < 0 ||
            seconds < 0 ||
            minutes > 1440 ||
            seconds > 86400 ||
            minutes * 60 + seconds < 1 ||
            minutes * 60 + seconds > 86400) {
          invalid('时长', '用 minutes、seconds 给出 1 秒至 24 小时');
        }
      case 'table':
        final columns = _list(p['columns'], at, 12, 1);
        columns.forEach(cell);
        for (final row in _list(p['rows'], at, 100)) {
          _list(row, at, columns.length, columns.length).forEach(cell);
        }
      case 'slider':
      case 'stepper':
        for (final key in ['value', 'min', 'max', 'step']) {
          if (key != 'value' && !p.containsKey(key)) continue;
          final v = p[key];
          if (v is! num || !v.isFinite) invalid(key, '需要有限数值');
        }
        final min = p['min'] as num? ?? 0;
        final max = p['max'] as num? ?? min + 100;
        if (max <= min || (p['step'] as num? ?? 1) <= 0) {
          invalid('范围', '需要递增范围和正步长');
        }
        if (p.containsKey('marks')) {
          for (final mark in _list(p['marks'], at, 16)) {
            cell(mark is Map ? mark['label'] : mark);
          }
        }

      case 'checkbox':
        if (p['value'] is! bool) invalid('value', '需要布尔值');
      case 'segmented':
        for (final option in _list(p['options'], at, 12, 1)) {
          if (option is Map) {
            if (option['label'] is! String || !option.containsKey('value')) {
              invalid('options', '需要 label 和 value');
            }
          } else if (option is! String && option is! num) {
            invalid('options', '需要文字或数字');
          }
        }
      case 'icon':
        icon(p['name']);
      case 'title':
        text('tag');
      case 'grid-item':
        text('title');
        if (p.containsKey('icon')) icon(p['icon']);
      case 'list':
        if (p.containsKey('connector') &&
            !const {'solid', 'divider', 'arrow'}.contains(p['connector'])) {
          invalid('connector', '应为 solid、divider 或 arrow');
        }
      case 'list-item':
        text('title');
        text('tag');
        text('label');
        boolean('current');
        text('group');
        if (p.containsKey('icon')) icon(p['icon']);
      case 'callout':
        boolean('inline');

      case 'progress':
        {
          boolean('showMax');
          final max = maximum() ?? 100;
          check('value', p['value'], max);
          if (p.containsKey('before')) check('before', p['before'], max);
          if (p.containsKey('target')) {
            if (p.containsKey('before')) invalid('target', '与 before 二选一');
            check('target', p['target'], max);
          }
        }
      case 'sequence':
        final actors = p['actors'], messages = p['messages'];
        bool validText(Object? v) =>
            v is String && v.trim().isNotEmpty && v.length <= 256;
        if (actors is! List ||
            actors.length < 2 ||
            actors.length > 4 ||
            !actors.every(validText)) {
          invalid('actors', '需要 2 至 4 个参与者名称，每项 1 至 256 字');
        }
        if (messages is! List || messages.isEmpty || messages.length > 32) {
          invalid('messages', '需要 1 至 32 条消息');
        }
        tick(at, messages.length * 64);
        bool lane(Object? v) =>
            v is num && v >= 0 && v < actors.length && v % 1 == 0;
        for (final (i, m) in messages.indexed) {
          if (m is! List ||
              m.length < 3 ||
              m.length > 5 ||
              !lane(m[0]) ||
              !lane(m[1]) ||
              m[0] == m[1] ||
              !validText(m[2]) ||
              m.length == 5 && !validText(m[4])) {
            invalid(
              'messages[$i]',
              '应为 [起点,终点,消息,可选颜色,可选说明]，双方用不同的有效下标，文字每项 1 至 256 字',
            );
          }
        }
      case 'donut_chart':
      case 'bar_chart':
        boolean('percent');
        boolean('ranked');
        if (p['ranked'] == true && p.containsKey('labels')) {
          invalid('ranked', '仅用于横条');
        }
        final series = p['series'];
        if (!p.containsKey('labels')) {
          for (final item in _list(series, at, 32, 1)) {
            if (item is! Map || item['label'] is! String) {
              invalid('series', '需要名称');
            }
            check('value', item['value'], maximum());
          }
          return;
        }
        final labels = p['labels'];
        bool isLabel(Object? v) =>
            v is String && v.trim().isNotEmpty && v.length <= 256;
        if (labels is! List ||
            labels.isEmpty ||
            labels.length > 16 ||
            !labels.every(isLabel)) {
          invalid('labels', '需要 1 至 16 个非空横轴标签，每项至多 256 字');
        }
        if (series is! List || series.isEmpty || series.length > 4) {
          invalid('series', '需要 1 至 4 组数据');
        }
        final digits = p['digits'];
        if (p.containsKey('digits') &&
            (digits is! num || digits < 0 || digits > 6 || digits % 1 != 0)) {
          invalid('digits', '应为 0 至 6 的整数');
        }
        text('title');
        text('unit');
        final max = maximum();
        tick(at, labels.length * series.length * 32);
        for (final (i, s) in series.indexed) {
          if (s is! Map || !isLabel(s['label'])) {
            invalid('series[$i].label', '需要非空系列名，至多 256 字');
          }
          final values = s['values'];
          if (values is! List || values.length != labels.length) {
            invalid('series[$i].values', '应与 labels 等长');
          }
          for (final (j, v) in values.indexed) {
            check('series[$i].values[$j]', v, max);
          }
        }
    }
  }
}
