import 'dart:io';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/theme/app_theme.dart';
import 'package:shenliyuan/widgets/bottom_nav.dart';
import 'package:shenliyuan/widgets/liquid_glass/liquid_glass_renderer.dart';
import 'package:shenliyuan/widgets/liquid_glass/liquid_glass_runtime.dart';
import 'package:shenliyuan/widgets/liquid_glass/liquid_glass_qa_screen.dart';
import '../helpers/golden_viewport.dart';
import '../helpers/load_test_fonts.dart';

void main() {
  testWidgets('被遮挡的液态页面暂停逐帧采样，恢复后只通知一次', (tester) async {
    var frames = 0;
    late LiquidGlassSceneSource source;
    final scene = LiquidGlassScope(child: Builder(builder: (context) {
      source = LiquidGlassScene.maybeOf(context)!;
      return const SizedBox();
    }));
    Future<void> show(bool visible) =>
        tester.pumpWidget(TickerMode(enabled: visible, child: scene));

    await show(true);
    source.addListener(() => frames++);
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(frames, 1);
    await show(false);
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(frames, 1);
    await show(true);
    expect(frames, 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(frames, 2);
  });

  for (final profile in ['light', 'dark', 'large-text']) {
    testWidgets('液态侧栏 $profile 纵向跟手、松手提交、材质设置与语义生效', (tester) async {
      final h = await pumpNav(tester,
          viewport: GoldenViewports.tabletLandscape1280x800,
          axis: Axis.vertical,
          dark: profile == 'dark',
          textScale: profile == 'large-text' ? 1.5 : 1);
      final semantics = tester.ensureSemantics();
      final dock = find.byKey(const ValueKey('bottom-nav-floating-dock'));
      expect(tester.getSize(dock), const Size(80, 440));
      for (var i = 0; i < 5; i++) {
        final size = tester.getSize(find.byKey(ValueKey('bottom-nav-item-$i')));
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      expect(find.bySemanticsLabel('我，有新消息'), findsOneWidget);
      expect(liquidGlassRuntimeStatus.value.tier, LiquidGlassTier.a);
      final start =
          tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-0')));
      final end =
          tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-2')));
      final gesture = await tester.startGesture(start);
      for (var i = 1; i <= 16; i++) {
        await gesture.moveTo(Offset.lerp(start, end, i / 16)!);
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(h.selected.value, 0);
      expect(h.commits, 0);
      final held =
          tester.widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer));
      expect(held.axis, Axis.vertical);
      expect(held.bend.dy, greaterThan(2));
      expect(held.lens.center.dy, greaterThan(100));
      expect(held.press, greaterThan(.5));
      await snapshot(tester, h, 'side-$profile-held');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(h.selected.value, 2);
      expect(h.commits, 1);
      expect(h.position.value, closeTo(2, .001));
      await h.theme.setBottomNavClearMaterial(true);
      await tester.pumpAndSettle();
      final clear =
          tester.widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer));
      expect(clear.blur, 0);
      expect(clear.tint, .06);
      await snapshot(tester, h, 'side-$profile-clear');
      await h.theme.setBottomNavPerformanceMode(BottomNavPerformanceMode.off);
      await tester.pumpAndSettle();
      expect(find.byType(LiquidGlassRenderer), findsNothing);
      await tester.tap(find.byKey(const ValueKey('bottom-nav-item-4')));
      await tester.pumpAndSettle();
      expect(h.selected.value, 4);
      expect(h.taps, 1);
      await h.theme.setBottomNavPerformanceMode(
          BottomNavPerformanceMode.highPerformance);
      await tester.pumpAndSettle();
      expect(h.selected.value, 4);
      expect(liquidGlassRuntimeStatus.value.tier, LiquidGlassTier.a);
      expect(tester.takeException(), isNull);
      expect(tester.binding.hasScheduledFrame, isFalse);
      semantics.dispose();
    });
  }

  testWidgets('侧栏取消拖动不提交；减少动态效果仍支持上下键和语义导航', (tester) async {
    final h = await pumpNav(tester,
        viewport: GoldenViewports.tabletPortrait834x1194,
        axis: Axis.vertical,
        reduced: true);
    final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-0'))));
    await gesture.moveBy(const Offset(0, 200));
    await tester.pumpAndSettle();
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(h.commits, 0);
    expect(h.selected.value, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(h.selected.value, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(h.selected.value, 0);
    final semantics = tester.ensureSemantics();
    final entry = find.byKey(const ValueKey('bottom-nav-semantic-3'));
    tester
        .renderObject(entry)
        .owner!
        .semanticsOwner!
        .performAction(tester.getSemantics(entry).id, ui.SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(h.selected.value, 3);
    final optics =
        tester.widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer));
    expect(optics.press, 0);
    expect(optics.bend, Offset.zero);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('关闭档不创建液态渲染器，普通悬浮入口仍切页', (tester) async {
    final h = await pumpNav(tester);
    await h.theme.setBottomNavPerformanceMode(BottomNavPerformanceMode.off);
    await tester.pumpAndSettle();
    expect(find.byType(LiquidGlassRenderer), findsNothing);
    await tester.tap(find.byKey(const ValueKey('bottom-nav-item-3')));
    await tester.pumpAndSettle();
    expect(h.selected.value, 3);
    expect(h.taps, 1);
    expect(h.commits, 0);
    await h.theme.loadThemeForTesting();
    expect(h.theme.bottomNavPerformanceMode, BottomNavPerformanceMode.off);
  });
  testWidgets('正式底栏实时应用持久化的清透材质', (tester) async {
    final h = await pumpNav(tester);
    await h.theme.setBottomNavClearMaterial(true);
    await tester.pumpAndSettle();
    final optics =
        tester.widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer));
    expect(optics.blur, 0);
    expect(optics.tint, .06);
    expect(liquidGlassRuntimeStatus.value.tier, LiquidGlassTier.a);
    await h.theme.loadThemeForTesting();
    expect(h.theme.bottomNavClearMaterial, isTrue);
  });
  for (final axis in Axis.values) {
    for (final held in [false, true]) {
      testWidgets('$axis 按下即移向手指实际位置，松手吸附并收回 held=$held', (tester) async {
        final h = await pumpNav(tester,
            axis: axis,
            viewport: axis == Axis.vertical
                ? GoldenViewports.tabletLandscape1280x800
                : GoldenViewports.phone390x844);
        final entry =
            tester.getRect(find.byKey(const ValueKey('bottom-nav-item-1')));
        final point = axis == Axis.horizontal
            ? Offset(entry.right - 4, entry.center.dy)
            : Offset(entry.center.dx, entry.bottom - 4);
        final itemWidth = axis == Axis.horizontal ? entry.width : entry.height;
        final press = await tester.startGesture(point);
        await tester.pump(const Duration(milliseconds: 16));
        expect(h.position.value, greaterThan(.04), reason: '沿用 v1.7.10，按下即移动');
        expect(h.commits, 0);
        if (held) {
          await press.moveBy(axis == Axis.horizontal
              ? const Offset(1, 0)
              : const Offset(0, 1));
          for (var frame = 0; frame < 60; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          final optics = tester
              .widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer));
          expect(h.position.value, closeTo(1.5 - 3 / itemWidth, .001),
              reason: '包括不足拖动阈值的移动，透镜目标都跟随手指，不能量化到入口中心');
          expect(optics.press, greaterThan(.9), reason: '仍按住时不得收回');
          expect(h.commits, 0);
          expect(h.selected.value, 0);
        }
        await press.up();
        expect(h.commits, 1);
        final pressureOnRelease = tester
            .widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer))
            .press;
        if (held) {
          for (var frame = 0; frame < 8; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(
              tester
                  .widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer))
                  .press,
              lessThan(pressureOnRelease * .5),
              reason: '松手立即收回，不继续播放点击行程');
        } else {
          await tester.pump(const Duration(milliseconds: 16));
          expect(h.position.value, greaterThan(.1), reason: '短按松手后继续吸附，无原地等待');
        }
        await tester.pumpAndSettle();
        expect(h.selected.value, 1);
        expect(h.commits, 1);
        expect(h.position.value, closeTo(1, .001));
        expect(
            tester
                .widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer))
                .press,
            closeTo(0, .001));
      });
    }
  }

  testWidgets('透镜从原处进入按压态并连续移向课表，跟手且松手才切页', (tester) async {
    final h = await pumpNav(tester);
    final target =
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-2')));
    final drag = await tester.startGesture(target);
    expect(h.position.value, 0, reason: '按下不得瞬移');
    await tester.pump(const Duration(milliseconds: 16));
    expect(h.position.value, greaterThan(.04), reason: '按下后同时展开和移动');
    expect(
        tester
            .widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer))
            .press,
        greaterThan(0));
    await drag.moveBy(const Offset(1, 0));
    for (var i = 0; i < 18; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(h.position.value, greaterThan(.5));
    expect(h.position.value, lessThan(2.1), reason: '沿用旧版弹簧，允许连续运动中的轻微过冲');
    expect(h.selected.value, 0);
    expect(h.commits, 0);
    expect(
        tester
            .widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer))
            .press,
        greaterThan(.4));
    await tester.pumpAndSettle();
    expect(h.position.value, closeTo(2, .03));
    expect(h.commits, 0);
    final next =
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-3')));
    for (var i = 1; i <= 12; i++) {
      await drag.moveTo(Offset.lerp(target, next, i / 12)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(h.position.value, greaterThan(2.4));
    expect(h.selected.value, 0);
    await drag.up();
    await tester.pumpAndSettle();
    expect(h.selected.value, 3);
    expect(h.commits, 1);
    expect(
        tester
            .widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer))
            .press,
        closeTo(0, .001));
  });

  for (final axis in Axis.values) {
    testWidgets('QA $axis 清透与仅模糊对照改变正式导航的真实像素', (tester) async {
      await setGoldenViewport(
          tester,
          axis == Axis.vertical
              ? GoldenViewports.tabletLandscape1280x800
              : GoldenViewports.phone390x844);
      await tester.runAsync(() async {
        await loadTestFonts();
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await icons.load();
        await loadLiquidGlassProgram();
      });
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(MaterialApp(
          theme: AppTheme.lightTheme,
          home: RepaintBoundary(
              key: boundaryKey, child: LiquidGlassQaScreen(axis: axis))));
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      Future<List<int>> capture(String name) async {
        return (await tester.runAsync(() async {
          final boundary = boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes =
              (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          final data = bytes.buffer.asUint8List().toList();
          final dock = tester
              .getRect(find.byKey(const ValueKey('bottom-nav-floating-dock')));
          final origin = boundary.localToGlobal(Offset.zero);
          final region = dock.shift(-origin);
          final pixels = <int>[];
          for (var y = region.top.ceil(); y < region.bottom.floor(); y++) {
            final start = (y * image.width + region.left.ceil()) * 4;
            pixels
                .addAll(data.sublist(start, start + region.width.floor() * 4));
          }
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          final directory = Directory('build/verification')
            ..createSync(recursive: true);
          File('${directory.path}/liquid-qa-${axis.name}-$name.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
          return pixels;
        }))!;
      }

      final held = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-2'))),
          pointer: 7);
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer))
              .press,
          greaterThan(.9));
      final frosted = await capture('frosted-held');
      await tester.tap(find.text('清透材质'));
      await tester.pumpAndSettle();
      final clear = await capture('clear-held');
      expect(liquidGlassRuntimeStatus.value.tier, LiquidGlassTier.a);
      var changed = 0;
      for (var i = 0; i < clear.length; i += 4) {
        if ((clear[i] - frosted[i]).abs() > 10) changed++;
      }
      expect(changed, greaterThan(1000), reason: '清透开关必须改变正式导航材质的像素');
      await tester.tap(find.text('仅模糊对照'));
      await tester.pumpAndSettle();
      final blurOnly = await capture('blur-only-held');
      var refracted = 0;
      for (var i = 0; i < clear.length; i += 4) {
        if ((clear[i] - blurOnly[i]).abs() > 10) refracted++;
      }
      expect(refracted, greaterThan(1000), reason: '网格与图标必须产生真实折射，不能只有模糊');
      await held.cancel();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('同一拖动高性能形变更轻，高画质与高性能都保持折射', (tester) async {
    final bends = <double>[];
    final stretches = <double>[];
    for (final mode in [
      BottomNavPerformanceMode.highQuality,
      BottomNavPerformanceMode.highPerformance
    ]) {
      final h = await pumpNav(tester);
      await h.theme.setBottomNavPerformanceMode(mode);
      await tester.pumpAndSettle();
      final start =
          tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-0')));
      final drag = await tester.startGesture(start);
      for (var i = 1; i <= 12; i++) {
        await drag.moveTo(start + Offset(i * 13, -12));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final optics =
          tester.widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer));
      bends.add(optics.bend.distance);
      stretches.add(optics.stretch);
      expect(liquidGlassRuntimeStatus.value.tier, LiquidGlassTier.a);
      await drag.cancel();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    }
    expect(bends.first, greaterThan(2));
    expect(bends.last, closeTo(bends.first * .35, .001));
    expect(stretches.last, closeTo(stretches.first * .35, .001));
  });

  testWidgets('液态导航保留五个触控入口、语义、角标，松手只提交一次', (tester) async {
    final h = await pumpNav(tester);
    final semantics = tester.ensureSemantics();

    for (var i = 0; i < 5; i++) {
      expect(tester.getSize(find.byKey(ValueKey('bottom-nav-item-$i'))).height,
          greaterThanOrEqualTo(44));
    }
    expect(find.bySemanticsLabel('我，有新消息'), findsOneWidget);
    final start =
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-0')));
    final gesture = await tester.startGesture(start);
    await tester.pump();
    for (var i = 1; i <= 12; i++) {
      await gesture.moveTo(start + Offset(i * 13, -12));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final optics =
        tester.widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer));
    expect(optics.bend.dx, greaterThan(2));
    expect(optics.stretch, greaterThan(.07));
    expect(h.commits, 0);
    expect(h.selected.value, 0);
    await snapshot(tester, h, 'drag');
    await gesture.up();
    expect(h.commits, 1);
    await tester.pumpAndSettle();
    expect(h.selected.value, 2);
    expect(h.position.value, closeTo(2, .001));
    expect(liquidGlassRuntimeStatus.value.tier, LiquidGlassTier.a);
    expect(tester.binding.hasScheduledFrame, isFalse);
    semantics.dispose();
  });

  testWidgets('取消和第二指针不提交；快速重新抓取仍可导航', (tester) async {
    final h = await pumpNav(tester);
    final first = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-0'))),
        pointer: 1);
    final second = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-4'))),
        pointer: 2);
    await second.up();
    await first.moveBy(const Offset(170, 0));
    await tester.pump(const Duration(milliseconds: 40));
    await first.cancel();
    await tester.pumpAndSettle();
    expect(h.commits, 0);
    expect(h.selected.value, 0);
    final cancelledPress = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('bottom-nav-item-3'))));
    await tester.pump(const Duration(milliseconds: 220));
    await cancelledPress.cancel();
    await tester.pumpAndSettle();
    expect(h.commits, 0);
    expect(h.selected.value, 0);
    expect(h.position.value, closeTo(0, .001));
    await tester.tap(find.byKey(const ValueKey('bottom-nav-item-4')));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.tap(find.byKey(const ValueKey('bottom-nav-item-1')));
    await tester.pumpAndSettle();
    expect(h.selected.value, 1);
    expect(h.position.value, closeTo(1, .001));
    expect(tester.takeException(), isNull);
  });

  for (final axis in Axis.values) {
    testWidgets('$axis 滑行途中重新抓取以按下位置为锚点，跨过拖动阈值不跳位', (tester) async {
      final h = await pumpNav(tester,
          axis: axis,
          viewport: axis == Axis.vertical
              ? GoldenViewports.tabletLandscape1280x800
              : GoldenViewports.phone390x844);
      await tester.tap(find.byKey(const ValueKey('bottom-nav-item-4')));
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final before = h.position.value;
      expect(before, greaterThan(.05), reason: '在透镜已经移动后重新抓取');
      expect(before, lessThan(3), reason: '在抵达末端前重新抓取，避开轨道边界');
      final lens =
          tester.getCenter(find.byKey(const ValueKey('bottom-nav-selection')));
      final held = await tester.startGesture(lens);
      await held.moveBy(
          axis == Axis.horizontal ? const Offset(1, 0) : const Offset(0, 1));
      await tester.pumpAndSettle();
      final entry =
          tester.getRect(find.byKey(const ValueKey('bottom-nav-item-0')));
      final itemWidth = axis == Axis.horizontal ? entry.width : entry.height;
      expect(h.position.value, closeTo(before + 1 / itemWidth, .001),
          reason: '沿用旧版，重新抓取转向按下锚点，微小移动也更新目标');
      expect(h.commits, 1);
      await held.moveBy(
          axis == Axis.horizontal ? const Offset(8, 0) : const Offset(0, 8));
      await tester.pumpAndSettle();
      expect(h.position.value, closeTo(before + 9 / itemWidth, .001),
          reason: '超过阈值继续使用按下时的抓取偏移，不能重设锚点');
      await held.cancel();
      await tester.pumpAndSettle();
      expect(h.selected.value, 4);
      expect(h.commits, 1);
      expect(h.position.value, closeTo(4, .001));
    });
  }

  testWidgets('父页面转场通知不会覆盖正在吸附的透镜；外部切页仍同步', (tester) async {
    final h = await pumpNav(tester);
    await tester.tap(find.byKey(const ValueKey('bottom-nav-item-4')));
    for (var i = 0; i < 6; i++) {
      h.position.value = i / 6;
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(h.position.value, closeTo(4, .001));
    h.selected.value = 2;
    h.position.value = 2;
    await tester.pumpAndSettle();
    expect(h.position.value, closeTo(2, .001));
  });

  testWidgets('Pad 限宽和连续缩放后首尾点击对齐', (tester) async {
    final h = await pumpNav(tester,
        viewport: GoldenViewports.tabletLandscape1280x800);
    final dock = find.byKey(const ValueKey('bottom-nav-floating-dock'));
    expect(tester.getSize(dock).width, 440);
    expect(tester.getCenter(dock).dx, 640);
    await tester.tap(find.byKey(const ValueKey('bottom-nav-item-4')));
    await tester.pumpAndSettle();
    expect(h.selected.value, 4);
    await setGoldenViewport(tester, GoldenViewports.tabletSplit600x800);
    await tester.pumpAndSettle();
    expect(tester.getSize(dock).width, 440);
    await tester.tap(find.byKey(const ValueKey('bottom-nav-item-0')));
    await tester.pumpAndSettle();
    expect(h.selected.value, 0);
  });

  testWidgets('浅色、深色、1.3 倍文字、滚动采样使用正式渲染器', (tester) async {
    for (final mode in ['light', 'dark', 'large-text']) {
      final h = await pumpNav(tester,
          dark: mode == 'dark', textScale: mode == 'large-text' ? 1.3 : 1);
      expect(liquidGlassRuntimeStatus.value.tier, LiquidGlassTier.a);
      await snapshot(tester, h, mode);
      await tester.drag(find.byType(ListView), const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('高性能保留真实折射；仅缺少采样容器才降级且可点击', (tester) async {
    for (final scope in [true, false]) {
      final h = await pumpNav(tester, withScope: scope);
      if (scope) {
        await h.theme.setBottomNavPerformanceMode(
            BottomNavPerformanceMode.highPerformance);
        await tester.pumpAndSettle();
      }
      expect(liquidGlassRuntimeStatus.value.tier,
          scope ? LiquidGlassTier.a : LiquidGlassTier.c);
      await tester.tap(find.byKey(const ValueKey('bottom-nav-item-3')));
      await tester.pumpAndSettle();
      expect(h.selected.value, 3);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('减少动态效果、无障碍动作保留即时导航', (tester) async {
    final h = await pumpNav(tester, reduced: true);
    final semantics = tester.ensureSemantics();

    await tester.tap(find.byKey(const ValueKey('bottom-nav-item-4')));
    await tester.pumpAndSettle();
    final optics =
        tester.widget<LiquidGlassRenderer>(find.byType(LiquidGlassRenderer));
    expect(optics.press, 0);
    expect(optics.bend, Offset.zero);
    expect(h.selected.value, 4);
    final node = tester
        .getSemantics(find.byKey(const ValueKey('bottom-nav-semantic-1')));
    tester
        .renderObject(find.byKey(const ValueKey('bottom-nav-semantic-1')))
        .owner!
        .semanticsOwner!
        .performAction(node.id, ui.SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(h.selected.value, 1);
    semantics.dispose();
  });

  testWidgets('旧样式调用也保持完整的新液态底栏', (tester) async {
    final h = await pumpNav(tester);
    for (final style in [BottomNavStyle.normal, BottomNavStyle.floating]) {
      await h.theme.setBottomNavStyle(style);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bottom-nav-item-3')));
      await tester.pumpAndSettle();
      expect(h.selected.value, 3);
      expect(find.byType(LiquidGlassRenderer), findsOneWidget);
    }
    expect(h.commits, 2);
    expect(h.taps, 0);
  });
}

class NavHarness {
  NavHarness(this.theme, this.auth);
  final ThemeProvider theme;
  final AuthProvider auth;
  final selected = ValueNotifier(0);
  final position = ValueNotifier(0.0);
  final boundary = GlobalKey();
  int commits = 0, taps = 0;
  void dispose() {
    theme.dispose();
    auth.dispose();
    selected.dispose();
    position.dispose();
  }
}

Future<NavHarness> pumpNav(
  WidgetTester tester, {
  Size viewport = GoldenViewports.phone390x844,
  bool dark = false,
  bool reduced = false,
  double textScale = 1,
  bool withScope = true,
  Axis axis = Axis.horizontal,
}) async {
  tester.view.devicePixelRatio = 1;
  await setGoldenViewport(tester, viewport);
  await tester.runAsync(() async {
    await loadTestFonts();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
    await loadLiquidGlassProgram();
  });
  AppPreferencesStore.setMockInitialValues({});
  final theme = ThemeProvider(
      loadOnStart: false, performanceLevel: DevicePerformanceLevel.high);
  await theme.setBottomNavStyle(BottomNavStyle.liquidGlass);
  final h = NavHarness(theme, AuthProvider(Dio(), loadStoredAuth: false));
  addTearDown(h.dispose);
  await tester.pumpWidget(ChangeNotifierProvider.value(
      value: theme,
      child: MaterialApp(
        theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
        home: Builder(
            builder: (context) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                      disableAnimations: reduced,
                      textScaler: TextScaler.linear(textScale)),
                  child: RepaintBoundary(
                      key: h.boundary,
                      child: ValueListenableBuilder<int>(
                        valueListenable: h.selected,
                        builder: (context, selected, child) {
                          final content = ListView(
                              children: List.generate(
                                  30,
                                  (i) => SizedBox(
                                      height: 60,
                                      child: ColoredBox(
                                          color: i.isEven
                                              ? const Color(0xffb7dbe4)
                                              : const Color(0xffe9d7cc),
                                          child: Text('背景纹理 $i')))));
                          final navigation = BottomNavWrapper(
                              axis: axis,
                              currentIndex: selected,
                              visualIndexListenable: h.position,
                              onTap: (v) {
                                h.taps++;
                                h.selected.value = v;
                              },
                              onNavigationCommitted: (v) {
                                h.commits++;
                                h.selected.value = v;
                              },
                              authProvider: h.auth,
                              badges: const {4: true});
                          final background = withScope
                              ? LiquidGlassBackground(child: content)
                              : content;
                          final scaffold = Scaffold(
                              extendBody: true,
                              body: Stack(children: [
                                Positioned.fill(child: background),
                                if (axis == Axis.vertical)
                                  Positioned(
                                      left: 0,
                                      top: 0,
                                      bottom: 0,
                                      width: 112,
                                      child: navigation),
                              ]),
                              bottomNavigationBar:
                                  axis == Axis.horizontal ? navigation : null);
                          return withScope
                              ? LiquidGlassScope(child: scaffold)
                              : scaffold;
                        },
                      )),
                )),
      )));
  await tester.runAsync(() async {});
  await tester.pumpAndSettle();
  return h;
}

Future<void> snapshot(WidgetTester tester, NavHarness h, String name) async {
  final boundary =
      h.boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('build/verification')..createSync(recursive: true);
    await File('${dir.path}/liquid-nav-$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
