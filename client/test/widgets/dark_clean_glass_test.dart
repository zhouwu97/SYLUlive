import '../helpers/active_backdrop_filters.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/theme/app_colors.dart';
import 'package:shenliyuan/widgets/app_card.dart';

import '../helpers/golden_test_app.dart';
import '../helpers/load_test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPreferencesStore.setMockInitialValues({}));

  for (final dark in [false, true]) {
    testWidgets('淡色渐变保留语义色和几何，简洁模式不放大饱和度 dark=$dark', (tester) async {
      final settings = ThemeProvider(loadOnStart: false);
      addTearDown(settings.dispose);
      await settings.setBackgroundImage('morenbeijing.jpeg');
      await settings.setFrostedGlass(true);
      await settings.setComponentOpacity(.925);
      const colors = [Color(0x146366F1), Color(0x0A8B5CF6)];
      const gradients = <Gradient>[
        LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: colors,
            stops: [.2, .8],
            tileMode: TileMode.mirror),
        RadialGradient(
            center: Alignment.topLeft,
            radius: .7,
            focal: Alignment.center,
            focalRadius: .1,
            colors: colors),
        SweepGradient(
            center: Alignment.bottomRight,
            startAngle: .2,
            endAngle: 4,
            colors: colors),
      ];
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: settings,
        child: GoldenTestApp(
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            home: Scaffold(
                body: Column(children: [
              for (var i = 0; i < gradients.length; i++)
                AppCardSurface(
                    key: ValueKey('gradient-$i'),
                    height: 60,
                    decoration: BoxDecoration(gradient: gradients[i]),
                    child: const Text('渐变卡片')),
            ]))),
      ));
      final base = dark
          ? AppColors.surfaceSecondaryDark
          : AppColors.surfaceSecondaryLight;
      Future<void> check(double opacity) async {
        await tester.pumpAndSettle();
        for (var i = 0; i < gradients.length; i++) {
          final actual = tester
              .widgetList<DecoratedBox>(find.descendant(
                  of: find.byKey(ValueKey('gradient-$i')),
                  matching: find.byType(DecoratedBox)))
              .map((w) => w.decoration)
              .whereType<BoxDecoration>()
              .map((d) => d.gradient)
              .whereType<Gradient>()
              .single;
          expect(actual.runtimeType, gradients[i].runtimeType);
          for (var stop = 0; stop < colors.length; stop++) {
            expect(
                actual.colors[stop],
                settings.shouldShowCustomBackground
                    ? Color.alphaBlend(colors[stop], base)
                        .withValues(alpha: opacity)
                    : colors[stop]);
          }
          if (actual is LinearGradient) {
            expect(actual.begin, Alignment.topRight);
            expect(actual.stops, [.2, .8]);
            expect(actual.tileMode, TileMode.mirror);
          }
        }
      }

      await check(glassCardOpacity(.925, 1));
      await settings.setComponentOpacity(.9);
      await check(glassCardOpacity(.9, 1));
      await settings.setCleanBackgroundMode();
      await check(1);
      expect(activeBackdropFilters(), findsNothing);
      expect(settings.backgroundImage, 'morenbeijing.jpeg');
      await settings.setFrostedGlass(false);
      await tester.pumpAndSettle();
      expect(activeBackdropFilters(), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
