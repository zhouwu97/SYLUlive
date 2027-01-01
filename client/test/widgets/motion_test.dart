import 'dart:convert';
import 'dart:ui' show GestureSettings;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/screens/image_viewer_screen.dart';
import 'package:shenliyuan/widgets/motion/image_viewer_route.dart';
import 'package:shenliyuan/widgets/motion/like_button.dart';
import 'package:shenliyuan/widgets/motion/long_press_menu.dart';
import 'package:shenliyuan/theme/app_icons.dart';

final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

void main() {
  final haptics = <String?>[];

  setUp(() {
    haptics.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        haptics.add(call.arguments as String?);
      }
      return null;
    });
  });

  tearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));

  testWidgets('点赞震一下并放完动画，取消赞不震，外部变化不播', (tester) async {
    var liked = false;
    late StateSetter update;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: StatefulBuilder(builder: (context, setState) {
          update = setState;
          return LikeButton(
            liked: liked,
            count: liked ? 4 : 3,
            onTap: () => setState(() => liked = !liked),
          );
        }),
      ),
    ));
    update(() => liked = true);
    await tester.pumpAndSettle();
    expect(haptics, isEmpty);

    await tester.tap(find.byType(LikeButton));
    await tester.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);
    expect(haptics, isEmpty);

    await tester.tap(find.byType(LikeButton));
    await tester.pumpAndSettle();
    expect(find.text('4'), findsOneWidget);
    expect(haptics, ['HapticFeedbackType.lightImpact']);
  });

  testWidgets('长按从旁边展开菜单，选中后收起并执行', (tester) async {
    var copied = 0;
    await tester.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.bottomRight,
        child: LongPressMenu(
          alignEnd: true,
          items: () async => [
            LongPressMenuItem(
                label: '复制', icon: AppIcons.copy, onTap: () => copied++),
          ],
          child: const Text('一条消息'),
        ),
      ),
    ));
    await tester.longPress(find.text('一条消息'));
    await tester.pumpAndSettle();
    expect(haptics, [null]);
    // 靠近屏幕底部时往上展开，不出屏幕。
    expect(tester.getBottomRight(find.text('复制')).dy,
        lessThan(tester.getTopLeft(find.text('一条消息')).dy));

    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(copied, 1);
    expect(find.text('复制'), findsNothing);
  });

  testWidgets('看大图从缩略图放大，拖一点弹回，拖远关闭并缩回原位', (tester) async {
    trackImageTaps();
    // 安卓真机的滑动判定距离比框架默认短，手势竞争的结果会不同。
    tester.view.gestureSettings =
        GestureSettings(physicalTouchSlop: 8 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetGestureSettings);
    final image = MemoryImage(_png);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Align(
          alignment: Alignment.topLeft,
          child: GestureDetector(
            onTap: () => openImageViewer<void>(
              context,
              ImageViewerScreen(items: [ImageViewerItem(bytes: _png)]),
            ),
            child: Image(
                image: image, width: 80, height: 80, fit: BoxFit.cover),
          ),
        ),
      ),
    ));
    await tester.runAsync(
        () => precacheImage(image, tester.element(find.byType(Align).first)));
    await tester.pump();

    await tester.tap(find.byType(Image));
    await tester.pump();
    await tester.pump();
    Finder flying() => find.byWidgetPredicate(
        (widget) => widget is RawImage && widget.fit == BoxFit.cover);
    // 缩略图本身和飞行中的图。
    expect(flying(), findsNWidgets(2));
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getSize(flying().last).width, greaterThan(80));
    await tester.pumpAndSettle();
    expect(flying(), findsOneWidget);

    await tester.drag(find.byType(ImageViewerScreen), const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerScreen), findsOneWidget);

    await tester.drag(find.byType(ImageViewerScreen), const Offset(0, 220));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.getCenter(flying().last).dx, lessThan(120));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
