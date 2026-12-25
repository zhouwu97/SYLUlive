import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import 'account_cache_namespace.dart';
import 'account_scoped_snapshot_store.dart';
import 'personal_snapshot_models.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';

import '../../academic/storage/academic_persistence_gate.dart';
import '../../academic/storage/academic_connection_store.dart';

/// 仅用户主动关闭本机保存时可以选择临时展示。实际文件错误继续抛给调用方。
enum ScheduleWriteResult { persisted, memoryOnly, rejected, stale, failed }

/// 已验证来源账号的单学期课表快照。
///
/// 课程、隐藏状态、学期起始日期和用户创建的存档共同保存在同一份加密
/// schedule 快照中，避免把任一部分继续落入明文偏好设置。
class ScheduleTermSnapshot {
  ScheduleTermSnapshot({
    List<Map<String, dynamic>> courses = const <Map<String, dynamic>>[],
    List<Map<String, dynamic>> baseCourses = const <Map<String, dynamic>>[],
    List<Map<String, dynamic>> manualCourses = const <Map<String, dynamic>>[],
    List<int> hiddenCourseIds = const <int>[],
    List<Map<String, dynamic>>? overrides,
    this.semesterStart,
    List<ScheduleArchiveSnapshot> archives = const <ScheduleArchiveSnapshot>[],
    this.activeArchiveId,
    this.sourceSnapshotPresent = false,
  })  : courses =
            List<Map<String, dynamic>>.unmodifiable(courses.map(_copyMap)),
        baseCourses =
            List<Map<String, dynamic>>.unmodifiable(baseCourses.map(_copyMap)),
        manualCourses = List<Map<String, dynamic>>.unmodifiable(
            manualCourses.map(_copyMap)),
        overrides = overrides == null
            ? null
            : List<Map<String, dynamic>>.unmodifiable(overrides.map(_copyMap)),
        hiddenCourseIds = List<int>.unmodifiable(hiddenCourseIds),
        archives = List<ScheduleArchiveSnapshot>.unmodifiable(archives);

  final List<Map<String, dynamic>> courses;

  /// 原始教务与自定义课程快照，展示调整结果不得覆盖这两份来源数据。
  final List<Map<String, dynamic>> baseCourses;
  final List<Map<String, dynamic>> manualCourses;
  // 缺失代表旧版分开存储，空数组代表用户已经清空全部调整。
  final List<Map<String, dynamic>>? overrides;
  final List<int> hiddenCourseIds;
  final DateTime? semesterStart;
  final List<ScheduleArchiveSnapshot> archives;
  final String? activeArchiveId;

  /// 兼容旧快照时区分“字段缺失”和“合法空来源”。
  final bool sourceSnapshotPresent;

  ScheduleTermSnapshot copyWith({
    List<Map<String, dynamic>>? courses,
    List<Map<String, dynamic>>? baseCourses,
    List<Map<String, dynamic>>? manualCourses,
    List<int>? hiddenCourseIds,
    List<Map<String, dynamic>>? overrides,
    DateTime? semesterStart,
    bool clearSemesterStart = false,
    List<ScheduleArchiveSnapshot>? archives,
    String? activeArchiveId,
    bool clearActiveArchive = false,
    bool? sourceSnapshotPresent,
  }) {
    return ScheduleTermSnapshot(
      courses: courses ?? this.courses,
      baseCourses: baseCourses ?? this.baseCourses,
      manualCourses: manualCourses ?? this.manualCourses,
      hiddenCourseIds: hiddenCourseIds ?? this.hiddenCourseIds,
      overrides: overrides ?? this.overrides,
      semesterStart:
          clearSemesterStart ? null : (semesterStart ?? this.semesterStart),
      archives: archives ?? this.archives,
      activeArchiveId:
          clearActiveArchive ? null : (activeArchiveId ?? this.activeArchiveId),
      sourceSnapshotPresent:
          sourceSnapshotPresent ?? this.sourceSnapshotPresent,
    );
  }

