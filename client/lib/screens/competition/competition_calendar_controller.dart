part of 'competition_center_screen.dart';

class _CalendarController extends ChangeNotifier {
  bool _disposed = false;
  bool get _active => !_disposed;
  void _change(VoidCallback update) {
    update();
    notifyListeners();
  }

  final CompetitionRepository repository;
  _CalendarController(this.repository) {
    _searchController.addListener(notifyListeners);
  }
  List<dynamic> _items = [];
  List<CompetitionCategory> _categories = [];
  bool _loading = true;

  final _searchController = TextEditingController();
  final Set<int> _selectedEventIds = {};
  bool _selectionMode = false;

  @override
  void dispose() {
    _searchController.dispose();
    _disposed = true;
    super.dispose();
  }

  int _serial = 0;
  Future<String?> load() async {
    final serial = ++_serial;
    if (_active) _change(() => _loading = true);
    try {
      final results =
          await Future.wait([repository.calendar(), repository.categories()]);
      if (!_active || serial != _serial) return null;
      _change(() {
        _items = (results[0].data['items'] as List?) ?? [];
        _categories = ((results[1].data as List?) ?? [])
            .map((e) => CompetitionCategory.fromJson(e))
            .toList();
        _loading = false;
      });
      return null;
    } on DioException catch (e) {
      if (!_active || serial != _serial) return null;
      _change(() => _loading = false);
      return AppFeedback.dioErrorMessage(e, fallback: '加载我的竞赛计划失败');
    }
  }

  List<dynamic> _flattenedList(
    Map<String, List<Map<String, dynamic>>> grouped,
  ) {
    final groups = {
      'now': '现在该做',
      'soon': '近期关注',
      'later': '长期关注',
      'done': '已结束',
    };
    final flattened = <dynamic>[];
    for (final key in groups.keys) {
      final groupItems = grouped[key]!;
      if (groupItems.isNotEmpty) {
        flattened.add({
          'isHeader': true,
          'title': groups[key],
          'count': groupItems.length,
        });
        flattened.addAll(groupItems);
      }
    }
    return flattened;
  }

  List<Map<String, dynamic>> get _calendarItems {
    final keyword = _searchController.text.trim().toLowerCase();
    return _items
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((item) {
      if (keyword.isEmpty) return true;
      final title = '${item['title'] ?? ''}'.toLowerCase();
      final userNote = '${item['user_note'] ?? ''}'.toLowerCase();
      final source = competitionSourceLabel(
        '${item['source_type'] ?? ''}',
      ).toLowerCase();
      return title.contains(keyword) ||
          userNote.contains(keyword) ||
          source.contains(keyword);
    }).toList();
  }

  Map<String, List<Map<String, dynamic>>> _groupCalendarItems(
    List<Map<String, dynamic>> items,
  ) {
    final groups = {
      'now': <Map<String, dynamic>>[],
      'soon': <Map<String, dynamic>>[],
      'later': <Map<String, dynamic>>[],
      'done': <Map<String, dynamic>>[],
    };
    for (final item in items) {
      final key = _calendarItemGroup(item);
      groups[key]!.add(item);
    }
    return groups;
  }

  String _calendarItemGroup(Map<String, dynamic> item) {
    final now = DateTime.now();
    final planStatus = _calendarPlanStatus(item);
    final deadline = _parseCalendarDate(item['registration_end']);
    final eventEnd = _parseCalendarDate(item['event_end']);
    final isReference =
        const {'historical', 'estimated'}.contains(_calendarTimeStatus(item));
    // 报名截止后仍可能正在备赛，只有比赛结束或用户主动完成才移入已结束。
    if (planStatus == 'finished' ||
        planStatus == 'archived' ||
        (!isReference && eventEnd != null && eventEnd.isBefore(now))) {
      return 'done';
    }
    final userDeadline = _parseCalendarDate(item['user_deadline']);
    if (_isWithinDays(deadline, now, 30) ||
        _isWithinDays(userDeadline, now, 30) ||
        const {'preparing', 'registered', 'submitted'}.contains(planStatus)) {
      return 'now';
    }
    final sortDate = _parseCalendarDate(item['sort_date']);
    final sortMonth = _calendarInt(item['sort_month']);
    if (_isWithinDays(sortDate, now, 90) || _isNearMonth(sortMonth, now)) {
      return 'soon';
    }
    return 'later';
  }

