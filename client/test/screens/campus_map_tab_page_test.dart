import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/screens/campus_map_tab_page.dart';
import 'package:shenliyuan/utils/campus_asset_preloader.dart';

import '../helpers/golden_viewport.dart';

void main() {
  testWidgets('Android 定位显示图书馆附近和系统精度，拒绝授权后仍可看地图', (tester) async {
    const channel = MethodChannel('shenliyuan/campus_location');
    final messenger = tester.binding.defaultBinaryMessenger;
    var denied = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'locate');
      if (denied) throw PlatformException(code: 'denied');
      return {'latitude': 41.724429, 'longitude': 123.485387, 'accuracy': 12.0};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const MaterialApp(home: CampusMapTabPage()));

    await tester.tap(find.byTooltip('我的位置'));
    await tester.pump();
    expect(find.text('附近地标 · 图书馆'), findsOneWidget);
    expect(find.textContaining('精度约 12 米'), findsOneWidget);
    expect(find.text('在高德查看当前位置'), findsOneWidget);

    denied = true;
    await tester.tap(find.byTooltip('我的位置'));
    await tester.pump();
    expect(find.textContaining('请在系统设置中允许'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('在高德查看当前位置'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('定位蓝点随校园图移动，低精度和校外坐标不会落点', (tester) async {
    const channel = MethodChannel('shenliyuan/campus_location');
    final messenger = tester.binding.defaultBinaryMessenger;
    var fix = {
      'latitude': 41.724429,
      'longitude': 123.485387,
      'accuracy': 12.0
    };
    messenger.setMockMethodCallHandler(channel, (_) async => fix);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const MaterialApp(home: CampusMapTabPage()));
    await tester.runAsync(() => precacheImage(
          CampusAssetPreloader.mapImage,
          tester.element(find.byType(CampusMapTabPage)),
        ));
    await tester.pumpAndSettle();

    Future<void> locate() async {
      await tester.tap(find.byTooltip('我的位置'));
      await tester.pumpAndSettle();
    }

    final marker = find.bySemanticsLabel('我的位置（校园图估算）');
    final map = find.byType(RawImage);
    await locate();
    final libraryX = tester.getCenter(marker).dx;
    final image = tester.getRect(map);
    expect((libraryX - image.left) / image.width, closeTo(.372, .01));

    final controller = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    controller.value = Matrix4.diagonal3Values(2, 2, 1);
    await tester.pump();
    final zoomedImage = tester.getRect(map);
    expect(
      (tester.getCenter(marker).dx - zoomedImage.left) / zoomedImage.width,
      closeTo(.372, .01),
    );

    fix = {'latitude': 41.724383, 'longitude': 123.490128, 'accuracy': 12.0};
    await locate();
    expect(tester.getCenter(marker).dx, greaterThan(libraryX));
    expect(find.text('附近地标 · 龙翔体育场'), findsOneWidget);

    fix = {...fix, 'accuracy': 150.0};
    await locate();
    expect(marker, findsNothing);
    expect(find.textContaining('定位精度较低'), findsOneWidget);

    fix = {'latitude': 41.714, 'longitude': 123.485, 'accuracy': 12.0};
    await locate();
    expect(marker, findsNothing);
    expect(find.textContaining('超出校园图定位范围'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('地图退出横屏或关闭页面后恢复系统方向策略', (tester) async {
    final calls = <List<dynamic>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          calls.add(List<dynamic>.from(call.arguments as List));
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    tester.view.devicePixelRatio = 1;
    await setGoldenViewport(tester, GoldenViewports.tabletLandscape1280x800);
    await tester.pumpWidget(const MaterialApp(home: CampusMapTabPage()));
    await tester.tap(find.byTooltip('横屏查看'));
    await tester.pump();
    expect(calls.last, [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight'
    ]);
    await tester.tap(find.byTooltip('跟随系统旋转'));
    await tester.pump();
    expect(calls.last, isEmpty);
    await tester.tap(find.byTooltip('横屏查看'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(calls.last, isEmpty);
    expect(calls.expand((value) => value),
        isNot(contains('DeviceOrientation.portraitUp')));
  });

  testWidgets('横屏请求未完成时离开地图也恢复方向且不更新已销毁页面', (tester) async {
    final pending = Completer<void>();
    final calls = <List<dynamic>>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        final values = List<dynamic>.from(call.arguments as List);
        calls.add(values);
        if (values.isNotEmpty) await pending.future;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(const MaterialApp(home: CampusMapTabPage()));
    await tester.tap(find.byTooltip('横屏查看'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(calls.last, isEmpty);
    pending.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('校园地图页面使用更新后的 PNG 地图资源', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: CampusMapTabPage()),
    );

    final image = tester.widget<Image>(find.byType(Image));
    final provider = image.image as ResizeImage;

    expect(
      provider.imageProvider,
      const AssetImage('assets/images/map.png'),
    );
  });
}