  Map<String, dynamic> toPayload() {
    final payload = <String, dynamic>{
      'courses': courses.map(_copyMap).toList(growable: false),
      'hidden_course_ids': List<int>.from(hiddenCourseIds),
      if (overrides != null)
        'overrides': overrides!.map(_copyMap).toList(growable: false),
      'semester_start': semesterStart?.toUtc().toIso8601String(),
      'archives': archives.map((archive) => archive.toPayload()).toList(),
      'active_archive_id': activeArchiveId,
    };
    if (sourceSnapshotPresent) {
      payload
        ..['base_courses'] = baseCourses.map(_copyMap).toList(growable: false)
        ..['manual_courses'] =
            manualCourses.map(_copyMap).toList(growable: false)
        ..['source_snapshot_present'] = true;
    }
    return payload;
  }

  factory ScheduleTermSnapshot.fromPayload(Map<String, dynamic> payload) {
    final courses = _copyMapList(payload['courses'], '课程');
    final baseCourses = _copyMapList(
      payload['base_courses'] ?? const <dynamic>[],
      '原始教务课程',
    );
    final manualCourses = _copyMapList(
      payload['manual_courses'] ?? const <dynamic>[],
      '自定义课程',
    );
    final sourceSnapshotPresent = payload.containsKey('base_courses') ||
        payload.containsKey('manual_courses');
    final hiddenCourseIds = _copyIntList(payload['hidden_course_ids'], '隐藏课程');
    final semesterStart = _parseOptionalDateTime(
      payload['semester_start'],
      '学期起始日期',
    );

    final rawArchives = payload['archives'];
    if (rawArchives != null && rawArchives is! List) {
      throw const FormatException('课表存档格式错误');
    }
    final archives = <ScheduleArchiveSnapshot>[];
    for (final rawArchive in rawArchives ?? const <dynamic>[]) {
      if (rawArchive is! Map) {
        throw const FormatException('课表存档格式错误');
      }
      archives.add(
        ScheduleArchiveSnapshot.fromPayload(
          Map<String, dynamic>.from(rawArchive),
        ),
      );
    }

    final rawActiveArchiveId = payload['active_archive_id'];
    if (rawActiveArchiveId != null && rawActiveArchiveId is! String) {
      throw const FormatException('课表活动存档格式错误');
    }
    final activeArchiveId = (rawActiveArchiveId as String?)?.trim();
    if (activeArchiveId != null &&
        activeArchiveId.isNotEmpty &&
        !archives.any((archive) => archive.id == activeArchiveId)) {
      throw const FormatException('课表活动存档归属错误');
    }

    return ScheduleTermSnapshot(
      courses: courses,
      baseCourses: baseCourses,
      overrides: payload.containsKey('overrides')
          ? _copyMapList(payload['overrides'], '调课规则')
          : null,
      manualCourses: manualCourses,
      hiddenCourseIds: hiddenCourseIds,
      semesterStart: semesterStart,
      archives: archives,
      activeArchiveId: activeArchiveId == null || activeArchiveId.isEmpty
          ? null
          : activeArchiveId,
      sourceSnapshotPresent: sourceSnapshotPresent,
    );
  }
}

/// 加密课表中的用户存档，包含元数据和对应课程，不单独落地到明文缓存。
class ScheduleArchiveSnapshot {
  ScheduleArchiveSnapshot({
    required String id,
    required String name,
    required this.createdAt,
    required this.courseCount,
    List<Map<String, dynamic>> courses = const <Map<String, dynamic>>[],
  })  : id = id.trim(),
        name = name.trim(),
        courses = List<Map<String, dynamic>>.unmodifiable(
          courses.map(_copyMap),
        ) {
    if (this.id.isEmpty || this.name.isEmpty || courseCount < 0) {
      throw ArgumentError('课表存档参数无效');
    }
  }

  final String id;
  final String name;
  final DateTime createdAt;
  final int courseCount;
  final List<Map<String, dynamic>> courses;

  ScheduleArchiveSnapshot copyWith({String? name}) {
    return ScheduleArchiveSnapshot(
      id: id,
      name: name ?? this.name,
      createdAt: createdAt,
      courseCount: courseCount,
      courses: courses,
    );
  }