  Map<String, dynamic> _calendarItemUpdatePayload(Map<String, dynamic> item) {
    return {
      'title': '${item['title'] ?? ''}',
      'summary': '${item['summary'] ?? ''}',
      'description': '${item['description'] ?? ''}',
      'primary_category_id': _calendarInt(item['category_id']),
      'competition_level':
          '${item['competition_level'] ?? item['level'] ?? ''}',
      'school_recognition_status':
          '${item['school_recognition_status'] ?? 'pending'}',
      'recommendation_level': '${item['recommendation_level'] ?? 'A'}',
      'organizer': '${item['organizer'] ?? ''}',
      'registration_end': _calendarDateOnly(item['registration_end']),
      'registration_time_text': '${item['registration_time_text'] ?? ''}',
      'event_start': _calendarDateOnly(item['event_start']),
      'event_time_text': '${item['event_time_text'] ?? ''}',
      'time_precision': '${item['time_precision'] ?? 'unknown'}',
      'time_status': _calendarTimeStatus(item),
      'time_note': '${item['time_note'] ?? ''}',
      'sort_month': _calendarInt(item['sort_month']),
      'user_deadline': _calendarDateOnly(item['user_deadline']),
      'location': '${item['location'] ?? ''}',
      'is_online': item['is_online'] == true,
      'official_url': '${item['official_url'] ?? ''}',
      'notice_url': '${item['notice_url'] ?? ''}',
      'source_channel': 'user_submitted',
      'status': 'draft',
      'tags': <String>[],
      'attachment_urls': <String>[],
    };
  }

  String _calendarPlanStatus(Map<String, dynamic> item) {
    final value = '${item['plan_status'] ?? ''}'.trim();
    return value.isEmpty ? 'watching' : value;
  }

  String _calendarTimeStatus(Map<String, dynamic> item) {
    final value = '${item['time_status'] ?? ''}'.trim();
    if (value.isNotEmpty) return value;
    if (_parseCalendarDate(item['registration_end']) != null) {
      return 'confirmed';
    }
    final text =
        '${item['registration_time_text'] ?? ''} ${item['event_time_text'] ?? ''}';
    if (_containsAny(text, const ['预计', '暂定', '计划', '大概', '约'])) {
      return 'estimated';
    }
    if (_containsAny(text, const ['往年', '历年', '通常', '一般', '参考'])) {
      return 'historical';
    }
    return 'pending';
  }

  int _calendarInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('$value') ?? 0;
  }

  DateTime? _parseCalendarDate(dynamic value) {
    final raw = '${value ?? ''}'.trim();
    if (raw.isEmpty || raw == 'null') return null;
    return DateTime.tryParse(raw);
  }

  String _calendarDateOnly(dynamic value) {
    final parsed = _parseCalendarDate(value);
    if (parsed == null) return '';
    return '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
  }

  bool _isWithinDays(DateTime? date, DateTime now, int days) {
    if (date == null || date.isBefore(now)) return false;
    return date.difference(now).inDays <= days;
  }

  bool _isNearMonth(int month, DateTime now) {
    if (month < 1 || month > 12) return false;
    for (var offset = 0; offset < 3; offset++) {
      final candidate = DateTime(now.year, now.month + offset, 1);
      if (candidate.month == month) return true;
    }
    return false;
  }

  String _planStatusLabel(String value) {
    switch (value) {
      case 'preparing':
        return '准备中';
      case 'registered':
        return '已报名';
      case 'submitted':
        return '已提交';
      case 'finished':
        return '已结束';
      case 'archived':
        return '已归档';
      default:
        return '关注中';
    }
  }
}

class _EventDetailController extends ChangeNotifier {
  bool _disposed = false;
  bool get _active => !_disposed;
  void _change(VoidCallback update) {
    update();
    notifyListeners();
  }

  final CompetitionRepository repository;
  final int eventId;
  _EventDetailController(this.repository, this.eventId);
  CompetitionEvent? _event;
  Map<String, dynamic> _eventRaw = {};
  bool _loading = true;
  String? _error;

  Future<void> _load() async {
    if (_active) {
      _change(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final resp = await repository.event(eventId);
      if (!_active) return;
      _change(() {
        _eventRaw = Map<String, dynamic>.from(resp.data as Map);
        _event = CompetitionEvent.fromJson(_eventRaw);
        _loading = false;
      });
    } catch (error) {
      if (!_active) return;
      _change(() {
        _loading = false;
        _error = error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '比赛详情加载失败')
            : '比赛详情解析失败';
      });
    }
  }

  String _rawValue(String key) => '${_eventRaw[key] ?? ''}'.trim();

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
