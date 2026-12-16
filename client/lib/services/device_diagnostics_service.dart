import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models/diagnostic_log_entry.dart';
import 'diagnostic_log_service.dart';

/// 调用页提供的应用层运行态，不含学号、邮箱、昵称或凭据。
class DiagnosticAppState {
  const DiagnosticAppState({
    required this.accountLoggedIn,
    required this.academicBound,
    required this.themeMode,
  });

  final bool accountLoggedIn;
  final bool academicBound;
  final String themeMode;
}

class DeviceDiagnosticsInfo {
  final String appVersion;
  final String buildNumber;
  final String osVersion;
  final String deviceModel;
  final String currentRoute;
  final String submitTime;
  final bool logReadFailed;
  final int logTotal;
  final int logIncluded;
  final int errorCount;
  final int warningCount;
  final Map<String, dynamic> rawDetails;

  const DeviceDiagnosticsInfo({
    required this.appVersion,
    required this.buildNumber,
    required this.osVersion,
    required this.deviceModel,
    required this.currentRoute,
    required this.submitTime,
    this.logReadFailed = false,
    this.logTotal = 0,
    this.logIncluded = 0,
    this.errorCount = 0,
    this.warningCount = 0,
    required this.rawDetails,
  });

  int get infoCount =>
      (logIncluded - errorCount - warningCount).clamp(0, logIncluded);

  String get summaryText {
    final parts = <String>[
      'App $appVersion',
      if (osVersion.isNotEmpty) osVersion,
      if (deviceModel.isNotEmpty) deviceModel,
    ];
    final routeStr = currentRoute.isNotEmpty ? currentRoute : '未知模块';
    return '${parts.join(' · ')}\n当前位置：$routeStr';
  }

  String toJsonString() {
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert(rawDetails);
  }
}

class DeviceDiagnosticsService {
  static const int _maxRecentLogs = 30;
  static const int _maxSummaryLength = 160;
  static const Duration _logWindow = Duration(hours: 24);