  Map<String, dynamic> toPayload() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'created_at': createdAt.toUtc().toIso8601String(),
      'course_count': courseCount,
      'courses': courses.map(_copyMap).toList(growable: false),
    };
  }

  factory ScheduleArchiveSnapshot.fromPayload(Map<String, dynamic> payload) {
    final id = payload['id'];
    final name = payload['name'];
    final createdAt = _parseRequiredDateTime(payload['created_at'], '课表存档时间');
    final courseCount = payload['course_count'];
    if (id is! String ||
        id.trim().isEmpty ||
        name is! String ||
        name.trim().isEmpty ||
        courseCount is! num ||
        courseCount < 0 ||
        courseCount % 1 != 0) {
      throw const FormatException('课表存档格式错误');
    }
    return ScheduleArchiveSnapshot(
      id: id,
      name: name,
      createdAt: createdAt,
      courseCount: courseCount.toInt(),
      courses: _copyMapList(payload['courses'], '课表存档课程'),
    );
  }
}

/// 从 AES-GCM 认证通过的课表快照解析出的完整学期集合。
class ScheduleVaultSnapshot {
  ScheduleVaultSnapshot({
    this.syncData = const {},
    required Map<String, ScheduleTermSnapshot> terms,
    required this.fetchedAt,
    required this.expiresAt,
    required this.isStale,
    Map<String, dynamic>? selectedTerm,
  })  : terms = Map<String, ScheduleTermSnapshot>.unmodifiable(terms),
        selectedTerm = selectedTerm == null
            ? null
            : Map<String, dynamic>.unmodifiable(selectedTerm);

  final Map<String, dynamic> syncData;
  final Map<String, ScheduleTermSnapshot> terms;
  final Map<String, dynamic>? selectedTerm;
  final DateTime fetchedAt;
  final DateTime? expiresAt;
  final bool isStale;
}

/// 课表个人数据存储。
///
/// 旧 AppPreferencesStore 课表键不含来源学号，因此无法可靠证明归属。本类只会
/// 清理这些键并设置重新同步标记，绝不把它们迁入当前来源账号的保险箱。
class ScheduleCacheStore {
  ScheduleCacheStore({
    required this.appUserId,
    required this.sourceAccountId,
    this.sourceSystem = 'edu',
    this.identityNamespace,
    AccountScopedSnapshotStore? snapshotStore,
    Future<AppPreferencesStore> Function()? preferencesLoader,
    AcademicPersistenceGate? persistenceGate,
  })  : _snapshotStore = snapshotStore ??
            AesGcmAccountScopedSnapshotStore(
              appUserId: appUserId,
              identityNamespace: identityNamespace,
            ),
        _preferencesLoader =
            preferencesLoader ?? AppPreferencesStore.getInstance,
        // 默认绑定账号策略；未知账号由 Registry 失败关闭，禁止意外落盘。
        persistenceGate =
            persistenceGate ?? RegistryAcademicPersistenceGate(appUserId);

  // v1 客户端重写学期时会丢弃内嵌调课规则。写入 v2 后旧版必须走已有的版本拒绝路径。
  static const int schemaVersion = 2;
  static bool _readableVersion(int version) =>
      version == 1 || version == schemaVersion;
  static const Duration _expiry = Duration(days: 14);

  static final Map<String, Future<void>> _mutationTails =
      <String, Future<void>>{};
  static final Map<String, int> _snapshotMutationEpochs = <String, int>{};

  final String appUserId;
  final String sourceAccountId;
  final String sourceSystem;

  /// 完整 AcademicIdentityKey.storageId；为空时兼容旧 app 账号分区。
  final String? identityNamespace;
  final AccountScopedSnapshotStore _snapshotStore;
  final Future<AppPreferencesStore> Function() _preferencesLoader;
  final AcademicPersistenceGate persistenceGate;

  ScheduleVaultSnapshot? _snapshotMemo;
  Future<ScheduleVaultSnapshot?>? _snapshotReadFuture;
  int? _snapshotReadEpoch;
  int _snapshotMutationEpoch = 0;
  int _snapshotObservedEpoch = 0;
  bool _snapshotMemoReady = false;
  bool _closed = false;

  bool get _hasValidNamespace =>
      appUserId.trim().isNotEmpty && sourceAccountId.trim().isNotEmpty;

