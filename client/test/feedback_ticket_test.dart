import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/models/diagnostic_log_entry.dart';
import 'package:shenliyuan/models/feedback_ticket.dart';
import 'package:shenliyuan/services/device_diagnostics_service.dart';
import 'package:shenliyuan/services/diagnostic_log_service.dart';
import 'package:shenliyuan/widgets/feedback_diagnostics_card.dart';

void main() {
  group('FeedbackTicket Model Tests', () {
    test('正确解析工单状态与类型展示', () {
      final ticketJson = {
        'id': 1,
        'ticket_no': 'SY2609140018',
        'user_id': 10,
        'type': 'bug',
        'title': '课表时间不同步',
        'description': '重新同步后无变化',
        'status': 'testing',
        'status_note': '内测版 v2.8.3',
        'admin_viewed': true,
        'created_at': '2026-09-14T09:20:00Z',
        'updated_at': '2026-09-14T09:42:00Z',
      };

      final ticket = FeedbackTicket.fromJson(ticketJson);
      expect(ticket.id, 1);
      expect(ticket.ticketNo, 'SY2609140018');
      expect(ticket.typeLabel, '问题反馈');
      expect(ticket.statusDisplayName, '测试中');
    });

    test('未查看状态正确展示复合标签', () {
      final pendingUnviewed = FeedbackTicket.fromJson({
        'id': 2,
        'ticket_no': 'SY2609140019',
        'user_id': 10,
        'type': 'suggestion',
        'title': '希望增加空教室查询',
        'description': '自习找教室方便',
        'status': 'pending',
        'admin_viewed': false,
        'created_at': '2026-09-14T09:20:00Z',
        'updated_at': '2026-09-14T09:20:00Z',
      });

      expect(pendingUnviewed.typeLabel, '功能建议');
      expect(pendingUnviewed.statusDisplayName, '待受理');

      final pendingViewed = FeedbackTicket.fromJson({
        'id': 3,
        'ticket_no': 'SY2609140020',
        'user_id': 10,
        'type': 'other',
        'title': '咨询问题',
        'description': '咨询',
        'status': 'waiting_user',
        'admin_viewed': true,
        'created_at': '2026-09-14T09:20:00Z',
        'updated_at': '2026-09-14T09:20:00Z',
      });

      expect(pendingViewed.typeLabel, '其他');
      expect(pendingViewed.statusDisplayName, '待你补充');
    });

    test('消息类型及内部备注可见性判断', () {
      final internalNote = FeedbackMessage.fromJson({
        'id': 101,
        'ticket_id': 1,
        'sender_type': 'admin',
        'sender_id': 99,
        'message_type': 'internal_note',
        'content': '待复现 ScheduleOverrideRepository',
        'visible_to_user': false,
        'created_at': '2026-09-14T09:30:00Z',
      });

      expect(internalNote.isInternalNote, isTrue);
      expect(internalNote.visibleToUser, isFalse);
      expect(internalNote.isAdmin, isTrue);

      final reqInfo = FeedbackMessage.fromJson({
        'id': 102,
        'ticket_id': 1,
        'sender_type': 'admin',
        'sender_id': 99,
        'message_type': 'request_info',
        'content': '请提供具体上课时间与课程名',
        'metadata_json': '{"requested_items":["screenshot","steps"]}',
        'visible_to_user': true,
        'created_at': '2026-09-14T09:35:00Z',
      });

      expect(reqInfo.isRequestInfo, isTrue);
      expect(reqInfo.visibleToUser, isTrue);
    });
  });

  group('DeviceDiagnosticsService Tests', () {
    DiagnosticLogEntry makeEntry({
      required int idx,
      required String level,
      required int ts,
      String summary = '请求失败',
      String detail = 'sensitive detail should not be exported',
      Map<String, Object?> metadata = const {},
    }) {
      return DiagnosticLogEntry(
        id: 'id-$idx',
        timestamp: ts,
        elapsedRealtime: idx,
        level: level,
        source: '网络',
        type: '网络请求失败',
        summary: summary,
        detail: detail,
        sessionId: 'sess-1',
        pid: 1,
        appVersion: '1.8.0',
        manufacturer: 'Xiaomi',
        model: '24031PN0DC',
        sdkInt: 35,
        repeatCount: 1,
        firstSeenAt: ts,
        lastSeenAt: ts,
        eventCode: 'network_request_failed',
        category: 'network',
        route: '/api/schedule',
        httpStatus: 502,
        durationMs: 1200,
        metadata: metadata,
      );
    }

    test('Android 采集真实机型、运行状态并按 24 小时与 error 优先裁剪至 30 条', () async {
      final now = DateTime.utc(2026, 12, 3, 12, 0, 0);
      final oldTs = now.subtract(const Duration(hours: 25)).millisecondsSinceEpoch;
      final baseTs = now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch;

      final logs = <DiagnosticLogEntry>[
        // 超出 24 小时的 error 应被排除
        makeEntry(idx: 0, level: 'error', ts: oldTs, summary: 'expired-error'),
        // 20 条 error + 15 条 warning + 15 条 info = 50 条最近日志
        for (var i = 1; i <= 20; i++)
          makeEntry(
            idx: i,
            level: 'error',
            ts: baseTs + i * 1000,
            summary: i == 1 ? 'a' * 200 : 'err-$i',
            metadata: {'requestId': 'req-$i', 'secret': 'drop-me'},
          ),
        for (var i = 21; i <= 35; i++)
          makeEntry(idx: i, level: 'warning', ts: baseTs + i * 1000, summary: 'warn-$i'),
        for (var i = 36; i <= 50; i++)
          makeEntry(idx: i, level: 'info', ts: baseTs + i * 1000, summary: 'info-$i'),
      ];

      final info = await DeviceDiagnosticsService.collect(
        currentRoute: '课表模块',
        viewport: '390x844@3.0',
        appState: const DiagnosticAppState(
          accountLoggedIn: true,
          academicBound: true,
          themeMode: 'dark',
        ),
        isAndroidOverride: true,
        packageInfoLoader: () async => ('1.8.0', '1800'),
        deviceInfoLoader: () async => const DiagnosticDeviceInfo(
          manufacturer: 'Xiaomi',
          model: '24031PN0DC',
          sdkInt: 35,
          release: '15',
        ),
        runtimeStatusLoader: () async => const DiagnosticRuntimeStatus(
          keepAliveEnabled: true,
          keepAliveRunning: false,
          pushEnabled: true,
          pushConnected: false,
          notificationsEnabled: false,
          privateMessageChannelBlocked: true,
          aliasState: 'active',
        ),
        logsLoader: () async => logs,
        now: now,
      );

      expect(info.appVersion, '1.8.0');
      expect(info.buildNumber, '1800');
      expect(info.deviceModel, 'Xiaomi 24031PN0DC');
      expect(info.osVersion, 'Android 15 (SDK 35)');
      expect(info.logReadFailed, isFalse);
      expect(info.logTotal, 50);
      expect(info.logIncluded, 30);
      expect(info.errorCount, 20);
      expect(info.warningCount, 10);

      final decoded = jsonDecode(info.toJsonString()) as Map<String, dynamic>;
      expect(decoded['schema_version'], 2);
      expect(decoded['runtime_status']['private_channel_blocked'], isTrue);
      final recentLogs = decoded['recent_logs'] as List<dynamic>;
      expect(recentLogs.length, 30);
      // 白名单：不含 detail、不含原始 metadata.secret、包含 request_id
      final firstLog = recentLogs.first as Map<String, dynamic>;
      expect(firstLog.containsKey('detail'), isFalse);
      expect(firstLog.containsKey('metadata'), isFalse);
      expect(firstLog['request_id'], 'req-1');
      expect((firstLog['summary'] as String).length, 161); // 160 + '…'
      expect(info.toJsonString(), isNot(contains('expired-error')));
      expect(info.toJsonString(), isNot(contains('drop-me')));
      expect(info.toJsonString(), isNot(contains('sensitive detail')));
    });

    test('日志 summary 与 route 隐私收敛（表格驱动）', () async {
      final now = DateTime.utc(2026, 12, 3, 12, 0, 0);
      final ts = now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch;
      final cases = <({
        String name,
        String category,
        String eventCode,
        String summary,
        String route,
        String wantSummary,
        String wantRoute,
        List<String> wantAbsent,
      })>[
        (
          name: '网络日志保留 summary',
          category: 'network',
          eventCode: 'network_request_failed',
          summary: 'GET /api/schedule 请求失败',
          route: '/api/schedule',
          wantSummary: 'GET /api/schedule 请求失败',
          wantRoute: '/api/schedule',
          wantAbsent: const [],
        ),
        (
          name: '非网络日志自由文本 summary 回退 eventCode',
          category: 'navigation',
          eventCode: 'deep_link_fallback',
          summary: '课表小组件/深链触发回退到首页: https://x/y?token=abc',
          route: '/home',
          wantSummary: 'deep_link_fallback',
          wantRoute: '/home',
          wantAbsent: const ['token=abc'],
        ),
        (
          name: '非网络日志 route 剥离查询串',
          category: 'app',
          eventCode: '',
          summary: '自由文本',
          route: '/detail?a=b',
          wantSummary: 'app',
          wantRoute: '/detail',
          wantAbsent: const ['?a=b'],
        ),
      ];

      for (final tc in cases) {
        final info = await DeviceDiagnosticsService.collect(
          currentRoute: '课表模块',
          isAndroidOverride: true,
          packageInfoLoader: () async => ('1.8.0', '1800'),
          deviceInfoLoader: () async => null,
          runtimeStatusLoader: () async => const DiagnosticRuntimeStatus(),
          logsLoader: () async => [
            DiagnosticLogEntry(
              id: tc.name,
              timestamp: ts,
              elapsedRealtime: 1,
              level: 'error',
              source: '测试',
              type: '测试',
              summary: tc.summary,
              detail: '',
              sessionId: 's',
              pid: 1,
              appVersion: '1.8.0',
              manufacturer: '',
              model: '',
              sdkInt: 35,
              repeatCount: 1,
              firstSeenAt: ts,
              lastSeenAt: ts,
              eventCode: tc.eventCode,
              category: tc.category,
              route: tc.route,
            ),
          ],
          now: now,
        );

        final raw = info.toJsonString();
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final log = (decoded['recent_logs'] as List<dynamic>).single
            as Map<String, dynamic>;
        expect(log['summary'], tc.wantSummary, reason: tc.name);
        expect(log['route'], tc.wantRoute, reason: tc.name);
        for (final forbidden in tc.wantAbsent) {
          expect(raw, isNot(contains(forbidden)), reason: tc.name);
        }
      }
    });

    test('Android 原生日志读取失败时降级仅发基础环境并标记失败', () async {
      final info = await DeviceDiagnosticsService.collect(
        currentRoute: '课表模块',
        isAndroidOverride: true,
        packageInfoLoader: () async => ('1.8.0', '1800'),
        deviceInfoLoader: () async => throw Exception('channel error'),
        runtimeStatusLoader: () async => const DiagnosticRuntimeStatus(),
        logsLoader: () async => throw Exception('read error'),
      );

      expect(info.logReadFailed, isTrue);
      expect(info.logIncluded, 0);
      final decoded = jsonDecode(info.toJsonString()) as Map<String, dynamic>;
      expect(decoded['schema_version'], 2);
      expect(decoded.containsKey('recent_logs'), isFalse);
    });

    test('非 Android 平台只发 environment，不读日志与运行态', () async {
      var logsCalled = false;
      var statusCalled = false;
      final info = await DeviceDiagnosticsService.collect(
        currentRoute: '课表模块',
        isAndroidOverride: false,
        packageInfoLoader: () async => ('1.8.0', '1800'),
        runtimeStatusLoader: () async {
          statusCalled = true;
          return const DiagnosticRuntimeStatus();
        },
        logsLoader: () async {
          logsCalled = true;
          return const [];
        },
      );

      expect(logsCalled, isFalse);
      expect(statusCalled, isFalse);
      final decoded = jsonDecode(info.toJsonString()) as Map<String, dynamic>;
      expect(decoded['schema_version'], 2);
      expect(decoded.containsKey('environment'), isTrue);
      expect(decoded.containsKey('runtime_status'), isFalse);
      expect(decoded.containsKey('recent_logs'), isFalse);
    });

    test('追加消息指纹区分是否附带诊断快照且安全解析 metadata_json', () {
      final fpWithout = feedbackMessageFingerprint(
        content: '补充',
        imageIds: null,
        visibleToUser: true,
      );
      final fpWith = feedbackMessageFingerprint(
        content: '补充',
        imageIds: null,
        visibleToUser: true,
        diagnosticsJson: '{"schema_version":2}',
      );
      expect(fpWithout, isNot(fpWith));

      final msgWithDiag = FeedbackMessage.fromJson({
        'id': 1,
        'ticket_id': 1,
        'sender_type': 'user',
        'sender_id': 10,
        'message_type': 'text',
        'content': '补充',
        'metadata_json': '{"diagnostics":{"schema_version":2}}',
        'created_at': '2026-12-03T12:00:00Z',
      });
      expect(msgWithDiag.diagnosticsSnapshot?['schema_version'], 2);

      final msgCorrupted = FeedbackMessage.fromJson({
        'id': 2,
        'ticket_id': 1,
        'sender_type': 'user',
        'sender_id': 10,
        'message_type': 'text',
        'content': '补充',
        'metadata_json': '{not-json',
        'created_at': '2026-12-03T12:00:00Z',
      });
      expect(msgCorrupted.diagnosticsSnapshot, isNull);
    });
  });

  group('Feedback UI Components Tests', () {
    testWidgets('管理端诊断卡片兼容 v2、旧版平铺、空快照与损坏 JSON', (tester) async {
      final v2Json = jsonEncode({
        'schema_version': 2,
        'environment': {
          'app_version': '1.8.0',
          'build_number': '1800',
          'device': 'Xiaomi 24031PN0DC',
          'os': 'Android 15 (SDK 35)',
          'route': '/schedule',
        },
        'runtime_status': {
          'notifications_enabled': false,
          'push_connected': false,
          'keep_alive_enabled': true,
          'keep_alive_running': false,
          'private_channel_blocked': true,
        },
        'recent_logs': [
          {
            'ts': 1733224800000,
            'level': 'error',
            'category': 'network',
            'summary': 'GET /api/schedule 请求失败',
            'http_status': 502,
            'request_id': 'req_abc123',
          },
          {
            'ts': 1733224801000,
            'level': 'info',
            'category': 'app',
            'summary': '普通启动日志',
          },
        ],
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  FeedbackDiagnosticsCard(
                    rawJson: v2Json,
                    initiallyExpanded: true,
                  ),
                  const FeedbackDiagnosticsCard(
                    rawJson: '{"app_version":"1.7.5","current_module":"旧版"}',
                    initiallyExpanded: true,
                    title: '旧版诊断',
                  ),
                  const FeedbackDiagnosticsCard(
                    rawJson: '{}',
                    initiallyExpanded: true,
                    title: '空诊断',
                  ),
                  const FeedbackDiagnosticsCard(
                    rawJson: '{broken-json',
                    initiallyExpanded: true,
                    title: '损坏诊断',
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      // v2 异常状态提示与日志渲染
      expect(find.text('通知权限关闭'), findsOneWidget);
      expect(find.text('推送未连接'), findsOneWidget);
      expect(find.text('保活未运行'), findsOneWidget);
      expect(find.text('私信渠道被屏蔽'), findsOneWidget);
      expect(find.text('req_abc123'), findsOneWidget);
      expect(find.text('普通启动日志'), findsOneWidget);

      // 切换仅看错误后，info 日志隐藏
      await tester.tap(find.text('仅看错误'));
      await tester.pumpAndSettle();
      expect(find.text('普通启动日志'), findsNothing);
      expect(find.text('GET /api/schedule 请求失败'), findsOneWidget);

      // 旧版平铺 JSON、空快照（隐藏）、损坏 JSON 均正常处理不崩溃
      expect(find.text('旧版诊断'), findsOneWidget);
      expect(find.text('空诊断'), findsNothing);
      expect(find.text('诊断 JSON 格式损坏，无法解析为结构化视图。'), findsOneWidget);
    });
  });
}