  static Future<DeviceDiagnosticsInfo> collect({
    String? currentRoute,
    String? viewport,
    DiagnosticAppState? appState,
    @visibleForTesting bool? isAndroidOverride,
    @visibleForTesting
    Future<(String version, String build)> Function()? packageInfoLoader,
    @visibleForTesting
    Future<DiagnosticDeviceInfo?> Function()? deviceInfoLoader,
    @visibleForTesting
    Future<DiagnosticRuntimeStatus> Function()? runtimeStatusLoader,
    @visibleForTesting Future<List<DiagnosticLogEntry>> Function()? logsLoader,
    @visibleForTesting DateTime? now,
  }) async {
    String appVersion = 'unknown';
    String buildNumber = 'unknown';

    try {
      if (packageInfoLoader != null) {
        final pair = await packageInfoLoader();
        appVersion = pair.$1.isNotEmpty ? pair.$1 : 'unknown';
        buildNumber = pair.$2.isNotEmpty ? pair.$2 : 'unknown';
      } else {
        final info = await PackageInfo.fromPlatform();
        if (info.version.isNotEmpty) appVersion = info.version;
        if (info.buildNumber.isNotEmpty) buildNumber = info.buildNumber;
      }
    } catch (_) {
      // 版本信息读取失败时保留 unknown
    }

    final isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    final capturedAt = now ?? DateTime.now();
    final route = (currentRoute ?? '').trim().isNotEmpty
        ? currentRoute!.trim()
        : '通用反馈';

    String osVersion = _fallbackOsVersion();
    String deviceModel = _fallbackDeviceLabel();
    bool logReadFailed = false;
    Map<String, dynamic>? runtimeStatusMap;
    Map<String, dynamic>? logStatsMap;
    List<Map<String, dynamic>>? recentLogs;
    int logTotal = 0;
    int logIncluded = 0;
    int errorCount = 0;
    int warningCount = 0;

    if (isAndroid) {
      final nativeStatus = await (runtimeStatusLoader != null
          ? runtimeStatusLoader()
          : DiagnosticLogService.instance.getRuntimeStatus());
      runtimeStatusMap = _buildRuntimeStatus(
        appState: appState,
        nativeStatus: nativeStatus,
      );

      // 原生 channel 属于边界调用：读取机型或日志失败时降级为仅发送基础环境，不阻断提单。
      try {
        final deviceInfo = await (deviceInfoLoader != null
            ? deviceInfoLoader()
            : DiagnosticLogService.instance.getDeviceInfo());
        if (deviceInfo != null) {
          if (deviceInfo.displayOs.isNotEmpty) {
            osVersion = deviceInfo.displayOs;
          }
          if (deviceInfo.displayModel.isNotEmpty) {
            deviceModel = deviceInfo.displayModel;
          }
        }

        final logs = await (logsLoader != null
            ? logsLoader()
            : DiagnosticLogService.instance.getLogs());
        final selection = _selectRecentLogs(logs, capturedAt);
        recentLogs = selection.entries;
        logTotal = selection.total;
        logIncluded = selection.entries.length;
        errorCount = selection.errorCount;
        warningCount = selection.warningCount;
        logStatsMap = <String, dynamic>{
          'total': logTotal,
          'included': logIncluded,
          'error_count': errorCount,
          'warning_count': warningCount,
        };
      } catch (_) {
        logReadFailed = true;
      }
    }

    final environment = <String, dynamic>{
      'app_version': appVersion,
      'build_number': buildNumber,
      'os': osVersion,
      'device': deviceModel,
      'locale': _safeLocaleName(),
      'route': route,
      if (viewport != null && viewport.trim().isNotEmpty)
        'viewport': viewport.trim(),
    };

    final payload = <String, dynamic>{
      'schema_version': 2,
      'client': 'flutter',
      'captured_at': capturedAt.toIso8601String(),
      'environment': environment,
      if (runtimeStatusMap != null && runtimeStatusMap.isNotEmpty)
        'runtime_status': runtimeStatusMap,
      if (logStatsMap != null) 'log_stats': logStatsMap,
      if (recentLogs != null) 'recent_logs': recentLogs,
    };

    return DeviceDiagnosticsInfo(
      appVersion: appVersion,
      buildNumber: buildNumber,
      osVersion: osVersion,
      deviceModel: deviceModel,
      currentRoute: route,
      submitTime: capturedAt.toIso8601String(),
      logReadFailed: logReadFailed,
      logTotal: logTotal,
      logIncluded: logIncluded,
      errorCount: errorCount,
      warningCount: warningCount,
      rawDetails: payload,
    );
  }

  static Map<String, dynamic> _buildRuntimeStatus({
    DiagnosticAppState? appState,
    DiagnosticRuntimeStatus? nativeStatus,
  }) {
    final map = <String, dynamic>{};
    if (appState != null) {
      map['account_logged_in'] = appState.accountLoggedIn;
      map['academic_bound'] = appState.academicBound;
      if (appState.themeMode.isNotEmpty) {
        map['theme_mode'] = appState.themeMode;
      }
    }
    if (nativeStatus != null) {
      if (nativeStatus.keepAliveEnabled != null) {
        map['keep_alive_enabled'] = nativeStatus.keepAliveEnabled;
      }
      if (nativeStatus.keepAliveRunning != null) {
        map['keep_alive_running'] = nativeStatus.keepAliveRunning;
      }
      if (nativeStatus.hideRecentsEnabled != null) {
        map['hide_recents_enabled'] = nativeStatus.hideRecentsEnabled;
      }
      if (nativeStatus.pushEnabled != null) {
        map['push_enabled'] = nativeStatus.pushEnabled;
      }
      if (nativeStatus.pushConnected != null) {
        map['push_connected'] = nativeStatus.pushConnected;
      }
      if (nativeStatus.notificationsEnabled != null) {
        map['notifications_enabled'] = nativeStatus.notificationsEnabled;
      }
      if (nativeStatus.privateMessageChannelBlocked != null) {
        map['private_channel_blocked'] =
            nativeStatus.privateMessageChannelBlocked;
      }
      if (nativeStatus.aliasState != null &&
          nativeStatus.aliasState!.isNotEmpty) {
        map['push_alias_state'] = nativeStatus.aliasState;
      }
    }
    return map;
  }

