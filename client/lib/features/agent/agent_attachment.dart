import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as im;
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../services/request_id.dart';
import '../../theme/app_theme_tokens.dart';
import '../../platform/app_platform.dart';
import '../dorm_devices/dorm_platform.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/app_dialog.dart';
import '../../services/schedule/notice_import.dart';
import 'agent_document.dart';
import 'agent_photo_picker.dart';
import 'agent_surface.dart';
import 'package:shenliyuan/theme/app_icons.dart';

export 'agent_document.dart' show AgentFile;

part 'agent_pdf.dart';
part 'agent_pdf_picker.dart';

Future<AgentFile?> selectAgentColumns(BuildContext context, AgentFile file,
    {AgentFile? selection, bool temporary = false}) async {
  final table = file.csv!;
  final selected = <int>{
    for (final (index, header) in table.headers.indexed)
      if (selection?.csv?.headers.contains(header) == true) index
  };
  final columns = await showAppModalBottomSheet<Set<int>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      glass: false,
      builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => SafeArea(
              child: FractionallySizedBox(
                  heightFactor: .9,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                            padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
                            child: Row(children: [
                              Expanded(
                                  child: Text('选择要读取的列',
                                      style:
                                          Theme.of(ctx).textTheme.titleLarge)),
                              IconButton(
                                  tooltip: '取消选列',
                                  onPressed: () => Navigator.pop(ctx),
                                  icon: const Icon(AppIcons.close))
                            ])),
                        Expanded(
                            child: ListView(children: [
                          Padding(
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                              child: Text(
                                  '模型可按需读取所选列。请排除设备码、凭据和无关资料。${temporary ? '临时对话不保存历史。' : '图解随对话保存在本机。'}',
                                  style: const TextStyle(height: 1.55))),
                          CheckboxListTile(
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              title: const Text('全选'),
                              value: selected.length == table.headers.length,
                              onChanged: (all) => update(() {
                                    if (all == true) {
                                      selected.addAll(Iterable.generate(
                                          table.headers.length));
                                    } else {
                                      selected.clear();
                                    }
                                  })),
                          const Divider(height: 12, indent: 20, endIndent: 20),
                          for (var i = 0; i < table.headers.length; i++)
                            CheckboxListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 20, vertical: 2),
                                title: Text(table.headers[i]),
                                value: selected.contains(i),
                                onChanged: (v) => update(() {
                                      if (v == true) {
                                        selected.add(i);
                                      } else {
                                        selected.remove(i);
                                      }
                                    })),
                        ])),
                        Padding(
                            padding: const EdgeInsets.all(16),
                            child: FilledButton(
                                style: agentButton(ctx),
                                onPressed: selected.isEmpty
                                    ? null
                                    : () => Navigator.pop(ctx, selected),
                                child: Text('使用所选 ${selected.length} 列')))
                      ])))));
  return columns == null
      ? null
      : AgentFile.table(file.name, table.select(columns));
}

enum AttachmentSource { camera, gallery, file }

typedef AgentPhoto = ({Uint8List bytes, String path});

/// 在设备上检查本人选中的图片，不启动相机。宿舍码只交给设备业务页处理。
Future<void> checkAgentPhoto(String path) async {
  if (!AppPlatforms.current.isAndroid && !AppPlatforms.current.isIOS) return;
  final capture = await MobileScannerPlatform.instance
      .analyzeImage(path, formats: const [BarcodeFormat.qrCode]);
  for (final code in capture?.barcodes ?? const <Barcode>[]) {
    final value = code.rawValue;
    if (value != null &&
        (recognizeDevice(value) != null || privateAgentInput.hasMatch(value))) {
      throw const FormatException('图片中含有设备码或凭据，请移除。查设备请到校园 → 宿舍设备扫码。');
    }
  }
}

// 提问、历史、附件与工具输出使用同一个格式边界。变量名、教材示例和普通数字不代表凭据。
// 仅校验设备服务地址、平台专用的 NQT 标识及明确的访问密钥格式。
final privateAgentInput = RegExp(
    r'(?:^|[^a-z\d.-])(?:h5\.qiekj\.com|q\.ujing\.com\.cn|(?:i|cloud)\.hnkzy\.com|(?:www\.)?weimaqi\.net)/|'
    r'''\bnqt\s*=\s*(?:\\?["'])?[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}\b|'''
    r'\bsk-(?:(?:proj|svcacct|admin)-[a-z\d_-]{32,}|[a-z\d]{32,})\b|'
    r'''\bauthorization(?:\\?["'])?[ \t]*:[ \t]*(?:\\?["'])?bearer[ \t]+(?=[a-z\d._~+/-]{16,})[a-z._~+/-]*\d''',
    caseSensitive: false);

