/// Controller for InAppWebView lifecycle: probing, filling, navigation, cleanup.
library;

import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'evaluation_automation_models.dart';
import 'evaluation_constants.dart';
import 'evaluation_models.dart';
import 'evaluation_page_detector.dart';
import 'evaluation_script_builder.dart';
import 'evaluation_scripts/evaluation_save_script.dart';

typedef EvaluationStateCallback = void Function(EvaluationPageType pageType);
typedef EvaluationFillCallback = void Function(EvaluationFillResult result);
typedef EvaluationErrorCallback = void Function(String message);

/// Manages the InAppWebView and all JS interactions for the evaluation flow.
class EvaluationWebViewController {
  InAppWebViewController? _webViewController;
  final EvaluationPageDetector _detector = const EvaluationPageDetector();

  EvaluationPageType _currentPageType = EvaluationPageType.loading;
  EvaluationPageType get currentPageType => _currentPageType;

  EvaluationProbeResult? _lastProbe;
  EvaluationProbeResult? get lastProbe => _lastProbe;

  EvaluationFillResult? _lastFillResult;
  EvaluationFillResult? get lastFillResult => _lastFillResult;

  bool _isFilling = false;
  bool get isFilling => _isFilling;

  bool _isProbing = false;
  bool get isProbing => _isProbing;

  EvaluationStateCallback? onPageTypeChanged;
  EvaluationFillCallback? onFillCompleted;
  EvaluationErrorCallback? onError;

  String? _lastHttpError;
  String? get lastHttpError => _lastHttpError;
  String? _loadError;
  String? get loadError => _loadError;
  int _navigation = 0;

  bool get canEvaluate =>
      _currentPageType == EvaluationPageType.courseList ||
      _currentPageType == EvaluationPageType.evaluationForm;

  bool _disposed = false;

  InAppWebViewController? get webView => _webViewController;

  void attach(InAppWebViewController controller) {
    _webViewController = controller;
  }

  void detach() {
    _webViewController = null;
  }

  void onLoadStart() {
    cancelActiveJsOp();
    _navigation++;
    _loadError = null;
    _lastHttpError = null;
    _lastProbe = null;
    _lastFillResult = null;
    _isProbing = false;
    _isFilling = false;
    _currentPageType = EvaluationPageType.loading;
    onPageTypeChanged?.call(_currentPageType);
  }

  /// Best-effort cancellation of any pending JS confirm timer inside WebView.
  void cancelActiveJsOp({int cancelBeforeSeq = 0, String targetOpId = ''}) {
    final ctrl = _webViewController;
    if (ctrl == null || _disposed) return;
    ctrl
        .evaluateJavascript(
          source: buildCancelActiveOpScript(
            cancelBeforeSeq: cancelBeforeSeq,
            targetOpId: targetOpId,
          ),
        )
        .ignore();
  }