  static _LogSelection _selectRecentLogs(
    List<DiagnosticLogEntry> logs,
    DateTime now,
  ) {
    final cutoffMs = now.subtract(_logWindow).millisecondsSinceEpoch;
    final recent = logs.where((entry) {
      final ts = entry.lastSeenAt > 0 ? entry.lastSeenAt : entry.timestamp;
      return ts >= cutoffMs;
    }).toList();

    int effectiveTs(DiagnosticLogEntry e) =>
        e.lastSeenAt > 0 ? e.lastSeenAt : e.timestamp;

    int levelRank(DiagnosticLogEntry e) {
      if (e.isError) return 0;
      if (e.isWarning) return 1;
      return 2;
    }

    // 最近 24 小时内，error 优先、同级别取最新，最多保留 30 条。
    recent.sort((a, b) {
      final rankCmp = levelRank(a).compareTo(levelRank(b));
      if (rankCmp != 0) return rankCmp;
      return effectiveTs(b).compareTo(effectiveTs(a));
    });

    final picked = recent.take(_maxRecentLogs).toList()
      ..sort((a, b) => effectiveTs(a).compareTo(effectiveTs(b)));

    int errorCount = 0;
    int warningCount = 0;
    final mapped = <Map<String, dynamic>>[];

    for (final entry in picked) {
      if (entry.isError) {
        errorCount++;
      } else if (entry.isWarning) {
        warningCount++;
      }
      final requestId = _extractRequestId(entry);
      // 非网络日志的 summary 可能是含深链等自由文本，只保留固定 eventCode（空时回退 category）。
      final safeSummary = entry.category == 'network'
          ? _truncateSummary(entry.summary)
          : (entry.eventCode.trim().isNotEmpty
              ? entry.eventCode.trim()
              : entry.category);
      final safeRoute = entry.route.split('?').first.trim();
      mapped.add(<String, dynamic>{
        'ts': effectiveTs(entry),
        'level': entry.level,
        'category': entry.category,
        if (entry.eventCode.isNotEmpty) 'event_code': entry.eventCode,
        'summary': safeSummary,
        if (safeRoute.isNotEmpty) 'route': safeRoute,
        if (entry.httpStatus != null) 'http_status': entry.httpStatus,
        if (entry.durationMs != null) 'duration_ms': entry.durationMs,
        if (entry.retryCount > 0) 'retry_count': entry.retryCount,
        if (requestId.isNotEmpty) 'request_id': requestId,
        if (entry.repeatCount > 1) 'repeat_count': entry.repeatCount,
      });
    }

    return _LogSelection(
      total: recent.length,
      errorCount: errorCount,
      warningCount: warningCount,
      entries: mapped,
    );
  }

  static String _extractRequestId(DiagnosticLogEntry entry) {
    final fromMeta = entry.metadata['requestId']?.toString().trim() ?? '';
    if (fromMeta.isNotEmpty) return fromMeta;
    return entry.traceId.trim();
  }

  static String _truncateSummary(String raw) {
    final text = raw.trim();
    if (text.length <= _maxSummaryLength) return text;
    return '${text.substring(0, _maxSummaryLength)}…';
  }

  static String _fallbackOsVersion() {
    if (kIsWeb) return 'Web';
    try {
      final os = Platform.operatingSystem;
      final ver = Platform.operatingSystemVersion.trim();
      return ver.isEmpty ? os : '$os $ver';
    } catch (_) {
      return 'unknown';
    }
  }

  static String _fallbackDeviceLabel() {
    if (kIsWeb) return 'Web Browser';
    try {
      if (Platform.isIOS) return 'iOS';
      if (Platform.isWindows) return 'Windows';
      if (Platform.isMacOS) return 'macOS';
      if (Platform.isLinux) return 'Linux';
      return Platform.operatingSystem;
    } catch (_) {
      return 'unknown';
    }
  }

  static String _safeLocaleName() {
    if (kIsWeb) return 'unknown';
    try {
      return Platform.localeName;
    } catch (_) {
      return 'unknown';
    }
  }
}

class _LogSelection {
  const _LogSelection({
    required this.total,
    required this.errorCount,
    required this.warningCount,
    required this.entries,
  });

  final int total;
  final int errorCount;
  final int warningCount;
  final List<Map<String, dynamic>> entries;
}
