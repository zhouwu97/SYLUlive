import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:timetable/timetable.dart';
import 'package:uuid/uuid.dart';

import '../../accent.dart';

typedef Json = Map<String, dynamic>;

String localId() => const Uuid().v4();
String calendarDate(DateTime date) => date.toIso8601String().split('T').first;
DateTime schoolToday([DateTime? instant]) {
  final china = (instant ?? DateTime.now()).toUtc().add(
    const Duration(hours: 8),
  );
  return DateTime(china.year, china.month, china.day);
}

typedef SchoolPeriods = ({List<String> starts, List<String> ends});

/// A template contains the complete effective periods after the bridge merges the school's overrides.
class DatedPeriods {
  DatedPeriods._(this.data, this.periods);
  final Json data;
  final SchoolPeriods periods;
  String get name => data['name']?.toString() ?? '';
  String get first => data['startDate'] as String;
  String get last => data['endDate'] as String;

  factory DatedPeriods.create(
    String name,
    DateTime first,
    DateTime last,
    List<String> starts,
    List<String> ends,
  ) => DatedPeriods._(
    {
      'name': name,
      'startDate': calendarDate(first),
      'endDate': calendarDate(last),
      'timeSlots': [
        for (var i = 0; i < starts.length; i++)
          {'number': i + 1, 'startTime': starts[i], 'endTime': ends[i]},
      ],
    },
    (starts: starts, ends: ends),
  );

  factory DatedPeriods.read(Json value) {
    final slots = (value['timeSlots'] as List).cast<Json>();
    final starts = [for (final slot in slots) slot['startTime'] as String];
    final ends = [for (final slot in slots) slot['endTime'] as String];
    bool iso(String d) {
      final parsed = DateTime.tryParse(d);
      return parsed != null && calendarDate(parsed) == d;
    }

    final first = value['startDate'] as String,
        last = value['endDate'] as String;
    if (!iso(first) ||
        !iso(last) ||
        first.compareTo(last) > 0 ||
        !validPeriods(starts, ends)) {
      throw const FormatException('组合作息日期或钟点无效');
    }
    return DatedPeriods._(value, (starts: starts, ends: ends));
  }
}

class LocalTerm {
  LocalTerm(this.workspace, this.id, this.name, this.term, this.start);
  factory LocalTerm.create(String name, {String? workspace, String? term}) {
    final today = schoolToday();
    return LocalTerm(
      workspace ?? localId(),
      localId(),
      name,
      term ?? '${today.year} · ${today.month < 8 ? "春季" : "秋季"}',
      today.subtract(Duration(days: today.weekday - 1)),
    );
  }

  final String workspace;
  final String id;
  String name;
  String term;
  DateTime start;
  int weeks = 20;
  List<String> starts = [...scheduleSectionStarts];
  List<String> ends = [...scheduleSectionEnds];
  List<DatedPeriods> datedPeriods = [];
  String periodPlanName = '';
  Json schoolConfig = {};
  List<Course> courses = [];

  SchoolPeriods periodsOn(DateTime date) {
    final day = calendarDate(date);
    for (final template in datedPeriods) {
      if (day.compareTo(template.first) >= 0 &&
          day.compareTo(template.last) <= 0) {
        return template.periods;
      }
    }
    return (starts: starts, ends: ends);
  }

  (String, String)? customClock(CourseBlock block) {
    if (block.overrideId != null &&
        overrides.any(
          (o) =>
              o.id == block.overrideId &&
              o.type == ScheduleOverrideType.reschedule,
        )) {
      return null;
    }
    final label = block.periodLabel?.split('–');
    if (label == null ||
        label.length != 2 ||
        !validPeriods([label.first], [label.last])) {
      return null;
    }
    return (label.first, label.last);
  }

  List<ScheduleOverride> overrides = [];
  Map<String, ({String name, String from})> courseNames = {};
  Json appearance = {};

  /// 课程名 → 调色板槽位。按（星期, 节次）出现顺序分配，分好后不再变。
  Map<String, int> colors = {};
  String? school;
  String? sourceTerm;
  bool reminders = false;
  int advance = 10;

