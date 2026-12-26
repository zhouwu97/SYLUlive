library;

import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'evaluation_models.dart';
import 'evaluation_automation_models.dart';
import 'evaluation_webview_controller.dart';
import 'evaluation_scripts/evaluation_list_script.dart';
import 'evaluation_scripts/evaluation_navigation_script.dart';
import 'evaluation_scripts/evaluation_save_script.dart';

/// Orchestrates the automated batch evaluation flow.
class EvaluationAutomationController extends ChangeNotifier {
  final EvaluationWebViewController webViewController;

  EvaluationAutomationProgress _progress = const EvaluationAutomationProgress();
  EvaluationAutomationProgress get progress => _progress;
  bool get isRunning =>
      _progress.state != EvaluationAutomationState.idle &&
      _progress.state != EvaluationAutomationState.completed &&
      _progress.state != EvaluationAutomationState.failed &&
      _progress.state != EvaluationAutomationState.stopped;

  int _currentToken = 0;
  bool _disposed = false;
  final Set<String> _processedFingerprints = {};

  // Anti-loop limits
  static const int _maxTotalItems = 100; // 已放开上限，支持全部自动完成

  static const Duration _pollInterval = Duration(milliseconds: 100);

  int _consecutiveIdenticalFingerprint = 0;
  String _lastSeenFingerprint = '';
  bool _submitMode = false;
  bool _hasSaved = false;

  /// Whether at least one save has completed in the current session.
  bool get canSubmit => _hasSaved;

  EvaluationAutomationController({required this.webViewController});

  /// Attempt to fill and save the current single item immediately.
  Future<void> fillAndSaveCurrent() async {
    if (_disposed || isRunning || !webViewController.canEvaluate) return;

    _lastSeenFingerprint = '';
    _consecutiveIdenticalFingerprint = 0;
    _submitMode = false;
    _startOp(EvaluationAutomationState.filling);
    final token = _currentToken;

    try {
      await _runSingleItemFlow(token);
      if (_disposed || token != _currentToken) return;

      _updateProgress(
        state: EvaluationAutomationState.completed,
        message: '已填写并保存当前项',
      );
    } catch (e) {
      if (_disposed || token != _currentToken) return;
      _handleFailure(e.toString());
    }
  }

  /// Start the full batch process.
  Future<void> startBatch({bool submitMode = false}) async {
    if (_disposed || isRunning || !webViewController.canEvaluate) return;

    _processedFingerprints.clear();
    _consecutiveIdenticalFingerprint = 0;
    _lastSeenFingerprint = '';
    _submitMode = submitMode;

    _startOp(EvaluationAutomationState.probing);
    final token = _currentToken;

    try {
      await _batchLoop(token);
    } catch (e) {
      if (_disposed || token != _currentToken) return;
      _handleFailure(e.toString());
    }
  }

  void pauseBatch() {
    if (_progress.state == EvaluationAutomationState.paused ||
        _progress.state == EvaluationAutomationState.idle) {
      return;
    }
    _updateProgress(pauseRequested: true, message: '请求暂停，将在当前项保存后生效...');
  }

  Future<void> resumeBatch() async {
    if (_progress.state != EvaluationAutomationState.paused) return;

    _updateProgress(
        pauseRequested: false,
        state: EvaluationAutomationState.switchingNext,
        message: '继续处理...');
    final token = ++_currentToken;

    try {
      await _batchLoop(token);
    } catch (e) {
      if (_disposed || token != _currentToken) return;
      _handleFailure(e.toString());
    }
  }

  void resetSavedState() {
    if (!_hasSaved) return;
    _hasSaved = false;
    notifyListeners();
  }

  void onPageTypeChanged(EvaluationPageType type) {
    if (type == EvaluationPageType.login ||
        type == EvaluationPageType.sessionExpired ||
        type == EvaluationPageType.accessDenied ||
        type == EvaluationPageType.loadFailed) {
      if (_hasSaved) {
        _hasSaved = false;
        notifyListeners();
      }
    }
    if (!isRunning ||
        type == EvaluationPageType.loading ||
        webViewController.canEvaluate) {
      return;
    }
    // 结果页没有对应课程的回执，不能推断整批成功，也不能再次提交。
    stopBatch(
      message: type == EvaluationPageType.submitted
          ? '已进入评价结果页，自动处理已停止，请核对结果。'
          : '已离开可评价页面，自动处理已停止。',
    );
  }

