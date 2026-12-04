import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:html/dom.dart' as html_dom;
import 'package:html/parser.dart' as html;
import 'package:path_provider/path_provider.dart';
import 'package:timetable/campus_theme.dart';
import 'package:timetable/timetable_core.dart'
    show scheduleSectionStarts, scheduleSectionEnds;

import '../../glass_dock.dart';
import '../../ios.dart';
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
  final profiles = all.entries
      .where(
        (e) => entry == null
            ? e.key.startsWith(prefix)
            : e.key == _profileKey(term, entry),
      )
      .toList();
  for (final item in profiles) {
    await platform.invokeMethod('forgetProfile', item.value);
    await _vault.delete(key: item.key);
  }
}

/// 列表排序：已验证、有脚本、暂不支持。
const _statusOrder = ['synthetic', 'script', 'unsupported'];
const _customAdapters = {
  '正方': 'wenhua_01.js',
  '强智': 'hynu_01.js',
  '青果': 'hait.js',
  '乘方': 'zmu.js',
};

class SchoolDirectory extends StatefulWidget {
  const SchoolDirectory(
    this.store, {
    super.key,
    required this.query,
    this.onImported,
    this.onImportFile,
    this.bottomInset = 0,
  });
  final WorkspaceStore store;

  /// 搜索词来自底栏的搜索框，本页只按它筛选。
  final TextEditingController query;

  /// 导入写入后回到课表；为空时只停在本页。
  final VoidCallback? onImported;
  final VoidCallback? onImportFile;
  final double bottomInset;
  @override
  State<SchoolDirectory> createState() => _DirectoryState();
}

class _DirectoryState extends State<SchoolDirectory> {
  late final catalog = DefaultAssetBundle.of(context)
      .loadString('assets/schools.json')
      .then(
        (s) => (jsonDecode(s) as List).cast<Json>()
          ..sort((a, b) {
            final status = _statusOrder
                .indexOf(a['status'])
                .compareTo(_statusOrder.indexOf(b['status']));
            return status != 0
                ? status
                : (a['title'] as String).compareTo(b['title']);
          }),
      );
  String search = '';
  bool opening = false;

  @override
  void initState() {
    super.initState();
    widget.query.addListener(filter);
  }

  @override
  void dispose() {
    widget.query.removeListener(filter);
    super.dispose();
  }

  void filter() {
    // 拼音还没上屏时不按拼音字母筛选，免得列表闪成「未收录」。
    if (widget.query.value.isComposingRangeValid) return;
    final text = widget.query.text.trim().toLowerCase();
    if (text != search) setState(() => search = text);
  }