  Future<ScheduleVaultSnapshot?> readSnapshot() async {
    if (_closed || !_hasValidNamespace) return null;
    await AcademicPersistenceRegistry.waitUntilReady(appUserId);
    if (_closed || !persistenceGate.allowPersonalDataRead) return null;
    await (_mutationTails[_snapshotQueueKey] ?? Future<void>.value());
    if (_closed || !persistenceGate.allowPersonalDataRead) return null;
    final sharedEpoch = _sharedSnapshotMutationEpoch;
    if (_snapshotObservedEpoch != sharedEpoch) {
      _snapshotMemo = null;
      _snapshotMemoReady = false;
      _snapshotObservedEpoch = sharedEpoch;
      _snapshotMutationEpoch = sharedEpoch;
    }
    if (_snapshotMemoReady) return _snapshotMemo;
    final running = _snapshotReadFuture;
    if (running != null && _snapshotReadEpoch == sharedEpoch) return running;
    final epoch = sharedEpoch;
    late Future<ScheduleVaultSnapshot?> operation;
    operation = _readSnapshotFromStore().then((snapshot) {
      if (!_closed &&
          epoch == _snapshotMutationEpoch &&
          epoch == _sharedSnapshotMutationEpoch &&
          identical(_snapshotReadFuture, operation)) {
        _snapshotMemo = snapshot;
        _snapshotMemoReady = true;
      }
      return snapshot;
    }).whenComplete(() {
      if (identical(_snapshotReadFuture, operation)) {
        _snapshotReadFuture = null;
      }
    });
    _snapshotReadFuture = operation;
    _snapshotReadEpoch = epoch;
    return operation;
  }

  Future<ScheduleVaultSnapshot?> _readSnapshotFromStore() async {
    await AcademicPersistenceRegistry.waitUntilReady(appUserId);
    final canRead = persistenceGate.allowPersonalDataRead;
    if (!canRead) {
      return null;
    }
    final encryptedSnapshot = await _snapshotStore.read(
      type: PersonalDataType.schedule,
      sourceSystem: sourceSystem,
      sourceAccountId: sourceAccountId,
    );
    if (encryptedSnapshot == null) return null;
    if (!_readableVersion(encryptedSnapshot.schemaVersion)) {
      throw const PersonalSnapshotStoreException('课表密文快照版本不受支持');
    }
    final rawTerms = encryptedSnapshot.payload['terms'];
    if (rawTerms is! Map) {
      throw const PersonalSnapshotStoreException('课表密文快照格式错误');
    }
    final rawSelectedTerm = encryptedSnapshot.payload['selected_term'];
    if (rawSelectedTerm != null && rawSelectedTerm is! Map) {
      throw const PersonalSnapshotStoreException('课表选中学期格式错误');
    }
    final selectedTerm = rawSelectedTerm == null
        ? null
        : Map<String, dynamic>.from(rawSelectedTerm as Map);
    final terms = Map<String, dynamic>.from(rawTerms);
    final syncData = encryptedSnapshot.payload['sync_data'];
    if (terms.isEmpty && selectedTerm == null && syncData == null) return null;

    final parsed = <String, ScheduleTermSnapshot>{};
    for (final entry in terms.entries) {
      if (!_isTermId(entry.key) || entry.value is! Map) {
        throw const PersonalSnapshotStoreException('课表密文快照格式错误');
      }
      try {
        parsed[entry.key] = ScheduleTermSnapshot.fromPayload(
          Map<String, dynamic>.from(entry.value as Map),
        );
      } on FormatException {
        throw const PersonalSnapshotStoreException('课表密文快照格式错误');
      }
    }
    return ScheduleVaultSnapshot(
      syncData: syncData == null
          ? const {}
          : Map<String, dynamic>.from(syncData as Map),
      terms: parsed,
      selectedTerm: selectedTerm,
      fetchedAt: encryptedSnapshot.fetchedAt,
      expiresAt: encryptedSnapshot.expiresAt,
      isStale: encryptedSnapshot.isStale,
    );
  }

  Future<ScheduleTermSnapshot?> readTerm({
    required String year,
    required int semester,
  }) async {
    final snapshot = await readSnapshot();
    return snapshot?.terms[_termId(year, semester)];
  }

