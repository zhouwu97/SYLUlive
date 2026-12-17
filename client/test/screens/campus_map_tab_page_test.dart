import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/screens/campus_map_tab_page.dart';
import 'package:shenliyuan/widgets/campus_map_image.dart';

import '../helpers/golden_viewport.dart';

void main() {
  testWidgets('手机全屏复用地图，铺满横屏，返回先退出全屏并恢复系统栏', (tester) async {
    final bars = <String>[];
    final rotations = <List<dynamic>>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
        bars.add(call.arguments as String);
      } else if (call.method == 'SystemChrome.setPreferredOrientations') {
        rotations.add(call.arguments as List);
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await setGoldenViewport(tester, GoldenViewports.phone390x844);
    await tester.pumpWidget(const MaterialApp(home: CampusMapTabPage()));
    final image = tester.state(find.byType(CampusMapImage));
    await tester.tap(find.byTooltip('全屏查看'));
    await tester.pump();
    await setGoldenViewport(tester, const Size(844, 390));
    await tester.pump();
    expect(bars.last, 'SystemUiMode.immersiveSticky');
    expect(rotations.last, contains('DeviceOrientation.landscapeLeft'));
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('双指缩放 · 拖动查看'), findsNothing);
    expect(tester.getRect(find.byType(InteractiveViewer)),
        const Rect.fromLTWH(0, 0, 844, 390));
    expect(tester.state(find.byType(CampusMapImage)), same(image));
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('校园地图'), findsOneWidget);
    expect(bars.last, 'SystemUiMode.edgeToEdge');
    expect(rotations.last, isEmpty);
    expect(tester.takeException(), isNull);
  });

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

  testWidgets('校园地图按需加载，安装包不含原图', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: CampusMapTabPage()),
    );
    expect(find.byType(CampusMapImage), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    expect(manifest.listAssets(), isNot(contains('assets/images/map.png')));
  });

  testWidgets('地图下载失败可重试，重建不重复下载，退出后忽略迟到结果', (tester) async {
    final first = Completer<ImageProvider>();
    final second = Completer<ImageProvider>();
    var attempts = 0;
    Widget build() => MaterialApp(
          home: Scaffold(
            body: CampusMapImage(
              load: () => ++attempts == 1 ? first.future : second.future,
            ),
          ),
        );
    await tester.pumpWidget(build());
    await tester.pumpWidget(build());
    expect(attempts, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    first.completeError(const FormatException('invalid map'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(attempts, 2);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    second.complete(const AssetImage('assets/images/morenbeijing.jpeg'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