  Future<void> choose(Json row) async {
    if (opening || row['status'] == 'unsupported') return;
    final revision = widget.store.revision;
    setState(() => opening = true);
    try {
      final profile = await _profile(widget.store.book.active, row['id']);
      if (!mounted || revision != widget.store.revision) return;
      final capture = await Navigator.push<(ImportDraft, int)>(
        context,
        MaterialPageRoute(
          builder: (_) => CapturePage(row, profile, widget.store, revision),
        ),
      );
      if (!mounted || capture == null || widget.store.revision != capture.$2) {
        return;
      }
      final saved = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => ImportPreview(capture.$1, widget.store, capture.$2),
        ),
      );
      if (mounted && saved == true) widget.onImported?.call();
    } catch (_) {
      if (mounted) showDockToast(context, '无法打开学校连接，请重试');
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  Future<void> editSchool([Json? old]) async {
    if (opening) return;
    final stamp = widget.store.revision;
    final row = await Navigator.push<Json>(
      context,
      MaterialPageRoute(builder: (_) => _CustomSchoolForm(old)),
    );
    if (!mounted || row == null || stamp != widget.store.revision) return;
    setState(() => opening = true);
    var saved = false;
    try {
      if (old != null &&
          (old['url'] != row['url'] || old['script'] != row['script'])) {
        for (final term in widget.store.book.tables) {
          await forgetSchool(term, entry: old['id'] as String);
        }
      }
      await widget.store.change((book) {
        final schools = book.customSchools;
        if (old == null) {
          schools.insert(0, row);
        } else {
          schools[schools.indexWhere((item) => item['id'] == old['id'])] = row;
        }
      }, expected: stamp);
      saved = true;
    } catch (_) {
      if (mounted) showDockToast(context, '自定义学校保存失败，请重试');
    } finally {
      if (mounted) setState(() => opening = false);
    }
    if (mounted && saved && old == null) await choose(row);
  }

  Future<void> schoolActions(Json row) async {
    if (opening) return;
    final stamp = widget.store.revision;
    final action = await showIosActions(
      context,
      title: row['school'] as String,
      actions: ['编辑', '删除'],
      destructive: {'删除'},
    );
    if (!mounted || stamp != widget.store.revision) return;
    if (action == '编辑') {
      await editSchool(row);
    } else if (action == '删除') {
      setState(() => opening = true);
      try {
        for (final term in widget.store.book.tables) {
          await forgetSchool(term, entry: row['id'] as String);
        }
        await widget.store.change((book) {
          book.customSchools.removeWhere((item) => item['id'] == row['id']);
        }, expected: stamp);
      } catch (_) {
        if (mounted) showDockToast(context, '自定义学校删除失败，请重试');
      } finally {
        if (mounted) setState(() => opening = false);
      }
    }
  }

  IosRow customEntry() => IosRow(
    icon: Icons.link_rounded,
    tint: const Color(0xFF007AFF),
    title: '用教务网址导入',
    subtitle: '学校未收录或换了网址',
    enabled: !opening,
    onTap: editSchool,
  );

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    return ColoredBox(
      color: ios.page,
      child: FutureBuilder<List<Json>>(
        future: catalog,
        builder: (context, s) {
          final list = s.data == null
              ? null
              : [...widget.store.book.customSchools, ...s.data!]
                    .where(
                      (r) =>
                          '${r["school"]} ${r["title"]} ${r["family"] ?? ""} ${r["id"]} ${r["aliases"] ?? ""}'
                              .toLowerCase()
                              .contains(search),
                    )
                    .toList();
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const IosLargeTitle('导入'),
                    if (search.isEmpty && list?.isEmpty != true)
                      IosGroup(
                        header: '其他方式',
                        children: [
                          if (widget.onImportFile case final pick?)
                            IosRow(
                              icon: Icons.description_rounded,
                              tint: const Color(0xFFFF9F0A),
                              title: '从文件导入',
                              subtitle: '课表文件 · 课表存档',
                              onTap: pick,
                            ),
                          customEntry(),
                        ],
                      ),
                    if (list != null && list.isNotEmpty)
                      IosHeader(
                        search.isEmpty
                            ? '学校与教务 · ${list.length} 所'
                            : '找到 ${list.length} 个',
                      ),
                  ],
                ),
              ),
              if (s.hasError)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: Text('学校目录读取失败，请重新打开')),
                )
              else if (list == null)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CupertinoActivityIndicator()),
                )
              else if (list.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: CampusStateCard(
                      icon: Icons.search_off_rounded,
                      title: '未收录此学校',
                      message: '可以先用教务网址导入，或到「课表」点＋手动添加',
                      actions: [
                        TextButton.icon(
                          onPressed: opening ? null : editSchool,
                          icon: const Icon(Icons.link_rounded),
                          label: const Text('用教务网址导入'),
                        ),
                        if (widget.onImportFile case final pick?)
                          TextButton(
                            onPressed: pick,
                            child: const Text('从文件导入'),
                          ),
                      ],
                    ),
                  ),
                )
              else ...[
                SliverList.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final row = list[i];
                    final cell = _SchoolRow(
                      row,
                      first: i == 0,
                      last: i == list.length - 1,
                      busy: opening,
                      onTap: () => choose(row),
                    );
                    if (row['source'] != 'custom') return cell;
                    return Semantics(
                      customSemanticsActions: {
                        const CustomSemanticsAction(label: '编辑或删除'): () =>
                            schoolActions(row),
                      },
                      child: Dismissible(
                        key: ValueKey(row['id']),
                        direction: opening
                            ? DismissDirection.none
                            : DismissDirection.endToStart,
                        background: const Padding(
                          padding: EdgeInsets.only(right: 24),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Icon(Icons.more_horiz),
                          ),
                        ),
                        confirmDismiss: (_) async {
                          unawaited(schoolActions(row));
                          return false;
                        },
                        child: cell,
                      ),
                    );
                  },
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: IosGroup(children: [customEntry()]),
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: SizedBox(height: widget.bottomInset + 12),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CustomSchoolForm extends StatefulWidget {
  const _CustomSchoolForm(this.old);
  final Json? old;

  @override
  State<_CustomSchoolForm> createState() => _CustomSchoolFormState();
}

