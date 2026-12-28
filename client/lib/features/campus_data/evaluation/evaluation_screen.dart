/// Teaching Evaluation Assistant screen.
library;

import 'package:shenliyuan/widgets/app_bottom_sheet.dart';

import 'package:shenliyuan/widgets/app_popup_menu.dart';

import 'package:shenliyuan/widgets/app_dialog.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../../platform/contracts/external_navigator.dart';
import 'evaluation_constants.dart';
import 'evaluation_models.dart';
import 'evaluation_page_detector.dart';
import 'evaluation_webview_controller.dart';
import 'evaluation_automation_controller.dart';
import 'evaluation_automation_bar.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  Main screen
// ══════════════════════════════════════════════════════════════════════════════

class EvaluationScreen extends StatefulWidget {
  const EvaluationScreen({super.key});

  @override
  State<EvaluationScreen> createState() => _EvaluationScreenState();
}

class _EvaluationScreenState extends State<EvaluationScreen> {
  final EvaluationWebViewController _evalCtrl = EvaluationWebViewController();
  late final EvaluationAutomationController _automationCtrl;

  double _loadingProgress = 0;
  bool _isRunning = false;
  bool _isExternalBusy = false;
  bool _hasUncertain = false;
  bool _allowPop = false;

  @override
  void initState() {
    super.initState();
    _automationCtrl = EvaluationAutomationController(webViewController: _evalCtrl)
      ..addListener(_syncRunning);
    _evalCtrl.onPageTypeChanged = _onPageTypeChanged;
    _evalCtrl.onFillCompleted = _onFillCompleted;
    _evalCtrl.onError = _onError;
  }

  void _syncRunning() {
    final running = _automationCtrl.isRunning;
    final busy = _automationCtrl.isExternalBusy;
    final uncertain = _automationCtrl.hasUncertainOrInFlight;
    if (_isRunning == running && _isExternalBusy == busy && _hasUncertain == uncertain) {
      return;
    }
    setState(() {
      _isRunning = running;
      _isExternalBusy = busy;
      _hasUncertain = uncertain;
      if (!uncertain) _allowPop = false;
    });
  }

  @override
  void dispose() {
    _automationCtrl.dispose();
    _evalCtrl.dispose();
    super.dispose();
  }

  void _onPageTypeChanged(EvaluationPageType type) {
    if (!mounted) return;
    setState(() {
      if (type == EvaluationPageType.loading) _loadingProgress = 0;
    });
    _automationCtrl.onPageTypeChanged(type);
  }

  void _onFillCompleted(EvaluationFillResult result) {
    if (!mounted || _isRunning) return;
    EvaluationResultSheet.show(context, result);
  }

  void _onError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _handleFill() async {
    if (_isRunning || _isExternalBusy || _evalCtrl.isProbing || _evalCtrl.isFilling) return;

    final type = await _evalCtrl.probePage();
    if (!mounted) return;

    if (type != EvaluationPageType.evaluationForm) {
      _onError('未检测到足够的评价项，请先在网页中选择一门待评价课程。');
      return;
    }

    final form = _evalCtrl.lastProbe;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Text('仅填写当前课程'),
        content: const Text(
          '未填写的评分项默认填成满分，已手动填写的低分/评分保留不动，不自动填写评语文本框。\n\n'
          '不会自动保存或提交，填写完成后会显示明细供你核对。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('仅填写'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        _isRunning ||
        _isExternalBusy ||
        _evalCtrl.lastProbe != form) {
      return;
    }
    await _evalCtrl.fill();
  }

  Future<void> _handleWebBack() async {
    final webView = _evalCtrl.webView;
    if (webView == null) return;
    if (await webView.canGoBack()) {
      await webView.goBack();
    } else if (mounted) {
      _onError('当前已无上一页');
    }
  }