  String get title => '$name · $term';
  String get headerTerm {
    final value = sourceTerm ?? term;
    final year = RegExp(r'^(\d{4})').firstMatch(value)?.group(1);
    if (year == null) return term;
    final semester =
        RegExp(r'第[一二三]学期').firstMatch(value)?.group(0) ??
        (value.contains('春季')
            ? '第二学期'
            : value.contains('秋季')
            ? '第一学期'
            : null);
    return semester == null ? term : '${year.substring(2)} $semester';
  }

  /// 设置页用的完整写法，如「2026–2027 学年 · 第一学期」；认不出时用原名。
  String get fullTerm {
    final value = sourceTerm ?? term;
    final semester = headerTerm.split(' ').last;
    final span = RegExp(r'(\d{4})\D{1,3}(\d{4})').firstMatch(value);
    final year = int.tryParse(RegExp(r'^\d{4}').stringMatch(value) ?? '');
    if (!semester.endsWith('学期') || year == null) return term;
    final from = span != null
        ? int.parse(span.group(1)!)
        : semester == '第一学期'
        ? year
        : year - 1;
    return '$from–${from + 1} 学年 · $semester';
  }

  List<ResolvedMeeting> get resolved => const ScheduleResolver().resolve(
    baseSchedule: courses,
    overrides: overrides,
    totalTeachingWeeks: weeks,
  );
  List<CourseBlock> get blocks => [
    for (final meeting in resolved)
      if (courseNames[meeting.courseKey] case final rename?)
        CourseBlock.fromResolvedMeeting(
          meeting.copyWith(courseName: rename.name),
        )
      else
        CourseBlock.fromResolvedMeeting(meeting),
  ];
  void renameCourse(String key, String name) {
    final from = courses.firstWhere((course) => course.courseKey == key).name;
    if (name == from) {
      courseNames.remove(key);
    } else {
      courseNames[key] = (name: name, from: from);
    }
  }

  bool _infoRule(ScheduleOverride o, CourseBlock block) =>
      o.courseKey == block.courseKey &&
      o.meetingKey == block.meetingKey &&
      (!o.type.affectsTime || o.toRoom != null);

  bool hasCourseInfoEdits(CourseBlock block) =>
      courseNames.containsKey(block.courseKey) ||
      overrides.any((o) => _infoRule(o, block));

  void restoreCourseInfo(CourseBlock block) {
    courseNames.remove(block.courseKey);
    overrides = [
      for (final o in overrides)
        if (!_infoRule(o, block))
          o
        else if (o.type.affectsTime)
          o.copyWith(clearRoom: true),
    ];
  }

  Meeting meeting(String key) =>
      courses.expand((c) => c.meetings).firstWhere((m) => m.meetingKey == key);

  /// 调课可选的原始安排：去掉已删除（停课、提前结课）的周。
  /// 编辑调课时选周来自原始安排，选到这些周会把删除记录覆盖掉、让课复活。
  Meeting adjustable(String key) {
    final base = meeting(key);
    final cancelled = {
      for (final o in overrides)
        if (o.meetingKey == key &&
            o.type == ScheduleOverrideType.cancel &&
            o.status == ScheduleOverrideStatus.active)
          ...o.affectedWeeks,
    };
    return base.copyWith(weeks: base.weeks.difference(cancelled));
  }

  /// 要添加或修改的课与现有课程在哪些周时间重叠；修改时传入原课，排除它自己。
  List<ScheduleConflictInfo> overlaps(
    CustomCourseDraft d, {
    CourseBlock? self,
  }) => const ScheduleConflictService()
      .check(
        currentResolved: [
          for (final m in resolved)
            if (m.meetingKey != self?.meetingKey) m,
        ],
        targetCourseKey: '',
        targetMeetingKey: '',
        targetWeekday: d.weekday,
        targetStartSection: d.startSection,
        targetEndSection: d.endSection,
        targetWeeks: d.weeks.toSet(),
      )
      .conflicts;