class _CustomSchoolFormState extends State<_CustomSchoolForm> {
  late final name = TextEditingController(
    text: widget.old?['school'] as String?,
  );
  late final address = TextEditingController(
    text: widget.old?['url'] as String?,
  );
  late String family =
      widget.old?['family'] as String? ?? _customAdapters.keys.first;
  String? error;

  @override
  void dispose() {
    name.dispose();
    address.dispose();
    super.dispose();
  }

  void submit() {
    final school = name.text.trim();
    final uri = Uri.tryParse(address.text.trim());
    final String? problem;
    if (school.isEmpty) {
      problem = '请填写学校名称';
    } else if (uri?.scheme == 'http') {
      problem = '这个教务只支持 http，暂时不能导入。可以把网址发给我们收录';
    } else if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      problem = '请填写以 https:// 开头的教务网址';
    } else {
      final old = widget.old, script = _customAdapters[family]!;
      final url = uri.toString();
      Navigator.pop(context, <String, dynamic>{
        'id': old?['id'] ?? 'custom/${localId()}',
        'source': 'custom',
        'status': 'script',
        'school': school,
        'title': school,
        'family': family,
        'url': url,
        'script': script,
        'origins': old?['url'] == url && old?['script'] == script
            ? old!['origins']
            : [uri.origin],
        'captureOrigins': [uri.origin],
        'askOrigins': true,
      });
      return;
    }
    setState(() => error = problem);
  }

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    const fieldPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 7);
    final labelStyle = TextStyle(
      fontSize: 16.5,
      height: 1.25,
      color: Theme.of(context).colorScheme.onSurface,
    );
    return Scaffold(
      backgroundColor: ios.page,
      appBar: AppBar(
        title: Text(widget.old == null ? '用教务网址导入' : '编辑自定义学校'),
        backgroundColor: ios.page,
        actions: [
          IosTextButton(widget.old == null ? '继续' : '保存', onPressed: submit),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          IosGroup(
            footer: '账号和密码只在学校教务网页里填写',
            children: [
              CupertinoTextFormFieldRow(
                controller: name,
                prefix: Text('学校名称', style: labelStyle),
                padding: fieldPadding,
                textAlign: TextAlign.end,
                textInputAction: TextInputAction.next,
              ),
              CupertinoTextFormFieldRow(
                controller: address,
                prefix: Text('教务网址', style: labelStyle),
                placeholder: 'https://jwxt.example.edu.cn',
                padding: fieldPadding,
                textAlign: TextAlign.end,
                keyboardType: TextInputType.url,
                autocorrect: false,
              ),
              IosRow(
                title: '教务类型',
                trailing: Text(family),
                chevron: true,
                onTap: () async {
                  final picked = await showIosActions(
                    context,
                    title: '教务类型',
                    actions: _customAdapters.keys.toList(),
                    selected: family,
                  );
                  if (mounted && picked != null) {
                    setState(() => family = picked);
                  }
                },
              ),
            ],
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

/// 学校目录里的一行；整列学校按一个圆角分组画，首尾行带圆角。
class _SchoolRow extends StatelessWidget {
  const _SchoolRow(
    this.r, {
    required this.first,
    required this.last,
    required this.busy,
    required this.onTap,
  });
  final Json r;
  final bool first, last, busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context), enabled = r['status'] != 'unsupported';
    const radius = Radius.circular(iosCellRadius);
    final school = r['school'] as String, family = r['family'] as String?;
    final system = (r['title'] as String).replaceFirst(school, '').trim();
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: ios.cell,
        borderRadius: BorderRadius.vertical(
          top: first ? radius : Radius.zero,
          bottom: last ? radius : Radius.zero,
        ),
      ),
      child: Column(
        children: [
          if (!first)
            Padding(
              padding: const EdgeInsets.only(left: 66),
              child: Divider(height: .5, thickness: .5, color: ios.separator),
            ),
          IosRow(
            leading: _SchoolBadge(
              school,
              r['url'] as String,
              localOnly: r['source'] == 'custom',
            ),
            title: school,
            subtitle: [
              if (!enabled) '暂不支持 · ${r['reason']}',
              if (r['source'] == 'custom') '自定义',
              system.isEmpty ? '教务系统' : system,
              ?family,
            ].join(' · '),
            trailing: r['status'] == 'synthetic'
                ? Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF34C759).withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Text(
                      '已验证',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF24A148),
                      ),
                    ),
                  )
                : null,
            chevron: enabled,
            enabled: enabled && !busy,
            onTap: onTap,
          ),
        ],
      ),
    );
  }
}

