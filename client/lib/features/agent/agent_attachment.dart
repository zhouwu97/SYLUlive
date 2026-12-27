import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../services/request_id.dart';
import '../../services/schedule/notice_import.dart';
import 'agent_document.dart';
import 'agent_photo_picker.dart';

export 'agent_document.dart' show AgentFile;

enum AttachmentSource { camera, gallery, file }

typedef AgentPhoto = ({Uint8List bytes, String path});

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

Future<AgentFile?> pickAgentFile() async {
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
      final pdf = await PdfDocument.openData(bytes);
      try {
        if (pdf.pages.length > 200) {
          throw const FormatException('PDF 超过 200 页，请拆分后再选择');
        }
        final pages = <String>[];
        var length = 0;
        for (final page in pdf.pages) {
          final text = (await page.loadText())?.fullText ?? '';
          length += text.length;
          if (length > maxAgentDocumentChars) throw agentDocumentTooLong;
          pages.add(text);
        }
        return AgentFile.pdf(file.name, pages);
      } finally {
        await pdf.dispose();
      }
    }
    final text = type == 'docx'
        ? await compute(agentDocxText, bytes)
        : utf8.decode(bytes);
    return AgentFile(file.name, text);
  } on FormatException {
    rethrow;
  } catch (_) {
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
