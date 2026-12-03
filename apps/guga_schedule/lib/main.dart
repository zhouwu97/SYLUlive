import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'features/workspaces/workspace.dart';
import 'schedule_page.dart';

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
      }
    });
  }

  @override
  void dispose() {
    links.setMethodCallHandler(null);
    super.dispose();
  }

  late Future<WorkspaceStore> load = widget.store == null
      ? WorkspaceStore.open()
      : Future.value(widget.store!);
  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigator,
    title: '咕嘎课程表',
    debugShowCheckedModeBanner: false,
    locale: const Locale('zh', 'CN'),
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('zh', 'CN')],
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff46766a),
      useMaterial3: true,
    ),
    darkTheme: ThemeData(
      colorSchemeSeed: const Color(0xff78ad9f),
      brightness: Brightness.dark,
      useMaterial3: true,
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