  /// 给还没有颜色的课程依次取第一个空闲槽位；槽位用完才循环。
  void assignColors(int slots) {
    final names =
        (blocks..sort(
              (a, b) => a.weekday != b.weekday
                  ? a.weekday - b.weekday
                  : a.startSection - b.startSection,
            ))
            .map((b) => b.name)
            .toSet();
    final used = {
      for (final n in names)
        if (colors[n] case final i?) i,
    };
    for (final n in names.where((n) => !colors.containsKey(n))) {
      var slot = 0;
      while (used.contains(slot) && slot < slots) {
        slot++;
      }
      colors[n] = slot < slots ? slot : colors.length % slots;
      used.add(colors[n]!);
    }
  }

  Json toJson() => {
    'id': id,
    'workspace': workspace,
    'name': name,
    'term': term,
    'start': calendarDate(start),
    'weeks': weeks,
    'starts': starts,
    'ends': ends,
    if (datedPeriods.isNotEmpty)
      'combo': {
        'name': periodPlanName,
        'publicSchedules': [for (final p in datedPeriods) p.data],
      },
    if (schoolConfig.isNotEmpty) 'schoolConfig': schoolConfig,
    'courses': courses.map((c) => c.toJson()).toList(),
    'overrides': overrides.map((o) => o.toJson()).toList(),
    if (courseNames.isNotEmpty)
      'courseNames': {
        for (final MapEntry(:key, :value) in courseNames.entries)
          key: {'name': value.name, 'from': value.from},
      },
    'appearance': appearance,
    if (colors.isNotEmpty) 'colors': colors,
    'school': school,
    'sourceTerm': sourceTerm,
    'reminders': reminders,
    'advance': advance,
  };

  factory LocalTerm.read(Json json) {
    final term =
        LocalTerm(
            json['workspace'] as String,
            json['id'] as String,
            json['name'] as String,
            json['term'] as String,
            DateTime.parse(json['start'] as String),
          )
          ..weeks = json['weeks'] as int
          ..starts = List<String>.from(json['starts'])
          ..ends = List<String>.from(json['ends'])
          ..schoolConfig = Json.of((json['schoolConfig'] as Json?) ?? {})
          ..periodPlanName = json['combo']?['name'] as String? ?? ''
          ..datedPeriods = ((json['combo']?['publicSchedules'] as List?) ?? [])
              .cast<Json>()
              .map(DatedPeriods.read)
              .toList()
          ..courses = (json['courses'] as List)
              .cast<Json>()
              .map(Course.fromJson)
              .toList()
          ..overrides = (json['overrides'] as List)
              .cast<Json>()
              .map(ScheduleOverride.fromJson)
              .toList()
          ..courseNames = (json['courseNames'] as Json? ?? {}).map(
            (key, value) => MapEntry(key, (
              name: value['name'] as String,
              from: value['from'] as String,
            )),
          )
          ..appearance = Map<String, dynamic>.of(json['appearance'] as Json)
          ..colors = Map<String, int>.from(json['colors'] as Json? ?? {})
          ..school = json['school'] as String?
          ..sourceTerm = json['sourceTerm'] as String?
          ..reminders = json['reminders'] as bool
          ..advance = json['advance'] as int;
    bool validSetting(String key, double min, double max) {
      final value = term.appearance[key];
      return value == null ||
          (value is num && value.isFinite && value >= min && value <= max);
    }

    if (term.start.year < 2000 ||
        term.start.year > 2100 ||
        term.id.isEmpty ||
        term.workspace.isEmpty ||
        !validSetting('opacity', 0.1, 1) ||
        !validSetting('font', 0.8, 1.5) ||
        !validSetting('height', 55, 120) ||
        ['text', 'color', 'background'].any(
          (k) => term.appearance[k] != null && term.appearance[k] is! String,
        ) ||
        term.advance < 0 ||
        term.advance > 1440 ||
        term.courses.map((c) => c.courseKey).toSet().length !=
            term.courses.length ||
        term.name.trim().isEmpty ||
        term.term.trim().isEmpty ||
        term.weeks < 1 ||
        term.weeks > 60 ||
        !validPeriods(term.starts, term.ends) ||
        term.datedPeriods.any(
          (t) => t.periods.starts.length != term.starts.length,
        ) ||
        term.courses.any(
          (c) =>
              c.name.trim().isEmpty ||
              c.semesterId != term.id ||
              c.meetings.any(
                (m) =>
                    m.weekday < 1 ||
                    m.weekday > 7 ||
                    m.startSection < 1 ||
                    m.endSection < m.startSection ||
                    m.endSection > 48 ||
                    m.weeks.any((w) => w < 1 || w > 60),
              ),
        )) {
      throw const FormatException('课表日期、作息或排课格式无效');
    }
    return term;
  }

