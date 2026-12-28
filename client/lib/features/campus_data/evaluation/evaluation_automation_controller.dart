library;

import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'evaluation_automation_models.dart';
import 'evaluation_models.dart';
import 'evaluation_webview_controller.dart';
import 'evaluation_scripts/evaluation_list_script.dart';
import 'evaluation_scripts/evaluation_navigation_script.dart';
import 'evaluation_scripts/evaluation_save_script.dart';

/// Orchestrates evaluation fill, save, and explicitly confirmed submit flows.
///
/// Design invariants:
/// 1. Fill, Save, and Submit are strictly separated. Submit never calls fill().
/// 2. Save/Submit success is verified only against the exact target row's status,
///    never against global toast counts or unrelated rows.
/// 3. Timeout, exception, malformed response, or interruption after dispatching an
///    irreversible click enters [EvaluationAutomationState.needsVerification]
///    and marks the course uncertain so it is never automatically retried.
/// 4. Batch flows report [EvaluationAutomationState.completed] only when all
///    pages from page 1 to the last page were scanned (including a page-1 re-scan
///    after modifications on later pages) with zero uncertain, unknown-status,
///    or unaccounted confirmed items remaining.
class EvaluationAutomationController extends ChangeNotifier {
  final EvaluationWebViewController webViewController;

  EvaluationAutomationProgress _progress = const EvaluationAutomationProgress();
  EvaluationAutomationProgress get progress => _progress;

  bool get isRunning =>
      _progress.state != EvaluationAutomationState.idle &&
      _progress.state != EvaluationAutomationState.completed &&
      _progress.state != EvaluationAutomationState.incomplete &&
      _progress.state != EvaluationAutomationState.needsVerification &&
      _progress.state != EvaluationAutomationState.failed &&
      _progress.state != EvaluationAutomationState.stopped;

  bool get hasUncertainOrInFlight =>
      _inFlightOp != null || _uncertainFingerprints.isNotEmpty;

  bool _externalBusy = false;
  void setExternalBusy(bool busy) {
    if (_disposed || _externalBusy == busy) return;
    _externalBusy = busy;
    notifyListeners();
  }
  bool get isExternalBusy => _externalBusy;

  int _currentToken = 0;
  int _opSeq = 0;
  int _cancelBeforeSeq = 0;
  bool _disposed = false;

  final Set<String> _processedFingerprints = {};
  final Set<String> _uncertainFingerprints = {};
  final List<String> _uncertainMessages = [];
  final Map<String, EvaluationSavedCourse> _savedCourses = {};

  /// Courses saved in this session whose exact content can be reviewed and submitted.
  List<EvaluationSavedCourse> get savedCourses =>
      List.unmodifiable(_savedCourses.values);

  /// Fingerprints whose save/submit outcome was not conclusively verified.
  Set<String> get uncertainFingerprints =>
      Set.unmodifiable(_uncertainFingerprints);

  bool get canSubmit => _savedCourses.values
      .any((c) => !_uncertainFingerprints.contains(c.fingerprint));

  static const int _maxTotalItems = 100;
  static const int _maxPagesToSearch = 20;
  static const int _maxRescans = 2;
  static const Duration _pollInterval = Duration(milliseconds: 100);
  static const Duration _jsCallTimeout = Duration(seconds: 6);

  int _consecutiveIdenticalFingerprint = 0;
  String _lastSeenFingerprint = '';

  // Tracks whether a Save or Submit click was already dispatched for the current token/item.
  ({int token, String fingerprint, String label, String opLabel})? _inFlightOp;
  Map<String, EvaluationSavedCourse>? _activeConfirmedForSubmit;
  final Set<String> _verifiedSubmittedFingerprints = {};

  EvaluationAutomationController({required this.webViewController});

  /// Fill and save the currently open pending evaluation form (never submits).
  Future<void> fillAndSaveCurrent() async {
    if (_disposed || isRunning || _externalBusy || !webViewController.canEvaluate) {
      return;
    }

    _lastSeenFingerprint = '';
    _consecutiveIdenticalFingerprint = 0;
    _startOp(EvaluationAutomationState.filling, completedCount: 0);
    final token = _currentToken;

    try {
      await _runFillAndSaveFlow(token);
      if (_disposed || token != _currentToken) return;

      _updateProgress(
        state: EvaluationAutomationState.completed,
        completedCount: 1,
        message: '已填写并保存当前项',
      );
    } on _NeedsVerificationException catch (e) {
      if (_disposed || token != _currentToken) return;
      _enterNeedsVerification(e.fingerprint, e.message);
    } catch (e) {
      if (_disposed || token != _currentToken) return;
      _handleFailure(e.toString());
    }
  }

  /// Start a save-only batch across all pending items starting from page 1.
  Future<void> startSaveBatch() async {
    if (_disposed || isRunning || _externalBusy || !webViewController.canEvaluate) {
      return;
    }

    _processedFingerprints.clear();
    _verifiedSubmittedFingerprints.clear();
    _consecutiveIdenticalFingerprint = 0;
    _lastSeenFingerprint = '';

    _startOp(EvaluationAutomationState.probing, completedCount: 0);
    _activeConfirmedForSubmit = null;
    final token = _currentToken;

    try {
      await _runBatchLoop(token, confirmedForSubmit: null);
    } on _NeedsVerificationException catch (e) {
      if (_disposed || token != _currentToken) return;
      _enterNeedsVerification(e.fingerprint, e.message);
    } catch (e) {
      if (_disposed || token != _currentToken) return;
      _handleFailure(e.toString());
    }
  }

