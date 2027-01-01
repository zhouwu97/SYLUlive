import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/feedback_ticket.dart';
import '../theme/app_radius.dart';
import '../utils/app_feedback.dart';
import '../utils/app_time.dart';
import 'app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 管理端与预览弹窗共用的工单诊断快照展示组件。
///
/// 兼容四类输入：v2 结构化快照、旧版平铺 JSON、空快照、损坏 JSON。
class FeedbackDiagnosticsCard extends StatefulWidget {
  const FeedbackDiagnosticsCard({
    super.key,
    required this.rawJson,
    this.fallbackAppVersion,
    this.fallbackBuildNumber,
    this.fallbackDeviceModel,
    this.fallbackOsVersion,
    this.fallbackCurrentRoute,
    this.initiallyExpanded = false,
    this.title = '诊断状态与日志',
  });

  factory FeedbackDiagnosticsCard.fromTicket(
    FeedbackTicket ticket, {
    Key? key,
    bool initiallyExpanded = false,
  }) {
    return FeedbackDiagnosticsCard(
      key: key,
      rawJson: ticket.diagnosticsJson,
      fallbackAppVersion: ticket.appVersion,
      fallbackBuildNumber: ticket.buildNumber,
      fallbackDeviceModel: ticket.deviceModel,
      fallbackOsVersion: ticket.osVersion,
      fallbackCurrentRoute: ticket.currentRoute,
      initiallyExpanded: initiallyExpanded,
    );
  }

  final String? rawJson;
  final String? fallbackAppVersion;
  final String? fallbackBuildNumber;
  final String? fallbackDeviceModel;
  final String? fallbackOsVersion;
  final String? fallbackCurrentRoute;
  final bool initiallyExpanded;
  final String title;

  @override
  State<FeedbackDiagnosticsCard> createState() =>
      _FeedbackDiagnosticsCardState();
}

class _FeedbackDiagnosticsCardState extends State<FeedbackDiagnosticsCard> {
  bool _onlyErrors = false;
  bool _showAllLogs = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final parsed = _ParsedDiagnostics.parse(
      rawJson: widget.rawJson,
      fallbackAppVersion: widget.fallbackAppVersion,
      fallbackBuildNumber: widget.fallbackBuildNumber,
      fallbackDeviceModel: widget.fallbackDeviceModel,
      fallbackOsVersion: widget.fallbackOsVersion,
      fallbackCurrentRoute: widget.fallbackCurrentRoute,
    );

    if (parsed.isEmpty) {
      return const SizedBox.shrink();
    }

