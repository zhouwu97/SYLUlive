import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'package:shenliyuan/widgets/campus/campus_news_section_header.dart';
import 'package:shenliyuan/widgets/campus/campus_service_grid.dart';
import 'package:shenliyuan/widgets/settings/settings_section.dart';

import '../helpers/golden_test_app.dart';
import '../helpers/golden_viewport.dart';
import '../helpers/load_test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  for (final scene in [
    'settings',
    'services',
    'news',
  ]) {
    for (final dark in [false, true]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('$scene 短标题无额外底色且开关不移位 dark=$dark scale=$scale',
            (tester) async {
          await setGoldenViewport(tester, GoldenViewports.phone390x844);
          AppPreferencesStore.setMockInitialValues({});
          final appearance = ThemeProvider(loadOnStart: false);
          addTearDown(appearance.dispose);
          await appearance.setBackgroundImage('morenbeijing.jpeg');
          await appearance.setComponentOpacity(.75);
          var actions = 0;
          void action() => actions++;
          final (captions, body) = switch (scene) {
            'settings' => (
                ['偏好设置'],
                const SettingsSection(
                    title: '偏好设置', children: [Text('保留原设置卡片')])
              ),
            'services' => (
                ['校园服务', '常用校园功能'],
                CampusServiceGrid(
                    isDark: dark,
                    onEduTap: action,
                    onCanteenTap: action,
                    onRateTap: action,
                    onTeamTap: action,
                    onCatsTap: action,
                    onMapTap: action,
                    onCalendarTap: action)
              ),
            _ => (
                ['校园资讯', '校园通知与赛事信息'],
                CampusNewsSectionHeader(isDark: dark, onCompetitionTap: action)
              ),
          };
          await tester.pumpWidget(ChangeNotifierProvider.value(
            value: appearance,
            child: GoldenTestApp(
              themeMode: dark ? ThemeMode.dark : ThemeMode.light,
              textScaler: TextScaler.linear(scale),
              home: Scaffold(body: body),
            ),
          ));
          await tester.pumpAndSettle();
          final before = {
            for (final caption in captions)
              caption: tester.getRect(find.text(caption))
          };
          for (final glass in [false, true, false]) {
            await appearance.setFrostedGlass(glass);
            await tester.pumpAndSettle();
            for (final caption in captions) {
              final text = find.text(caption);
              expect(tester.getRect(text), before[caption]);
              expect(
                  find.ancestor(
                      of: text, matching: find.byType(AppContentSurface)),
                  findsNothing);
              expect(
                  find.ancestor(
                      of: text, matching: find.byType(AppCardSurface)),
                  findsNothing);
            }
            if (scene != 'news') {
              expect(find.byType(AppCardSurface), findsWidgets,
                  reason: '标题透明不应移除原有内容卡片');
            }
            expect(tester.takeException(), isNull);
          }
          if (scene == 'news') {
            await tester.tap(find.text('竞赛'));
            expect(actions, 1);
          }
        });
      }
    }
  }
}
