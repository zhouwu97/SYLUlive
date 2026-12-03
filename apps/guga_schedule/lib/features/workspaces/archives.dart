import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../platform/projection.dart';
import 'transfer.dart';
import 'workspace.dart';

/// 课表存档：每份存档是一个文件，放在
/// Android「下载/咕嘎课程表」、iOS「文件 › 我的 iPhone › 咕嘎课程表」。
/// 卸载 App 也不会丢；文件里有课程、教室和老师，不含学校账号。
class ScheduleArchive {
  const ScheduleArchive(this.uri, this.file, this.modified, this.text);
  final String uri, file;
  final DateTime modified;
  final String? text;

  /// 列表标题用文件名：和文件管理器里看到的一致，拷来的同名课表也分得开。
  String get title => file.replaceFirst(RegExp(r'(\.guga)?\.json$'), '');

  /// 文件内容里记的学期和课程数；读不出来时为空。
  ({String term, int courses})? get summary {
    try {
      final table = (jsonDecode(text!) as Map)['table'] as Map;
      return (
        term: table['term'] as String? ?? '',
        courses: (table['courses'] as List).length,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 存档文件夹的当前状态。Android 10+ 未授权时只看得到本次安装写的存档，
/// [needsGrant] 为真时页面给出「读取文件夹里的其它存档」入口。
typedef ArchiveFolder = ({List<ScheduleArchive> files, bool needsGrant});

const archiveFolder = '咕嘎课程表';
const _suffix = '.guga.json';

bool get _android => defaultTargetPlatform == TargetPlatform.android;

Future<Directory> _iosFolder() async => Directory(
  '${(await getApplicationDocumentsDirectory()).path}/$archiveFolder',
)..createSync(recursive: true);

/// 用户起的名字要当文件名用，去掉系统不允许的字符。
String archiveFileName(String name) {
  final clean = name.replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), ' ').trim();
  return clean.isEmpty ? '课表存档' : clean;
}

Future<ArchiveFolder> listArchives() async {
  if (_android) {
    final data = (await schedulePlatform.invokeMapMethod<String, Object?>(
      'archiveList',
    ))!;
    final files = [
      for (final f in data['files'] as List)
        if (f case {'uri': String uri, 'name': String file, 'modified': int t})
          (uri: uri, file: file, modified: t),
    ];
    return (
      files: await Future.wait([
        for (final f in files)
          readArchive(f.uri)
              .then<String?>((s) => s, onError: (_) => null)
              .then(
                (text) => ScheduleArchive(
                  f.uri,
                  f.file,
                  DateTime.fromMillisecondsSinceEpoch(f.modified),
                  text,
                ),
              ),
      ]),
      needsGrant: data['granted'] != true && data['legacy'] != true,
    );
  }
  final dir = await _iosFolder();
  final files = [
    for (final f in dir.listSync().whereType<File>())
      if (f.path.endsWith('.json'))
        ScheduleArchive(
          f.path,
          f.uri.pathSegments.last,
          f.lastModifiedSync(),
          f.readAsStringSync(),
        ),
  ]..sort((a, b) => b.modified.compareTo(a.modified));
  return (files: files, needsGrant: false);
}

/// 写出当前课表的存档文件（不含学校会话，提醒默认关）。
Future<void> writeArchive(LocalTerm term, String name) async {
  final data = jsonDecode(backupSchedule(term)) as Map<String, dynamic>;
  (data['table'] as Map<String, dynamic>)['name'] = name;
  final text = const JsonEncoder.withIndent('  ').convert(data);
  final file = archiveFileName(name);
  if (_android) {
    // Android 9 及以下写公共下载目录要存储权限，先申请。
    final folder = await schedulePlatform.invokeMapMethod<String, Object?>(
      'archiveList',
    );
    if (folder!['legacy'] == true &&
        folder['granted'] != true &&
        await schedulePlatform.invokeMethod<bool>('archiveGrant') != true) {
      throw const FormatException('没有存储权限，无法写入下载文件夹');
    }
    await schedulePlatform.invokeMethod('archiveWrite', {
      'name': file,
      'text': text,
    });
    return;
  }
  final dir = await _iosFolder();
  var target = File('${dir.path}/$file$_suffix');
  for (var n = 1; target.existsSync(); n++) {
    target = File('${dir.path}/$file ($n)$_suffix');
  }
  await target.writeAsString(text);
}

Future<String> readArchive(String uri) async => _android
    ? (await schedulePlatform.invokeMethod<String>('archiveRead', uri))!
    : File(uri).readAsString();

Future<void> deleteArchive(String uri) async => _android
    ? schedulePlatform.invokeMethod('archiveDelete', uri)
    : File(uri).delete();

/// 让用户在系统文件夹选择器里授权「下载/咕嘎课程表」，之后能看到重装前或拷进来的存档。
Future<bool> grantArchives() async =>
    await schedulePlatform.invokeMethod<bool>('archiveGrant') == true;