  void saveManual(
    CustomCourseDraft draft, {
    String? courseKey,
    String? meetingKey,
  }) {
    final key = courseKey ?? localId();
    final meeting = Meeting(
      meetingKey: meetingKey ?? localId(),
      weekday: draft.weekday,
      startSection: draft.startSection,
      endSection: draft.endSection,
      weeks: draft.weeks.toSet(),
      room: draft.location,
      teacher: draft.teacher,
      note: draft.note,
    );
    final index = courses.indexWhere((c) => c.courseKey == key);
    final meetings = index < 0
        ? [meeting]
        : [
            for (final m in courses[index].meetings)
              m.meetingKey == meeting.meetingKey ? meeting : m,
          ];
    final course = Course(
      courseKey: key,
      semesterId: id,
      source: CourseSource.manual,
      name: draft.name,
      teacher: draft.teacher,
      meetings: meetings,
    );
    if (index < 0) {
      courses.add(course);
    } else {
      courses[index] = course;
    }
  }

  void adjust(
    CourseBlock block,
    ScheduleOverrideType type,
    Set<int> affected, {
    CourseAdjustmentTarget? target,
    String? teacher,
    int offset = 0,
    bool replace = false,
    String? editing,
  }) {
    final course = courses.firstWhere(
      (item) => item.courseKey == block.courseKey,
    );
    final base = course.meetings.firstWhere(
      (item) => item.meetingKey == block.meetingKey,
    );
    final now = DateTime.now();
    final rules = <ScheduleOverride>[];
    for (final old in overrides) {
      if (old.id == editing) continue;
      if (old.meetingKey == base.meetingKey &&
          old.courseKey == course.courseKey &&
          old.isActive &&
          type.conflictsWith(old.type)) {
        final rest = old.affectedWeeks.difference(affected);
        if (rest.isNotEmpty) rules.add(old.copyWith(affectedWeeks: rest));
      } else {
        rules.add(old);
      }
    }
    rules.add(
      ScheduleOverride(
        id: editing ?? localId(),
        semesterId: id,
        courseKey: block.courseKey!,
        meetingKey: base.meetingKey,
        type: type,
        affectedWeeks: affected,
        weekOffset: offset,
        replaceSameCourse: replace,
        toWeekday: target?.weekday,
        toStartSection: target?.startSection,
        toEndSection: target?.endSection,
        toRoom: target?.newRoom,
        toTeacher: teacher,
        fromWeekday: base.weekday,
        fromStartSection: base.startSection,
        fromEndSection: base.endSection,
        fromRoom: base.room,
        fromTeacher: type == ScheduleOverrideType.changeTeacher
            ? (base.teacher ?? course.teacher)
            : null,
        sourceSnapshotHash: base.computeSnapshotHash(),
        createdAt: now,
        updatedAt: now,
      ),
    );
    overrides = rules;
  }
}

/// 「第 1–8、10 周」式的上课周说明。
String weeksLabel(Iterable<int> weeks) {
  final sorted = weeks.toSet().toList()..sort();
  final parts = <String>[];
  for (var i = 0; i < sorted.length;) {
    var j = i;
    while (j + 1 < sorted.length && sorted[j + 1] == sorted[j] + 1) {
      j++;
    }
    parts.add(j == i ? '${sorted[i]}' : '${sorted[i]}–${sorted[j]}');
    i = j + 1;
  }
  return '第 ${parts.join('、')} 周';
}

/// 「与「高数」第 1–4 周时间重叠」，多门用分号隔开。
String overlapText(List<ScheduleConflictInfo> conflicts) => conflicts
    .map(
      (c) => '与「${c.existingCourseName}」${weeksLabel(c.conflictingWeeks)}时间重叠',
    )
    .join('；');

