import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/theme/app_colors.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'package:shenliyuan/widgets/post_reply_composer.dart';

import '../helpers/active_backdrop_filters.dart';
import '../helpers/content_surface_fixtures.dart';
import '../helpers/golden_test_app.dart';
import '../helpers/golden_viewport.dart';
import '../helpers/surface_test_theme.dart';
import '../helpers/load_test_fonts.dart';

Future<({ByteData pixels, int width})> _frame(
    WidgetTester tester, GlobalKey key, String? name) async {
  return (await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImage();
    try {
      final pixels = (await image.toByteData())!;
      final directory = Platform.environment['DETAIL_CARD_QA_DIR'];
      if (directory != null && name != null) {
        await Directory(directory).create(recursive: true);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File('$directory/$name.png')
            .writeAsBytes(png.buffer.asUint8List());
      }
      return (pixels: pixels, width: image.width);
    } finally {
      image.dispose();
    }
  }))!;
}

Color _pixel(({ByteData pixels, int width}) frame, Offset point) {
  final offset = (point.dy.floor() * frame.width + point.dx.floor()) * 4;
  return Color.fromARGB(
      frame.pixels.getUint8(offset + 3),
      frame.pixels.getUint8(offset),
      frame.pixels.getUint8(offset + 1),
      frame.pixels.getUint8(offset + 2));
}

void _expectColor(Color actual, Color expected) {
  for (final channel in [
    (actual.r, expected.r),
    (actual.g, expected.g),
    (actual.b, expected.b),
    (actual.a, expected.a),
  ]) {
    expect(channel.$1, closeTo(channel.$2, 2 / 255));
  }
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPreferencesStore.setMockInitialValues({}));

  for (final profile in ['light', 'dark-large', 'clean']) {
    for (final scene in ['poll', 'post']) {
      testWidgets('$scene $profile 整页同一层实色底，不随卡片不透明度变化', (tester) async {
        await setGoldenViewport(tester, GoldenViewports.phone390x844);
        final theme = SurfaceTestTheme();
        addTearDown(theme.dispose);
        await theme.setBackgroundImage('morenbeijing.jpeg');
        if (profile == 'clean') await theme.setCleanBackgroundMode();
        await theme.setComponentOpacity(.75);
        theme.setSurfacesHidden(true);
        final capture = GlobalKey();
        await tester.pumpWidget(ChangeNotifierProvider<ThemeProvider>.value(
          value: theme,
          child: RepaintBoundary(
            key: capture,
            child: GoldenTestApp(
              themeMode:
                  profile == 'dark-large' ? ThemeMode.dark : ThemeMode.light,
              textScaler: profile == 'dark-large'
                  ? const TextScaler.linear(1.3)
                  : TextScaler.noScaling,
              home: surfaceFixtureScene(scene, surfaceFixtureDio()),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        for (final image in tester.widgetList<Image>(find.byType(Image))) {
          await tester.runAsync(
              () => precacheImage(image.image, capture.currentContext!));
        }
        await tester.pumpAndSettle();
        final scroll =
            tester.state<ScrollableState>(find.byType(Scrollable).first);
        scroll.position.jumpTo(scroll.position.maxScrollExtent);
        await tester.pumpAndSettle();
        final surface = find
            .ancestor(
                of: find.byType(PostReplyComposer),
                matching: find.byType(AppCardSurface))
            .last;
        final rect = tester.getRect(surface);
        expect(rect, Offset.zero & tester.getSize(find.byType(GoldenTestApp)));
        // 顶栏下沿、评论区左右和输入栏旁的空白处。
        final composer = tester.getRect(find.byType(PostReplyComposer));
        final points = [
          const Offset(4, 60),
          Offset(rect.right - 4, 60),
          Offset(4, composer.top - 8),
          Offset(rect.right - 4, composer.top - 8),
          Offset(4, composer.center.dy),
        ];
        theme.setSurfacesHidden(false);
        final base = profile == 'dark-large'
            ? AppColors.surfaceSecondaryDark
            : AppColors.surfaceSecondaryLight;

        await theme.setComponentOpacityLevel(1);
        await tester.pumpAndSettle();
        final opaque = await _frame(tester, capture, '$scene-$profile-solid');
        for (final point in points) {
          _expectColor(_pixel(opaque, point), base);
        }

        await theme.setComponentOpacity(.75);
        await tester.pumpAndSettle();
        final translucent =
            await _frame(tester, capture, '$scene-$profile-translucent');
        for (final point in points) {
          _expectColor(_pixel(translucent, point), base);
        }
        await theme.setFrostedGlass(true);
        await tester.pumpAndSettle();
        expect(
            find.descendant(
                of: find.byType(Scrollable).first,
                matching: activeBackdropFilters()),
            findsNothing);
        expect(tester.getRect(surface), rect);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