    return AppCardSurface(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E2126) : Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE4E4EA),
          width: 0.8,
        ),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: widget.initiallyExpanded,
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 10),
          leading: Icon(
            AppIcons.pulse,
            size: 18,
            color: Theme.of(context).colorScheme.primary,
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (parsed.anomalies.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Text(
                    '${parsed.anomalies.length} 项异常',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFDC2626),
                    ),
                  ),
                ),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (parsed.prettyJson != null)
                IconButton(
                  tooltip: '复制完整诊断 JSON',
                  icon: const Icon(AppIcons.copy, size: 18),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: parsed.prettyJson!));
                    AppFeedback.showSnackBar(context, '已复制完整诊断 JSON');
                  },
                ),
              const Icon(AppIcons.down),
            ],
          ),
          children: [
            if (parsed.parseError)
              _buildCorruptedBanner(isDark)
            else ...[
              _buildOverviewSection(parsed, isDark),
              if (parsed.anomalies.isNotEmpty) ...[
                const SizedBox(height: 10),
                _buildAnomalyChips(parsed.anomalies),
              ],
              if (parsed.isV2) ...[
                if (parsed.logs.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _buildLogsSection(parsed, isDark),
                ],
              ] else if (parsed.legacyPairs.isNotEmpty) ...[
                const SizedBox(height: 10),
                _buildLegacyPairs(parsed.legacyPairs, isDark),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCorruptedBanner(bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.amber.shade900.withValues(alpha: 0.25)
            : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: const Row(
        children: [
          Icon(AppIcons.warn, size: 16, color: Color(0xFFD97706)),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              '诊断 JSON 格式损坏，无法解析为结构化视图。',
              style: TextStyle(fontSize: 12, color: Color(0xFFB45309)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewSection(_ParsedDiagnostics parsed, bool isDark) {
    final rows = <(String, String)>[
      if (parsed.appVersion.isNotEmpty)
        (
          '版本',
          parsed.buildNumber.isNotEmpty
              ? '${parsed.appVersion} (${parsed.buildNumber})'
              : parsed.appVersion,
        ),
      if (parsed.deviceModel.isNotEmpty) ('机型', parsed.deviceModel),
      if (parsed.osVersion.isNotEmpty) ('系统', parsed.osVersion),
      if (parsed.currentRoute.isNotEmpty) ('页面', parsed.currentRoute),
    ];

    if (rows.isEmpty) return const SizedBox.shrink();

    return Column(
      children: rows
          .map(
            (r) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 44,
                    child: Text(
                      r.$1,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white54 : Colors.grey[600],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      r.$2,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white : const Color(0xFF16181D),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildAnomalyChips(List<String> anomalies) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: anomalies
          .map(
            (label) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    AppIcons.warn,
                    size: 13,
                    color: Color(0xFFDC2626),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildLogsSection(_ParsedDiagnostics parsed, bool isDark) {
    final filtered = _onlyErrors
        ? parsed.logs.where((e) => e.level == 'error').toList()
        : parsed.logs;
    // 默认展示前 5 条，错误优先。
    final ordered = [...filtered]..sort((a, b) {
        final rankA = a.level == 'error' ? 0 : (a.level == 'warning' ? 1 : 2);
        final rankB = b.level == 'error' ? 0 : (b.level == 'warning' ? 1 : 2);
        if (rankA != rankB) return rankA.compareTo(rankB);
        return b.ts.compareTo(a.ts);
      });
    final visible = _showAllLogs ? ordered : ordered.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '诊断日志 (${parsed.logs.length})',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white70 : Colors.grey[700],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilterChip(
                  label: const Text('仅看错误', style: TextStyle(fontSize: 11)),
                  selected: _onlyErrors,
                  visualDensity: VisualDensity.compact,
                  onSelected: (val) => setState(() => _onlyErrors = val),
                ),
                if (ordered.length > 5) ...[
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: () =>
                        setState(() => _showAllLogs = !_showAllLogs),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      _showAllLogs ? '收起' : '展开全部 (${ordered.length})',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (visible.isEmpty)
          Text(
            '当前筛选下无日志记录',
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white38 : Colors.grey[500],
            ),
          )
        else
          ...visible.map((entry) => _buildLogRow(entry, isDark)),
      ],
    );
  }

  Widget _buildLogRow(_ParsedLogEntry entry, bool isDark) {
    final isErr = entry.level == 'error';
    final isWarn = entry.level == 'warning';
    final badgeColor = isErr
        ? const Color(0xFFDC2626)
        : (isWarn
            ? const Color(0xFFD97706)
            : Theme.of(context).colorScheme.primary);
    final timeStr = entry.ts > 0 ? _formatTimestamp(entry.ts) : '';

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.black.withValues(alpha: 0.25)
            : const Color(0xFFF2F2F7),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(
          color: isDark ? Colors.white10 : const Color(0xFFE4E4EA),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  entry.level.toUpperCase(),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: badgeColor,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (entry.category.isNotEmpty)
                Text(
                  entry.category,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? Colors.white54 : Colors.grey[600],
                  ),
                ),
              const Spacer(),
              if (timeStr.isNotEmpty)
                Text(
                  timeStr,
                  style: TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    color: isDark ? Colors.white38 : Colors.grey[500],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            entry.summary,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white : const Color(0xFF16181D),
            ),
          ),
          if (entry.metaLine.isNotEmpty || entry.requestId.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                if (entry.metaLine.isNotEmpty)
                  Expanded(
                    child: Text(
                      entry.metaLine,
                      style: TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: isDark ? Colors.white54 : Colors.grey[600],
                      ),
                    ),
                  ),
                if (entry.requestId.isNotEmpty)
                  InkWell(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: entry.requestId));
                      AppFeedback.showSnackBar(
                        context,
                        '已复制 request_id: ${entry.requestId}',
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.copy,
                              size: 12,
                              color: Theme.of(context).colorScheme.primary),
                          const SizedBox(width: 3),
                          Text(
                            entry.requestId,
                            style: TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLegacyPairs(List<(String, String)> pairs, bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.black.withValues(alpha: 0.25)
            : const Color(0xFFF2F2F7),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: pairs
            .map(
              (p) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  '${p.$1}: ${p.$2}',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  String _formatTimestamp(int tsMs) {
    final dt = AppTime.toShanghai(DateTime.fromMillisecondsSinceEpoch(tsMs));
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }
}

class _ParsedDiagnostics {
  const _ParsedDiagnostics({
    required this.isEmpty,
    required this.parseError,
    required this.isV2,
    required this.appVersion,
    required this.buildNumber,
    required this.deviceModel,
    required this.osVersion,
    required this.currentRoute,
    required this.anomalies,
    required this.logs,
    required this.legacyPairs,
    this.prettyJson,
  });

  final bool isEmpty;
  final bool parseError;
  final bool isV2;
  final String appVersion;
  final String buildNumber;
  final String deviceModel;
  final String osVersion;
  final String currentRoute;
  final List<String> anomalies;
  final List<_ParsedLogEntry> logs;
  final List<(String, String)> legacyPairs;
  final String? prettyJson;

  static _ParsedDiagnostics parse({
    required String? rawJson,
    String? fallbackAppVersion,
    String? fallbackBuildNumber,
    String? fallbackDeviceModel,
    String? fallbackOsVersion,
    String? fallbackCurrentRoute,
  }) {
    final trimmed = rawJson?.trim() ?? '';
    final hasFallback = (fallbackAppVersion?.trim().isNotEmpty ?? false) ||
        (fallbackDeviceModel?.trim().isNotEmpty ?? false) ||
        (fallbackOsVersion?.trim().isNotEmpty ?? false) ||
        (fallbackCurrentRoute?.trim().isNotEmpty ?? false);

    if (trimmed.isEmpty || trimmed == '{}') {
      return _ParsedDiagnostics(
        isEmpty: !hasFallback,
        parseError: false,
        isV2: false,
        appVersion: fallbackAppVersion?.trim() ?? '',
        buildNumber: fallbackBuildNumber?.trim() ?? '',
        deviceModel: fallbackDeviceModel?.trim() ?? '',
        osVersion: fallbackOsVersion?.trim() ?? '',
        currentRoute: fallbackCurrentRoute?.trim() ?? '',
        anomalies: const [],
        logs: const [],
        legacyPairs: const [],
      );
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return _ParsedDiagnostics(
        isEmpty: false,
        parseError: true,
        isV2: false,
        appVersion: fallbackAppVersion?.trim() ?? '',
        buildNumber: fallbackBuildNumber?.trim() ?? '',
        deviceModel: fallbackDeviceModel?.trim() ?? '',
        osVersion: fallbackOsVersion?.trim() ?? '',
        currentRoute: fallbackCurrentRoute?.trim() ?? '',
        anomalies: const [],
        logs: const [],
        legacyPairs: const [],
      );
    }

    if (decoded is! Map<String, dynamic>) {
      return _ParsedDiagnostics(
        isEmpty: false,
        parseError: true,
        isV2: false,
        appVersion: fallbackAppVersion?.trim() ?? '',
        buildNumber: fallbackBuildNumber?.trim() ?? '',
        deviceModel: fallbackDeviceModel?.trim() ?? '',
        osVersion: fallbackOsVersion?.trim() ?? '',
        currentRoute: fallbackCurrentRoute?.trim() ?? '',
        anomalies: const [],
        logs: const [],
        legacyPairs: const [],
      );
    }

    final pretty = const JsonEncoder.withIndent('  ').convert(decoded);
    final isV2 = decoded['schema_version'] == 2;

    if (!isV2) {
      final pairs = decoded.entries
          .map((e) => (e.key, e.value?.toString() ?? ''))
          .toList();
      return _ParsedDiagnostics(
        isEmpty: false,
        parseError: false,
        isV2: false,
        appVersion: fallbackAppVersion?.trim() ??
            decoded['app_version']?.toString() ??
            '',
        buildNumber: fallbackBuildNumber?.trim() ??
            decoded['build_number']?.toString() ??
            '',
        deviceModel: fallbackDeviceModel?.trim() ??
            decoded['device_model']?.toString() ??
            '',
        osVersion: fallbackOsVersion?.trim() ??
            decoded['os_version']?.toString() ??
            '',
        currentRoute: fallbackCurrentRoute?.trim() ??
            decoded['current_module']?.toString() ??
            '',
        anomalies: const [],
        logs: const [],
        legacyPairs: pairs,
        prettyJson: pretty,
      );
    }

    final env = decoded['environment'] is Map<String, dynamic>
        ? decoded['environment'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final status = decoded['runtime_status'] is Map<String, dynamic>
        ? decoded['runtime_status'] as Map<String, dynamic>
        : const <String, dynamic>{};

    final anomalies = <String>[
      if (status['notifications_enabled'] == false) '通知权限关闭',
      if (status['push_connected'] == false) '推送未连接',
      if (status['keep_alive_enabled'] == true &&
          status['keep_alive_running'] == false)
        '保活未运行',
      if (status['private_channel_blocked'] == true) '私信渠道被屏蔽',
    ];

    final rawLogs = decoded['recent_logs'] is List
        ? decoded['recent_logs'] as List<dynamic>
        : const <dynamic>[];
    final logs = rawLogs
        .whereType<Map<String, dynamic>>()
        .map(_ParsedLogEntry.fromMap)
        .toList();

    return _ParsedDiagnostics(
      isEmpty: false,
      parseError: false,
      isV2: true,
      appVersion:
          env['app_version']?.toString() ?? fallbackAppVersion?.trim() ?? '',
      buildNumber:
          env['build_number']?.toString() ?? fallbackBuildNumber?.trim() ?? '',
      deviceModel:
          env['device']?.toString() ?? fallbackDeviceModel?.trim() ?? '',
      osVersion: env['os']?.toString() ?? fallbackOsVersion?.trim() ?? '',
      currentRoute:
          env['route']?.toString() ?? fallbackCurrentRoute?.trim() ?? '',
      anomalies: anomalies,
      logs: logs,
      legacyPairs: const [],
      prettyJson: pretty,
    );
  }
}

class _ParsedLogEntry {
  const _ParsedLogEntry({
    required this.ts,
    required this.level,
    required this.category,
    required this.summary,
    required this.route,
    required this.httpStatus,
    required this.durationMs,
    required this.requestId,
  });

  final int ts;
  final String level;
  final String category;
  final String summary;
  final String route;
  final int? httpStatus;
  final int? durationMs;
  final String requestId;

  String get metaLine {
    final parts = <String>[
      if (route.isNotEmpty) route,
      if (httpStatus != null) 'HTTP $httpStatus',
      if (durationMs != null) '${durationMs}ms',
    ];
    return parts.join(' · ');
  }

  factory _ParsedLogEntry.fromMap(Map<String, dynamic> map) {
    return _ParsedLogEntry(
      ts: (map['ts'] as num?)?.toInt() ?? 0,
      level: map['level']?.toString() ?? 'info',
      category: map['category']?.toString() ?? '',
      summary: map['summary']?.toString() ?? '',
      route: map['route']?.toString() ?? '',
      httpStatus: (map['http_status'] as num?)?.toInt(),
      durationMs: (map['duration_ms'] as num?)?.toInt(),
      requestId: map['request_id']?.toString() ?? '',
    );
  }
}