  /// Submit ONLY the courses explicitly confirmed by the user.
  /// Never calls fill() and aborts any course whose live form content changed.
  Future<void> submitConfirmedCourses(
    Map<String, EvaluationSavedCourse> confirmedCourses,
  ) async {
    if (_disposed || isRunning || _externalBusy || !webViewController.canEvaluate) {
      return;
    }
    if (confirmedCourses.isEmpty) return;

    _processedFingerprints.clear();
    _verifiedSubmittedFingerprints.clear();
    _consecutiveIdenticalFingerprint = 0;
    _lastSeenFingerprint = '';

    _startOp(
      EvaluationAutomationState.probing,
      completedCount: 0,
      totalCount: confirmedCourses.length,
    );
    _activeConfirmedForSubmit = Map.of(confirmedCourses);
    final token = _currentToken;

    try {
      await _runBatchLoop(token, confirmedForSubmit: confirmedCourses);
    } on _NeedsVerificationException catch (e) {
      if (_disposed || token != _currentToken) return;
      _enterNeedsVerification(e.fingerprint, e.message);
    } catch (e) {
      if (_disposed || token != _currentToken) return;
      _handleFailure(e.toString());
    }
  }

  /// Backwards-compatible save-only entry point. Never triggers submission.
  Future<void> startBatch() => startSaveBatch();

  void pauseBatch() {
    if (_progress.state == EvaluationAutomationState.paused || !isRunning) {
      return;
    }
    _updateProgress(pauseRequested: true, message: '请求暂停，将在当前项完成后生效...');
  }

  Future<void> resumeBatch() async {
    if (_disposed ||
        _externalBusy ||
        _progress.state != EvaluationAutomationState.paused ||
        !webViewController.canEvaluate) {
      return;
    }

    _updateProgress(
      pauseRequested: false,
      state: EvaluationAutomationState.switchingNext,
      message: '继续处理...',
    );
    final token = ++_currentToken;

    try {
      await _runBatchLoop(token,
          confirmedForSubmit: _activeConfirmedForSubmit);
    } on _NeedsVerificationException catch (e) {
      if (_disposed || token != _currentToken) return;
      _enterNeedsVerification(e.fingerprint, e.message);
    } catch (e) {
      if (_disposed || token != _currentToken) return;
      _handleFailure(e.toString());
    }
  }

  void resetSavedState({bool force = false}) {
    if (_disposed) return;
    if (!force && (isRunning || _inFlightOp != null)) {
      return;
    }
    _savedCourses.clear();
    if (force && _inFlightOp == null && !isRunning) {
      _activeConfirmedForSubmit = null;
      _uncertainFingerprints.clear();
      _uncertainMessages.clear();
      _cancelPendingJs();
      _progress = const EvaluationAutomationProgress();
    }
    notifyListeners();
  }

  void onPageTypeChanged(EvaluationPageType type) {
    if (_disposed) return;
    final leaveSession = type == EvaluationPageType.login ||
        type == EvaluationPageType.sessionExpired ||
        type == EvaluationPageType.accessDenied ||
        type == EvaluationPageType.loadFailed;

    if (type == EvaluationPageType.loading) {
      _cancelPendingJs();
    }

    if (leaveSession) {
      _cancelPendingJs();
      if (_savedCourses.isNotEmpty) {
        _savedCourses.clear();
        if (!isRunning) notifyListeners();
      }
    }

    if (!isRunning ||
        type == EvaluationPageType.loading ||
        webViewController.canEvaluate) {
      return;
    }

    _cancelPendingJs();
    final inflight = _inFlightOp;
    if (inflight != null) {
      _inFlightOp = null;
      _currentToken++;
      _enterNeedsVerification(
        inflight.fingerprint,
        type == EvaluationPageType.submitted
            ? '「${inflight.label}」的${inflight.opLabel}请求已发出并跳转至结果页，但未确认对应课程回执，请人工核对（勿重复${inflight.opLabel}）。'
            : '「${inflight.label}」的${inflight.opLabel}请求已发出后离开了评价页，结果待人工核对（勿重复${inflight.opLabel}）。',
      );
      return;
    }

    stopBatch(
      message: type == EvaluationPageType.submitted
          ? '已进入评价结果页，自动处理已停止，请核对结果。'
          : '已离开可评价页面，自动处理已停止。',
    );
  }

  void stopBatch({String message = '已手动停止'}) {
    _currentToken++;
    _activeConfirmedForSubmit = null;
    _cancelPendingJs();

    final inflight = _inFlightOp;
    if (inflight != null) {
      _inFlightOp = null;
      _enterNeedsVerification(
        inflight.fingerprint,
        '「${inflight.label}」的${inflight.opLabel}请求已发出，停止时未确认结果，请人工核对后再操作（勿重复${inflight.opLabel}）。',
      );
      return;
    }

    _updateProgress(
      state: EvaluationAutomationState.stopped,
      message: message,
      pauseRequested: false,
    );
  }

  @override
  void dispose() {
    _cancelPendingJs();
    final inflight = _inFlightOp;
    if (inflight != null && inflight.fingerprint.isNotEmpty) {
      _uncertainFingerprints.add(inflight.fingerprint);
      _inFlightOp = null;
    }
    _disposed = true;
    _currentToken++;
    super.dispose();
  }

  // ── Private helpers ──

  int _nextOpSeq() => ++_opSeq;

  void _cancelPendingJs() {
    if (_opSeq > _cancelBeforeSeq) {
      _cancelBeforeSeq = _opSeq;
    }
    webViewController.cancelActiveJsOp(cancelBeforeSeq: _cancelBeforeSeq);
  }

  void _clearInFlightIfToken(int token) {
    if (_inFlightOp?.token == token) {
      _inFlightOp = null;
    }
  }

  Future<dynamic> _evalJs(InAppWebViewController ctrl, String source) {
    return ctrl.evaluateJavascript(source: source).timeout(_jsCallTimeout);
  }