/// 学校官网图标（多数是校徽），按域名缓存在本机缓存目录；空文件表示官网没有。
final _badges = <String, Future<Uint8List?>>{};

Future<Uint8List?> _schoolBadge(String domain) => _badges[domain] ??= () async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final dir = await getApplicationCacheDirectory();
    final file = File('${dir.path}/school-icons/$domain');
    if (!await file.exists()) {
      final bytes = await _fetchBadge(client, Uri.https('www.$domain', '/'));
      await file.create(recursive: true);
      await file.writeAsBytes(bytes ?? Uint8List(0));
    }
    final bytes = await file.readAsBytes();
    return bytes.isEmpty ? null : bytes;
  } catch (_) {
    // 断网等临时失败不记缓存，下次再取。
    _badges.remove(domain);
    return null;
  } finally {
    client.close();
  }
}();

/// 先找首页 <link rel="…icon"> 声明的图标（apple-touch-icon、尺寸大的优先），
/// 多数学校的 /favicon.ico 并不存在，最后才试它。
Future<Uint8List?> _fetchBadge(HttpClient client, Uri home) async {
  Future<Uint8List?> image(Uri uri) async {
    final response = await (await client.getUrl(uri)).close();
    if (response.statusCode != 200 ||
        response.headers.contentType?.primaryType == 'text') {
      await response.drain<void>();
      return null;
    }
    return consolidateHttpClientResponseBytes(response);
  }

  final fallback = home.resolve('/favicon.ico');
  final page = await (await client.getUrl(home)).close();
  if (page.statusCode != 200) {
    await page.drain<void>();
    return image(fallback);
  }
  // 只读 <link> 标签，按 latin1 解码即可，不管页面是 UTF-8 还是 GBK。
  final links = html
      .parse(latin1.decode(await consolidateHttpClientResponseBytes(page)))
      .querySelectorAll('link')
      .where((l) => (l.attributes['rel'] ?? '').contains('icon'))
      .toList();
  int rank(html_dom.Element l) =>
      ((l.attributes['rel'] ?? '').contains('apple') ? 10000 : 0) +
      (int.tryParse(
            RegExp(r'\d+').stringMatch(l.attributes['sizes'] ?? '') ?? '',
          ) ??
          0);
  links.sort((a, b) => rank(b) - rank(a));
  for (final l in links) {
    final href = l.attributes['href'];
    if (href == null || href.isEmpty) continue;
    final bytes = await image(home.resolve(href.trim()));
    if (bytes != null) return bytes;
  }
  return image(fallback);
}