  Future<EvaluationFormSummary?> readFormSummary() async {
    final ctrl = _webViewController;
    if (ctrl == null || _disposed) return null;
    final navigation = _navigation;
    try {
      final raw = await ctrl
          .evaluateJavascript(source: buildFormSummaryScript())
          .timeout(const Duration(seconds: 6));
      if (_disposed || navigation != _navigation || raw == null) return null;
      final map = raw is String
          ? jsonDecode(raw) as Map<String, dynamic>
          : Map<String, dynamic>.from(raw as Map);
      return EvaluationFormSummary.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  void onLoadError(String message,
      {EvaluationPageType type = EvaluationPageType.loadFailed}) {
    _navigation++;
    _loadError = message;
    _lastProbe = null;
    _lastFillResult = null;
    _isProbing = false;
    _isFilling = false;
    _currentPageType = type;
    onPageTypeChanged?.call(type);
  }

  void onHttpError(int? statusCode) {
    _lastHttpError = statusCode == null ? null : 'HTTP $statusCode';
    final type = switch (statusCode) {
      401 || 901 => EvaluationPageType.sessionExpired,
      403 => EvaluationPageType.accessDenied,
      _ => EvaluationPageType.loadFailed,
    };
    final hint = EvaluationPageDetector.hint(type)!;
    onLoadError(_lastHttpError == null ? hint : '$hint（$_lastHttpError）',
        type: type);
  }

  /// Run the probe script and classify the page.
  Future<EvaluationPageType> probePage() async {
    final ctrl = _webViewController;
    if (ctrl == null || _isProbing) return EvaluationPageType.loading;
    // Android 在主文档失败后仍会发出 onLoadStop，不能再探测错误页。
    if (_loadError != null) return _currentPageType;

    final navigation = _navigation;
    _isProbing = true;
    try {
      final raw = await ctrl
          .evaluateJavascript(source: buildProbeScript())
          .timeout(const Duration(seconds: 6));
      if (_disposed || navigation != _navigation) return EvaluationPageType.loading;
      _lastProbe = _parseProbeResult(raw);
      _currentPageType = raw == null
          ? EvaluationPageType.loadFailed
          : _detector.classify(_lastProbe!);

      if (_currentPageType == EvaluationPageType.loadFailed) {
        _loadError = EvaluationPageDetector.hint(_currentPageType);
      }

      if (kDebugMode) {
        debugPrint(
          '[Evaluation] probe: ${_lastProbe!.debugSummary} → $_currentPageType',
        );
      }

      onPageTypeChanged?.call(_currentPageType);
      return _currentPageType;
    } catch (_) {
      if (_disposed || navigation != _navigation) return EvaluationPageType.loading;
      _currentPageType = EvaluationPageType.unknown;
      _lastProbe = _emptyProbe('页面识别失败');
      onPageTypeChanged?.call(_currentPageType);
      return _currentPageType;
    } finally {
      if (navigation == _navigation) _isProbing = false;
    }
  }

  /// Execute the fill script.
  Future<EvaluationFillResult?> fill({int opSeq = 0}) async {
    final ctrl = _webViewController;
    if (ctrl == null) return null;
    if (_isFilling || _disposed) return null;

    if (_currentPageType != EvaluationPageType.evaluationForm) {
      onError?.call('请先在网页中选择一门待评价课程。');
      return null;
    }

    final navigation = _navigation;
    _isFilling = true;
    try {
      final raw = await ctrl
          .evaluateJavascript(source: buildFillScript(opSeq: opSeq))
          .timeout(const Duration(seconds: 6));
      if (_disposed || navigation != _navigation) return null;
      _lastFillResult = _parseFillResult(raw);

      if (kDebugMode) {
        debugPrint(
          '[Evaluation] fill: radio ${_lastFillResult!.radioCompletedGroups}/${_lastFillResult!.radioTotalGroups}, '
          'score ${_lastFillResult!.scoreInputCompletedCount}/${_lastFillResult!.scoreInputCount}, '
          '${_lastFillResult!.unresolvedRadioGroups.length + _lastFillResult!.unresolvedScoreInputs.length} unresolved, '
          '${_lastFillResult!.warnings.length} warnings',
        );
      }

      onFillCompleted?.call(_lastFillResult!);
      return _lastFillResult;
    } catch (_) {
      if (_disposed || navigation != _navigation) return null;
      _lastFillResult = EvaluationFillResult.error('填写脚本执行失败');
      onFillCompleted?.call(_lastFillResult!);
      return _lastFillResult;
    } finally {
      if (navigation == _navigation) _isFilling = false;
    }
  }

  Future<void> reload() => _navigate((ctrl) => ctrl.reload());

  Future<void> goToIndex() => _navigate((ctrl) => ctrl.loadUrl(
        urlRequest: URLRequest(url: WebUri(EvaluationUrls.evaluationIndex)),
      ));

  Future<void> _navigate(Future<void> Function(InAppWebViewController) load) async {
    final ctrl = _webViewController;
    if (ctrl == null) return;
    onLoadStart();
    final navigation = _navigation;
    try {
      await load(ctrl);
    } catch (_) {
      if (navigation == _navigation && !_disposed) {
        onLoadError('无法打开教务页面，请重试。');
      }
    }
  }

  /// Clear cookies strictly for教务-related domains so other WebViews keep their sessions.
  Future<void> clearCookies() async {
    cancelActiveJsOp();
    final manager = CookieManager.instance();
    for (final rawUrl in EvaluationUrls.cookieDomains) {
      final url = WebUri(rawUrl);
      final cookies = await manager.getCookies(url: url);
      for (final cookie in cookies) {
        await manager.deleteCookie(
          url: url,
          name: cookie.name,
          domain: cookie.domain,
          path: cookie.path ?? '/',
        );
      }
      await manager.deleteCookies(url: url);
    }

    if (kDebugMode) {
      debugPrint('[Evaluation] Cleared cookies for evaluation domains');
    }
  }

  /// Build sanitized diagnostic message.
  String buildDiagnosticMessage() {
    final buf = StringBuffer();
    buf.writeln('页面类型: ${EvaluationPageDetector.label(_currentPageType)}');
    if (_lastHttpError != null) {
      buf.writeln('HTTP 错误: $_lastHttpError');
    }
    if (_lastProbe != null) {
      final probe = _lastProbe!;
      buf.writeln('站点: ${Uri.tryParse(probe.url)?.host ?? ''}');
      buf.writeln(
        '单选项: ${probe.radioCount} (${probe.radioGroups.length} 组)',
      );
      if (probe.scoreInputs.isNotEmpty) {
        final reliableScores =
            probe.scoreInputs.where((i) => i.isReliableScore).toList();
        buf.writeln(
            '  [Score] Count: ${probe.scoreInputs.length}, Reliable: ${reliableScores.length}');
        for (int i = 0; i < probe.scoreInputs.length; i++) {
          final inp = probe.scoreInputs[i];
          final skipMsg =
              inp.skipReason != null ? ', skip=${inp.skipReason}' : '';
          final rangeMsg = inp.minScore != null
              ? ', range=${inp.minScore}..${inp.maxScore}'
              : '';
          buf.writeln('    #${i + 1}: type=${inp.type}$rangeMsg$skipMsg');
        }
      }
      buf.writeln('建议文本框: ${probe.optionalCommentCount}');
      buf.writeln('表单数: ${probe.forms.length}');
      buf.writeln('按钮数: ${probe.buttons.length}');
      if (probe.hasAccessDeniedText) {
        buf.writeln('命中访问受限规则: HTML标题或错误容器包含无权限');
      }
    }
    if (_lastFillResult != null) {
      buf.writeln('---');
      buf.writeln(
        '填写结果: 单选 ${_lastFillResult!.radioCompletedGroups}/${_lastFillResult!.radioTotalGroups}, '
        '评分输入框 ${_lastFillResult!.scoreInputCompletedCount}/${_lastFillResult!.scoreInputCount}',
      );
      if (_lastFillResult!.hasUnresolved) {
        buf.writeln(
          '未识别项: 单选 ${_lastFillResult!.unresolvedRadioGroups.length}, '
          '评分输入框 ${_lastFillResult!.unresolvedScoreInputs.length}',
        );
      }
    }
    return buf.toString();
  }

  bool shouldAllowNavigation(WebUri? uri) {
    if (uri == null) return false;
    final scheme = uri.scheme;
    // Allow only http/https in WebView; other schemes go to system
    if (scheme != 'http' && scheme != 'https') return false;
    final host = uri.host;
    if (host.isEmpty) return false;
    return EvaluationDomainAllowlist.isAllowed(host);
  }

  /// Returns true if this uri should be opened in system browser.
  bool shouldOpenExternally(WebUri? uri) {
    if (uri == null) return false;
    final scheme = uri.scheme;
    // Non http/https schemes (tel:, mailto:, intent:, etc.)
    if (scheme != 'http' && scheme != 'https') return true;
    // Http(s) but not in allowlist
    return !EvaluationDomainAllowlist.isAllowed(uri.host);
  }

  void dispose() {
    cancelActiveJsOp();
    _disposed = true;
    _webViewController = null;
    onPageTypeChanged = null;
    onFillCompleted = null;
    onError = null;
  }

  // ── Private ──

  EvaluationProbeResult _emptyProbe(String error) => EvaluationProbeResult(
        url: '',
        title: '',
        pageTextSample: '',
        radioCount: 0,
        radioOptions: [],
        textareaCount: 0,
        forms: [],
        buttons: [],
        possibleCourseRows: [],
        hasLoginForm: false,
        hasEvaluationForm: false,
        error: error,
      );

  EvaluationProbeResult _parseProbeResult(dynamic raw) {
    if (raw == null) return _emptyProbe('Probe returned null');
    if (raw is String) {
      try {
        return EvaluationProbeResult.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      } catch (e) {
        return _emptyProbe('JSON parse error: $e');
      }
    }
    if (raw is Map) {
      return EvaluationProbeResult.fromJson(Map<String, dynamic>.from(raw));
    }
    return _emptyProbe('Unexpected probe type: ${raw.runtimeType}');
  }

  EvaluationFillResult _parseFillResult(dynamic raw) {
    if (raw == null) return EvaluationFillResult.error('Fill returned null');
    if (raw is String) {
      try {
        return EvaluationFillResult.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      } catch (e) {
        return EvaluationFillResult.error('Fill JSON parse error: $e');
      }
    }
    if (raw is Map) {
      return EvaluationFillResult.fromJson(Map<String, dynamic>.from(raw));
    }
    return EvaluationFillResult.error(
      'Unexpected fill type: ${raw.runtimeType}',
    );
  }
}
