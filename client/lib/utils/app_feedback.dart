import 'package:shenliyuan/widgets/app_dialog.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../services/idempotency_key.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme_tokens.dart';
import 'app_navigator.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class AppFeedback {
  const AppFeedback._();

  static const Duration _infoDuration = Duration(seconds: 3);
  static const Duration _successDuration = Duration(seconds: 2);
  static const Duration _warningDuration = Duration(seconds: 3);
  static const Duration _errorDuration = Duration(seconds: 4);
  static const Duration _actionDuration = Duration(seconds: 6);

  static String dioErrorMessage(
    DioException e, {
    String serviceName = '服务器',
    String fallback = '操作失败',
  }) {
    final data = e.response?.data;
    if (data is Map) {
      final message = idempotencyUserMessage(data['code']?.toString(), '');
      if (message.isNotEmpty) return message;
      final detail =
          data['message'] ?? data['details'] ?? data['detail'] ?? data['error'];
      if (detail is Map) {
        final nestedMessage =
            detail['message'] ?? detail['error'] ?? detail['detail'];
        if (nestedMessage != null &&
            nestedMessage.toString().trim().isNotEmpty) {
          return nestedMessage.toString();
        }
      }
      if (detail != null && detail.toString().trim().isNotEmpty) {
        return detail.toString();
      }
    }

    switch (e.response?.statusCode) {
      case 400:
        return '请求参数有误，请检查填写内容';
      case 401:
        return serviceName == '教务服务' ? '教务账号或密码错误' : '登录已过期或账号密码错误';
      case 403:
        return '没有权限执行该操作';
      case 404:
        return '请求的内容不存在或已被删除';
      case 409:
        return '当前内容状态已变化，请刷新后重试';
      case 422:
        return '填写内容不完整，请检查后重试';
      case 429:
        return '操作过于频繁，请稍后再试';
      case 500:
      case 502:
      case 504:
        return '$serviceName暂时不可用，请稍后再试';
      case 503:
        return serviceName == '教务服务'
            ? '学校教务系统会话异常，请稍后重试，不需要重新绑定'
            : '$serviceName暂时不可用，请稍后再试';
    }

    switch (e.type) {
      case DioExceptionType.connectionTimeout:
        return '连接$serviceName超时，请检查网络后重试';
      case DioExceptionType.sendTimeout:
        return '请求发送超时，请检查网络后重试';
      case DioExceptionType.receiveTimeout:
        return '$serviceName响应超时，请稍后再试';
      case DioExceptionType.transformTimeout:
        return '$serviceName响应处理超时，请稍后再试';
      case DioExceptionType.connectionError:
        return '无法连接$serviceName，请检查网络或稍后重试';
      case DioExceptionType.badCertificate:
        return '$serviceName证书异常，请稍后再试';
      case DioExceptionType.cancel:
        return '请求已取消';
      case DioExceptionType.badResponse:
      case DioExceptionType.unknown:
        return e.message?.trim().isNotEmpty == true ? e.message! : fallback;
    }
  }

  /// 统一的普通提示层。优先使用根 messenger，避免提示被局部 Scaffold
  /// 或宽屏分栏吸附到不同位置；测试或局部宿主没有根 messenger 时才回退到 context。
  static void info(String message, {BuildContext? context}) {
    _show(
      message,
      context: context,
      kind: _FeedbackKind.info,
      duration: _infoDuration,
    );
  }

  static void success(String message, {BuildContext? context}) {
    _show(
      message,
      context: context,
      kind: _FeedbackKind.success,
      duration: _successDuration,
    );
  }

  static void warning(String message, {BuildContext? context}) {
    _show(
      message,
      context: context,
      kind: _FeedbackKind.warning,
      duration: _warningDuration,
    );
  }

  static void error(String message, {BuildContext? context}) {
    _show(
      message,
      context: context,
      kind: _FeedbackKind.error,
      duration: _errorDuration,
    );
  }

  static void action(
    String message, {
    required String actionLabel,
    required VoidCallback onAction,
    BuildContext? context,
  }) {
    _show(
      message,
      context: context,
      kind: _FeedbackKind.action,
      duration: _actionDuration,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// 兼容旧调用点；业务代码应迁移到 info/success/warning/error/action。
  static void showSnackBar(
    BuildContext context,
    String message, {
    bool isError = false,
  }) {
    if (isError) {
      error(message, context: context);
    } else {
      info(message, context: context);
    }
  }

  /// 全局提示：优先走应用级 ScaffoldMessenger，因此调用方的 context 可能已经失效。
  ///
  /// [context] 只作兜底：应用没有接线 [scaffoldMessengerKey] 时（典型是独立页面测试）
  /// 完全不传 context 会让提示被静默丢掉，用户看不到任何错误。
  static void showGlobalToast(
    String message, {
    bool isError = false,
    BuildContext? context,
  }) {
    if (isError) {
      error(message, context: context);
    } else {
      info(message, context: context);
    }
  }

  static void _show(
    String message, {
    BuildContext? context,
    required _FeedbackKind kind,
    required Duration duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final messenger = scaffoldMessengerKey.currentState ??
        (context == null ? null : ScaffoldMessenger.maybeOf(context));
    if (messenger == null || message.trim().isEmpty) return;

    final layoutContext = context ?? scaffoldMessengerKey.currentContext;
    final theme = context == null
        ? (layoutContext == null ? null : Theme.of(layoutContext))
        : Theme.of(context);
    final isDark = theme?.brightness == Brightness.dark;
    final mediaQuery =
        layoutContext == null ? null : MediaQuery.maybeOf(layoutContext);
    final viewPaddingBottom = mediaQuery?.viewPadding.bottom ?? 0.0;
    final contentPaddingBottom = mediaQuery?.padding.bottom ?? 0.0;
    final bottomInset = viewPaddingBottom > contentPaddingBottom
        ? viewPaddingBottom
        : contentPaddingBottom;
    final tokens =
        layoutContext == null ? null : AppThemeTokens.of(layoutContext);
    final foreground = tokens?.textPrimary ?? AppColors.textPrimaryLight;
    final hasAction = actionLabel != null && onAction != null;
    final content = Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tokens?.surfaceElevated ?? Colors.white,
            borderRadius: BorderRadius.circular(24),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? .4 : .14),
                blurRadius: 28,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                kind.icon == null ? 20 : 14, 13, hasAction ? 8 : 20, 13),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (kind.icon != null) ...[
                  Icon(kind.icon, size: 21, color: kind.color(isDark)),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    message,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.4,
                      color: foreground,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (hasAction)
                  SizedBox(
                    height: 24,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        textStyle: const TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.w600),
                      ),
                      onPressed: () {
                        messenger.hideCurrentSnackBar();
                        onAction();
                      },
                      child: Text(actionLabel),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: content,
          duration: duration,
          behavior: SnackBarBehavior.floating,
          padding: EdgeInsets.zero,
          margin: EdgeInsets.fromLTRB(24, 0, 24, 20 + bottomInset),
          backgroundColor: Colors.transparent,
          elevation: 0,
          clipBehavior: Clip.none,
        ),
      );
  }

  static Future<void> showErrorDialog(
    BuildContext context, {
    required String title,
    required String message,
  }) {
    return showAppDialog<void>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  static Future<bool> confirmDanger(
    BuildContext context, {
    required String title,
    required String message,
    String confirmText = '删除',
    RouteSettings? routeSettings,
  }) async {
    final ok = await showAppDialog<bool>(
      context: context,
      routeSettings: routeSettings,
      builder: (ctx) => AppAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.dangerFill),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmText),
          ),
        ],
      ),
    );
    return ok == true;
  }
}

enum _FeedbackKind {
  info(null),
  success(AppIcons.okFill),
  warning(AppIcons.warn),
  error(AppIcons.closeCircleFill),
  action(null);

  const _FeedbackKind(this.icon);

  /// 普通消息只有文字，图标留给需要一眼分清的结果。
  final IconData? icon;

  Color color(bool isDark) => switch (this) {
        success => const Color(0xFF34C759),
        warning => AppColors.warning,
        _ => AppColors.danger,
      };
}
