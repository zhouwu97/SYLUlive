import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/utils/page_transitions.dart';

void main() {
  testWidgets('新页面从右侧推入，首帧超时也不跳过开头，中途返回接着走', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
        pageTransitionsTheme: const PageTransitionsTheme(builders: {
          TargetPlatform.android: AppPageTransitionsBuilder(),
        }),
      ),
      home: Builder(
          builder: (context) => TextButton(
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(key: ValueKey('next')),
                )),
                child: const Text('打开'),
              )),
    ));
    double x() => tester.getTopLeft(find.byKey(const ValueKey('next'))).dx;
    final width = tester.getSize(find.byType(MaterialApp)).width;

    await tester.tap(find.text('打开'));
    await tester.pump();
    // 搭建页面用掉 60ms，动画仍从最右侧开始。
    await tester.pump(const Duration(milliseconds: 60));
    expect(x(), width);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 60));
    final entering = x();
    expect(entering, inExclusiveRange(0, width));

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(x(), closeTo(entering, 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('next')), findsNothing);
    expect(tester.getTopLeft(find.text('打开')).dx, greaterThanOrEqualTo(0));
  });

  for (final commit in [true, false]) {
    testWidgets('侧滑返回时当前页跟手，上一页完整停在原位 commit=$commit', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(
          pageTransitionsTheme: const PageTransitionsTheme(builders: {
            TargetPlatform.android: AppPageTransitionsBuilder(
                backGesture: true, freezeUnderneath: true),
          }),
        ),
        home: const Scaffold(key: ValueKey('previous')),
      ));
      final width = tester.getSize(find.byType(MaterialApp)).width;
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(key: ValueKey('next'))));
      await tester.pumpAndSettle();

      Future<void> send(String method, [double? progress, double x = 0]) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          const StandardMethodCodec().encodeMethodCall(MethodCall(
            method,
            progress == null
                ? null
                : {
                    'touchOffset': [
                      5 + x * width * tester.view.devicePixelRatio,
                      300.0
                    ],
                    'progress': progress,
                    'swipeEdge': 0,
                  },
          )),
          (_) {},
        );
        await tester.pump();
      }

      double x(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dx;

      await send('startBackGesture', 0);
      // 手指才走两成，系统进度已经到 1，页面仍然跟着手指。
      for (final finger in [.1, .2, .5, .35, .4]) {
        await send('updateBackGestureProgress',
            (finger * 5).clamp(0, 1).toDouble(), finger);
        expect(x('next'), closeTo(width * finger, .5));
        expect(x('previous'), 0);
      }

      if (!commit) {
        await send('updateBackGestureProgress', .9, .4);
        expect(x('next'), closeTo(width * .36, .5), reason: '取消时随进度退回');
        await send('updateBackGestureProgress', 1, .4);
      }
      await send(commit ? 'commitBackGesture' : 'cancelBackGesture');
      expect(x('next'), closeTo(width * .4, .5), reason: '松手时不能跳位');
      await tester.pump(const Duration(milliseconds: 40));
      expect(
          x('next'), commit ? greaterThan(width * .4) : lessThan(width * .4));
      expect(x('previous'), 0);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('next')),
          commit ? findsNothing : findsOneWidget);
      expect(navigator.userGestureInProgress, isFalse);
    });
  }
}
