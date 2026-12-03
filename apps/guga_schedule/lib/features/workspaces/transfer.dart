import 'dart:convert';
import 'package:html/parser.dart' as html;
import 'package:timetable/timetable.dart';
import '../school_import/import_draft.dart';
import 'workspace.dart';

const _columns = ['课程名称', '星期', '起始节', '结束节', '周次', '教师', '地点'];

List<List<String>> _csv(String text) {
  final result = <List<String>>[];
  var row = <String>[], value = StringBuffer(), quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (c == '"') {
      if (quoted && i + 1 < text.length && text[i + 1] == '"') {
        value.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (c == ',' && !quoted) {
      row.add(value.toString());
      value = StringBuffer();
    } else if ((c == '\n' || c == '\r') && !quoted) {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(value.toString());
      if (row.any((v) => v.isNotEmpty)) result.add(row);
      row = [];
      value = StringBuffer();
    } else {
      value.write(c);
    }
  }
  if (quoted) throw const FormatException('CSV 引号未闭合');
  row.add(value.toString());
  if (row.any((v) => v.isNotEmpty)) result.add(row);
  return result;
}

List<int> _weeks(String value) {
  final values = <int>{};
  for (final item
      in value.trim().split(RegExp(r'[,、，\s]+')).where((s) => s.isNotEmpty)) {
    final m = RegExp(
      r'^(\d+)(?:-(\d+))?(单|双)?$',
    ).firstMatch(item.replaceAll('周', ''));
    if (m == null) throw const FormatException('周次格式无效');
    final start = int.parse(m[1]!), end = int.parse(m[2] ?? m[1]!);
    if (start < 1 || end > 60 || start > end) {
      throw const FormatException('教学周超出范围');
    }
    for (var w = start; w <= end; w++) {
      if (m[3] == null || (m[3] == '单' ? w.isOdd : w.isEven)) values.add(w);
    }
  }
  return values.toList()..sort();
}

String csvSchedule(LocalTerm term) {
  String escaped(Object? s) =>
      '"${(s ?? '').toString().replaceAll('"', '""')}"';
  return [
    _columns,
    for (final c in term.blocks)
      [
        c.name,
        c.weekday,
        c.startSection,
        c.endSection,
        c.weeks.join(','),
        c.teacher,
        c.location,
      ],
  ].map((r) => r.map(escaped).join(',')).join('\r\n');
}

DateTime _day(LocalTerm t, int week, int weekday) => DateTime.utc(
  t.start.year,
  t.start.month,
  t.start.day,
).add(Duration(days: (week - 1) * 7 + weekday - t.start.weekday));
String _clockStamp(DateTime day, String time) =>
    '${calendarDate(day).replaceAll('-', '')}T${time.replaceAll(':', '')}00';
String _icsText(String value) => value
    .replaceAll('\\', '\\\\')
    .replaceAll('\n', r'\n')
    .replaceAll(',', '\\,')
    .replaceAll(';', '\\;');
String icsSchedule(LocalTerm t) {
  final lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//Guga//Timetable//ZH',
    'CALSCALE:GREGORIAN',
  ];
  final stamp =
      '${DateTime.now().toUtc().toIso8601String().split('.').first.replaceAll(RegExp('[-:]'), '')}Z';
  for (final c in t.blocks) {
    if (c.endSection > t.ends.length && t.customClock(c) == null) {
      throw const FormatException('导出日历前请补齐末节作息');
    }
    for (final w in c.weeks) {
      final day = _day(t, w, c.weekday);
      final periods = t.periodsOn(day), custom = t.customClock(c);
      lines.addAll([
        'BEGIN:VEVENT',
        'UID:${t.id}-${deterministicStringHash(c.meetingKey ?? c.name)}-$w-${c.startSection}-${c.weekday}@guga',
        'DTSTAMP:$stamp',
        'DTSTART;TZID=Asia/Shanghai:${_clockStamp(day, custom?.$1 ?? periods.starts[c.startSection - 1])}',
        'DTEND;TZID=Asia/Shanghai:${_clockStamp(day, custom?.$2 ?? periods.ends[c.endSection - 1])}',
        'SUMMARY:${_icsText(c.name)}',
        'LOCATION:${_icsText(c.location ?? "")}',
        'END:VEVENT',
      ]);
    }
  }
  return [...lines, 'END:VCALENDAR', ''].join('\r\n');
}

