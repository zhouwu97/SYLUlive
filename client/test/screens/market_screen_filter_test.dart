import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/screens/market_screen.dart';
import 'package:shenliyuan/widgets/market_post_card.dart';

import '../helpers/golden_test_app.dart';
import '../helpers/golden_viewport.dart';

Map<String, dynamic> _marketPost({
  required int id,
  required String type,
  String status = 'normal',
  String? title,
}) {
  return {
    'id': id,
    'title': title ?? (type == 'buy' ? '求购自行车' : '出售自行车'),
    'content': '成色很好',
    'board_id': 2,
    'author_id': 1,
    'post_type': type,
    'status': status,
    'price': 99,
    'created_at': '2026-08-20T08:00:00Z',
  };
}

Widget _buildMarket(Dio dio, {TextScaler textScaler = TextScaler.noScaling}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>(
        create: (_) => AuthProvider(dio, loadStoredAuth: false),
      ),
      ChangeNotifierProvider(
          create: (_) => PostProvider(dio, enableCache: false)),
      ChangeNotifierProvider(create: (_) => ThemeProvider(loadOnStart: false)),
    ],
    child: GoldenTestApp(home: const MarketScreen(), textScaler: textScaler),
  );
}

void main() {
  testWidgets('集市列表不展示已完成商品和求助', (tester) async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'posts': [
                  _marketPost(id: 1, type: 'sell', title: '在售自行车'),
                  _marketPost(
                    id: 4,
                    type: 'marketplace_sell',
                    title: '网页发布的自行车',
                  ),
                  _marketPost(
                    id: 2,
                    type: 'sell',
                    status: 'sold',
                    title: '已售自行车',
                  ),
                  _marketPost(
                    id: 3,
                    type: 'buy',
                    status: 'closed',
                    title: '已解决求购',
                  ),
                ],
                'total': 4,
                'session_id': null,
              },
            ),
          );
        },
      ),
    );

    await tester.pumpWidget(_buildMarket(dio));
    await tester.pumpAndSettle();

    expect(find.text('在售自行车'), findsOneWidget);
    expect(find.text('网页发布的自行车'), findsOneWidget);
    expect(find.text('已售自行车'), findsNothing);
    expect(find.text('已解决求购'), findsNothing);
    expect(find.text('筛选'), findsNothing);
    expect(tester.getCenter(find.text('全部')).dy,
        closeTo(tester.getCenter(find.text('最新发布')).dy, 1));
  });

  testWidgets('窄屏大字下失物招领使用单列文字卡，保留分类', (tester) async {
    await setGoldenViewport(tester, const Size(320, 800));
    final dio = Dio()..interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) => handler.resolve(Response(
        requestOptions: options,
        statusCode: 200,
        data: {
          'posts': [
            {
              ..._marketPost(id: 2, type: 'found', title: '黑色雨伞'),
              'lost_found_at': '2026-08-20T18:30:00',
              'lost_found_place': '图书馆二楼',
            },
            _marketPost(id: 3, type: 'lost', title: '蓝色水杯'),
          ],
          'has_more': false,
        },
      )),
    ));

    await tester.pumpWidget(_buildMarket(dio, textScaler: const TextScaler.linear(1.3)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('失物招领'));
    await tester.pumpAndSettle();

    final cards = find.byType(MarketPostCard);
    expect(cards, findsNWidgets(2));
    expect(tester.getTopLeft(cards.first).dx, tester.getTopLeft(cards.last).dx);
    expect(tester.getSize(cards.first).height, lessThan(120));
    expect(find.text('招领 · 黑色雨伞', findRichText: true), findsOneWidget);
    expect(find.textContaining('图书馆二楼 · '), findsOneWidget);
    expect(find.text('最近事发'), findsOneWidget);
    expect(find.byType(AspectRatio), findsNothing);

    await tester.tap(find.text('寻物', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('招领 · 黑色雨伞', findRichText: true), findsNothing);
    expect(find.text('寻物 · 蓝色水杯', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索中切换类型后清除搜索会显示对应普通 feed', (tester) async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final query = options.queryParameters['q']?.toString();
          final type = options.queryParameters['type']?.toString();
          final postType = type == 'buy' || query != null ? 'buy' : 'sell';
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'posts': [
                  _marketPost(id: postType == 'buy' ? 2 : 1, type: postType)
                ],
                'total': 1,
                'session_id': null,
              },
            ),
          );
        },
      ),
    );

    await tester.pumpWidget(_buildMarket(dio));
    await tester.pumpAndSettle();

    final search = find.byType(TextField);
    await tester.enterText(search, '自行车');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();

    await tester.tap(find.text('求购').first);
    await tester.pumpAndSettle();
    expect(find.text('求购自行车'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    expect(find.text('求购自行车'), findsOneWidget);
    expect(find.text('还没有求购'), findsNothing);
  });

  testWidgets('搜索失败保留条件，重试与翻页使用原关键词和分类', (tester) async {
    final dio = Dio();
    final searches = <Map<String, dynamic>>[];
    var failNext = false;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      final parameters = request.queryParameters;
      final isSearch = parameters['q'] != null;
      final secondPage = parameters['page'] == 2;
      if (isSearch) {
        searches.add(Map.of(parameters));
        if (failNext) {
          failNext = false;
          handler.reject(DioException(
            requestOptions: request,
            type: DioExceptionType.connectionError,
          ));
          return;
        }
      }
      handler.resolve(Response(
        requestOptions: request,
        statusCode: 200,
        data: {
          'posts': [
            _marketPost(
              id: secondPage ? 2 : 1,
              type: 'marketplace_buy',
              title: secondPage ? '第二页求购' : '第一页求购',
            ),
          ],
          'has_more': isSearch && !secondPage,
        },
      ));
    }));

    await tester.pumpWidget(_buildMarket(dio));
    await tester.pumpAndSettle();
    await tester.tap(find.text('求购').first);
    await tester.pumpAndSettle();

    failNext = true;
    final input = find.byType(TextField);
    await tester.enterText(input, '教材');
    await tester.pump(const Duration(milliseconds: 280));
    await tester.pumpAndSettle();
    expect(find.text('集市搜索失败'), findsOneWidget);
    expect(find.text('没有找到匹配内容'), findsNothing);
    expect(tester.widget<TextField>(input).controller?.text, '教材');

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('第一页求购'), findsOneWidget);
    expect(find.text('集市搜索失败'), findsNothing);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    failNext = true;
    final more = find.text('加载更多');
    final scrollable = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(more, 150, scrollable: scrollable);
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('第一页求购'), findsOneWidget);

    final retryPage = find.text('加载更多失败，点击重试');
    await tester.ensureVisible(retryPage);
    await tester.tap(retryPage);
    await tester.pumpAndSettle();
    expect(find.text('第二页求购'), findsOneWidget);
    expect(searches.map((request) => request['q']), everyElement('教材'));
    expect(searches.map((request) => request['type']), everyElement('buy'));
    expect(searches.map((request) => request['page']), [1, 1, 2, 2]);
  });
}
