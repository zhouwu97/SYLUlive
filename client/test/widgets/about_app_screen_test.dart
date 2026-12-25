import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/services/app_update_coordinator.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/screens/about_app_screen.dart';
import 'package:shenliyuan/providers/theme_provider.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'package:shenliyuan/theme/app_palette.dart';
import 'package:shenliyuan/theme/app_theme.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import '../helpers/golden_viewport.dart';

class _NoUpdateCoordinator extends AppUpdateCoordinator {
  @override
  Future<void> check(
      {bool force = false, bool manual = false, bool initial = false}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppPreferencesStore.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: '沈理校园',
      packageName: 'com.example.shenliyuan',
      version: '1.6.6',
      buildNumber: '1606',
      buildSignature: '',
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('关于页群聊弹窗关闭后可继续使用，大字号：$brightness', (tester) async {
      await setGoldenViewport(tester, GoldenViewports.phone390x844);
      final theme = ThemeProvider(loadOnStart: false);
      addTearDown(theme.dispose);
      await theme.setBackgroundImage('morenbeijing.jpeg');
      await theme.setFrostedGlass(true);
      final palette = AppPalette.defaults(brightness).copyWith(
        background: const Color(0xffeef3fc),
        card: const Color(0xfffafbff),
        tagText: const Color(0xff735887),
        surfaceElevated: const Color(0xfffcfdff),
      );
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          theme: AppTheme.build(brightness: brightness, palette: palette),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!),
          home: const AboutAppScreen(),
        ),
      ));
      await tester.pumpAndSettle();
      final surfaces = tester.widgetList<AppCardSurface>(
        find.descendant(
            of: find.byType(AboutAppScreen),
            matching: find.byType(AppCardSurface)),
      );
      expect(
          surfaces
              .map((surface) => (surface.decoration as BoxDecoration).color),
          everyElement(palette.card));
      expect(find.text('版本 1.6.6'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        await tester.ensureVisible(find.text('加入群聊'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('加入群聊'));
        await tester.pumpAndSettle();
        expect(find.byType(AppDialog), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('关闭'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 32));
        expect(find.byType(AppDialog), findsOneWidget);
        await tester.pumpAndSettle();
        expect(find.byType(AppDialog), findsNothing);
        expect(find.byType(AboutAppScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('手动检查结果显示在关于页上方，关闭后保留页面：$brightness', (tester) async {
      await setGoldenViewport(tester, GoldenViewports.phone360x800);
      final coordinator = _NoUpdateCoordinator();
      addTearDown(coordinator.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppUpdateCoordinator>.value(
          value: coordinator,
          child: MaterialApp(
            theme: ThemeData(brightness: brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: Scaffold(
                body: Builder(
                    builder: (context) => TextButton(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                                builder: (_) => const AboutAppScreen()),
                          ),
                          child: const Text('打开关于'),
                        ))),
          ),
        ),
      );
      await tester.tap(find.text('打开关于'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('检查更新'));
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.bySubtype<AlertDialog>(), findsOneWidget);
      expect(find.text('当前已经是最新版本').hitTestable(), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(find.bySubtype<AlertDialog>(), findsNothing);
      expect(find.byType(AboutAppScreen), findsOneWidget);
      expect(find.text('检查更新').hitTestable(), findsOneWidget);
    });
  }

  testWidgets('联系作者展示三位作者并可复制掉分员邮箱', (tester) async {
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText =
              (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: AboutAppScreen(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('联系作者'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('联系作者'));
    await tester.pumpAndSettle();

    expect(find.text('纯合子'), findsOneWidget);
    expect(find.text('3170305904@qq.com'), findsOneWidget);
    expect(find.text('掉分员'), findsOneWidget);
    expect(find.text('2350016823@qq.com'), findsOneWidget);
    expect(find.text('Now'), findsOneWidget);
    expect(find.text('1517088507@qq.com'), findsOneWidget);

    await tester.tap(find.text('掉分员'));
    await tester.pumpAndSettle();

    expect(copiedText, '2350016823@qq.com');
    expect(find.text('邮箱已复制'), findsOneWidget);
  });

  testWidgets('联系作者可复制 Now 邮箱', (tester) async {
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText =
              (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(home: AboutAppScreen()),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('联系作者'));
    await tester.tap(find.text('联系作者'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Now'));
    await tester.pumpAndSettle();

    expect(copiedText, '1517088507@qq.com');
    expect(find.text('邮箱已复制'), findsOneWidget);
  });
}