  /// 读取当前身份上次选中的完整学期，供冷启动恢复 Provider 学期语义。
  Future<Map<String, dynamic>?> readSelectedTerm() async {
    final selectedTerm = (await readSnapshot())?.selectedTerm;
    return selectedTerm == null
        ? null
        : Map<String, dynamic>.from(selectedTerm);
  }

  /// 保存当前身份选中的完整学期；与课程共用同一份加密快照和账号命名空间。
  Future<ScheduleWriteResult> writeSelectedTerm(
      Map<String, dynamic> selectedTerm) async {
    final normalized = Map<String, dynamic>.from(selectedTerm);
    final id = normalized['id']?.toString().trim() ?? '';
    final year = normalized['year']?.toString().trim() ?? '';
    final title = normalized['title']?.toString().trim() ?? '';
    final semester = normalized['semester'];
    if (id.isEmpty ||
        year.isEmpty ||
        title.isEmpty ||
        semester is! num ||
        semester <= 0 ||
        semester % 1 != 0) {
      throw const PersonalSnapshotStoreException('选中学期参数无效');
    }
    return _mutateVault(selectedTerm: normalized);
  }

  Future<ScheduleWriteResult> writeCourses({
    required String year,
    required int semester,
    required List<Map<String, dynamic>> courses,
  }) {
    return _mutateTerm(
      year: year,
      semester: semester,
      update: (current) =>
          current.copyWith(courses: _copyMapList(courses, '课程')),
      clearNeedsResync: true,
    );
  }

  /// 保存展示结果及其来源快照。来源字段为新增字段，旧密文仍可按 courses 回退读取。
  Future<ScheduleWriteResult> writeSourceCourses({
    required String year,
    required int semester,
    required List<Map<String, dynamic>> courses,
    required List<Map<String, dynamic>> baseCourses,
    required List<Map<String, dynamic>> manualCourses,
    Iterable<int>? hiddenCourseIds,
    List<Map<String, dynamic>>? overrides,
    Map<String, dynamic>? selectedTerm,
    String? activeArchiveId,
    bool clearActiveArchive = false,
  }) {
    final hidden = hiddenCourseIds?.where((id) => id > 0).toSet().toList()
      ?..sort();
    return _mutateTerm(
      selectedTerm: selectedTerm,
      year: year,
      semester: semester,
      update: (current) => current.copyWith(
        courses: _copyMapList(courses, '课程'),
        baseCourses: _copyMapList(baseCourses, '原始教务课程'),
        manualCourses: _copyMapList(manualCourses, '自定义课程'),
        hiddenCourseIds: hidden,
        overrides: overrides,
        activeArchiveId: activeArchiveId,
        clearActiveArchive: clearActiveArchive,
        sourceSnapshotPresent: true,
      ),
      clearNeedsResync: true,
    );
  }

  Future<ScheduleWriteResult> writeSemesterStart({
    required String year,
    required int semester,
    required DateTime semesterStart,
  }) {
    return _mutateTerm(
      year: year,
      semester: semester,
      update: (current) => current.copyWith(
        semesterStart: DateTime.utc(
          semesterStart.year,
          semesterStart.month,
          semesterStart.day,
        ),
      ),
    );
  }

  Future<void> _mutateArchive({
    required String year,
    required int semester,
    required ScheduleTermSnapshot Function(ScheduleTermSnapshot current) update,
  }) async {
    final result =
        await _mutateTerm(year: year, semester: semester, update: update);
    if (result != ScheduleWriteResult.persisted) {
      throw const PersonalSnapshotStoreException('当前账号无法保存课表存档');
    }
  }

  Future<void> clearActiveArchive({
    required String year,
    required int semester,
  }) {
    return _mutateArchive(
      year: year,
      semester: semester,
      update: (current) => current.copyWith(clearActiveArchive: true),
    );
  }

  Future<void> saveArchive({
    required String year,
    required int semester,
    required ScheduleArchiveSnapshot archive,
  }) {
    return _mutateArchive(
      year: year,
      semester: semester,
      update: (current) {
        final archives = <ScheduleArchiveSnapshot>[
          archive,
          ...current.archives.where((item) => item.id != archive.id),
        ];
        return current.copyWith(archives: archives);
      },
    );
  }

