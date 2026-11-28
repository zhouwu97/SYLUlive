import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/campus_cats/campus_cats_client.dart';
import 'package:shenliyuan/screens/campus_screen.dart';

class _FixtureCatsAdapter implements HttpClientAdapter {
  final Map<String, Object> routes;

  _FixtureCatsAdapter(this.routes);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final payload = routes[options.uri.path];
    if (payload == null) {
      return ResponseBody.fromString(
        jsonEncode({'error': '档案不存在或已撤回。'}),
        404,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }
}

void main() {
  group('CampusScreen 占位文案清除', () {
    testWidgets('不再出现"内容接入中"或"待接入"', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: CampusScreen()),
      );

      // 等待初始帧和加载状态
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 搜索整个 widget 树中的文本
      final placeholderTexts = ['内容接入中', '待接入', '学校官方公告内容接入中', '校园资讯内容接入中'];

      for (final text in placeholderTexts) {
        expect(
          find.text(text),
          findsNothing,
          reason: '页面上不应再出现占位文案: "$text"',
        );
      }
    });

    testWidgets('保留"校园"标题和"校园服务"区域', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: CampusScreen()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('校园'), findsOneWidget);
      expect(find.text('校园服务'), findsOneWidget);
    });

    testWidgets('保留"校园资讯"区域标题', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: CampusScreen()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('校园资讯'), findsOneWidget);
    });

    testWidgets('公益 AI 能力不可用时不显示 AI 入口', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: CampusScreen()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('个人 AI 助手'), findsNothing);
      expect(find.text('本机个人数据与已配置的兼容模型'), findsNothing);
      expect(find.text('沈理 AI'), findsNothing);
    });

    testWidgets('加载状态下显示骨架屏而非占位文案', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: CampusScreen()),
      );
      // pump 多帧让 Dio 异步请求的 error 回调执行完毕
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      // 不应出现"内容接入中"
      expect(find.text('内容接入中'), findsNothing);
      // 不应出现"待接入"
      expect(find.text('待接入'), findsNothing);
    });

    testWidgets('1.3 倍字号下校园页不产生布局异常', (tester) async {
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: MaterialApp(home: CampusScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('校园服务'), findsOneWidget);
    });

    testWidgets('暗色主题保留校园页结构与入口', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: const CampusScreen(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('校园'), findsOneWidget);
      expect(find.text('校园资讯'), findsOneWidget);
      expect(find.text('校园猫档案'), findsOneWidget);
    });

    testWidgets('走通 校园 → 校园服务 → 校园猫档案 → 档案详情 → 返回原列表', (tester) async {
      final catsClient = CampusCatsClient(
        baseUrl: 'https://cats.fixture.test',
        httpClientAdapter: _FixtureCatsAdapter({
          '/api/home': {
            'stats': {'cats': 1, 'active': 1, 'pending': 0},
            'cats': [
              {
                'id': 1,
                'name': '墨团',
                'coat': '纯黑短毛',
                'breed': '',
                'breed_status': 'unknown',
                'sex': 'male',
                'neutered': 'neutered',
                'care_status': 'school',
                'temperament': '安静慢热',
                'cover_sighting_id': null,
                'area': '文体馆到寝室的路上',
                'last_seen': '2026-11-23T12:43:00+00:00',
                'sightings': 1,
                'aliases': ['小煤球'],
                'photo_url': '',
                'thumbnail_url': '',
              },
            ],
          },
          '/api/cats/1': {
            'cat': {
              'id': 1,
              'name': '墨团',
              'coat': '纯黑短毛',
              'breed': '',
              'breed_status': 'unknown',
              'sex': 'male',
              'neutered': 'neutered',
              'care_status': 'school',
              'temperament': '安静慢热',
              'cover_sighting_id': null,
              'area': '文体馆到寝室的路上',
              'last_seen': '2026-11-23T12:43:00+00:00',
              'sightings': 1,
              'aliases': ['小煤球'],
              'photo_url': '',
              'thumbnail_url': '',
            },
            'sightings': [
              {
                'id': 2,
                'status': 'confirmed',
                'cat_id': 1,
                'cat_name': '墨团',
                'identity_source': 'reviewed',
                'observed_at': '2026-11-23T12:43:00+00:00',
                'area': '文体馆到寝室的路上',
                'note': '路灯下散步',
                'photo_url': '',
              },
            ],
          },
        }),
      );

      await tester.pumpWidget(
        MaterialApp(home: CampusScreen(catsClient: catsClient)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.ensureVisible(find.text('校园猫档案'));
      await tester.pump();
      await tester.tap(find.text('校园猫档案'));
      await tester.pumpAndSettle();

      expect(find.text('校园猫档案'), findsOneWidget);
      expect(find.text('墨团'), findsOneWidget);

      await tester.tap(find.text('墨团'));
      await tester.pumpAndSettle();

      expect(find.text('档案 #1 · 1 次目击'), findsOneWidget);
      expect(find.text('小煤球'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('路灯下散步'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('路灯下散步'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(find.text('校园猫档案'), findsOneWidget);
      expect(find.text('墨团'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(find.text('校园服务'), findsOneWidget);
    });
  });
}
