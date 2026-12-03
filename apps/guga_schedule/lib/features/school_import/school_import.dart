import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../workspaces/workspace.dart';
import 'import_draft.dart';
import 'preview.dart';

const platform = MethodChannel('guga/platform');
const _vault = FlutterSecureStorage(
  aOptions: AndroidOptions(encryptedSharedPreferences: true),
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  ),
);

String _profileKey(LocalTerm term, String entry) =>
    'school.${term.workspace}.${term.id}.$entry';

Future<String> _profile(LocalTerm term, String entry) async {
  final key = _profileKey(term, entry);
  final saved = await _vault.read(key: key);
  if (saved != null) return saved;
  final profile = localId();
  await _vault.write(key: key, value: profile);
  return profile;
}

Future<void> forgetSchool(LocalTerm term, {String? entry}) async {
  final all = await _vault.readAll();
  final prefix = _profileKey(term, '');
  for (final item in all.entries.where(
    (e) => entry == null
        ? e.key.startsWith(prefix)
        : e.key == _profileKey(term, entry),
  )) {
    await platform.invokeMethod('forgetProfile', item.value);
    await _vault.delete(key: item.key);
  }
}

const _schoolStatuses = {
  'synthetic': '已合成验证',
  'script': '有适配脚本·待实测',
  'unsupported': '暂不支持',
};

class SchoolDirectory extends StatefulWidget {
  const SchoolDirectory(this.store, {super.key});
  final WorkspaceStore store;
  @override
  State<SchoolDirectory> createState() => _DirectoryState();
}