  Future<void> deleteArchive({
    required String year,
    required int semester,
    required String archiveId,
  }) {
    final normalizedId = archiveId.trim();
    if (normalizedId.isEmpty) return Future<void>.value();
    return _mutateArchive(
      year: year,
      semester: semester,
      update: (current) => current.copyWith(
        archives: current.archives
            .where((archive) => archive.id != normalizedId)
            .toList(growable: false),
        clearActiveArchive: current.activeArchiveId == normalizedId,
      ),
    );
  }

  Future<void> renameArchive({
    required String year,
    required int semester,
    required String archiveId,
    required String newName,
  }) {
    final normalizedId = archiveId.trim();
    final normalizedName = newName.trim();
    if (normalizedId.isEmpty || normalizedName.isEmpty) {
      return Future<void>.value();
    }
    return _mutateArchive(
      year: year,
      semester: semester,
      update: (current) => current.copyWith(
        archives: current.archives
            .map(
              (archive) => archive.id == normalizedId
                  ? archive.copyWith(name: normalizedName)
                  : archive,
            )
            .toList(growable: false),
      ),
    );
  }

  Future<void> activateArchive({
    required String year,
    required int semester,
    required String archiveId,
  }) {
    final normalizedId = archiveId.trim();
    if (normalizedId.isEmpty) {
      throw ArgumentError.value(archiveId, 'archiveId');
    }
    return _mutateArchive(
      year: year,
      semester: semester,
      update: (current) {
        if (!current.archives.any((archive) => archive.id == normalizedId)) {
          throw const PersonalSnapshotStoreException('课表存档不存在');
        }
        return current.copyWith(activeArchiveId: normalizedId);
      },
    );
  }

  Future<ScheduleWriteResult> clearCourses(
      {required String year, required int semester}) {
    return _mutateTerm(
      year: year,
      semester: semester,
      update: (current) => current.copyWith(
        courses: const <Map<String, dynamic>>[],
        baseCourses: const <Map<String, dynamic>>[],
        manualCourses: const <Map<String, dynamic>>[],
        overrides: const [],
        sourceSnapshotPresent: true,
        clearActiveArchive: true,
      ),
    );
  }

  Future<bool> needsResync() async {
    if (appUserId.trim().isEmpty) return true;
    final preferences = await _preferencesLoader();
    return preferences.getBool(
          AccountCacheNamespace.scheduleNeedsResync(
            appUserId,
            identityNamespace: identityNamespace,
          ),
        ) ??
        false;
  }

  /// 清理无法验证来源归属的旧课表明文。
  Future<void> discardUnownedLegacy() async {
    if (!_hasValidNamespace) return;
    final preferences = await _preferencesLoader();
    final userId = appUserId.trim();
    final prefixes = <String>[
      'course_cache_v5_${userId}_',
      'course_hidden_v5_${userId}_',
      'course_archives_v2_${userId}_',
      'active_archive_v2_${userId}_',
      'semester_start_v2_${userId}_',
    ];

    final allPrefKeys = preferences.getKeys().whereType<String>();
    final keys = <String>{
      ...allPrefKeys.where((key) => prefixes.any(key.startsWith)),
      ...allPrefKeys.where(
        (key) => key.startsWith('course_archive_data_v2_'),
      ),
    };
    if (preferences.containsKey('semester_start')) {
      keys.add('semester_start');
    }

    var discarded = false;
    for (final key in keys) {
      discarded = await preferences.remove(key) || discarded;
    }
    if (discarded) await _markNeedsResync(preferences);
  }

  Future<void> close() async {
    _closed = true;
    _snapshotMemo = null;
    _snapshotMemoReady = false;
    _snapshotReadEpoch = null;
    await _snapshotStore.close();
  }