  void stopBatch({String message = '已手动停止'}) {
    _currentToken++; // Invalidate current tokens
    _updateProgress(
      state: EvaluationAutomationState.stopped,
      message: message,
      pauseRequested: false,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _currentToken++;
    super.dispose();
  }

  // ── Private ──

  void _startOp(EvaluationAutomationState state) {
    _currentToken++;
    _updateProgress(
      state: state,
      completedCount: _processedFingerprints.length,
      message: '开始处理...',
      error: null,
      clearError: true,
      pauseRequested: false,
    );
  }

  void _updateProgress({
    EvaluationAutomationState? state,
    int? completedCount,
    int? totalCount,
    String? currentItemLabel,
    String? message,
    bool? pauseRequested,
    String? error,
    bool clearError = false,
  }) {
    if (_disposed) return;
    _progress = _progress.copyWith(
      state: state,
      completedCount: completedCount,
      totalCount: totalCount,
      currentItemLabel: currentItemLabel,
      message: message,
      pauseRequested: pauseRequested,
      error: error,
      clearError: clearError,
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

  void _handleFailure(String errorStr) {
    _updateProgress(
      state: EvaluationAutomationState.failed,
      error: errorStr,
      message: '操作异常中断',
    );
  }

  // --- Core Flow ---

  Future<void> _batchLoop(int token) async {
    while (!_disposed && token == _currentToken) {
      if (_progress.pauseRequested) {
        _updateProgress(
            state: EvaluationAutomationState.paused, message: '已暂停');
        return;
      }

      if (_progress.completedCount >= _maxTotalItems) {
        _updateProgress(
            state: EvaluationAutomationState.completed,
            message: '已达到最大处理上限 ($_maxTotalItems)');
        return;
      }

      // Find next item
      _updateProgress(
          state: EvaluationAutomationState.switchingNext,
          message: '正在查找待评项...');
      final nextItem = await _findAndSelectNextPendingItem(token);
      if (_disposed || token != _currentToken) return;
      if (nextItem == null) {
        if (_submitMode) {
          _hasSaved = false;
        }
        _updateProgress(
            state: EvaluationAutomationState.completed,
            message: _submitMode ? '所有可提交项已处理完成' : '所有可用待评项已处理完成');
        return;
      }

      // Wait for the form to load after selection
      _updateProgress(
          state: EvaluationAutomationState.waitingForForm,
          message: '等待表单加载...');
      final preSave = await _waitForForm(token, nextItem.fingerprint);
      if (_disposed || token != _currentToken) return;
      if (preSave == null) {
        throw Exception('表单加载超时或指纹不匹配');
      }

      // Reuse the verified snapshot and skip redundant probing in batch mode.
      await _runSingleItemFlow(
        token,
        expectedFingerprint: nextItem.fingerprint,
        verifiedPreSave: preSave,
      );

      if (_disposed || token != _currentToken) return;

      _processedFingerprints.add(nextItem.fingerprint);
      _updateProgress(completedCount: _processedFingerprints.length);
    }
  }

  Future<void> _runSingleItemFlow(
    int token, {
    String? expectedFingerprint,
    EvaluationSaveSnapshot? verifiedPreSave,
  }) async {
    final ctrl = webViewController.webView;
    if (ctrl == null) throw Exception('WebView 未就绪');

    late final EvaluationSaveSnapshot preSave;
    if (verifiedPreSave != null) {
      preSave = verifiedPreSave;
    } else {
      // 1. Probe
      _updateProgress(
          state: EvaluationAutomationState.probing, message: '正在解析页面...');
      final pageType = await webViewController.probePage();
      if (_disposed || token != _currentToken) return;

      if (pageType != EvaluationPageType.evaluationForm) {
        throw Exception('当前页面不是评价表单，无法执行填写');
      }

      // 2. Snapshot Pre-Save
      final preSaveRaw =
          await ctrl.evaluateJavascript(source: buildSaveSnapshotScript());
      if (_disposed || token != _currentToken) return;
      preSave = EvaluationSaveSnapshot.fromJson(
          jsonDecode(preSaveRaw as String) as Map<String, dynamic>);
    }

    final fingerprint = expectedFingerprint ?? preSave.currentFingerprint;

    // Cycle detection (skip when the table has no highlighted row fingerprint).
    if (fingerprint.isNotEmpty) {
      if (fingerprint == _lastSeenFingerprint) {
        _consecutiveIdenticalFingerprint++;
        if (_consecutiveIdenticalFingerprint >= 2) {
          throw Exception('防死循环保护触发：相同指纹连续出现 2 次 [$fingerprint]');
        }
      } else {
        _lastSeenFingerprint = fingerprint;
        _consecutiveIdenticalFingerprint = 0;
      }
    }

    _updateProgress(
        currentItemLabel: fingerprint.isEmpty ? '当前课程' : fingerprint);

    // 3. Fill
    _updateProgress(
        state: EvaluationAutomationState.filling, message: '正在填写分值...');
    final fillRes = await webViewController.fill();
    if (_disposed || token != _currentToken) return;

    if (fillRes == null || fillRes.error != null) {
      throw Exception(fillRes?.error ?? '填写失败');
    }
    if (fillRes.hasUnresolved || !fillRes.allCompleted) {
      final unresolvedCount = fillRes.unresolvedRadioGroups.length +
          fillRes.unresolvedScoreInputs.length;
      throw Exception(
        unresolvedCount > 0
            ? '存在 $unresolvedCount 项未识别或无法自动填写，已停止${_submitMode ? "提交" : "保存"}，请手动核对'
            : '未完成全部评分项填写，已停止${_submitMode ? "提交" : "保存"}，请手动核对',
      );
    }

    if (kDebugMode) {
      debugPrint(
          '[EvaluationFlow] filled ${fillRes.scoreInputCompletedCount}/${fillRes.scoreInputCount}');
    }

    // 4. Save
    _updateProgress(
        state: EvaluationAutomationState.saving,
        message: _submitMode ? '正在提交...' : '正在保存...');
    final rawSave = await ctrl.evaluateJavascript(
        source: _submitMode
            ? buildSubmitCurrentScript()
            : buildSaveCurrentScript());
    if (_disposed || token != _currentToken) return;
    final saveRes = jsonDecode(rawSave as String) as Map<String, dynamic>;
    if (saveRes['error'] != null) {
      throw Exception('${_submitMode ? "提交" : "保存"}请求失败: ${saveRes['error']}');
    }

    // 5. Wait for Save Success
    _updateProgress(
        state: EvaluationAutomationState.waitingForSave,
        message: _submitMode ? '等待提交成功确认...' : '等待保存成功确认...');
    final success = await _pollForSaveSuccess(token, ctrl, preSave);
    if (_disposed || token != _currentToken) return;
    if (!success) {
      throw Exception('${_submitMode ? "提交" : "保存"}超时或未检测到成功标志');
    }

    if (!_submitMode) {
      _hasSaved = true;
    }

    if (kDebugMode) {
      debugPrint('[EvaluationFlow] save/submit success');
    }
  }

  Future<bool> _pollForSaveSuccess(int token, InAppWebViewController ctrl,
      EvaluationSaveSnapshot preSave) async {
    const maxDuration = Duration(seconds: 10);
    final startTime = DateTime.now();

    while (DateTime.now().difference(startTime) < maxDuration) {
      if (_disposed || token != _currentToken) return false;

      final raw =
          await ctrl.evaluateJavascript(source: buildSaveSnapshotScript());
      if (raw != null) {
        final current = EvaluationSaveSnapshot.fromJson(
            jsonDecode(raw as String) as Map<String, dynamic>);

        // Success Conditions
        if (current.successMarkerCount > preSave.successMarkerCount) {
          return true;
        }
        if (current.savedCount > preSave.savedCount) return true;
        if (current.rowStatus != null && current.rowStatus != preSave.rowStatus) {
          final nextStatus = current.rowStatus!;
          final matched = _submitMode
              ? nextStatus.contains('已提交')
              : (nextStatus.contains('已评') ||
                  nextStatus.contains('已保存') ||
                  nextStatus.contains('已提交'));
          if (matched) return true;
        }
      }

      await Future.delayed(_pollInterval);
    }

    return false; // Timeout
  }

  Future<EvaluationListItem?> _findAndSelectNextPendingItem(int token) async {
    final ctrl = webViewController.webView;
    if (ctrl == null) return null;

    const maxPagesToSearch = 10;
    int pagesSearched = 0;

    while (pagesSearched < maxPagesToSearch) {
      if (_disposed || token != _currentToken) return null;

      final rawList =
          await ctrl.evaluateJavascript(source: buildGetEvaluationListScript());
      if (_disposed || token != _currentToken || rawList == null) return null;

      final Map<String, dynamic> listData =
          jsonDecode(rawList as String) as Map<String, dynamic>;
      if (listData['error'] != null) throw Exception('无法读取评价课程列表');

      final itemsRaw = listData['items'] as List<dynamic>? ?? [];
      final items = itemsRaw
          .map((e) => EvaluationListItem.fromJson(e as Map<String, dynamic>))
          .toList();

      for (final item in items) {
        final isTarget = _submitMode
            ? item.status == EvaluationItemStatus.saved
            : item.status == EvaluationItemStatus.pending;

        if (isTarget && !_processedFingerprints.contains(item.fingerprint)) {
          // Select it
          final rawSel = await ctrl.evaluateJavascript(
              source: buildSelectNextPendingScript(item.rowId));
          if (_disposed || token != _currentToken) return null;
          final selData = jsonDecode(rawSel as String) as Map<String, dynamic>;
          if (selData['error'] == null) {
            return item;
          }
        }
      }

      final prevPage = items.isNotEmpty ? items.first.page : null;
      final prevFirstFingerprint =
          items.isNotEmpty ? items.first.fingerprint : null;

      // No matching item found on this page. Try next page.
      final nextResRaw =
          await ctrl.evaluateJavascript(source: buildGoToNextPageScript());
      if (_disposed || token != _currentToken || nextResRaw == null) return null;
      final nextRes = jsonDecode(nextResRaw as String) as Map<String, dynamic>;
      if (nextRes['error'] != null) {
        // No more pages
        return null;
      }

      // Poll until jqGrid moves to a different page or refreshes its first row.
      _updateProgress(
          state: EvaluationAutomationState.switchingNext,
          message: '正在加载下一页...');
      final changed = await _waitForPageChange(
        token,
        ctrl,
        prevPage: prevPage,
        prevFirstFingerprint: prevFirstFingerprint,
      );
      if (!changed) return null;
      pagesSearched++;
    }

    return null;
  }

  Future<bool> _waitForPageChange(
    int token,
    InAppWebViewController ctrl, {
    required int? prevPage,
    required String? prevFirstFingerprint,
  }) async {
    const maxDuration = Duration(seconds: 5);
    final startTime = DateTime.now();

    while (DateTime.now().difference(startTime) < maxDuration) {
      if (_disposed || token != _currentToken) return false;

      final rawList =
          await ctrl.evaluateJavascript(source: buildGetEvaluationListScript());
      if (_disposed || token != _currentToken || rawList == null) return false;

      final listData = jsonDecode(rawList as String) as Map<String, dynamic>;
      if (listData['error'] == null) {
        final itemsRaw = listData['items'] as List<dynamic>? ?? [];
        final currentPage = (listData['page'] as num?)?.toInt();
        final firstFingerprint = itemsRaw.isNotEmpty
            ? EvaluationListItem.fromJson(
                    itemsRaw.first as Map<String, dynamic>)
                .fingerprint
            : null;
        if (currentPage != prevPage ||
            firstFingerprint != prevFirstFingerprint) {
          return true;
        }
      }

      await Future.delayed(_pollInterval);
    }

    return false;
  }

  Future<EvaluationSaveSnapshot?> _waitForForm(
      int token, String expectedFingerprint) async {
    const maxDuration = Duration(seconds: 10);
    final startTime = DateTime.now();
    final ctrl = webViewController.webView;
    if (ctrl == null) return null;

    while (DateTime.now().difference(startTime) < maxDuration) {
      if (_disposed || token != _currentToken) return null;

      // Check the lightweight snapshot first; only run full probe once the row matches.
      final raw =
          await ctrl.evaluateJavascript(source: buildSaveSnapshotScript());
      if (_disposed || token != _currentToken) return null;
      if (raw != null) {
        final current = EvaluationSaveSnapshot.fromJson(
            jsonDecode(raw as String) as Map<String, dynamic>);
        if (current.currentFingerprint == expectedFingerprint) {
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
