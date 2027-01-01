import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/canteen_dish.dart';
import 'package:shenliyuan/providers/canteen_provider.dart';
import 'package:shenliyuan/widgets/canteen/dish_gallery_section.dart';

import '../../helpers/mock_public_image_http.dart';
import '../../helpers/golden_test_app.dart';
import '../../helpers/golden_viewport.dart';
import '../../helpers/load_test_fonts.dart';
import 'package:shenliyuan/theme/app_icons.dart';

CanteenDish _dish(
  int id,
  String name, {
  String coverImage = '',
  int photoCount = 1,
}) {
  return CanteenDish(
    id: id,
    name: name,
    coverImage: coverImage,
    photoCount: photoCount,
    lastPhotoAt: '2026-08-13',
  );
}

Widget _wrap(
  List<CanteenDish> dishes, {
  void Function(int, int, int)? onStatsDetailedChanged,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => CanteenProvider(Dio())),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DishGallerySection(
            canteenId: 1,
            canteenName: '我家有面',
            initialDishes: dishes,
            onStatsDetailedChanged: onStatsDetailedChanged,
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(loadTestFonts);
  testWidgets('菜品卡内容随真实字体缩放增高，保留实拍和统计', (tester) async {
    await setGoldenViewport(tester, GoldenViewports.phone360x800);
    await tester.runAsync(() => installMockPublicImageHttp());
    addTearDown(uninstallMockPublicImageHttp);
    for (final scale in [1.0, 1.3, 1.5]) {
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => CanteenProvider(Dio()),
        child: GoldenTestApp(
          textScaler: TextScaler.linear(scale),
          home: Scaffold(
              body: SingleChildScrollView(
                  child: DishGallerySection(
            canteenId: 1,
            canteenName: '本地验收',
            initialDishes: [
              _dish(1, '校园招牌盖饭', coverImage: '/uploads/ok.jpg', photoCount: 123)
            ],
          ))),
        ),
      ));
      await tester.pump();
      expect(find.text('校园招牌盖饭'), findsOneWidget);
      expect(find.text('123 张实拍'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await flushMockPublicImageTimers(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('无实拍地址的菜品不渲染卡片，有图菜品保留', (tester) async {
    await tester.pumpWidget(_wrap([
      _dish(1, '麻辣拌', coverImage: '/uploads/a.jpg'),
      _dish(2, '无图凉菜'),
      _dish(3, '空白地址菜', coverImage: '   '),
    ]));
    await tester.pump();

    expect(find.text('全部'), findsOneWidget);
    expect(find.text('麻辣拌'), findsOneWidget);
    expect(find.text('无图凉菜'), findsNothing);
    expect(find.text('空白地址菜'), findsNothing);
  });

  testWidgets('全部菜品无图时整个模块收起', (tester) async {
    await tester.pumpWidget(_wrap([
      _dish(1, '无图凉菜'),
      _dish(2, '空白地址菜', coverImage: ' '),
    ]));
    await tester.pump();

    expect(find.text('全部'), findsNothing);
    expect(find.text('无图凉菜'), findsNothing);
  });

  testWidgets('图片加载确认 404 后菜品卡移除，有图菜品保留', (tester) async {
    await tester.runAsync(() => installMockPublicImageHttp());
    addTearDown(uninstallMockPublicImageHttp);

    await tester.pumpWidget(_wrap([
      _dish(1, '失效图菜', coverImage: '/uploads/missing.jpg'),
      _dish(2, '正常菜', coverImage: '/uploads/ok.jpg'),
    ]));
    await driveMockPublicImageLoads(tester);
    await flushMockPublicImageTimers(tester);

    expect(find.text('失效图菜'), findsNothing);
    expect(find.text('正常菜'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
  });

  testWidgets('瞬时故障（500）菜品卡保留并展示重试占位', (tester) async {
    await tester.runAsync(() => installMockPublicImageHttp());
    addTearDown(uninstallMockPublicImageHttp);

    await tester.pumpWidget(_wrap([
      _dish(1, '抖动图菜', coverImage: '/uploads/flaky.jpg'),
      _dish(2, '正常菜', coverImage: '/uploads/ok.jpg'),
    ]));
    await driveMockPublicImageLoads(tester);
    await flushMockPublicImageTimers(tester);

    expect(find.text('抖动图菜'), findsOneWidget);
    expect(find.text('正常菜'), findsOneWidget);
    expect(find.byIcon(AppIcons.offline), findsOneWidget);
  });

  testWidgets('统计回传菜品数并区分有实拍菜品数', (tester) async {
    int? realDishCount;
    int? withPhotoCount;
    int? photoCount;
    await tester.pumpWidget(_wrap(
      [
        _dish(1, '麻辣拌', coverImage: '/uploads/a.jpg', photoCount: 2),
        _dish(2, '无图凉菜', photoCount: 0),
      ],
      onStatsDetailedChanged: (dishCount, dishWithPhoto, dishPhoto) {
        realDishCount = dishCount;
        withPhotoCount = dishWithPhoto;
        photoCount = dishPhoto;
      },
    ));
    await tester.pump();

    expect(realDishCount, 2);
    expect(withPhotoCount, 1);
    expect(photoCount, 2);
  });
}