  Future<ScheduleWriteResult> _mutateTerm({
    required String year,
    required int semester,
    required ScheduleTermSnapshot Function(ScheduleTermSnapshot current) update,
    bool clearNeedsResync = false,
    Map<String, dynamic>? selectedTerm,
  }) async {
    final termId = _termId(year, semester);
    final result = await _mutateVault(
        selectedTerm: selectedTerm,
        update: (terms) {
          final rawCurrent = terms[termId];
          if (rawCurrent != null && rawCurrent is! Map) {
            throw const PersonalSnapshotStoreException('课表密文快照格式错误');
          }
          final current = rawCurrent == null
              ? ScheduleTermSnapshot()
              : ScheduleTermSnapshot.fromPayload(
                  Map<String, dynamic>.from(rawCurrent as Map),
                );
          terms[termId] = update(current).toPayload();
        });
    if (result == ScheduleWriteResult.persisted && clearNeedsResync) {
      // 课程与规则已写进同一份密文，清除旧版提示失败不能让页面回到旧课表。
      try {
        await _clearNeedsResync();
      } catch (error) {
        debugPrint('清除旧课表同步提示失败: ${error.runtimeType}');
      }
    }
    return result;
  }

  ScheduleWriteResult? _writeBlock(AppPreferencesStore? preferences) {
    if (_closed) return ScheduleWriteResult.stale;
    final namespace = identityNamespace;
    if (namespace != null &&
        preferences != null &&
        AcademicConnectionStore.blocksSnapshotWrite(
          preferences: preferences,
          appUserId: appUserId,
          studentId: sourceAccountId,
          identityNamespace: namespace,
        )) {
      return ScheduleWriteResult.rejected;
    }
    if (persistenceGate.allowPersonalDataPersistence) return null;
    return persistenceGate.memoryOnly
        ? ScheduleWriteResult.memoryOnly
        : ScheduleWriteResult.rejected;
  }

  Future<ScheduleWriteResult> saveSyncData(Map<String, dynamic> data) =>
      _mutateVault(syncData: data);

  Future<ScheduleWriteResult> _mutateVault({
    Map<String, dynamic>? syncData,
    void Function(Map<String, dynamic> terms)? update,
    Map<String, dynamic>? selectedTerm,
  }) async {
    if (!_hasValidNamespace) return ScheduleWriteResult.rejected;
    await AcademicPersistenceRegistry.waitUntilReady(appUserId);
    final preferences =
        identityNamespace == null ? null : await _preferencesLoader();
    return _serializeMutation(() async {
      final denied = _writeBlock(preferences);
      if (denied != null) return denied;
      final existing = await _snapshotStore.read(
        type: PersonalDataType.schedule,
        sourceSystem: sourceSystem,
        sourceAccountId: sourceAccountId,
      );
      // 等待设备 IO 期间连接可能已被解绑或进入清理，不能把这次请求改作临时展示。
      final invalidated = _writeBlock(preferences);
      if (invalidated != null) {
        return invalidated == ScheduleWriteResult.stale
            ? invalidated
            : ScheduleWriteResult.rejected;
      }
      if (existing != null && !_readableVersion(existing.schemaVersion)) {
        throw const PersonalSnapshotStoreException('课表密文快照版本不受支持');
      }
      final rawTerms = existing == null ? const {} : existing.payload['terms'];
      if (rawTerms is! Map) {
        throw const PersonalSnapshotStoreException('课表密文快照格式错误');
      }
      final terms = Map<String, dynamic>.from(rawTerms);
      update?.call(terms);
      final selected = selectedTerm ?? existing?.payload['selected_term'];
      final now = DateTime.now().toUtc();
      _invalidateSnapshotMemo();
      await _snapshotStore.write(
        type: PersonalDataType.schedule,
        schemaVersion: schemaVersion,
        sourceSystem: sourceSystem,
        sourceAccountId: sourceAccountId,
        fetchedAt: existing?.fetchedAt ?? now,
        expiresAt: existing?.expiresAt ?? now.add(_expiry),
        payload: {
          'terms': terms,
          if (syncData != null || existing?.payload['sync_data'] != null)
            'sync_data': syncData ?? existing?.payload['sync_data'],
          if (selected is Map) 'selected_term': selected,
        },
      );
      return _writeBlock(preferences) == null
          ? ScheduleWriteResult.persisted
          : ScheduleWriteResult.stale;
    });
  }

