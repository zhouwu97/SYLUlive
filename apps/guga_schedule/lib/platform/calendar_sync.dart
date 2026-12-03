import '../features/workspaces/transfer.dart';
import '../features/workspaces/workspace.dart';
import 'projection.dart';

typedef CalendarEvent = ({
  String title,
  String location,
  String teacher,
  int start,
  int end,
  bool hasAlarm,
});

Map<String, CalendarEvent> calendarEvents(LocalTerm term) {
  int time(DateTime day, String clock) => DateTime.parse(
    '${calendarDate(day)}T$clock:00+08:00',
  ).millisecondsSinceEpoch;
  final events = <String, CalendarEvent>{};
  for (final (:course, :day, :start, :end, :week) in courseOccurrences(term)) {
    if (week > term.weeks) continue;
    final baseId =
        '${course.courseKey}|${course.meetingKey}|${calendarDate(day)}';
    var id = baseId;
    if (events.containsKey(id)) {
      final timedId = '$baseId|$start';
      id = timedId;
      for (var sequence = 2; events.containsKey(id); sequence++) {
        id = '$timedId|$sequence';
      }
    }
    events[id] = (
      title: course.name,
      location: course.location ?? '',
      teacher: course.teacher ?? '',
      start: time(day, start),
      end: time(day, end),
      hasAlarm: false,
    );
  }
  return events;
}

({Map<String, CalendarEvent> upsert, List<String> delete}) calendarDelta(
  Map<String, CalendarEvent> before,
  Map<String, CalendarEvent> after,
) => (
  upsert: {
    for (final MapEntry(:key, :value) in after.entries)
      if (before[key] != value) key: value,
  },
  delete: [
    for (final key in before.keys)
      if (!after.containsKey(key)) key,
  ],
);

Future<T?> _calendar<T>(String action, [Json args = const {}]) =>
    schedulePlatform.invokeMethod<T>('calendarSync', {
      'action': action,
      ...args,
    });

Future<bool> requestCalendarPermission() async =>
    await _calendar<bool>('permission') == true;

Future<void> removeSystemCalendar(String id) =>
    _calendar<void>('remove', {'id': id});

Future<String?> syncSystemCalendar(
  String? id,
  LocalTerm term,
  bool Function() current,
) async {
  final snapshot = (await _calendar<Map>('snapshot', {'id': id}))!;
  if (!current()) return null;
  final desired = calendarEvents(term);
  final existing = snapshot['id'] as String?;
  final before = (snapshot['events'] as Map).map<String, CalendarEvent>(
    (id, event) => MapEntry(id as String, (
      title: event['title'] as String,
      location: event['location'] as String,
      teacher: event['teacher'] as String,
      start: event['start'] as int,
      end: event['end'] as int,
      hasAlarm: event['hasAlarm'] == true,
    )),
  );
  final delta = calendarDelta(before, desired);
  if (existing != null && delta.upsert.isEmpty && delta.delete.isEmpty) {
    return existing;
  }
  return _calendar<String>('apply', {
    'id': existing,
    'delete': delta.delete,
    'upsert': delta.upsert.map(
      (key, event) => MapEntry(key, {
        'title': event.title,
        'location': event.location,
        'teacher': event.teacher,
        'start': event.start,
        'end': event.end,
      }),
    ),
  });
}