/// 随 App 打包的校徽，优先于官网图标。
const _bundledBadges = {'sylu.edu.cn': 'assets/badges/sylu.png'};

/// 圆形校徽；取不到时用学校首字做成圆形印章。
class _SchoolBadge extends StatelessWidget {
  const _SchoolBadge(this.school, this.url, {required this.localOnly});
  final String school, url;
  final bool localOnly;

  static const _inks = [
    Color(0xFF1F4E8C),
    Color(0xFF5B2C83),
    Color(0xFFA3262A),
    Color(0xFF1E5E9E),
    Color(0xFF7A1F2B),
    Color(0xFF1E6B4A),
    Color(0xFF24457A),
  ];

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    final labels = Uri.parse(url).host.split('.');
    final keep = labels.length > 2 && labels.last == 'cn' ? 3 : 2;
    final domain = labels.skip(labels.length - keep).join('.');
    final asset = _bundledBadges[domain];
    final ink = _inks[school.codeUnits.fold(0, (a, b) => a + b) % _inks.length];
    final seal = Container(
      margin: const EdgeInsets.all(3),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: ink, width: .8),
      ),
      child: Text(
        school.characters.first,
        style: TextStyle(
          fontFamily: 'serif',
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: ink,
          height: 1.1,
        ),
      ),
    );
    return ExcludeSemantics(
      child: Container(
        width: 38,
        height: 38,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white,
          border: Border.all(color: ios.separator, width: .5),
        ),
        child: asset != null
            ? Image.asset(asset, fit: BoxFit.cover)
            : localOnly
            ? seal
            : FutureBuilder(
                future: _schoolBadge(domain),
                builder: (context, snapshot) => snapshot.data == null
                    ? seal
                    : Padding(
                        padding: const EdgeInsets.all(4),
                        child: Image.memory(
                          snapshot.data!,
                          cacheWidth: 96,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.medium,
                          errorBuilder: (_, _, _) => seal,
                        ),
                      ),
              ),
      ),
    );
  }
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
          if (entry['useDefaultPeriods'] == true)
            'periods': [
              for (var i = 0; i < scheduleSectionStarts.length; i++)
                [scheduleSectionStarts[i], scheduleSectionEnds[i]],
            ],
        }),
      )
      .replaceFirst('__ADAPTER__', adapter);
}