  /// 仅删除教务课表类型，不影响体测、二课等其他个人数据。
  Future<void> clearAll() async {
    if (appUserId.trim().isEmpty) return;
    await _serializeMutation(
      () async {
        _invalidateSnapshotMemo();
        await _snapshotStore.deleteType(PersonalDataType.schedule);
      },
    );
  }

  void _invalidateSnapshotMemo() {
    final key = _snapshotQueueKey;
    final nextEpoch = (_snapshotMutationEpochs[key] ?? 0) + 1;
    _snapshotMutationEpochs[key] = nextEpoch;
    _snapshotMutationEpoch = nextEpoch;
    _snapshotObservedEpoch = nextEpoch;
    _clearSnapshotMemo();
  }

  void _clearSnapshotMemo() {
    _snapshotMemo = null;
    _snapshotMemoReady = false;
  }

  int get _sharedSnapshotMutationEpoch =>
      _snapshotMutationEpochs[_snapshotQueueKey] ?? 0;

  String get _snapshotQueueKey =>
      '${_snapshotStore.accountFingerprint}/${identityNamespace ?? sourceSystem}|'
      '${sourceAccountId.trim().toLowerCase()}/${PersonalDataType.schedule.storageValue}';

  Future<T> _serializeMutation<T>(Future<T> Function() operation) {
    final queueKey = _snapshotQueueKey;
    final previous = _mutationTails[queueKey] ?? Future<void>.value();
    final guarded = previous.then<T>((_) => operation());
    final tail = guarded.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    _mutationTails[queueKey] = tail;
    // 仅在尾部 Future 完成后清理队列，避免相邻学期读改写交错。
    tail.whenComplete(() {
      if (identical(_mutationTails[queueKey], tail)) {
        _mutationTails.remove(queueKey);
      }
    });
    return guarded;
  }

  String _termId(String year, int semester) {
    final normalizedYear = year.trim();
    if (normalizedYear.isEmpty || semester <= 0) {
      throw ArgumentError('课表学期参数无效');
    }
    return '${normalizedYear}_$semester';
  }

  bool _isTermId(String value) => RegExp(r'^.+_[1-9][0-9]*$').hasMatch(value);

  Future<void> _clearNeedsResync() async {
    if (appUserId.trim().isEmpty) return;
    final preferences = await _preferencesLoader();
    await preferences.remove(
      AccountCacheNamespace.scheduleNeedsResync(
        appUserId,
        identityNamespace: identityNamespace,
      ),
    );
  }

  Future<void> _markNeedsResync(AppPreferencesStore preferences) {
    return preferences.setBool(
      AccountCacheNamespace.scheduleNeedsResync(
        appUserId,
        identityNamespace: identityNamespace,
      ),
      true,
    );
  }
}

Map<String, dynamic> _copyMap(Map<String, dynamic> value) =>
    Map<String, dynamic>.from(value);

List<Map<String, dynamic>> _copyMapList(Object? raw, String fieldName) {
  if (raw == null) return <Map<String, dynamic>>[];
  if (raw is! Iterable) throw FormatException('$fieldName格式错误');
  return raw.map((value) {
    if (value is! Map) throw FormatException('$fieldName格式错误');
    return Map<String, dynamic>.from(value);
  }).toList(growable: false);
}

List<int> _copyIntList(Object? raw, String fieldName) {
  if (raw == null) return <int>[];
  if (raw is! Iterable) throw FormatException('$fieldName格式错误');
  final values = <int>{};
  for (final value in raw) {
    if (value is! num || value % 1 != 0 || value <= 0) {
      throw FormatException('$fieldName格式错误');
    }
    values.add(value.toInt());
  }
  return values.toList()..sort();
}

DateTime? _parseOptionalDateTime(Object? value, String fieldName) {
  if (value == null) return null;
  return _parseRequiredDateTime(value, fieldName);
}

DateTime _parseRequiredDateTime(Object? value, String fieldName) {
  if (value is! String) throw FormatException('$fieldName格式错误');
  final parsed = DateTime.tryParse(value)?.toUtc();
  if (parsed == null) throw FormatException('$fieldName格式错误');
  return parsed;
}
