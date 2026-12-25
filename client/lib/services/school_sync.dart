import 'dart:async';
import '../features/academic/data/academic_provider_adapters.dart';
import '../features/academic/data/provider_academic_repository.dart';
import '../features/academic/data/datasource/jiaowu_local_data_source.dart';
import '../features/academic/storage/academic_connection_store.dart';
import '../features/academic/storage/academic_session_artifact_vault.dart';
import '../features/academic/storage/academic_storage_preferences.dart';
import '../features/academic/storage/local_academic_account_store.dart';
import '../platform/contracts/preferences_store.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import '../features/academic/application/academic_session_controller.dart';
import '../features/academic/domain/academic_provider.dart';
import '../features/academic/storage/academic_persistence_gate.dart';
import '../features/campus_data/storage/schedule_cache_store.dart';
import '../models/exam_schedule.dart';
import '../models/course_term.dart';
import '../platform/contracts/system_notification_client.dart';
import '../providers/auth_provider.dart';
import '../providers/course_schedule_provider.dart';
import 'course_reminder_service.dart';
import 'exam_schedule_repository.dart';
import 'home_widget_service.dart';

class SchoolSync extends ChangeNotifier with WidgetsBindingObserver {
  SchoolSync(AuthProvider account, this.session, this.schedule)
      : auth = account {
    WidgetsBinding.instance.addObserver(this);
    for (final source in [account, session, schedule]) {
      source.addListener(_changed);
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'refresh' && enabled('background')) {
        return run(background: true);
      }
      return false;
    });
    _changed();
  }
  SchoolSync._worker(this.session, this.schedule) : auth = null;
  final AuthProvider? auth;
  static Future<bool> backgroundRefresh() async {
    final user = await AuthProvider.storedBackgroundUser();
    if (user == null) return false;
    final prefs = await AppPreferencesStore.getInstance();
    final accounts = LocalAcademicAccountStore(user, prefs);
    const provider = AcademicProviderId.syluUndergraduate;
    if (accounts.activeProvider != provider) return false;
    final identity = accounts.identities
        .where((id) => id.providerId == provider)
        .firstOrNull;
    if (identity == null ||
        !AcademicConnectionStore(identity, prefs).connected ||
        !AcademicStoragePreferences(
                appUserId: user, identity: identity, store: prefs)
            .allowsDataPersistence) {
      return false;
    }
    final artifact =
        await AcademicSessionArtifactVault(identity: identity).read();
    if (artifact == null) return false;
    AcademicPersistenceRegistry.set(user, enabled: true);
    final source = UndergraduateAcademicProvider(
        identity: identity, source: JiaowuLocalDataSource());
    final repo = ProviderAcademicRepository(source);
    final session = AcademicSessionController(
        repository: repo, provider: source, identity: identity);
    await session.syncAppUser(user);
    final schedule = CourseScheduleProvider(null, null, null, session)
      ..syncSessionContext(user, identity.studentId);
    final worker = SchoolSync._worker(session, schedule);
    try {
      await schedule.restored;
      await worker.restore();
      if (!worker.ready ||
          !worker.enabled('background') ||
          !worker._automaticDue()) {
        return false;
      }
      await source.restoreSession(artifact);
      repo.markSessionAuthenticated();
      if (!session.isAuthenticated) return false;
      final ok = await worker.run(background: true);
      if (ok) await HomeWidgetService.syncCourseData(schedule);
      return ok;
    } finally {
      worker.dispose();
      schedule.dispose();
      session.dispose();
      AcademicPersistenceRegistry.clear(user);
    }
  }

  final AcademicSessionController session;
  final CourseScheduleProvider schedule;
  static const _channel = MethodChannel('shenliyuan/school_sync');
  Map<String, dynamic> _data = {};
  bool busy = false, _disposed = false, _queued = false;
  String status = '';
  int _epoch = 0;
  Object? _owner;
  bool _loaded = false;
  bool get supported =>
      session.providerId == AcademicProviderId.syluUndergraduate;
  bool enabled(String key) =>
      _data[key] as bool? ?? (key != 'background' && key != 'unread');
  List<String> get history => List<String>.from(_data['history'] ?? []);
  String get last => _data['last'] ?? '尚未同步';
  bool get unread => _data['unread'] == true;
  bool get ready => _loaded && _valid;
  bool get _valid =>
      !_disposed &&
      supported &&
      session.connectionPreference == AcademicConnectionPreference.connected &&
      session.providerRouter?.isProvisional != true &&
      (auth == null ||
          (auth!.isLoggedIn &&
              auth!.user?.legalConsentsActive == true &&
              auth!.user?.legalConsentsRequired != true &&
              auth!.user?.id.toString() == schedule.userId)) &&
      session.identity?.appUserId == schedule.userId &&
      session.identity?.studentId == schedule.sourceAccountId &&
      schedule.syncStore?.identityNamespace == session.identity?.storageId &&
      schedule.isSessionReady &&
      AcademicPersistenceRegistry.allowsWrite(schedule.userId!);
  bool _authenticated = false;
  void _changed() {
    final key = (
      auth?.accountSessionEpoch,
      session.identity,
      session.contextGeneration,
      schedule.syncStore,
      _valid
    );
    final signedIn = session.isAuthenticated && !session.isBusy;
    final login = signedIn && !_authenticated;
    _authenticated = signedIn;
    if (key != _owner) {
      if (_loaded && enabled('background') && !_valid) {
        unawaited(_register(disable: true));
      }
      _owner = key;
      _epoch++;
      _loaded = false;
      busy = false;
      _data = {};
      status = '';
      ExamScheduleRepository.school = const [];
    } else if (!login) {
      return;
    }
    if (_queued) return;
    _queued = true;
    scheduleMicrotask(() async {
      _queued = false;
      if (_disposed) return;
      notifyListeners();
      if (!_valid || busy) return;
      if (!_loaded) await restore();
      if (ready &&
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused) {
        await _foreground();
      }
    });
  }

  Future<void> restore() async {
    if (!_valid || busy) return;
    final epoch = _epoch;
    busy = true;
    try {
      final snapshot = await schedule.syncStore!.readSnapshot();
      if (epoch != _epoch || !_valid) return;
      _data = snapshot?.syncData ?? {};
      _publish();
      _loaded = true;
      status = '';
      if (auth != null) unawaited(_register());
    } catch (_) {
      if (epoch == _epoch) status = '读取教务缓存失败，请重试';
    } finally {
      if (epoch == _epoch) {
        busy = false;
        notifyListeners();
      }
    }
  }

  void _publish() {
    ExamScheduleRepository.school = [
      for (final row in _data['exams'] ?? [])
        ExamModel.fromJson(Map<String, dynamic>.from(row), fromSchool: true)
    ];
  }

  Future<void> _register({bool disable = false}) async {
    try {
      await _channel.invokeMethod(
          'enable',
          !disable &&
              enabled('background') &&
              (enabled('courses') || enabled('tests')));
    } on MissingPluginException {
      return;
    } on PlatformException {
      if (!_disposed) {
        status = '系统未允许后台更新，请在前台同步';
        notifyListeners();
      }
    }
  }

  /// 开关先生效再写盘，不占用 [busy]，其他开关不会跟着禁用；写入失败才退回原值。
  Future<void> setOption(String key, bool value) async {
    if (!ready || enabled(key) == value) return;
    final epoch = _epoch;
    _data = {..._data, key: value};
    notifyListeners();
    try {
      if (!await _persist(const {})) throw StateError('save');
      if (epoch == _epoch &&
          (key == 'background' || key == 'courses' || key == 'tests')) {
        await _register();
      }
    } catch (_) {
      if (epoch != _epoch) return;
      status = '设置保存失败，请重试';
      // 已读只影响提示，存不下也不再弹回未读。
      if (key != 'unread' && enabled(key) == value) {
        _data = {..._data, key: !value};
      }
      notifyListeners();
    }
  }

  /// 打开更新记录即视为看过，课表顶部的提示随之消失。
  void markRead() {
    if (ready && unread) unawaited(setOption('unread', false));
  }

  Future<void> _writes = Future.value();

  /// 写入排队并合并当时最新的设置，同步期间拨动的开关不会被旧值盖掉。
  Future<bool> _persist(Map<String, dynamic> changes) {
    final epoch = _epoch;
    final result = _writes.then((_) async {
      if (epoch != _epoch) return false;
      final saved =
          await schedule.syncStore!.saveSyncData({..._data, ...changes});
      if (saved != ScheduleWriteResult.persisted || epoch != _epoch) {
        return false;
      }
      _data = {..._data, ...changes};
      return true;
    });
    _writes = result.then((_) {}, onError: (_) {});
    return result;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _changed();
      if (!_queued) unawaited(_foreground());
    }
  }

  Future<void> _foreground() async {
    if (!ready || busy || session.isBusy || session.isAwaitingCaptcha) return;
    if (!_automaticDue()) return;
    if (!session.isAuthenticated) {
      final epoch = _epoch;
      if (!await session.ensureAuthenticated()) {
        if (epoch == _epoch) {
          status = '教务会话已失效，请重新登录';
          notifyListeners();
        }
        return;
      }
    }
    await run();
  }

  ({bool courses, bool exams}) _dueItems() {
    final current = CourseTermCatalog.inferCurrentTerm();
    final term = schedule.currentTerm;
    final now = DateTime.now();
    return (
      courses: enabled('courses') &&
          term.year == current.year &&
          term.semester == current.semester &&
          _due('course_${term.year}_${term.semester}', now),
      exams: enabled('tests') &&
          _due('exam_${examLabel(current.year, current.semester)}', now),
    );
  }

  bool _automaticDue() {
    final items = _dueItems();
    return items.courses || items.exams;
  }

  static String examLabel(String year, int semester) =>
      '$year-${int.parse(year) + 1}-${semester == 3 ? "01" : "02"}';

  bool _due(String key, DateTime now) {
    final previous = DateTime.tryParse(_data[key] ?? '');
    return previous == null ||
        now.day != previous.day ||
        now.difference(previous) >= const Duration(hours: 6);
  }

  static String stamp(DateTime d) => d.toString().substring(0, 16);
  static Set<String> courseRows(CourseScheduleProvider sc) => {
        for (final c in sc.baseSchedule)
          for (final m in c.meetings)
            '${c.name} 周${m.weekday} ${m.startSection}–${m.endSection}节 ${m.room ?? ''} ${m.teacher ?? c.teacher ?? ''} 第${(m.weeks.toList()..sort()).join(",")}周'
      };
  Future<bool> run(
      {bool force = false, bool background = false, String? examTerm}) async {
    if (!ready ||
        busy ||
        session.isBusy ||
        (!force && !session.isAuthenticated)) {
      return false;
    }
    final term = schedule.currentTerm;
    final today = CourseTermCatalog.inferCurrentTerm();
    final year = examTerm?.split('-').first ?? today.year;
    final semester = examTerm == null
        ? today.semester
        : examTerm.endsWith('01')
            ? 3
            : 12;
    if (!RegExp(r'^\d{4}$').hasMatch(year)) {
      status = '学期格式错误';
      return false;
    }
    final label = examLabel(year, semester);
    final now = DateTime.now();
    final due = _dueItems();
    final courses = examTerm == null && (force || due.courses);
    final exams = force || due.exams;
    if (!courses && !exams) return false;
    final epoch = _epoch;
    final generation = schedule.contextGeneration;
    bool current() =>
        epoch == _epoch &&
        _valid &&
        generation == schedule.contextGeneration &&
        schedule.currentTerm.id == term.id;
    busy = true;
    status = '正在同步教务';
    notifyListeners();
    final next = <String, dynamic>{};
    final changes = <String>[], results = <String>[];
    bool alert = false;
    bool updated = false;
    try {
      if (courses) {
        final before = courseRows(schedule);
        try {
          final ok = await schedule.syncSchoolCourses(current);
          if (!current()) return false;
          if (ok == null) {
            results.add('正在查看课表存档，已跳过课表更新');
          } else if (!ok) {
            results.add(session.failure?.message ?? '未获取到有效课表，已保留原安排');
          } else {
            final after = courseRows(schedule);
            final added = after.difference(before),
                removed = before.difference(after);
            changes.addAll([
              for (final row in removed) '原安排移除 · $row',
              for (final row in added) '新增 · $row'
            ]);
            if (changes.isNotEmpty) {
              alert = enabled('courseAlert');
              final conflicts =
                  schedule.courses.where((c) => c.hasConflict).toList();
              if (conflicts.isNotEmpty) {
                changes.add('课表冲突 · ${conflicts.map((c) => c.name).join("、")}');
                alert = alert || enabled('conflictAlert');
              }
              if (schedule.overrides
                  .any((o) => o.status.name == 'needsReview')) {
                changes.add('学校安排已变动，请核对本地调课或停课');
              }
            }
            results.add('课表新增 ${added.length}，移除 ${removed.length}');
            next['course_${term.year}_${term.semester}'] =
                now.toIso8601String();
            updated = true;
            final service = CourseReminderService.instance;
            if (await service.isEnabled() && current()) {
              await service.reschedule(
                  courses: schedule.courses,
                  semesterStart: schedule.semesterStart,
                  identity: schedule.academicIdentity);
            }
          }
        } catch (_) {
          results.add(updated ? '课程提醒同步失败' : '课表更新失败，请重试');
        }
      }
      if (exams && current() && (!background || session.isAuthenticated)) {
        try {
          final rows = await session.loadExams(year, semester);
          if (!current()) return false;
          if (rows == null) {
            results.add(session.failure?.message ?? '考试获取失败，请重新登录');
          } else {
            final all = {
              for (final item in ExamScheduleRepository.school)
                item.schoolId!: item
            };
            final old = changes.length;
            final incoming = rows.map((x) => '$label/${x.id}').toSet();
            if (rows.isNotEmpty) {
              for (final item in all.values
                  .where((item) =>
                      item.semester == label &&
                      !incoming.contains(item.schoolId) &&
                      !item.needsReview)
                  .toList()) {
                changes.add('本次教务未列出 · ${item.name}，请核对原安排');
                all[item.schoolId!] = ExamModel(
                    name: item.name,
                    startTime: item.startTime,
                    endTime: item.endTime,
                    location: item.location,
                    semester: label,
                    schoolId: item.schoolId,
                    needsReview: true);
              }
            }
            for (final row in rows) {
              final id = '$label/${row.id}';
              final exam = ExamModel(
                  name: row.name,
                  startTime: row.start,
                  endTime: row.end,
                  location: row.room,
                  semester: label,
                  schoolId: id);
              final previous = all[id];
              if (previous != null &&
                  previous.matches(exam) &&
                  !previous.needsReview) {
                continue;
              }
              String describe(ExamModel x) =>
                  '${x.name} ${stamp(x.startTime)}–${stamp(x.endTime).substring(11)} ${x.location}';
              changes.add(previous == null
                  ? '新增考试 · ${describe(exam)}'
                  : '考试变动 · ${describe(previous)} → ${describe(exam)}');
              all[id] = exam;
            }
            final changedCount = changes.length - old;
            if (changedCount > 0) {
              alert = alert || enabled('examAlert');
              final previousItems = await ExamScheduleRepository().load();
              if (!current()) return false;
              final items = [
                ...all.values,
                ...previousItems.where((e) => e.schoolId == null)
              ];
              final clashes = all.values
                  .where((x) => x.semester == label && items.any(x.clashes))
                  .map((x) => x.name)
                  .toSet();
              if (clashes.isNotEmpty) {
                changes.add('考试安排冲突，请核对 · ${clashes.join("、")}');
                alert = alert || enabled('conflictAlert');
              }
            }
            next['exams'] = [
              for (final x in all.values)
                {
                  ...x.toJson(),
                  'school_id': x.schoolId,
                  if (x.needsReview) 'review': true
                }
            ];
            next['exam_$label'] = now.toIso8601String();
            updated = true;
            results.add(rows.isEmpty
                ? '暂无考试发布，已保留原安排'
                : '考试 ${rows.length} 场，变动 $changedCount 场');
          }
        } catch (_) {
          results.add('考试更新失败，已保留原安排');
        }
      }
      if (!current()) return false;
      if (updated) {
        next['last'] = stamp(now);
        if (changes.isNotEmpty) {
          next['history'] = ['${stamp(now)}  ${changes.join("\n")}', ...history]
              .take(20)
              .toList();
          next['unread'] = true;
        }
        if (!await _persist(next)) {
          if (!current()) return false;
          throw StateError('save');
        }
        if (!current()) return false;
        if (next['exam_$label'] == now.toIso8601String()) {
          _publish();
          final items = await ExamScheduleRepository().load();
          if (!current()) return false;
          await HomeWidgetService.syncExamData(
              items.map((x) => HomeWidgetExamEntry(
                  name: x.name,
                  startTime: x.startTime,
                  endTime: x.endTime,
                  location: x.location)),
              identity: session.identity);
        }
        if (current() && alert) {
          try {
            await SystemNotificationClient.current().showNotification(
                id: 781240,
                title: changes.any((text) => text.contains('冲突'))
                    ? '教务安排存在冲突'
                    : '教务安排有变动',
                body: '请打开课表查看更新记录与冲突',
                payload: {'type': 'school_sync'});
          } catch (_) {
            results.add('系统通知未发送');
          }
        }
      }
      if (current()) status = results.join(' · ');
      return updated;
    } catch (_) {
      if (current()) status = '同步记录保存失败，请重试';
      return false;
    } finally {
      if (epoch == _epoch) {
        if (!current()) status = '学期已切换，请重新同步';
        busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _channel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    auth?.removeListener(_changed);
    session.removeListener(_changed);
    schedule.removeListener(_changed);
    ExamScheduleRepository.school = const [];
    super.dispose();
  }
}