  Future<void> _handleClearCookies() async {
    if (_automationCtrl.isRunning ||
        _automationCtrl.isExternalBusy ||
        _evalCtrl.isFilling ||
        _evalCtrl.isProbing) {
      _onError('当前正在处理中，请稍后再清除登录状态');
      return;
    }
    final hasUncertain = _automationCtrl.hasUncertainOrInFlight;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Text('清除登录状态'),
        content: Text(
          hasUncertain
              ? '当前仍有结果待人工核对的课程。清除 Cookie 后需要重新登录，且本地核对记录将被清空，请确认已在网页中核对完毕。'
              : '将清除教务网站 (jxw.sylu.edu.cn) 的登录 Cookie。清除后需要重新登录。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        _automationCtrl.isRunning ||
        _automationCtrl.isExternalBusy ||
        _evalCtrl.isFilling ||
        _evalCtrl.isProbing) {
      return;
    }

    _automationCtrl.setExternalBusy(true);
    try {
      await _evalCtrl.clearCookies();
      if (mounted) {
        _automationCtrl.resetSavedState(force: true);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已清除教务登录状态')));
        await _evalCtrl.goToIndex();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('清除失败: $e')));
      }
    } finally {
      if (mounted) {
        _automationCtrl.setExternalBusy(false);
      }
    }
  }

  void _showDiagnostics() {
    DiagnosticsDialog.show(context, _evalCtrl.buildDiagnosticMessage());
  }

  // ── Build ──

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageType = _evalCtrl.currentPageType;
    final status = EvaluationPageDetector.hint(pageType);
    final error = _evalCtrl.loadError;
    final controlsLocked = _isRunning || _isExternalBusy;
    final canFill = _evalCtrl.canEvaluate && !controlsLocked;

    return PopScope(
      canPop: _allowPop || !_hasUncertain,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showAppDialog<bool>(
          context: context,
          builder: (ctx) => AppAlertDialog(
            title: const Text('仍有待核对结果'),
            content: const Text(
              '当前有已发出的保存或提交请求结果尚未确认，离开页面后本地提示将丢失。确定要离开吗？',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('留下核对'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                child: const Text('仍然离开'),
              ),
            ],
          ),
        );
        if (leave == true && context.mounted) {
          setState(() => _allowPop = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) Navigator.of(context).pop();
          });
        }
      },
      child: Scaffold(
      backgroundColor: colors.surface,
      appBar: AppBar(
        title: const Text('教学评价'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            onPressed: controlsLocked ? null : _evalCtrl.reload,
            icon: const Icon(Icons.refresh),
            tooltip: '刷新页面',
          ),
          IconButton(
            onPressed: controlsLocked ? null : _evalCtrl.goToIndex,
            icon: const Icon(Icons.home_outlined),
            tooltip: '评价首页',
          ),
          IconButton(
            onPressed: canFill ? _handleFill : null,
            icon: _evalCtrl.isFilling
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    Icons.auto_fix_high,
                    color: canFill ? null : colors.onSurfaceVariant,
                  ),
            tooltip: '仅填写不保存',
          ),
          AppPopupMenuButton<String>(
            onSelected: (value) {
              switch (value) {
                case 'back':
                  _handleWebBack();
                case 'diagnostics':
                  _showDiagnostics();
                case 'clear_cookies':
                  _handleClearCookies();
              }
            },
            itemBuilder: (ctx) => [
              PopupMenuItem(
                value: 'back',
                enabled: !controlsLocked,
                child: const Row(
                  children: [
                    Icon(Icons.arrow_back, size: 20),
                    SizedBox(width: 8),
                    Text('网页后退'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'diagnostics',
                child: Row(
                  children: [
                    Icon(Icons.bug_report_outlined, size: 20),
                    SizedBox(width: 8),
                    Text('页面诊断'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'clear_cookies',
                enabled: !controlsLocked,
                child: const Row(
                  children: [
                    Icon(Icons.cleaning_services_outlined, size: 20),
                    SizedBox(width: 8),
                    Text('清除登录状态'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          const EvaluationInfoBanner(),
          if (status != null && error == null)
            EvaluationStatusChip(
              pageType: pageType,
              hint: status,
              isDark: isDark,
            ),
          if (pageType == EvaluationPageType.loading)
            LinearProgressIndicator(
              value: _loadingProgress > 0 && _loadingProgress < 1
                  ? _loadingProgress
                  : null,
              minHeight: 2,
            ),
          Expanded(
            child: SafeArea(
              top: false,
              bottom: !_evalCtrl.canEvaluate,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Offstage(offstage: error != null, child: _buildWebView()),
                  if (error != null)
                    Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.public_off, size: 40),
                            const SizedBox(height: 16),
                            Text(error, textAlign: TextAlign.center),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: _evalCtrl.goToIndex,
                              icon: const Icon(Icons.refresh),
                              label: const Text('重试'),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          EvaluationAutomationBar(controller: _automationCtrl),
        ],
      ),
    ),
    );
  }

  Widget _buildWebView() {
    return InAppWebView(
      initialUrlRequest: URLRequest(
        url: WebUri(EvaluationUrls.evaluationIndex),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        useWideViewPort: true,
        supportZoom: true,
        builtInZoomControls: true,
        displayZoomControls: false,
        loadWithOverviewMode: true,
        useShouldOverrideUrlLoading: true,
        userAgent:
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      ),
      onWebViewCreated: (controller) {
        _evalCtrl.attach(controller);
      },
      onLoadStart: (controller, url) {
        _evalCtrl.onLoadStart();
      },
      onProgressChanged: (controller, progress) {
        if (mounted && _evalCtrl.currentPageType == EvaluationPageType.loading) {
          setState(() {
            _loadingProgress = progress / 100.0;
          });
        }
      },
      onLoadStop: (controller, url) async {
        await _evalCtrl.probePage();
      },
      shouldOverrideUrlLoading: (controller, navigationAction) async {
        // Only handle main-frame navigation
        if (!navigationAction.isForMainFrame) {
          return NavigationActionPolicy.ALLOW;
        }
        final uri = navigationAction.request.url;
        if (uri == null) return NavigationActionPolicy.CANCEL;

        // Allow internal WebView schemes (about:, data:, etc.)
        final scheme = uri.scheme;
        if (scheme != 'http' && scheme != 'https') {
          // Non-http schemes: open in system browser (tel:, mailto:, intent:, etc.)
          try {
            await ExternalNavigator.current().open(uri);
          } catch (_) {}
          return NavigationActionPolicy.CANCEL;
        }

        if (_evalCtrl.shouldAllowNavigation(uri)) {
          return NavigationActionPolicy.ALLOW;
        }

        // Disallowed external URL → system browser
        try {
          await ExternalNavigator.current().open(uri);
        } catch (_) {}
        return NavigationActionPolicy.CANCEL;
      },
      onReceivedError: (controller, request, error) {
        if (request.isForMainFrame == false ||
            error.type == WebResourceErrorType.CANCELLED) {
          return;
        }
        final tls = error.type == WebResourceErrorType.FAILED_SSL_HANDSHAKE ||
            error.type == WebResourceErrorType.SECURE_CONNECTION_FAILED;
        _evalCtrl.onLoadError(tls
            ? '无法与教务网站建立安全连接，请检查设备时间和网络后重试。'
            : '无法连接教务网站，请检查网络后重试。');
      },
      onReceivedHttpError: (controller, request, errorResponse) {
        if (request.isForMainFrame != true) return;
        _evalCtrl.onHttpError(errorResponse.statusCode);
      },
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  Extracted widgets
// ══════════════════════════════════════════════════════════════════════════════

/// Non-blocking info banner at the top of the evaluation screen.
class EvaluationInfoBanner extends StatelessWidget {
  const EvaluationInfoBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: isDark
          ? Colors.blueGrey.withValues(alpha: 0.15)
          : Colors.blue.withValues(alpha: 0.06),
      child: Row(
        children: [
          Icon(
            Icons.info_outline,
            size: 16,
            color: isDark ? Colors.white60 : Colors.blueGrey,
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              '评价内容仅在本机自动填写，提交前请确认各项选择。',
              style: TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

/// Page type indicator chip with hint text.
class EvaluationStatusChip extends StatelessWidget {
  final EvaluationPageType pageType;
  final String hint;
  final bool isDark;

  const EvaluationStatusChip({
    super.key,
    required this.pageType,
    required this.hint,
    required this.isDark,
  });

  Color _statusColor() {
    switch (pageType) {
      case EvaluationPageType.evaluationForm:
        return Colors.green;
      case EvaluationPageType.login:
        return Colors.orange;
      case EvaluationPageType.courseList:
        return Colors.blue;
      case EvaluationPageType.submitted:
        return Colors.green;
      case EvaluationPageType.sessionExpired:
      case EvaluationPageType.accessDenied:
      case EvaluationPageType.loadFailed:
        return Colors.red;
      case EvaluationPageType.loading:
      case EvaluationPageType.unknown:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = EvaluationPageDetector.label(pageType);
    final color = _statusColor();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
          if (hint.isNotEmpty) ...[
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                hint,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Bottom sheet showing fill results. Exposed as a static method so the screen
/// doesn't embed the entire sheet builder inline.
class EvaluationResultSheet {
  const EvaluationResultSheet._();

  static void show(BuildContext context, EvaluationFillResult result) {
    final hasError = result.error != null && result.error!.isNotEmpty;

    showAppModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey[400],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(
                    hasError
                        ? Icons.error_outline
                        : result.hasBlockingIssues
                            ? Icons.warning_amber_rounded
                            : Icons.check_circle_outline,
                    color: hasError
                        ? Colors.red
                        : result.hasBlockingIssues
                            ? Colors.orange
                            : Colors.green,
                    size: 28,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      hasError ? '填写异常' : '填写结果',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (hasError)
                Text(result.error!, style: const TextStyle(color: Colors.red))
              else ...[
                if (result.radioTotalGroups > 0) ...[
                  _ResultRow(
                      label: '单选评价项', value: '${result.radioTotalGroups} 组'),
                  _ResultRow(
                      label: '单选已填写',
                      value: '${result.radioCompletedGroups} 组'),
                ],
                if (result.scoreInputCount > 0) ...[
                  _ResultRow(
                      label: '评分输入框', value: '${result.scoreInputCount} 项'),
                  _ResultRow(
                      label: '评分已填写',
                      value: '${result.scoreInputCompletedCount} 项'),
                ],
                if (result.hasUnresolved) ...[
                  _ResultRow(
                    label: '无法识别',
                    value:
                        '${result.unresolvedRadioGroups.length + result.unresolvedScoreInputs.length + result.unknownControls.length} 项',
                  ),
                  for (final item in [
                    ...result.unknownControls,
                    ...result.unresolvedRadioGroups,
                    ...result.unresolvedScoreInputs,
                  ].take(8))
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '• $item',
                        style: TextStyle(fontSize: 12, color: Colors.orange[800]),
                      ),
                    ),
                ],
                if (result.requiredCommentCount > 0)
                  _ResultRow(
                    label: '必填评语未填',
                    value: '${result.requiredCommentCount} 项',
                  ),
                if (result.optionalCommentCount > 0) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Icon(Icons.edit_note,
                          size: 18, color: Colors.orange),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '建议内容为选填，${result.optionalCommentCount} 项未自动填写。',
                          style: const TextStyle(color: Colors.orange),
                        ),
                      ),
                    ],
                  ),
                ],
                if (result.hasWarnings) ...[
                  const SizedBox(height: 12),
                  const Text(
                    '提示',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  ...result.warnings.take(3).map(
                        (w) => Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '• $w',
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.grey[600],
                            ),
                          ),
                        ),
                      ),
                  if (result.warnings.length > 3)
                    Text(
                      '还有 ${result.warnings.length - 3} 条提示...',
                      style: TextStyle(fontSize: 13, color: Colors.grey[500]),
                    ),
                ],
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.info_outline,
                        size: 18,
                        color: Colors.blue,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          result.hasBlockingIssues
                              ? '已填写，另有 '
                                  '${result.unresolvedRadioGroups.length + result.unresolvedScoreInputs.length + result.unknownControls.length + result.requiredCommentCount} 项需人工处理或补充。'
                              : '已自动填写，请检查后在官方页面中提交。',
                          style: const TextStyle(
                            color: Colors.blue,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('返回检查'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  final String label;
  final String value;
  const _ResultRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: Colors.grey[700])),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// Diagnostics dialog showing page info for debugging.
class DiagnosticsDialog {
  const DiagnosticsDialog._();

  static void show(BuildContext context, String message) {
    showAppDialog(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Row(
          children: [
            Icon(Icons.bug_report_outlined, size: 20),
            SizedBox(width: 8),
            Text('页面诊断'),
          ],
        ),
        content: SingleChildScrollView(
          child: SelectableText(
            message,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: message));
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('已复制诊断信息')));
            },
            child: const Text('复制'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}
