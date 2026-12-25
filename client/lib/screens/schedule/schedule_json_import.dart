part of '../course_schedule_screen.dart';

List<CustomCourseDraft> _readCourseDrafts(String text,
    {required int maxWeek, required int maxSection}) {
  // 允许代码块前后的说明文字，整批解析成功后才能进入冲突确认。
  final block = RegExp(r'```(?:json)?\s*(\{.*?\})\s*```',
          dotAll: true, caseSensitive: false)
      .firstMatch(text);
  final first = text.indexOf('{');
  final last = text.lastIndexOf('}');
  if (first < 0 || last <= first) throw const FormatException();
  final data = jsonDecode(block?.group(1) ?? text.substring(first, last + 1))
      as Map<String, dynamic>;
  final rows = data['courses'] as List;
  if ((data['action'] ?? 'add') != 'add' || rows.isEmpty) {
    throw const FormatException();
  }

  int number(Object? raw, int max) {
    final value = int.parse(raw.toString());
    if (value < 1 || value > max) throw const FormatException();
    return value;
  }

  return rows.map<CustomCourseDraft>((row) {
    final name = (row['name'] as String).trim();
    final start = number(row['startNode'], maxSection);
    final end = number(row['endNode'], maxSection);
    final weeks =
        (row['weeks'] as List).map((w) => number(w, maxWeek)).toList();
    if (name.isEmpty || end < start || weeks.isEmpty) {
      throw const FormatException();
    }
    return (
      name: name,
      weekday: number(row['dayOfWeek'], 7),
      startSection: start,
      endSection: end,
      weeks: weeks,
      teacher: (row['teacher'] as String?)?.trim(),
      location: (row['location'] as String?)?.trim(),
      note: null,
    );
  }).toList();
}

extension _ScheduleJsonImport on _CourseScheduleScreenState {
  Future<void> _handleAiImport(BuildContext dialogCtx, String text) async {
    if (_isImportingCourses) return;
    final sc = context.read<CourseScheduleProvider>();
    final generation = sc.contextGeneration;
    bool current() =>
        mounted && dialogCtx.mounted && generation == sc.contextGeneration;
    final List<CustomCourseDraft> drafts;
    try {
      drafts = _readCourseDrafts(text,
          maxWeek: sc.currentTerm.maxWeek,
          maxSection: sc.periodSlotCount < 12 ? 12 : sc.periodSlotCount);
    } catch (_) {
      AppFeedback.showSnackBar(context,
          text.trim().isEmpty ? '请先粘贴 JSON 内容' : '只支持添加课程，请检查课程名称、星期、节次和周次',
          isError: true);
      return;
    }

    final conflicts = sc.courses
        .where((old) => drafts.any((draft) =>
            draft.weekday == old.weekday &&
            draft.startSection <= old.endSection &&
            old.startSection <= draft.endSection &&
            (old.weeks.isEmpty || draft.weeks.any(old.weeks.contains))))
        .toList();
    var replaceIds = <int>{};
    if (conflicts.isNotEmpty) {
      final names = conflicts
          .map((c) => '《${c.name} (周${c.weekday} ${_courseSectionLabel(c)})》')
          .join('、');
      final replace = await showAppDialog<bool>(
        context: context,
        builder: (ctx) => AppAlertDialog(
          title: const Text('时间重叠提醒'),
          content: SingleChildScrollView(
            child: Text('新课程与以下课程时间重叠\n\n$names\n\n覆盖会移除这些课程的全部周次。'),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton.tonal(
                style: AppThemeTokens.of(context).tonalButton,
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('同时保留')),
            FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('覆盖原有', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
      if (replace == null || !current()) return;
      if (replace) replaceIds = conflicts.map((c) => c.id).toSet();
    }

    _redraw(() => _isImportingCourses = true);
    var saved = false;
    try {
      final added = await sc.importCustomCourses(drafts,
          isCurrent: current, replaceIds: replaceIds);
      if (!mounted ||
          !dialogCtx.mounted ||
          generation != sc.contextGeneration) {
        return;
      }
      saved = true;
      Navigator.pop(dialogCtx);
      AppFeedback.success(added.isEmpty ? '这些课程已在课表中' : '成功导入 ${added.length} 门课程！', context: context);
      _redraw(() => _hasCache = sc.courses.isNotEmpty);
      if (added.isNotEmpty) await _syncCourseReminders(sc);
    } catch (_) {
      if (mounted && sc.contextGeneration == generation) {
        AppFeedback.showSnackBar(context, saved ? '课程已导入，提醒同步失败' : '课程保存失败，请重试',
            isError: true);
      }
    } finally {
      if (mounted) _redraw(() => _isImportingCourses = false);
    }
  }
}