ImportDraft parseScheduleFile(String name, String text, LocalTerm t) {
  final ext = name.split('.').last.toLowerCase();
  text = text.replaceFirst(RegExp('^\uFEFF'), '');
  if (ext == 'json') {
    final data = jsonDecode(text);
    if (data is Json && data['schema'] == 1 && data['table'] is Json) {
      final restored = LocalTerm.read(data['table']);
      return ImportDraft(
        restored.courses,
        source: restored.name,
        sourceTerm: restored.term,
        start: restored.start,
        weeks: restored.weeks,
        starts: restored.starts,
        ends: restored.ends,
        restored: restored,
      );
    }
    final rows = data is List
        ? data
        : data is Json
        ? data['courses']
        : null;
    if (rows is! List) throw const FormatException('文件中没有课程列表');
    return ImportDraft.capture(
      {
        'rows': [
          for (final row in rows)
            if (row is Json)
              {
                ...row,
                'day': row['weekday'] ?? row['day'],
                'startSection': row['start_section'] ?? row['startSection'],
                'endSection': row['end_section'] ?? row['endSection'],
                'position': row['location'] ?? row['position'],
                'courseCode': row['course_code'] ?? row['courseCode'],
                'teachingClassId':
                    row['teaching_class_id'] ?? row['teachingClassId'],
              }
            else
              null,
        ],
      },
      t,
      name,
    );
  }
  if (ext == 'ics') {
    if (!text.startsWith('BEGIN:VCALENDAR') ||
        !text.trimRight().endsWith('END:VCALENDAR')) {
      throw const FormatException('日历格式无效');
    }
    final rows = <Json>[];
    for (final m in RegExp(
      r'BEGIN:VEVENT([\s\S]*?)END:VEVENT',
    ).allMatches(text.replaceAll(RegExp(r'\r?\n[ \t]'), ''))) {
      final fields = <String, String>{};
      for (final line in m[1]!.split(RegExp(r'\r?\n'))) {
        final pos = line.indexOf(':');
        if (pos < 1) continue;
        final key = line.substring(0, pos);
        if (key.contains('TZID=') && !key.endsWith('TZID=Asia/Shanghai')) {
          throw const FormatException('仅支持北京时间或 UTC 日历');
        }
        fields[key.split(';').first] = line.substring(pos + 1);
      }
      if (fields.containsKey('RRULE') || fields.containsKey('RDATE')) {
        throw const FormatException('请导出展开后的逐次日历事件');
      }
      DateTime read(String key) {
        final v = DateTime.tryParse(fields[key] ?? '');
        if (v == null) throw const FormatException('日历事件缺少上课或下课时间');
        return v.isUtc ? v.add(const Duration(hours: 8)) : v;
      }

      final start = read('DTSTART'), end = read('DTEND');
      String clock(DateTime v) =>
          '${v.hour.toString().padLeft(2, '0')}:${v.minute.toString().padLeft(2, '0')}';
      final periods = t.periodsOn(start);
      final first = periods.starts.indexOf(clock(start)),
          last = periods.ends.indexOf(clock(end));
      final week =
          (DateTime.utc(
                    start.year,
                    start.month,
                    start.day,
                  ).difference(_day(t, 1, 1)).inDays /
                  7)
              .floor() +
          1;
      if (first < 0 || last < first || week < 1 || week > 60) {
        throw const FormatException('日历时间与目标课表的开学日或作息不匹配');
      }
      String decode(String key) => (fields[key] ?? '').replaceAllMapped(
        RegExp(r'\\([nN,;\\])'),
        (m) => m[1]!.toLowerCase() == 'n' ? '\n' : m[1]!,
      );
      rows.add({
        'name': decode('SUMMARY'),
        'position': decode('LOCATION'),
        'day': start.weekday,
        'startSection': first + 1,
        'endSection': last + 1,
        'weeks': [week],
      });
    }
    return ImportDraft.capture({'rows': rows}, t, name);
  }
  final List<List<String>> records;
  if (ext == 'csv') {
    records = _csv(text);
  } else if (ext == 'html' || ext == 'htm') {
    final table = html.parse(text).querySelector('table');
    if (table == null) throw const FormatException('HTML 缺少课表表格');
    records = table
        .querySelectorAll('tr')
        .map(
          (tr) => tr.children
              .where((c) => ['th', 'td'].contains(c.localName))
              .map((c) => c.text.trim())
              .toList(),
        )
        .toList();
  } else {
    throw const FormatException('请选择 JSON、CSV、HTML 或 ICS 文件');
  }
  if (records.isEmpty || !_columns.take(5).every(records.first.contains)) {
    throw FormatException('前五项必需列名为 ${_columns.take(5).join("、")}');
  }
  final rows = <Json>[];
  for (final record in records.skip(1)) {
    String field(String title) {
      final i = records.first.indexOf(title);
      return i < 0 || i >= record.length ? '' : record[i].trim();
    }

    rows.add({
      'name': field(_columns[0]),
      'day': field(_columns[1]),
      'startSection': field(_columns[2]),
      'endSection': field(_columns[3]),
      'weeks': _weeks(field(_columns[4])),
      'teacher': field(_columns[5]),
      'position': field(_columns[6]),
    });
  }
  return ImportDraft.capture({'rows': rows}, t, name);
}

String backupSchedule(LocalTerm t) => jsonEncode({
  'schema': 1,
  'table': t.toJson()
    ..remove('school')
    ..['reminders'] = false,
});

String scheduleRowsJson(LocalTerm term) =>
    jsonEncode(term.blocks.map((block) => block.toJson()).toList());
