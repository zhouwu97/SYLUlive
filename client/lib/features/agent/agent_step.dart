part of 'agent_turn.dart';

String stepSummary(String name, Object? result) {
  if (result == null || result is Map && result.containsKey('error')) {
    return result is Map ? '${result['error']}' : '失败';
  }
  if (name == loadSkillName) return '';
  if (result case {'status': String status}) return status;
  if (result case {'free_count': int free, 'unknown_count': int unknown}) {
    return '$free 台空闲反馈，$unknown 台无反馈';
  }
  if ((name, result)
      case (
        'get_erke',
        {'earned': num earned, 'required': num required, 'count': int count}
      )) {
    return '$earned / $required 学分 · $count 项活动';
  }
  if (result case {'sides': List sides}) {
    final idle = sides.where((s) => s['available'] == true).length;
    return '${sides.length} 个机位 · $idle 个可用';
  }
  if (result case {'items': List items}) return '${items.length} 条';
  if (result case {'rows': List rows}) {
    return '${result['count'] ?? rows.length} 行';
  }
  if (name == 'calculate_academics' && result is Map) {
    final gpa = result['gpa'];
    return gpa is num ? gpa.toStringAsFixed(2) : '无可计算课程';
  }
  if (result case {'modules': List modules}) {
    final short = modules.where((m) {
      final gap = m['gap'];
      return m['optional'] != true && gap is num && gap > 0;
    }).length;
    return short == 0 ? '学分已满足' : '学分差 $short 类';
  }
  if (result case {'count': int count}) {
    return '$count ${name == 'get_grades' ? '门' : '项'}';
  }
  if (result case {'total': Object total}) return '$total 分';
  if (result case {'slots': List slots}) return '${slots.length} 段';
  if (result case {'canteens': List places, 'dishes': List dishes}) {
    return '${places.length + dishes.length} 条';
  }
  final rows = result is Map
      ? result['grades'] ?? result['activities'] ?? result['scores']
      : result;
  if (rows is! List) return '完成';
  if (name == 'get_schedule' && rows.isNotEmpty) {
    final day = DateTime.parse(rows.first['from']);
    final single = rows.every((e) =>
        e['from'].substring(0, 10) == rows.first['from'].substring(0, 10));
    return '${single ? '${weekday(day)} ' : ''}${rows.length} 节课';
  }
  final unit = switch (name) {
    'get_schedule' => '节课',
    'get_exams' => '场',
    'get_personal_calendar' => '个日程',
    _ => '条'
  };
  return '${rows.length} $unit';
}

/// 数据来自学校还是本机缓存，非学校数据返回空。
String stepSource(Object? result) => switch (result) {
      {'source': 'cache', 'refresh_error': String reason} =>
        '使用缓存（${reason.split('，').first}）',
      {'source': 'live'} => '学校最新数据',
      _ => ''
    };

/// 本步查了什么，参数不完整时返回空，由工具自身报告错误。
String stepQuery(Data args) {
  final from = DateTime.tryParse('${args['from']}')?.toLocal();
  final to = DateTime.tryParse('${args['to']}')?.toLocal();
  String day(DateTime d) => '${d.month} 月 ${d.day} 日';
  String? range;
  if (from != null && to != null) {
    // 结束时间不含在内，次日零点应显示为前一天。
    final last = day(to.subtract(const Duration(seconds: 1)));
    range = day(from) == last ? last : '${day(from)}至 $last';
  }
  return [
    range,
    if (args['minutes'] case final int minutes when minutes > 1)
      '至少 $minutes 分钟',
    args['query'] ?? args['course'] ?? args['title'],
    args['category'],
    if (args['floor'] != null) '${args['floor']} 楼',
    if (args['position'] != null) '${args['position']} 号位',
    if (args['scan'] == true) '确认后扫码',
    switch (args['view']) {
      'programs' => '程序和价格',
      'orders' => '本人进度',
      'devices' => '已登记机位',
      _ => null,
    },
    if (args['year'] != null) '${args['year']} 学年',
    if (args['target_gpa'] != null) '目标 ${args['target_gpa']}',
  ].nonNulls.where((v) => '$v'.trim().isNotEmpty).join('，');
}

class AgentStep {
  AgentStep(this.label, {required this.name, this.query = '', this.round = 0});
  final String label, name, query;
  final started = DateTime.now();
  final int round;
  final watch = Stopwatch()..start();
  bool? success;
  String detail = '进行中', source = '';

  // 仅供本轮进度展示。查询起点不是命中页，概览也不表示读过整页。
  List<int> displayPages = const [];
  bool fileOverview = false;

  void previewFile(Data args, {required int? pages}) {
    if (name != 'read_file') return;
    fileOverview = args['view'] == 'overview';
    final part = args['part'];
    if (!fileOverview &&
        pages != null &&
        part is int &&
        part > 0 &&
        part <= pages) {
      displayPages = [part];
    }
  }

  void showFileResult(Object? result) {
    if (fileOverview ||
        name != 'read_file' && name != 'search_file' ||
        result is! Map ||
        result['unit'] != '页') {
      return;
    }
    final items = result[name == 'search_file' ? 'matches' : 'items'];
    if (items is List) {
      displayPages = [
        for (final item in items)
          if (item case {'part': int page} when page > 0) page
      ];
    }
  }

  /// 未授权或中途停止，不算失败。
  bool skipped = false;

  /// 从历史恢复，没有用时。
  bool saved = false;
  bool get failed => success == false && !skipped;

  /// 载入技能和参考记忆只是准备，不算查过资料。
  bool get guide => name == loadSkillName || name == recallName;
  void finish(bool ok) {
    watch.stop();
    success = ok;
    detail = ok ? '完成' : '失败';
  }
}