bool validPeriods(List<String> starts, List<String> ends) {
  final clock = RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$');
  return starts.isNotEmpty &&
      starts.length <= 48 &&
      starts.length == ends.length &&
      List.generate(
        starts.length,
        (i) =>
            clock.hasMatch(starts[i]) &&
            clock.hasMatch(ends[i]) &&
            starts[i].compareTo(ends[i]) < 0 &&
            (i == 0 || ends[i - 1].compareTo(starts[i]) <= 0),
      ).every((ok) => ok);
}

class Workbook {
  Workbook(this.activeId, this.tables);
  String activeId;
  final List<LocalTerm> tables;

  /// 界面主色（GugaAccent.name），全局生效，不随课表存档导出。
  String accent = 'blue';

  /// 深浅色：system 跟随手机，light / dark 为手动指定。全局生效。
  String theme = 'system';

  /// 设置页按住圆钮解锁的「开发者」分组。全局生效。
  bool developer = false;
  final List<Json> customSchools = [];
  bool calendarEnabled = false;
  String? calendarId;

  /// Android「常驻通知栏」：前台服务挂一张课程卡片，让提醒在后台被清理后照常送达。
  bool keepAlive = false;
  LocalTerm get active => tables.firstWhere((t) => t.id == activeId);
  factory Workbook.initial() {
    final first = LocalTerm.create('我的课表');
    return Workbook(first.id, [first]);
  }
  Json toJson() => {
    'schema': 1,
    'active': activeId,
    'accent': accent,
    'theme': theme,
    if (developer) 'developer': true,
    if (customSchools.isNotEmpty) 'customSchools': customSchools,
    if (calendarEnabled) 'calendarEnabled': true,
    if (calendarId != null) 'calendarId': calendarId,
    if (keepAlive) 'keepAlive': true,
    'tables': tables.map((v) => v.toJson()).toList(),
  };
  factory Workbook.read(Json data) {
    if (data['schema'] != 1) throw const FormatException('不支持此课表文件版本');
    final book =
        Workbook(
            data['active'] as String,
            (data['tables'] as List).cast<Json>().map(LocalTerm.read).toList(),
          )
          ..accent = data['accent'] is String
              ? data['accent'] as String
              : 'blue'
          ..theme = const ['light', 'dark'].contains(data['theme'])
              ? data['theme'] as String
              : 'system'
          ..developer = data['developer'] == true
          ..calendarEnabled = data['calendarEnabled'] == true
          ..calendarId = data['calendarId'] as String?
          ..keepAlive = data['keepAlive'] == true;
    book.customSchools.addAll(
      (data['customSchools'] as List? ?? const []).cast<Json>().map(Json.of),
    );
    if (book.tables.where((t) => t.id == book.activeId).length != 1 ||
        book.tables.map((t) => t.id).toSet().length != book.tables.length) {
      throw const FormatException('课表索引损坏');
    }
    return book;
  }
}

class WorkspaceStore extends ChangeNotifier {
  WorkspaceStore(this.file);
  final File file;
  late Workbook book;
  int revision = 0;
  bool _writing = false;
  static Future<WorkspaceStore> open() async {
    final dir = await getApplicationSupportDirectory();
    final store = WorkspaceStore(File('${dir.path}/guga-workspaces-v1.json'));
    await store.load();
    return store;
  }

  Future<void> load() async {
    if (await file.exists()) {
      book = Workbook.read(jsonDecode(await file.readAsString()) as Json);
      // 旧文件没有颜色记录：先在内存里补齐，下次保存时写入。
      for (final t in book.tables) {
        t.assignColors(gugaCoursePalette.length);
      }
    } else {
      book = Workbook.initial();
      await change((_) {});
    }
  }

  Future<void> change(void Function(Workbook) update, {int? expected}) async {
    if (_writing || expected != null && expected != revision) {
      throw StateError('课表已变化，请重新打开');
    }
    _writing = true;
    try {
      final next = Workbook.read(book.toJson());
      update(next);
      for (final t in next.tables) {
        t.assignColors(gugaCoursePalette.length);
      }
      final pending = File('${file.path}.tmp');
      await pending.writeAsString(jsonEncode(next.toJson()), flush: true);
      await pending.rename(file.path);
      book = next;
      revision++;
      notifyListeners();
    } finally {
      _writing = false;
    }
  }
}