class _CaptureState extends State<CapturePage> {
  MethodChannel? channel;
  late int revision = widget.revision;
  String? pageOrigin, error;
  bool? pageLoadFailure;
  int generation = 0;
  bool working = false;
  bool waitingForLogin = false;
  bool current(int gen) =>
      mounted && gen == generation && widget.store.revision == revision;
  Future<void> askOrigin(String origin) async {
    final gen = generation;
    if (!current(gen)) return;
    final approved = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('教务要跳转到 ${Uri.parse(origin).authority} 登录，允许吗？'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('拒绝'),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('允许'),
          ),
        ],
      ),
    );
    if (approved != true || !current(gen)) return;
    try {
      final stamp = revision;
      await widget.store.change((book) {
        final school = book.customSchools.firstWhere(
          (entry) => entry['id'] == widget.entry['id'],
        );
        school['origins'] = [...school['origins'] as List, origin];
      }, expected: stamp);
      revision = stamp + 1;
      if (current(gen)) await channel!.invokeMethod('allowOrigin', origin);
    } catch (_) {
      if (current(gen)) setState(() => error = '无法保存认证网址，请重试');
    }
  }

  void bind(int id) {
    channel = MethodChannel('guga/school/$id')
      ..setMethodCallHandler((call) async {
        if (!mounted) return;
        if (call.method == 'askOrigin' && widget.entry['askOrigins'] == true) {
          await askOrigin((call.arguments as Map)['origin'] as String);
          return;
        }
        setState(() {
          if (call.method == 'loading') {
            generation++;
            working = false;
            error = null;
            pageOrigin = null;
            pageLoadFailure = null;
          }
          if (call.method == 'page') pageOrigin = call.arguments as String?;
          if (call.method == 'error') {
            generation++;
            working = false;
            error = call.arguments as String?;
          }
          if (call.method == 'pageLoadError') {
            generation++;
            working = false;
            pageLoadFailure = call.arguments == true;
          }
        });
      });
    if (widget.entry['askOrigins'] == true) {
      unawaited(channel!.invokeMethod<void>('start'));
    }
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
                      CampusPanel(
                        child: CampusRow(
                          title: v.toString(),
                          trailing: i == q['value']
                              ? const Icon(Icons.check_rounded)
                              : null,
                          onTap: () => Navigator.pop(ctx, i),
                        ),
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

  void reload() {
    setState(() {
      pageLoadFailure = null;
      error = null;
    });
    channel?.invokeMethod('reload');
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
          if (mounted && current(gen)) {
            Navigator.pop(context, (draft, revision));
          }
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
    final ios = IosColors.of(context), scheme = Theme.of(context).colorScheme;
    final origin =
        pageOrigin ?? Uri.parse(widget.entry['url'] as String).origin;
    final big = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(50),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
    );
    return Scaffold(
      backgroundColor: ios.page,
      appBar: AppBar(
        title: Text(widget.entry['school']),
        centerTitle: true,
        backgroundColor: ios.page,
        scrolledUnderElevation: 0,
        actions: [
          if (pageLoadFailure == null)
            IconButton(
              tooltip: '返回上一网页',
              icon: const Icon(Icons.chevron_left_rounded, size: 30),
              onPressed: () => channel?.invokeMethod('back'),
            ),
          IconButton(
            tooltip: '重新打开学校',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: reload,
          ),
        ],
      ),
      body: Column(
        children: [
          if (pageLoadFailure == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_rounded, size: 13, color: ios.secondary),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          Uri.parse(origin).host,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: ios.secondary),
                        ),
                      ),
                    ],
                  ),
                  if (widget.entry['accessNote'] case final String note)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        note,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: ios.secondary),
                      ),
                    ),
                ],
              ),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                error!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: scheme.error),
              ),
            ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Offstage(
                  offstage: pageLoadFailure != null,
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
                if (pageLoadFailure case final bool connectivity)
                  ColoredBox(
                    color: ios.page,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(40, 0, 40, 80),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: ios.cell,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.cloud_off_rounded,
                                size: 34,
                                color: ios.secondary,
                              ),
                            ),
                            const SizedBox(height: 18),
                            const Text(
                              '学校页面打不开',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              connectivity
                                  ? '这所学校的教务系统可能只允许校内访问，连上校园网或学校 VPN 后再试。'
                                  : '暂时无法打开学校页面，请稍后重试。',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15,
                                height: 1.45,
                                color: ios.secondary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              Uri.parse(origin).host,
                              style: TextStyle(
                                fontSize: 13,
                                color: ios.secondary.withValues(alpha: .8),
                              ),
                            ),
                            const SizedBox(height: 24),
                            FilledButton(
                              onPressed: reload,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(140, 46),
                                shape: const StadiumBorder(),
                                textStyle: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (pageLoadFailure == null)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  style: big,
                  onPressed: channel == null || working ? null : collect,
                  icon: const Icon(Icons.table_view_rounded),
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
