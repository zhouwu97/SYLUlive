import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:timetable/timetable.dart' show CourseColorSlots;
import 'accent.dart';
import 'appearance_page.dart' show wallpaperCoursePalette;
import 'features/workspaces/workspace.dart';
import 'platform/projection.dart' show timetableRequests;
import 'schedule_page.dart';
import 'theme_reveal.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GugaApp());
}

class GugaApp extends StatefulWidget {
  const GugaApp({super.key, this.store});
  final WorkspaceStore? store;
  @override
  State<GugaApp> createState() => _GugaAppState();
}

class _GugaAppState extends State<GugaApp> {
  final navigator = GlobalKey<NavigatorState>();
  static const links = MethodChannel('guga/navigation');
  @override
  void initState() {
    super.initState();
    links.setMethodCallHandler((call) async {
      if (call.method == 'timetable') {
        navigator.currentState?.popUntil((r) => r.isFirst);
        timetableRequests.value++;
      }
    });
  }

  @override
  void dispose() {
    store?.removeListener(restyle);
    links.setMethodCallHandler(null);
    super.dispose();
  }

  late Future<WorkspaceStore> load = open();
  WorkspaceStore? store;

  Future<WorkspaceStore> open() async {
    final value = widget.store ?? await WorkspaceStore.open();
    if (!identical(store, value)) {
      store?.removeListener(restyle);
      store = value..addListener(restyle);
      if (mounted) setState(() {});
    }
    return value;
  }

  void restyle() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final accent = GugaAccent.parse(store?.book.accent);
    return MaterialApp(
      navigatorKey: navigator,
      title: '咕嘎课程表',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      theme: accent.theme(
        Brightness.light,
        coursePalette: wallpaperCoursePalette(
          store?.book.active,
          Brightness.light,
        ),
      ),
      darkTheme: accent.theme(Brightness.dark),
      themeMode: switch (store?.book.theme) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      // 课程详情等弹层在 Navigator 之上，颜色槽位要包在整个 App 外层。
      // 深浅色切换的揭开动画也盖在弹层之上。
      builder: (context, child) => ThemeReveal(
        child: CourseColorSlots(
          slots: store?.book.active.colors ?? const {},
          child: child!,
        ),
      ),
      home: FutureBuilder<WorkspaceStore>(
        future: load,
        builder: (context, snapshot) {
          if (snapshot.hasData) return SchedulePage(snapshot.requireData);
          return Scaffold(
            body: Center(
              child: snapshot.hasError
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('本机课表读取失败，原文件已保留'),
                        TextButton(
                          onPressed: () =>
                              setState(() => load = WorkspaceStore.open()),
                          child: const Text('重试'),
                        ),
                      ],
                    )
                  : const CircularProgressIndicator(),
            ),
          );
        },
      ),
    );
  }
}