  Map<String, dynamic>? _decodeJsonMap(dynamic raw) {
    if (raw == null) return null;
    try {
      if (raw is String) {
        final decoded = jsonDecode(raw);
        return decoded is Map<String, dynamic>
            ? decoded
            : (decoded is Map ? Map<String, dynamic>.from(decoded) : null);
      }
      if (raw is Map) {
        return Map<String, dynamic>.from(raw);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  void _startOp(
    EvaluationAutomationState state, {
    required int completedCount,
    int? totalCount,
  }) {
    _currentToken++;
    _inFlightOp = null;
    _updateProgress(
      state: state,
      completedCount: completedCount,
      totalCount: totalCount,
      uncertainCount: _uncertainFingerprints.length,
      message: '开始处理...',
      error: null,
      clearError: true,
      pauseRequested: false,
      detailLines: const [],
    );
  }

  void _updateProgress({
    EvaluationAutomationState? state,
    int? completedCount,
    int? totalCount,
    int? uncertainCount,
    String? currentItemLabel,
    String? message,
    bool? pauseRequested,
    String? error,
    bool clearError = false,
    List<String>? detailLines,
  }) {
    if (_disposed) return;
    _progress = _progress.copyWith(
      state: state,
      completedCount: completedCount,
      totalCount: totalCount,
      uncertainCount: uncertainCount,
      currentItemLabel: currentItemLabel,
      message: message,
      pauseRequested: pauseRequested,
      error: error,
      clearError: clearError,
      detailLines: detailLines,
    );
    notifyListeners();
    _logStateTransition();
  }

  EvaluationAutomationState _lastLoggedState = EvaluationAutomationState.idle;
  void _logStateTransition() {
    if (_progress.state != _lastLoggedState) {
      if (kDebugMode) {
        debugPrint(
            '[EvaluationFlow] ${_lastLoggedState.name} -> ${_progress.state.name} (${_progress.message ?? ''})');
      }
      _lastLoggedState = _progress.state;
    }
  }

  void _enterNeedsVerification(String fingerprint, String message) {
    _activeConfirmedForSubmit = null;
    if (fingerprint.isNotEmpty) {
      _uncertainFingerprints.add(fingerprint);
    }
    if (!_uncertainMessages.contains(message)) {
      _uncertainMessages.add(message);
    }
    _updateProgress(
      state: EvaluationAutomationState.needsVerification,
      uncertainCount: _uncertainFingerprints.length,
      pauseRequested: false,
      error: message,
      message: _uncertainFingerprints.length > 1
          ? '共有 ${_uncertainFingerprints.length} 门课程结果待人工核对，不会自动重试'
          : '结果待人工核对，不会自动重试',
      detailLines: List<String>.unmodifiable(_uncertainMessages),
    );
  }

  void _handleFailure(String errorStr) {
    _activeConfirmedForSubmit = null;
    _updateProgress(
      state: EvaluationAutomationState.failed,
      pauseRequested: false,
      error: errorStr,
      message: '操作异常中断',
    );
  }

  // ── Batch orchestration ──

  Future<void> _runBatchLoop(
    int token, {
    required Map<String, EvaluationSavedCourse>? confirmedForSubmit,
  }) async {
    final isSubmit = confirmedForSubmit != null;
    final issues = <String>[];
    final skippedUnknown = <String>[];
    final skippedUncertain = <String>[];
    var modifiedSincePage1 = false;
    var lastPageVisited = 1;
    var rescansDone = 0;

    // Ensure scanning starts from page 1 so earlier pages are never silently missed.
    final startReset = await _ensureOnFirstPage(token);
    if (_disposed || token != _currentToken) return;
    if (startReset != null) {
      issues.add(startReset);
      _updateProgress(
        state: EvaluationAutomationState.incomplete,
        message: '未能确认处理范围，已停止',
        error: startReset,
        detailLines: issues,
      );
      return;
    }

    while (!_disposed && token == _currentToken) {
      if (_progress.pauseRequested) {
        _updateProgress(
          state: EvaluationAutomationState.paused,
          message: '已暂停（已处理 ${_processedFingerprints.length} 项）',
        );
        return;
      }

      if (_processedFingerprints.length >= _maxTotalItems) {
        issues.add('已达到单次最大处理上限 ($_maxTotalItems)，可能仍有未处理课程');
        _updateProgress(
          state: EvaluationAutomationState.incomplete,
          message: '已达到处理上限，请检查剩余课程',
          detailLines: issues,
        );
        return;
      }

      _updateProgress(
        state: EvaluationAutomationState.switchingNext,
        message: isSubmit ? '正在查找已确认提交的课程...' : '正在查找待评课程...',
      );

      final next = await _findAndSelectNextItem(
        token,
        confirmedForSubmit: confirmedForSubmit,
        skippedUnknown: skippedUnknown,
        skippedUncertain: skippedUncertain,
        onPageVisited: (p) {
          if (p > lastPageVisited) lastPageVisited = p;
        },
        onAlreadySubmitted: (fp) {
          _verifiedSubmittedFingerprints.add(fp);
          _savedCourses.remove(fp);
        },
      );
      if (_disposed || token != _currentToken) return;

      switch (next.status) {
        case EvaluationNextItemStatus.cancelled:
          return;
        case EvaluationNextItemStatus.failed:
          throw Exception(next.reason ?? '查找课程失败');
        case EvaluationNextItemStatus.incomplete:
          issues.add(next.reason ?? '扫描未完成');
          _updateProgress(
            state: EvaluationAutomationState.incomplete,
            message: '扫描未完成，不能确认全部处理完毕',
            error: next.reason,
            detailLines: [
              ...issues,
              ...skippedUncertain,
              ...skippedUnknown,
            ],
          );
          return;
        case EvaluationNextItemStatus.exhausted:
          if (modifiedSincePage1 && lastPageVisited > 1) {
            if (rescansDone >= _maxRescans) {
              issues.add('已达到复扫上限（$_maxRescans 次），未能再次确认第 1 页是否还有遗漏课程');
              _updateProgress(
                state: EvaluationAutomationState.incomplete,
                message: '已达复扫上限，请人工确认是否还有遗漏课程',
                detailLines: [...issues, ...skippedUncertain, ...skippedUnknown],
              );
              return;
            }
            rescansDone++;
            modifiedSincePage1 = false;
            lastPageVisited = 1;
            final rescanErr = await _ensureOnFirstPage(token);
            if (_disposed || token != _currentToken) return;
            if (rescanErr != null) {
              issues.add('复扫第 1 页失败：$rescanErr');
              _updateProgress(
                state: EvaluationAutomationState.incomplete,
                message: '未能回到第 1 页复核，可能存在遗漏课程',
                error: rescanErr,
                detailLines: [...issues, ...skippedUncertain, ...skippedUnknown],
              );
              return;
            }
            continue;
          }

          if (skippedUncertain.isNotEmpty || skippedUnknown.isNotEmpty) {
            _updateProgress(
              state: EvaluationAutomationState.incomplete,
              uncertainCount: _uncertainFingerprints.length,
              message: '存在需人工核对或状态不明的课程，未全部完成',
              detailLines: [
                ...skippedUncertain,
                ...skippedUnknown,
              ],
            );
            return;
          }

          if (isSubmit) {
            final unaccounted = <String>[];
            for (final entry in confirmedForSubmit.entries) {
              if (!_verifiedSubmittedFingerprints.contains(entry.key)) {
                unaccounted.add('未确认提交：${entry.value.label}');
              }
            }
            if (unaccounted.isNotEmpty) {
              _updateProgress(
                state: EvaluationAutomationState.incomplete,
                message: '部分已确认课程未完成提交核对，请人工检查',
                detailLines: unaccounted,
              );
              return;
            }
            for (final fp in _verifiedSubmittedFingerprints) {
              _savedCourses.remove(fp);
            }
          }

          _activeConfirmedForSubmit = null;
          _updateProgress(
            state: EvaluationAutomationState.completed,
            message: isSubmit ? '已确认的课程已全部提交完成' : '已扫描全部页码，待评课程均已保存',
          );
          return;
        case EvaluationNextItemStatus.found:
          break;
      }

      final nextItem = next.item!;
      if (nextItem.page != null && nextItem.page! > lastPageVisited) {
        lastPageVisited = nextItem.page!;
      }

      _updateProgress(
        state: EvaluationAutomationState.waitingForForm,
        message: '等待课程表单加载...',
      );
      final preSave =
          await _waitForForm(token, nextItem.rowId, nextItem.fingerprint);
      if (_disposed || token != _currentToken) return;
      if (preSave == null) {
        throw Exception('课程「${nextItem.fingerprint}」表单加载超时或目标行不唯一');
      }

      if (isSubmit) {
        final confirmed = confirmedForSubmit[nextItem.fingerprint];
        if (confirmed == null) {
          throw Exception('课程「${nextItem.fingerprint}」不在已确认提交列表中，已拒绝提交');
        }
        await _runSubmitOnlyFlow(
          token,
          confirmed: confirmed,
          targetRowId: nextItem.rowId,
          preSave: preSave,
        );
        if (_disposed || token != _currentToken) return;
        _verifiedSubmittedFingerprints.add(nextItem.fingerprint);
        _savedCourses.remove(nextItem.fingerprint);
      } else {
        await _runFillAndSaveFlow(
          token,
          targetRowId: nextItem.rowId,
          expectedFingerprint: nextItem.fingerprint,
          verifiedPreSave: preSave,
        );
      }

      if (_disposed || token != _currentToken) return;
      modifiedSincePage1 = true;
      _processedFingerprints.add(nextItem.fingerprint);
      _updateProgress(completedCount: _processedFingerprints.length);
    }
  }

  /// Fill (explicitly) -> validate -> save -> verify exact row transitioned to saved.
  Future<void> _runFillAndSaveFlow(
    int token, {
    String? targetRowId,
    String? expectedFingerprint,
    EvaluationSaveSnapshot? verifiedPreSave,
  }) async {
    final ctrl = webViewController.webView;
    if (ctrl == null) throw Exception('WebView 未就绪');

    late final EvaluationSaveSnapshot preSave;
    if (verifiedPreSave != null) {
      preSave = verifiedPreSave;
    } else {
      _updateProgress(
          state: EvaluationAutomationState.probing, message: '正在解析页面...');
      final pageType = await webViewController.probePage();
      if (_disposed || token != _currentToken) return;
      if (pageType != EvaluationPageType.evaluationForm) {
        throw Exception('当前页面不是评价表单，无法执行填写');
      }
      final preSaveRaw = await _evalJs(
        ctrl,
        buildSaveSnapshotScript(
          targetRowId: targetRowId,
          targetFingerprint: expectedFingerprint,
        ),
      );
      if (_disposed || token != _currentToken) return;
      final preSaveMap = _decodeJsonMap(preSaveRaw);
      if (preSaveMap == null) {
        throw Exception('无法读取目标课程状态（返回格式异常）');
      }
      preSave = EvaluationSaveSnapshot.fromJson(preSaveMap);
    }

    if (preSave.error != null) {
      throw Exception('无法读取目标课程状态: ${preSave.error}');
    }
    if (preSave.matchCount != 1) {
      throw Exception('目标课程行不唯一或未找到，无法安全保存');
    }

    final resolvedRowId =
        (targetRowId?.isNotEmpty == true ? targetRowId! : preSave.rowId);
    final fingerprint = (expectedFingerprint?.isNotEmpty == true
        ? expectedFingerprint!
        : preSave.currentFingerprint);
    if (resolvedRowId.isEmpty || fingerprint.isEmpty) {
      throw Exception('无法确定当前课程唯一标识，已拒绝填写保存');
    }
    final label = fingerprint;

    if (_uncertainFingerprints.contains(fingerprint)) {
      throw Exception('课程「$label」上次操作结果待核对，已拒绝自动重做');
    }

    // Pre-write state guard: only fill and save courses explicitly in pending state.
    switch (preSave.parsedStatus) {
      case EvaluationItemStatus.submitted:
        throw Exception('课程「$label」已提交，不能重新填写或保存');
      case EvaluationItemStatus.saved:
        throw Exception('课程「$label」已保存，不会自动覆盖；如需修改请在网页中操作');
      case EvaluationItemStatus.unknown:
        throw Exception('课程「$label」当前状态无法识别，已拒绝自动填写保存');
      case EvaluationItemStatus.pending:
        break;
    }

    if (fingerprint == _lastSeenFingerprint) {
      _consecutiveIdenticalFingerprint++;
      if (_consecutiveIdenticalFingerprint >= 2) {
        throw Exception('防死循环保护触发：相同课程连续出现 2 次 [$fingerprint]');
      }
    } else {
      _lastSeenFingerprint = fingerprint;
      _consecutiveIdenticalFingerprint = 0;
    }

    _updateProgress(currentItemLabel: label);

    // 1. Fill
    _updateProgress(
        state: EvaluationAutomationState.filling, message: '正在填写分值...');
    final fillRes = await webViewController.fill(opSeq: _nextOpSeq());
    if (_disposed || token != _currentToken) return;

    if (fillRes == null || fillRes.error != null) {
      throw Exception(fillRes?.error ?? '填写失败');
    }
    if (fillRes.hasBlockingIssues || !fillRes.allCompleted) {
      final detail = <String>[
        if (fillRes.unresolvedRadioGroups.isNotEmpty)
          '未识别单选组 ${fillRes.unresolvedRadioGroups.length} 项',
        if (fillRes.unresolvedScoreInputs.isNotEmpty)
          '未完成评分框 ${fillRes.unresolvedScoreInputs.length} 项',
        if (fillRes.unknownControls.isNotEmpty)
          '不支持/未知控件 ${fillRes.unknownControls.length} 项',
        if (fillRes.requiredCommentCount > 0)
          '必填评语未填 ${fillRes.requiredCommentCount} 项',
      ].join('、');
      throw Exception(
        detail.isNotEmpty
            ? '$detail，已阻止自动保存，请人工处理'
            : '未完成全部评分项填写，已阻止自动保存，请人工处理',
      );
    }

    // Read summary before clicking Save so the user can review exact saved content prior to Submit.
    final summary = await webViewController.readFormSummary();
    if (_disposed || token != _currentToken) return;
    if (summary == null || summary.error != null) {
      throw Exception('无法读取保存前评价摘要，已取消保存');
    }
    if (summary.matchCount != 1 ||
        summary.rowId != resolvedRowId ||
        summary.fingerprint != fingerprint) {
      throw Exception('当前表单与待保存课程「$label」不匹配，已取消保存');
    }
    if (!summary.allCompleted || summary.formDigest.isEmpty) {
      throw Exception('保存前复核发现评分未填全或存在异常控件，已取消保存');
    }

    // 2. Save (fail-closed: set in-flight BEFORE notifying UI so leaving page warns immediately).
    final saveOpSeq = _nextOpSeq();
    _inFlightOp =
        (token: token, fingerprint: fingerprint, label: label, opLabel: '保存');
    _updateProgress(
        state: EvaluationAutomationState.saving, message: '正在保存...');

    Map<String, dynamic>? saveRes;
    try {
      final rawSave = await _evalJs(
        ctrl,
        buildSaveCurrentScript(
          expectedFingerprint: fingerprint,
          expectedFormDigest: summary.formDigest,
          requirePending: true,
          opSeq: saveOpSeq,
        ),
      );
      if (_disposed || token != _currentToken) {
        if (_inFlightOp?.token == token) {
          _uncertainFingerprints.add(fingerprint);
          _inFlightOp = null;
        }
        return;
      }
      saveRes = _decodeJsonMap(rawSave);
    } catch (_) {
      _clearInFlightIfToken(token);
      if (_disposed || token != _currentToken) return;
      throw _NeedsVerificationException(
        fingerprint,
        '「$label」的保存指令执行异常或超时，无法确认是否已保存，请人工核对（勿重复保存）。',
      );
    }

    if (saveRes == null ||
        (saveRes['error'] == null && saveRes['success'] != true)) {
      _clearInFlightIfToken(token);
      throw _NeedsVerificationException(
        fingerprint,
        '「$label」的保存指令返回结果不明确，无法确认是否已保存，请人工核对（勿重复保存）。',
      );
    }
    if (saveRes['error'] != null) {
      _clearInFlightIfToken(token);
      if (saveRes['dispatched'] == true) {
        throw _NeedsVerificationException(
          fingerprint,
          '「$label」的保存按钮已点击，但后续脚本异常，请人工核对（勿重复保存）。',
        );
      }
      throw Exception('保存请求失败: ${saveRes['error']}');
    }

    // 3. Strictly verify target row transitioned to saved.
    _updateProgress(
        state: EvaluationAutomationState.waitingForSave,
        message: '正在核对课程保存状态...');
    bool outcome;
    try {
      outcome = await _pollForTargetRowStatus(
        token,
        ctrl,
        targetRowId: resolvedRowId,
        targetFingerprint: fingerprint,
        preStatus: preSave.parsedStatus,
        expectSubmit: false,
      );
    } catch (_) {
      _clearInFlightIfToken(token);
      if (_disposed || token != _currentToken) return;
      throw _NeedsVerificationException(
        fingerprint,
        '「$label」的保存请求已发出，但核对课程状态时异常中断，请人工核对（勿重复保存）。',
      );
    }
    _clearInFlightIfToken(token);
    if (_disposed || token != _currentToken) return;

    if (!outcome) {
      throw _NeedsVerificationException(
        fingerprint,
        '「$label」的保存请求已发出，但未能在课程表中确认状态变为“已保存”，请人工核对（不会自动重试）。',
      );
    }

    _savedCourses[fingerprint] = EvaluationSavedCourse(
      rowId: resolvedRowId,
      fingerprint: fingerprint,
      label: label,
      summary: summary.summaryText,
      formDigest: summary.formDigest,
    );
  }

  /// Submit ONLY (NEVER calls fill()). Verifies live form digest matches user's
  /// confirmed record before and during the JS click, then verifies exact target row.
  Future<void> _runSubmitOnlyFlow(
    int token, {
    required EvaluationSavedCourse confirmed,
    required String targetRowId,
    required EvaluationSaveSnapshot preSave,
  }) async {
    final ctrl = webViewController.webView;
    if (ctrl == null) throw Exception('WebView 未就绪');

    if (confirmed.fingerprint.isEmpty || confirmed.formDigest.isEmpty) {
      throw Exception('课程「${confirmed.label}」缺少核对摘要或标识，已拒绝提交');
    }
    if (preSave.matchCount != 1 ||
        preSave.currentFingerprint != confirmed.fingerprint) {
      throw Exception('课程「${confirmed.label}」未唯一匹配，已取消提交');
    }
    if (preSave.parsedStatus == EvaluationItemStatus.submitted) {
      return; // Already submitted.
    }
    if (preSave.parsedStatus != EvaluationItemStatus.saved) {
      throw Exception('课程「${confirmed.label}」当前状态不是“已保存”，已拒绝提交');
    }
    if (_uncertainFingerprints.contains(confirmed.fingerprint)) {
      throw Exception('课程「${confirmed.label}」结果待核对，已拒绝重复提交');
    }

    _updateProgress(
      currentItemLabel: confirmed.label,
      state: EvaluationAutomationState.validating,
      message: '正在校验待提交内容与确认记录一致...',
    );

    final liveSummary = await webViewController.readFormSummary();
    if (_disposed || token != _currentToken) return;
    if (liveSummary == null || liveSummary.error != null) {
      throw Exception('无法读取「${confirmed.label}」当前评价内容，已取消提交');
    }
    if (liveSummary.hasBlockingIssues) {
      throw Exception('课程「${confirmed.label}」存在未完成或无法识别控件，已取消提交');
    }
    if (liveSummary.matchCount != 1 ||
        liveSummary.fingerprint != confirmed.fingerprint) {
      throw Exception('当前打开的课程与「${confirmed.label}」不匹配，已取消提交');
    }
    if (liveSummary.formDigest.isEmpty ||
        liveSummary.formDigest != confirmed.formDigest) {
      throw Exception('课程「${confirmed.label}」当前内容与你确认时不一致，已取消提交（不会覆盖你的评分）');
    }

    final opSeq = _nextOpSeq();
    final opId = 'eval_submit_${token}_$opSeq';
    _inFlightOp = (
      token: token,
      fingerprint: confirmed.fingerprint,
      label: confirmed.label,
      opLabel: '提交',
    );
    _updateProgress(
      state: EvaluationAutomationState.saving,
      message: '正在提交已确认的评价...',
    );

    Map<String, dynamic>? submitRes;
    try {
      final rawSubmit = await _evalJs(
        ctrl,
        buildSubmitCurrentScript(
          opId: opId,
          expectedFingerprint: confirmed.fingerprint,
          expectedFormDigest: confirmed.formDigest,
          requireSaved: true,
          opSeq: opSeq,
        ),
      );
      if (_disposed || token != _currentToken) {
        webViewController.cancelActiveJsOp(
          cancelBeforeSeq: opSeq,
          targetOpId: opId,
        );
        if (_inFlightOp?.token == token) {
          _uncertainFingerprints.add(confirmed.fingerprint);
          _inFlightOp = null;
        }
        return;
      }
      submitRes = _decodeJsonMap(rawSubmit);
    } catch (_) {
      if (token == _currentToken) {
        _cancelPendingJs();
      } else {
        webViewController.cancelActiveJsOp(
          cancelBeforeSeq: opSeq,
          targetOpId: opId,
        );
      }
      _clearInFlightIfToken(token);
      if (_disposed || token != _currentToken) return;
      throw _NeedsVerificationException(
        confirmed.fingerprint,
        '「${confirmed.label}」的提交指令执行异常或超时，无法确认是否已提交，请人工核对（勿重复提交）。',
      );
    }

    if (submitRes == null ||
        (submitRes['error'] == null && submitRes['success'] != true)) {
      webViewController.cancelActiveJsOp(
        cancelBeforeSeq: opSeq,
        targetOpId: opId,
      );
      _clearInFlightIfToken(token);
      throw _NeedsVerificationException(
        confirmed.fingerprint,
        '「${confirmed.label}」的提交指令返回结果不明确，无法确认是否已提交，请人工核对（勿重复提交）。',
      );
    }
    if (submitRes['error'] != null) {
      _clearInFlightIfToken(token);
      if (submitRes['dispatched'] == true) {
        webViewController.cancelActiveJsOp(
          cancelBeforeSeq: opSeq,
          targetOpId: opId,
        );
        throw _NeedsVerificationException(
          confirmed.fingerprint,
          '「${confirmed.label}」的提交按钮已点击，但后续脚本异常，请人工核对（勿重复提交）。',
        );
      }
      throw Exception('提交请求未发出: ${submitRes['error']}');
    }

    _updateProgress(
      state: EvaluationAutomationState.waitingForSave,
      message: '正在核对课程提交状态...',
    );
    bool verified;
    try {
      verified = await _pollForTargetRowStatus(
        token,
        ctrl,
        targetRowId: targetRowId,
        targetFingerprint: confirmed.fingerprint,
        preStatus: preSave.parsedStatus,
        expectSubmit: true,
      );
    } catch (_) {
      _clearInFlightIfToken(token);
      if (_disposed || token != _currentToken) return;
      throw _NeedsVerificationException(
        confirmed.fingerprint,
        '「${confirmed.label}」的提交请求已发出，但核对课程状态时异常中断，请人工核对（勿重复提交）。',
      );
    }
    _clearInFlightIfToken(token);
    if (_disposed || token != _currentToken) return;

    if (!verified) {
      throw _NeedsVerificationException(
        confirmed.fingerprint,
        '「${confirmed.label}」的提交请求已发出，但未能在课程表中确认状态变为“已提交”，请人工核对（勿重复提交）。',
      );
    }
  }

  Future<bool> _pollForTargetRowStatus(
    int token,
    InAppWebViewController ctrl, {
    required String targetRowId,
    required String targetFingerprint,
    required EvaluationItemStatus preStatus,
    required bool expectSubmit,
  }) async {
    const maxDuration = Duration(seconds: 10);
    final startTime = DateTime.now();

    while (DateTime.now().difference(startTime) < maxDuration) {
      if (_disposed || token != _currentToken) return false;

      final raw = await _evalJs(
        ctrl,
        buildSaveSnapshotScript(
          targetRowId: targetRowId,
          targetFingerprint: targetFingerprint,
        ),
      );
      if (_disposed || token != _currentToken) return false;

      final currentMap = _decodeJsonMap(raw);
      if (currentMap != null) {
        final current = EvaluationSaveSnapshot.fromJson(currentMap);
        if (current.matchCount == 1 &&
            current.currentFingerprint == targetFingerprint) {
          final status = current.parsedStatus;
          if (expectSubmit) {
            if (status == EvaluationItemStatus.submitted &&
                preStatus != EvaluationItemStatus.submitted) {
              return true;
            }
          } else {
            if (status == EvaluationItemStatus.saved &&
                preStatus != EvaluationItemStatus.saved) {
              return true;
            }
          }
        }
      }

      await Future.delayed(_pollInterval);
    }

    return false;
  }

  Future<String?> _ensureOnFirstPage(int token) async {
    final ctrl = webViewController.webView;
    if (ctrl == null) return 'WebView 未就绪';

    final rawList = await _evalJs(ctrl, buildGetEvaluationListScript());
    if (_disposed || token != _currentToken) return '已取消';
    final listData = _decodeJsonMap(rawList);
    if (listData == null) return '无法读取评价列表';
    if (listData['error'] != null) {
      return '无法读取评价课程列表: ${listData['error']}';
    }
    final currentPage = (listData['page'] as num?)?.toInt();
    if (currentPage == null) {
      final hasNext = listData['hasNextButton'] == true;
      final totalPages = (listData['totalPages'] as num?)?.toInt();
      if (!hasNext && totalPages == null) {
        return '无法读取当前页码且未找到翻页控件，无法确认完整课程范围';
      }
      return '无法读取当前页码，无法确认是否位于第 1 页';
    }
    if (currentPage <= 1) return null;

    final firstRaw = await _evalJs(
      ctrl,
      buildGoToFirstPageScript(opSeq: _nextOpSeq()),
    );
    if (_disposed || token != _currentToken) return '已取消';
    final firstRes = _decodeJsonMap(firstRaw);
    if (firstRes == null) return '当前不在第 1 页且无法返回第 1 页';
    if (firstRes['error'] != null) {
      return '当前位于第 $currentPage 页，无法返回第 1 页确认完整范围';
    }

    final changed = await _waitForPageChange(
      token,
      ctrl,
      prevPage: currentPage,
      expectedPage: 1,
      prevFirstFingerprint: _firstFingerprint(listData),
    );
    return changed ? null : '返回第 1 页超时，无法确认完整课程范围';
  }

  String? _firstFingerprint(Map<String, dynamic> listData) {
    final itemsRaw = listData['items'] as List<dynamic>? ?? const [];
    if (itemsRaw.isEmpty) return null;
    return EvaluationListItem.fromJson(itemsRaw.first as Map<String, dynamic>)
        .fingerprint;
  }

  Future<EvaluationNextItemResult> _findAndSelectNextItem(
    int token, {
    required Map<String, EvaluationSavedCourse>? confirmedForSubmit,
    required List<String> skippedUnknown,
    required List<String> skippedUncertain,
    void Function(int page)? onPageVisited,
    void Function(String fingerprint)? onAlreadySubmitted,
  }) async {
    final ctrl = webViewController.webView;
    if (ctrl == null) {
      return EvaluationNextItemResult.failed('WebView 未就绪');
    }

    final isSubmit = confirmedForSubmit != null;
    int pagesSearched = 0;

    while (pagesSearched < _maxPagesToSearch) {
      if (_disposed || token != _currentToken) {
        return const EvaluationNextItemResult.cancelled();
      }

      final rawList = await _evalJs(ctrl, buildGetEvaluationListScript());
      if (_disposed || token != _currentToken) {
        return const EvaluationNextItemResult.cancelled();
      }
      final listData = _decodeJsonMap(rawList);
      if (listData == null) {
        return EvaluationNextItemResult.failed('无法读取评价课程列表');
      }
      if (listData['error'] != null) {
        return EvaluationNextItemResult.failed(
            '无法读取评价课程列表: ${listData['error']}');
      }

      final currentPage = (listData['page'] as num?)?.toInt();
      if (currentPage == null) {
        return EvaluationNextItemResult.incomplete('无法读取当前页码，请人工核对');
      }
      onPageVisited?.call(currentPage);

      final totalPages = (listData['totalPages'] as num?)?.toInt();
      final nextEnabled = listData['nextEnabled'] == true;
      final hasNextButton = listData['hasNextButton'] == true;
      final itemsRaw = listData['items'] as List<dynamic>? ?? [];
      final items = itemsRaw
          .map((e) => EvaluationListItem.fromJson(e as Map<String, dynamic>))
          .toList();

      for (final item in items) {
        if (item.rowId.isEmpty || item.fingerprint.isEmpty) {
          final msg = '课程标识缺失，已跳过：${item.safeId}';
          if (!skippedUnknown.contains(msg)) skippedUnknown.add(msg);
          continue;
        }
        if (item.status == EvaluationItemStatus.unknown) {
          final msg = '课程状态无法识别：${item.fingerprint}';
          if (!skippedUnknown.contains(msg)) skippedUnknown.add(msg);
          continue;
        }
        if (isSubmit &&
            item.status == EvaluationItemStatus.submitted &&
            confirmedForSubmit.containsKey(item.fingerprint)) {
          onAlreadySubmitted?.call(item.fingerprint);
          continue;
        }
        if (_processedFingerprints.contains(item.fingerprint)) continue;

        if (_uncertainFingerprints.contains(item.fingerprint)) {
          final msg = '上次结果待人工核对，已跳过：${item.fingerprint}';
          if (!skippedUncertain.contains(msg)) skippedUncertain.add(msg);
          continue;
        }

        final isTarget = isSubmit
            ? (item.status == EvaluationItemStatus.saved &&
                confirmedForSubmit.containsKey(item.fingerprint))
            : item.status == EvaluationItemStatus.pending;

        if (isTarget) {
          final rawSel = await _evalJs(
            ctrl,
            buildSelectNextPendingScript(
              item.rowId,
              expectedFingerprint: item.fingerprint,
              opSeq: _nextOpSeq(),
            ),
          );
          if (_disposed || token != _currentToken) {
            return const EvaluationNextItemResult.cancelled();
          }
          final selData = _decodeJsonMap(rawSel);
          if (selData == null) {
            return EvaluationNextItemResult.failed(
                '无法选中课程「${item.fingerprint}」');
          }
          if (selData['error'] != null) {
            return EvaluationNextItemResult.failed(
                '无法选中课程「${item.fingerprint}」: ${selData['error']}');
          }
          return EvaluationNextItemResult.found(item);
        }
      }

      // Confirm whether we genuinely reached the last page.
      if (!nextEnabled) {
        if (totalPages == null) {
          return EvaluationNextItemResult.incomplete(
            hasNextButton
                ? '下一页按钮不可用且无法确认总页数，请人工核对'
                : '未找到翻页控件且无法确认总页数，请人工核对',
          );
        }
        if (currentPage < totalPages) {
          return EvaluationNextItemResult.incomplete(
            '当前仅扫描到第 $currentPage/$totalPages 页，但下一页按钮不可用，请人工核对',
          );
        }
        if (items.isEmpty) {
          return EvaluationNextItemResult.incomplete(
            '第 $currentPage 页列表为空，无法确认是否已加载完成',
          );
        }
        return const EvaluationNextItemResult.exhausted();
      }

      final prevFirstFp = items.isNotEmpty ? items.first.fingerprint : null;
      final nextResRaw = await _evalJs(
        ctrl,
        buildGoToNextPageScript(opSeq: _nextOpSeq()),
      );
      if (_disposed || token != _currentToken) {
        return const EvaluationNextItemResult.cancelled();
      }
      final nextRes = _decodeJsonMap(nextResRaw);
      if (nextRes == null) {
        return EvaluationNextItemResult.failed('翻页脚本返回空结果或格式异常');
      }
      if (nextRes['error'] != null) {
        return EvaluationNextItemResult.incomplete(
          '未能翻到下一页（第 $currentPage 页）：${nextRes['error']}',
        );
      }

      _updateProgress(
        state: EvaluationAutomationState.switchingNext,
        message: '正在加载第 ${currentPage + 1} 页...',
      );
      final changed = await _waitForPageChange(
        token,
        ctrl,
        prevPage: currentPage,
        expectedPage: currentPage + 1,
        prevFirstFingerprint: prevFirstFp,
      );
      if (_disposed || token != _currentToken) {
        return const EvaluationNextItemResult.cancelled();
      }
      if (!changed) {
        return EvaluationNextItemResult.failed(
          '第 $currentPage 页翻页超时，未确认后续页码是否还有待处理课程',
        );
      }
      pagesSearched++;
    }

    return EvaluationNextItemResult.incomplete(
      '已达翻页检查上限（$_maxPagesToSearch 页），仍未确认是否扫描完所有课程',
    );
  }

  Future<bool> _waitForPageChange(
    int token,
    InAppWebViewController ctrl, {
    required int? prevPage,
    int? expectedPage,
    required String? prevFirstFingerprint,
  }) async {
    const maxDuration = Duration(seconds: 5);
    final startTime = DateTime.now();

    while (DateTime.now().difference(startTime) < maxDuration) {
      if (_disposed || token != _currentToken) return false;

      final rawList = await _evalJs(ctrl, buildGetEvaluationListScript());
      if (_disposed || token != _currentToken) return false;

      final listData = _decodeJsonMap(rawList);
      if (listData != null && listData['error'] == null) {
        final itemsRaw = listData['items'] as List<dynamic>? ?? const [];
        final currentPage = (listData['page'] as num?)?.toInt();
        final firstFingerprint = _firstFingerprint(listData);
        // Never treat a transient empty grid OR stale old rows with updated page input as completed.
        if (itemsRaw.isNotEmpty) {
          final pageMatchesExpected =
              expectedPage != null && currentPage == expectedPage;
          final contentChanged =
              firstFingerprint != null && firstFingerprint != prevFirstFingerprint;
          if ((pageMatchesExpected && contentChanged) ||
              (expectedPage == null && currentPage != prevPage && contentChanged)) {
            return true;
          }
        }
      }

      await Future.delayed(_pollInterval);
    }

    return false;
  }

  Future<EvaluationSaveSnapshot?> _waitForForm(
    int token,
    String targetRowId,
    String expectedFingerprint,
  ) async {
    const maxDuration = Duration(seconds: 10);
    final startTime = DateTime.now();
    final ctrl = webViewController.webView;
    if (ctrl == null) return null;

    while (DateTime.now().difference(startTime) < maxDuration) {
      if (_disposed || token != _currentToken) return null;

      final raw = await _evalJs(
        ctrl,
        buildSaveSnapshotScript(
          targetRowId: targetRowId,
          targetFingerprint: expectedFingerprint,
          requireSelected: true,
        ),
      );
      if (_disposed || token != _currentToken) return null;
      final currentMap = _decodeJsonMap(raw);
      if (currentMap != null) {
        final current = EvaluationSaveSnapshot.fromJson(currentMap);
        if (current.matchCount == 1 &&
            current.currentFingerprint == expectedFingerprint) {
          await webViewController.probePage();
          if (_disposed || token != _currentToken) return null;
          if (webViewController.currentPageType ==
              EvaluationPageType.evaluationForm) {
            return current;
          }
        }
      }

      await Future.delayed(_pollInterval);
    }
    return null;
  }
}

class _NeedsVerificationException implements Exception {
  final String fingerprint;
  final String message;
  const _NeedsVerificationException(this.fingerprint, this.message);
}
