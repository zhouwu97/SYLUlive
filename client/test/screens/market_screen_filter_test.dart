import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/post.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/post_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/screens/market_screen.dart';
import 'package:shenliyuan/theme/app_icons.dart';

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

Widget _buildMarket(Dio dio) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>(
        create: (_) => AuthProvider(dio, loadStoredAuth: false),
      ),
      ChangeNotifierProvider(
          create: (_) => PostProvider(dio, enableCache: false)),
      ChangeNotifierProvider(create: (_) => ThemeProvider(loadOnStart: false)),
    ],
    child: const MaterialApp(home: MarketScreen()),
  );
}

void main() {
  testWidgets('按交易方式筛选会取完后续分页再过滤', (tester) async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final page = int.tryParse('${options.queryParameters['page']}') ?? 1;
      handler.resolve(Response(
        requestOptions: options,
        statusCode: 200,
        data: {
          'posts': [
            for (var i = 0; i < (page == 1 ? 20 : 1); i++)
              {
                ..._marketPost(
                    id: page * 100 + i, type: 'sell', title: '第$page页商品$i'),
                'market_tags': page == 1 ? '急出' : '自提',
              },
          ],
          'total': 21,
          'session_id': null,
        },
      ));
    }));

    await tester.pumpWidget(_buildMarket(dio));
    await tester.pumpAndSettle();
    expect(find.text('第1页商品0'), findsOneWidget);

    await tester.tap(find.byTooltip('筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自提'));
    await tester.pump();
    await tester.tap(find.text('查看结果'));
    await tester.pumpAndSettle();

    expect(find.text('第2页商品0'), findsOneWidget);
    expect(find.text('第1页商品0'), findsNothing);
  });

  testWidgets('集市列表不展示已完成或过期的发布', (tester) async {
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
                  {
                    ..._marketPost(id: 4, type: 'sell', title: '已过期商品'),
                    'market_expires_at': '2020-01-01T00:00:00Z',
                  },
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
    expect(find.text('已售自行车'), findsNothing);
    expect(find.text('已解决求购'), findsNothing);
    expect(find.text('已过期商品'), findsNothing);

    final expired = Post.fromJson({
      ..._marketPost(id: 4, type: 'sell', title: '已过期商品'),
      'market_expires_at': '2020-01-01T00:00:00Z',
    });
    final expiring = Post.fromJson({
      ..._marketPost(id: 5, type: 'sell', title: '即将到期商品'),
      'market_expires_at':
          DateTime.now().toUtc().add(const Duration(hours: 12)).toIso8601String(),
    });
    expect(expired.isMarketExpired, isTrue);
    expect(expired.isMarketExpiring, isFalse);
    expect(expiring.isMarketExpired, isFalse);
    expect(expiring.isMarketExpiring, isTrue);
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

    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    final search = find.byType(TextField);
    await tester.enterText(search, '自行车');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();

    await tester.tap(find.text('求购').first);
    await tester.pumpAndSettle();
    expect(find.text('求购自行车'), findsOneWidget);

    await tester.tap(find.byIcon(AppIcons.close));
    await tester.pumpAndSettle();

    expect(find.text('求购自行车'), findsOneWidget);
    expect(find.text('还没有求购'), findsNothing);
  });
}
