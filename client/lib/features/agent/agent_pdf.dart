part of 'agent_attachment.dart';

/// PDFium 通过 PdfPermissions.permissions 原样返回 PDF 表 22 的权限位。
/// pdfrx_engine 0.4.5 的 allowsCopying 检查了打印位 0x04，复制位为 0x10。
Future<AgentFile?> readAgentPdf(
  PdfDocument document,
  String name, {
  required int limit,
  required bool Function() active,
  required Future<List<int>?> Function(List<String>) choose,
}) async {
  final permissions = document.permissions;
  if (permissions == null
      ? document.isEncrypted
      : permissions.securityHandlerRevision <= 0 ||
          (permissions.permissions & 0x10) == 0) {
    throw const FormatException('PDF 未允许复制或无法确认权限，请选择有复制权限的文件');
  }
  final pages = document.pages;
  if (pages.isEmpty) throw const FormatException('PDF 没有可读取的页面');
  if (pages.length > 200) {
    throw const FormatException('PDF 超过 200 页，请拆分后再选择');
  }
  final text = <String>[];
  var length = 0;
  for (final page in pages) {
    if (!active()) return null;
    final part = (await page.loadText())?.fullText ?? '';
    length += part.length;
    if (length > maxAgentDocumentChars) throw agentDocumentTooLong;
    text.add(part);
  }
  if (!active()) return null;
  final readable = text.any((s) => s.trim().isNotEmpty);
  if (limit == 0 && !readable) {
    throw const FormatException('PDF 没有可读文字。请先移除一张照片，再选择 PDF 页图。');
  }
  final chosen = await choose(text);
  if (chosen == null || !active() || chosen.isEmpty && !readable) return null;
  if (chosen.length > limit || chosen.any((p) => p < 1 || p > pages.length)) {
    throw const FormatException('所选页超出文件范围或剩余图片数量');
  }
  final pictures = <int, Uint8List>{};
  for (final number in chosen) {
    if (!active()) return null;
    final jpeg = await _pageJpeg(pages[number - 1]);
    if (!active()) return null;
    // 扫码器只接受本机路径。扫描结束立即清理，不在草稿或历史中保存路径。
    if (AppPlatforms.current.isAndroid || AppPlatforms.current.isIOS) {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/agent_page_${RequestId.newId()}.jpg');
      try {
        await file.writeAsBytes(jpeg);
        await checkAgentPhoto(file.path);
      } finally {
        if (await file.exists()) await file.delete();
      }
    }
    pictures[number] = jpeg;
  }
  return active() ? AgentFile.pdf(name, text, images: pictures) : null;
}

Future<Uint8List> _pageJpeg(PdfPage page) async {
  const edge = 2048;
  final ratio = page.width / page.height;
  if (!ratio.isFinite || ratio <= 0) {
    throw const FormatException('PDF 页面尺寸无效');
  }
  final width = ratio >= 1 ? edge : (edge * ratio).round().clamp(1, edge);
  final height = ratio <= 1 ? edge : (edge / ratio).round().clamp(1, edge);
  final frame = await page.render(
      fullWidth: width.toDouble(),
      fullHeight: height.toDouble(),
      backgroundColor: 0xffffffff);
  if (frame == null) {
    throw FormatException('第 ${page.pageNumber} 页无法生成图片，请重新选择');
  }
  // 释放 PDFium 的原生像素后，再在后台压缩白底页图。
  final ({Uint8List bytes, int width, int height}) data;
  try {
    data = (
      bytes: Uint8List.fromList(frame.pixels),
      width: frame.width,
      height: frame.height
    );
  } finally {
    frame.dispose();
  }
  return compute(_encodePage, data);
}

Uint8List _encodePage(({Uint8List bytes, int width, int height}) data) {
  final image = im.Image.fromBytes(
      width: data.width,
      height: data.height,
      bytes: data.bytes.buffer,
      order: im.ChannelOrder.bgra);
  final jpeg = im.encodeJpg(image, quality: 90);
  if (jpeg.length > scheduleImportImageLimit) {
    throw const FormatException('单页图片超过 4 MB，请选择其他页');
  }
  return jpeg;
}
