import '../helpers/glass_tone.dart';
import '../helpers/active_backdrop_filters.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/theme/app_colors.dart';
import 'package:shenliyuan/theme/app_palette.dart';
import 'package:shenliyuan/theme/app_theme.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'package:shenliyuan/widgets/glass_container.dart';

class _Stripes extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    for (var x = 0.0; x < size.width; x += 4) {
      canvas.drawRect(Rect.fromLTWH(x, 0, 4, size.height),
          Paint()..color = (x ~/ 4).isEven ? Colors.white : Colors.black);
    }
  }

  @override
  bool shouldRepaint(_Stripes oldDelegate) => false;
}

void main() {
  setUp(() => AppPreferencesStore.setMockInitialValues({}));

  for (final brightness in Brightness.values) {
    testWidgets('主题染色在两种内容卡片和玻璃开关下保持一致 $brightness', (tester) async {
      final settings = ThemeProvider(loadOnStart: false);
      addTearDown(settings.dispose);
      await settings.setBackgroundImage('morenbeijing.jpeg');
      await settings.setComponentOpacityLevel(1);
      final palette = AppPalette.defaults(brightness);
      final tinted = Color.lerp(palette.card, palette.primaryContainer, .32)!;
      const semantic = Color(0xFFB47635);
      final capture = GlobalKey();
      for (final glass in [false, true]) {
        await settings.setFrostedGlass(glass);
        await tester.pumpWidget(ChangeNotifierProvider.value(
          value: settings,
          child: MaterialApp(
            theme: AppTheme.build(
              brightness: brightness,
              palette: palette,
              cardStyle: const AppCardStyle(fill: 'tint', shadow: 'none'),
            ),
            home: Scaffold(
              body: RepaintBoundary(
                key: capture,
                child: Container(
                  width: 100,
                  height: 320,
                  color: Colors.grey,
                  child: Column(children: [
                    for (final color in [palette.card, semantic]) ...[
                      AppCardSurface(
                        width: 100,
                        height: 80,
                        decoration: BoxDecoration(color: color),
                      ),
                      AppCard(
                        color: color,
                        margin: EdgeInsets.zero,
                        surfaceTintColor: Colors.transparent,
                        child: const SizedBox(width: 100, height: 80),
                      ),
                    ],
                  ]),
                ),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        final pixels = (await tester.runAsync(() async {
          final boundary = capture.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final pixels =
              await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          image.dispose();
          return pixels;
        }))!;
        for (var row = 0; row < 4; row++) {
          final fill = row < 2 ? tinted : semantic;
          final dark = brightness == Brightness.dark;
          final expected = glass
              ? Color.alphaBlend(
                  fill.withValues(alpha: settings.effectiveComponentOpacity),
                  glassTone(Colors.grey, dark: dark))
              : fill;
          final offset = ((40 + row * 80) * 100 + 50) * 4;
          for (var channel = 0; channel < 3; channel++) {
            expect(pixels.getUint8(offset + channel),
                closeTo([expected.r, expected.g, expected.b][channel] * 255, 2),
                reason: 'glass=$glass row=$row channel=$channel');
          }
        }
      }
    });
  }

  testWidgets('切换毛玻璃不改变封面边缘和显式内边距', (tester) async {
    final theme = ThemeProvider(loadOnStart: false);
    addTearDown(theme.dispose);
    await theme.setBackgroundImage('morenbeijing.jpeg');
    await theme.setFrostedGlass(true);
    const cover = Key('cover');
    const surface = Key('surface');
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: theme,
      child: MaterialApp(
          home: Scaffold(
              body: AppCardSurface(
        key: surface,
        width: 200,
        height: 120,
        padding: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.white, width: 2),
          borderRadius: BorderRadius.circular(16),
        ),
        child: const ColoredBox(key: cover, color: Colors.blue),
      ))),
    ));
    await tester.pumpAndSettle();
    final outer = tester.getRect(find.byKey(surface));
    expect(tester.getRect(find.byKey(cover)),
        Rect.fromLTWH(outer.left + 2, outer.top + 2, 196, 104));
    await theme.setFrostedGlass(false);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(cover)),
        Rect.fromLTWH(outer.left + 2, outer.top + 2, 196, 104));
  });

  for (final dark in [false, true]) {
    testWidgets('四种卡片材质像素一致，透明度只应用一次，无白边 dark=$dark', (tester) async {
      final theme = ThemeProvider(loadOnStart: false);
      addTearDown(theme.dispose);
      await theme.setBackgroundImage('morenbeijing.jpeg');
      await theme.setFrostedGlass(true);
      await theme.setComponentOpacityLevel(.94);
      final capture = GlobalKey();
      final color = dark ? AppColors.surfaceSecondaryDark : Colors.white;
      var taps = 0;
      Widget content() => InkWell(
            onTap: () => taps++,
            child: const SizedBox(width: 200, height: 80),
          );
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: Scaffold(
            body: RepaintBoundary(
              key: capture,
              child: SizedBox(
                width: 320,
                height: 400,
                child: CustomPaint(
                  painter: _Stripes(),
                  child: Padding(
                    // 边缘距背景边界超过模糊核半径，避免背景边界色渗入采样。
                    padding: const EdgeInsets.symmetric(
                        horizontal: 60, vertical: 10),
                    child: Column(children: [
                      AppCardSurface(
                        width: 200,
                        height: 80,
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: const SizedBox(width: 196, height: 76),
                      ),
                      const SizedBox(height: 10),
                      AppCard(
                        margin: EdgeInsets.zero,
                        color: color,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.all(Radius.circular(16)),
                          side: BorderSide(color: Colors.white, width: 2),
                        ),
                        child: content(),
                      ),
                      const SizedBox(height: 10),
                      AppCardMaterial(
                        color: color,
                        borderRadius: BorderRadius.circular(16),
                        child: content(),
                      ),
                      const SizedBox(height: 10),
                      GlassContainer(
                        backgroundColor: color,
                        borderRadius: 16,
                        onTap: () => taps++,
                        child: const SizedBox(width: 200, height: 80),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      Future<void> checkPixels() async {
        final alpha = theme.effectiveComponentOpacity;
        final backdrop =
            glassTone(const Color(0xFF808080), dark: dark).r * 255;
        final bytes = (await tester.runAsync(() async {
          final boundary = capture.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final bytes =
              await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          image.dispose();
          return bytes;
        }))!;
        for (var row = 0; row < 4; row++) {
          // 卡片中心的两条相邻黑白条纹都必须被模糊；材质不能重复叠底。
          for (final x in [148, 152]) {
            final offset = ((50 + row * 90) * 320 + x) * 4;
            expect(bytes.getUint8(offset),
                closeTo(color.r * 255 * alpha + backdrop * (1 - alpha), 5));
          }
          // 直边中部也不能绘制额外的白色描边。
          final edge = ((50 + row * 90) * 320 + 61) * 4;
          final edgeColor =
              theme.isCleanBackgroundMode && row < 2 ? Colors.white : color;
          expect(bytes.getUint8(edge),
              closeTo(edgeColor.r * 255 * alpha + backdrop * (1 - alpha), 5));
        }
      }

      expect(activeBackdropFilters(), findsNWidgets(4));
      await checkPixels();
      for (final y in [140.0, 230.0, 320.0]) {
        await tester.tapAt(Offset(160, y));
      }
      expect(taps, 3);
      await tester.pumpAndSettle();
      await theme.setComponentOpacityLevel(.88);
      await tester.pumpAndSettle();
      await checkPixels();
      await theme.setCleanBackgroundMode();
      await tester.pumpAndSettle();
      await checkPixels();
      await theme.setFrostedGlass(false);
      await tester.pumpAndSettle();
      expect(activeBackdropFilters(), findsNothing);
      expect(find.byType(Card), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('followCardOpacity=false 保持 100% 实色并隔离嵌套卡片，普通内容卡片仍跟随不透明度',
      (tester) async {
    AppPreferencesStore.setMockInitialValues({});
    final theme = ThemeProvider(loadOnStart: false);
    addTearDown(theme.dispose);
    await theme.setBackgroundImage('morenbeijing.jpeg');
    await theme.setComponentOpacityLevel(0.0);
    await theme.setFrostedGlass(true);

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: theme,
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Column(
            children: [
              AppCardSurface(
                key: const ValueKey('content-card'),
                color: Colors.white,
                child: const Text('内容卡片'),
              ),
              AppCardSurface(
                key: const ValueKey('solid-functional-surface'),
                followCardOpacity: false,
                color: Colors.white,
                child: Column(
                  children: [
                    AppCardSurface(
                      key: const ValueKey('nested-inside-solid'),
                      color: Colors.white,
                      child: const Text('嵌套卡片'),
                    ),
                    const AppCard(
                      key: ValueKey('nested-app-card'),
                      color: Colors.white,
                      child: Text('嵌套 Material Card'),
                    ),
                    const AppCardMaterial(
                      key: ValueKey('nested-app-material'),
                      color: Colors.white,
                      child: Text('嵌套 Material'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final contentSurface = find.byKey(const ValueKey('content-card'));
    final contentDec = tester
        .widget<DecoratedBox>(find
            .descendant(of: contentSurface, matching: find.byType(DecoratedBox))
            .first)
        .decoration as BoxDecoration;
    expect(contentDec.color!.a, closeTo(glassCardOpacity(kMinCardOpacity, 1), 0.005));
    expect(
        find.descendant(of: contentSurface, matching: activeBackdropFilters()),
        findsOneWidget);

    final solidSurface = find.byKey(const ValueKey('solid-functional-surface'));
    final solidDec = tester
        .widget<DecoratedBox>(find
            .descendant(of: solidSurface, matching: find.byType(DecoratedBox))
            .first)
        .decoration as BoxDecoration;
    expect(solidDec.color!.a, closeTo(1.0, 0.005));
    expect(
        find.descendant(of: solidSurface, matching: activeBackdropFilters()),
        findsNothing);

    final nestedSurface = find.byKey(const ValueKey('nested-inside-solid'));
    final nestedDec = tester
        .widget<DecoratedBox>(find
            .descendant(of: nestedSurface, matching: find.byType(DecoratedBox))
            .first)
        .decoration as BoxDecoration;
    expect(nestedDec.color!.a, closeTo(1.0, 0.005));

    final nestedCard = tester.widget<Card>(find.descendant(
        of: find.byKey(const ValueKey('nested-app-card')),
        matching: find.byType(Card)));
    expect(nestedCard.color!.a, closeTo(1.0, 0.005));

    final nestedMaterial = tester.widget<Material>(find
        .descendant(
            of: find.byKey(const ValueKey('nested-app-material')),
            matching: find.byType(Material))
        .first);
    expect(nestedMaterial.color!.a, closeTo(1.0, 0.005));
  });
}