String agentDocxText(Uint8List bytes) {
  final doc = ZipDecoder().decodeBytes(bytes).findFile('word/document.xml');
  if (doc == null || doc.size > 32 * 1024 * 1024) {
    throw const FormatException('文档正文无效或过大');
  }
  final xml = utf8.decode(doc.content);
  final out = StringBuffer();
  final tokens =
      RegExp(r'<w:t(?:\s[^>]*)?>([^<]*)</w:t>|</w:p>|<w:(?:br|tab)\b[^>]*/>');
  for (final token in tokens.allMatches(xml)) {
    final raw = token[1];
    out.write(raw == null
        ? '\n'
        : raw.replaceAllMapped(
            RegExp(r'&(#x[\da-fA-F]+|#\d+|amp|lt|gt|apos|quot);'),
            (m) => switch (m[1]) {
                  'lt' => '<',
                  'gt' => '>',
                  'amp' => '&',
                  'apos' => "'",
                  'quot' => '"',
                  final s? => String.fromCharCode(s.startsWith('#x')
                      ? int.parse(s.substring(2), radix: 16)
                      : int.parse(s.substring(1))),
                  _ => m[0]!,
                }));
    if (out.length > maxAgentDocumentChars) throw agentDocumentTooLong;
  }
  return out.toString().trim();
}

Future<AgentFile?> pickAgentFile({
  int pageLimit = 0,
  bool Function()? active,
  ValueChanged<AgentPdfDraft>? onPdfDraft,
  Future<AgentPdfChoice?> Function(PdfDocument, String, List<String>)?
      choosePages,
}) async {
  final file = (await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['pdf', 'docx', 'txt', 'md', 'csv']))
      ?.files
      .single;
  if (file == null) return null;
  if (file.size > 10 * 1024 * 1024) throw const FormatException('文件不能超过 10 MB');
  try {
    final bytes = file.bytes ?? await File(file.path!).readAsBytes();
    final type = file.extension?.toLowerCase();
    if (type == 'pdf') {
      await pdfrxFlutterInitialize();
      final draft = AgentPdfDraft._(file.name, Uint8List.fromList(bytes));
      final selection = await draft.read(
          limit: pageLimit,
          active: active ?? () => true,
          choosePages: choosePages);
      if (selection != null) onPdfDraft?.call(draft);
      return selection;
    }
    final text = type == 'docx'
        ? await compute(agentDocxText, bytes)
        : utf8.decode(bytes);
    return AgentFile(file.name, text);
  } on FormatException {
    rethrow;
  } catch (_) {
    if (file.extension?.toLowerCase() == 'pdf') {
      throw const FormatException('无法读取或检查 PDF，请选择能直接打开且允许复制的文件');
    }
    return AgentFile(file.name, null);
  }
}

Future<AgentPhoto> _prepare(Uint8List bytes, String path) async =>
    (path: path, bytes: await compute(prepareNoticeImportImage, bytes));

/// 相册在 App 内选，没有相册权限时可改用系统选择器。
Future<List<AgentPhoto>> pickAgentPhotos(
    BuildContext context, AttachmentSource source, int count,
    {PhotoLibrary library = const SystemPhotoLibrary()}) async {
  if (source == AttachmentSource.gallery) {
    final pick = await showAgentPhotoPicker(context, library, count);
    switch (pick) {
      case null:
        return const [];
      case PickedPhotos(:final items):
        final results = <AgentPhoto>[];
        for (final item in items) {
          final size = photoSendSize(item.width, item.height);
          final bytes = await library.image(item, size.width, size.height, 82);
          if (bytes == null) throw const FormatException('照片读取失败，请重新选择');
          // 集市草稿按路径取图，与系统选择器一样在缓存目录留一份压缩图。
          final file = File(
              '${(await getTemporaryDirectory()).path}/agent_${RequestId.newId()}.jpg');
          final photo = await _prepare(bytes, file.path);
          await file.writeAsBytes(photo.bytes);
          results.add(photo);
        }
        return results;
      case PickWithCamera():
        source = AttachmentSource.camera;
      case PickWithSystem():
        break;
    }
  }
  final picker = ImagePicker();
  final files = <XFile>[];
  if (source == AttachmentSource.camera || count == 1) {
    final file = await picker.pickImage(
        source: source == AttachmentSource.camera
            ? ImageSource.camera
            : ImageSource.gallery,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 82,
        requestFullMetadata: false);
    if (file != null) files.add(file);
  } else {
    files.addAll(await picker.pickMultiImage(
        limit: count,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 82,
        requestFullMetadata: false));
  }
  return [
    for (final file in files.take(count))
      await _prepare(await file.readAsBytes(), file.path)
  ];
}