class _DirectoryState extends State<SchoolDirectory> {
  late final catalog = DefaultAssetBundle.of(context)
      .loadString('assets/schools.json')
      .then(
        (s) => (jsonDecode(s) as List).cast<Json>()
          ..sort((a, b) {
            final order = _schoolStatuses.keys.toList();
            final status = order
                .indexOf(a['status'])
                .compareTo(order.indexOf(b['status']));
            return status != 0
                ? status
                : (a['title'] as String).compareTo(b['title']);
          }),
      );
  String search = '';
  bool opening = false;
  Future<void> choose(Json row) async {
    if (opening || row['status'] == 'unsupported') return;
    final revision = widget.store.revision;
    setState(() => opening = true);
    try {
      final profile = await _profile(widget.store.book.active, row['id']);
      if (!mounted || revision != widget.store.revision) return;
      final draft = await Navigator.push<ImportDraft>(
        context,
        MaterialPageRoute(
          builder: (_) => CapturePage(row, profile, widget.store, revision),
        ),
      );
      if (!mounted || draft == null || widget.store.revision != revision) {
        return;
      }
      final saved = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => ImportPreview(draft, widget.store, revision),
        ),
      );
      if (mounted && saved == true) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法打开学校连接，请重试')));
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('学校与教务')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '搜索学校、教务系统',
              border: OutlineInputBorder(),
            ),
            onChanged: (s) => setState(() => search = s.trim().toLowerCase()),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Text('部分学校需要校园网或 VPN。请在学校页面完成本人登录、验证码和统一认证。'),
        ),
        Expanded(
          child: FutureBuilder<List<Json>>(
            future: catalog,
            builder: (context, s) {
              if (s.hasError) {
                return const Center(child: Text('学校目录读取失败，请重新打开'));
              }
              if (!s.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final list = s.data!
                  .where(
                    (r) =>
                        '${r["school"]} ${r["title"]} ${r["family"] ?? ""} ${r["id"]}'
                            .toLowerCase()
                            .contains(search),
                  )
                  .toList();
              if (list.isEmpty) {
                return const Center(child: Text('未收录此学校，可返回手动添加或导入文件'));
              }
              return ListView.builder(
                itemCount: list.length,
                itemBuilder: (context, i) {
                  final r = list[i], enabled = r['status'] != 'unsupported';
                  return ListTile(
                    title: Text(r['title']),
                    subtitle: Text(
                      [
                        r['family'],
                        _schoolStatuses[r['status']],
                        if (!enabled) r['reason'],
                      ].join(' · '),
                    ),
                    enabled: enabled && !opening,
                    trailing: enabled ? const Icon(Icons.chevron_right) : null,
                    onTap: () => choose(r),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}

class CapturePage extends StatefulWidget {
  const CapturePage(
    this.entry,
    this.profile,
    this.store,
    this.revision, {
    super.key,
  });
  final Json entry;
  final String profile;
  final WorkspaceStore store;
  final int revision;
  @override
  State<CapturePage> createState() => _CaptureState();
}

String captureScript(
  String bridge,
  String adapter,
  Json entry,
  String token,
  String origin,
) {
  return bridge
      .replaceFirst('__TOKEN__', jsonEncode(token))
      .replaceFirst('__ORIGIN__', jsonEncode(origin))
      .replaceFirst(
        '__OPTIONS__',
        jsonEncode({
          for (final key in [
            'prepareSelection',
            'delayMs',
            'periods',
            'semesterStart',
            'weekCount',
          ])
            if (entry.containsKey(key)) key: entry[key],
        }),
      )
      .replaceFirst('__ADAPTER__', adapter);
}

class _CaptureState extends State<CapturePage> {
  MethodChannel? channel;
  String? pageOrigin, error;
  int generation = 0;
  bool working = false;
  bool waitingForLogin = false;
  bool current(int gen) =>
      mounted && gen == generation && widget.store.revision == widget.revision;
  void bind(int id) {
    channel = MethodChannel('guga/school/$id')
      ..setMethodCallHandler((call) async {
        if (!mounted) return;
        setState(() {
          if (call.method == 'loading') {
            generation++;
            working = false;
            error = null;
            pageOrigin = null;
          }
          if (call.method == 'page') pageOrigin = call.arguments as String?;
          if (call.method == 'error') {
            generation++;
            working = false;
            error = call.arguments as String?;
          }
        });
      });
    if (mounted) setState(() {});
  }

  Future<Object?> ask(Json q) async {
    String input = q['value']?.toString() ?? '';
    final kind = q['kind'];
    return showDialog<Object>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(q['title'].toString()),
        content: kind == 'select'
            ? SizedBox(
                width: 320,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final (i, v) in (q['message'] as List).indexed)
                      ListTile(
                        title: Text(v.toString()),
                        selected: i == q['value'],
                        onTap: () => Navigator.pop(ctx, i),
                      ),
                  ],
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(q['message'].toString()),
                  if (kind == 'input')
                    TextFormField(
                      initialValue: input,
                      autofocus: true,
                      decoration: InputDecoration(
                        errorText: q['error'] as String?,
                      ),
                      onChanged: (v) => input = v,
                    ),
                ],
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          if (kind != 'select')
            FilledButton(
              onPressed: () =>
                  Navigator.pop(ctx, kind == 'input' ? input : true),
              child: Text(
                kind == 'alert' ? (q['value']?.toString() ?? '确定') : '确定',
              ),
            ),
        ],
      ),
    );
  }

  Future<void> collect() async {
    if (working || channel == null) return;
    final gen = ++generation, token = localId(), entry = widget.entry;
    final assets = DefaultAssetBundle.of(context);
    setState(() {
      working = true;
      waitingForLogin = false;
      error = null;
    });
    try {
      final origin = await channel!.invokeMethod<String>('origin');
      if (!current(gen)) return;
      if (origin == null ||
          !(entry['captureOrigins'] as List).contains(origin)) {
        throw const FormatException('请先登录并进入学校课表页面');
      }
      final guard =
          'location.origin===${jsonEncode(origin)} && globalThis.__gugaCapture?.token===${jsonEncode(token)}';
      final bridge = await assets.loadString('assets/adapters/bridge.js');
      final script = await assets.loadString(
        'assets/adapters/${entry["script"]}',
      );
      if (!current(gen)) return;
      final started = await channel!.invokeMethod<String>(
        'evaluate',
        captureScript(bridge, script, entry, token, origin),
      );
      if (started != 'true' && started != '1') {
        throw const FormatException('请先登录并打开本人课表页面');
      }
      var idle = 0, toastId = 0;
      while (current(gen) && idle++ < 200) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (!current(gen)) return;
        final value = await channel!.invokeMethod<String>(
          'evaluate',
          '$guard ? JSON.stringify({result:__gugaCapture.result,question:__gugaCapture.question,toast:__gugaCapture.toast,waitingForLogin:__gugaCapture.waitingForLogin}) : null',
        );
        if (!current(gen)) return;
        if (value == null) throw const FormatException('页面已变化，请重新采集');
        final state = jsonDecode(value) as Json;
        final waiting = state['waitingForLogin'] == true;
        if (waiting) idle = 0;
        if (waitingForLogin != waiting) {
          setState(() => waitingForLogin = waiting);
        }
        if (state['result'] != null) {
          final draft = ImportDraft.capture(
            state['result'],
            widget.store.book.active,
            entry['title'],
            school: entry['id'],
          );
          if (mounted && current(gen)) Navigator.pop(context, draft);
          return;
        }
        final toast = state['toast'];
        if (mounted &&
            toast is Json &&
            toast['id'] != toastId &&
            current(gen)) {
          toastId = toast['id'] as int;
          ScaffoldMessenger.of(context)
            ..removeCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(toast['message']),
                duration: const Duration(seconds: 2),
              ),
            );
        }
        if (state['question'] is Json) {
          if (!current(gen)) return;
          final q = state['question'] as Json, answer = await ask(q);
          if (!current(gen)) return;
          final input = jsonEncode(answer);
          await channel!.invokeMethod(
            'evaluate',
            '$guard && __gugaCapture.question?.id===${jsonEncode(q["id"])} && (__gugaCapture.answer($input),true)',
          );
          idle = 0;
        }
      }
      if (current(gen)) throw const FormatException('学校请求超时，请检查网络后重试');
    } on FormatException catch (e) {
      if (current(gen)) setState(() => error = e.message);
    } catch (_) {
      if (current(gen)) setState(() => error = '采集失败，请确认登录状态、课表页面和校园网后重试');
    } finally {
      if (current(gen)) setState(() => working = false);
    }
  }

  @override
  void dispose() {
    generation++;
    channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = {...widget.entry, 'profile': widget.profile};
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.entry['school']),
        actions: [
          IconButton(
            tooltip: '返回上一网页',
            icon: const Icon(Icons.arrow_back_ios),
            onPressed: () => channel?.invokeMethod('back'),
          ),
          IconButton(
            tooltip: '重新打开学校',
            icon: const Icon(Icons.refresh),
            onPressed: () => channel?.invokeMethod('reload'),
          ),
        ],
      ),
      body: Column(
        children: [
          Text(pageOrigin ?? Uri.parse(widget.entry['url']).origin),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(
            child: Platform.isIOS
                ? UiKitView(
                    viewType: 'guga/school',
                    creationParams: p,
                    creationParamsCodec: const StandardMessageCodec(),
                    onPlatformViewCreated: bind,
                  )
                : AndroidView(
                    viewType: 'guga/school',
                    creationParams: p,
                    creationParamsCodec: const StandardMessageCodec(),
                    onPlatformViewCreated: bind,
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: FilledButton.icon(
                onPressed: channel == null || working ? null : collect,
                icon: const Icon(Icons.table_view),
                label: Text(switch ((working, waitingForLogin)) {
                  (false, _) => '采集本人课表',
                  (true, true) => '等待本人登录…',
                  (true, false) => '正在采集…',
                }),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
