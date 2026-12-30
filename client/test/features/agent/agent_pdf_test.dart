import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shenliyuan/features/agent/agent_attachment.dart';
import 'package:shenliyuan/features/agent/agent_turn.dart';
import 'package:shenliyuan/platform/app_platform.dart';

class _Paths extends PathProviderPlatform {
  @override
  Future<String?> getTemporaryPath() async => Directory.systemTemp.path;
}

class _FilePicker extends FilePicker {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    expect(allowedExtensions, contains('pdf'));
    final bytes = _pdf();
    return FilePickerResult(
        [PlatformFile(name: '色页.PDF', size: bytes.length, bytes: bytes)]);
  }
}

class _Scanner extends MobileScannerPlatform {
  final scanned = <File>[];
  bool blocked = false;
  @override
  Future<BarcodeCapture?> analyzeImage(String path,
      {List<BarcodeFormat> formats = const []}) async {
    final image = File(path);
    expect(await image.exists(), isTrue);
    scanned.add(image);
    return blocked
        ? const BarcodeCapture(barcodes: [
            Barcode(rawValue: 'https://h5.qiekj.com/skip?NQT=fixture')
          ])
        : null;
  }
}

class _Doc extends Fake implements PdfDocument {
  _Doc(this.text, {this.permissions, this.isEncrypted = false});
  final List<String> text;
  @override
  final PdfPermissions? permissions;
  @override
  final bool isEncrypted;
  @override
  Stream<PdfDocumentEvent> get events => const Stream.empty();
  @override
  late final List<_Page> pages = [for (final line in text) _Page(line)];
}

class _Token implements PdfPageRenderCancellationToken {
  @override
  bool isCanceled = false;
  @override
  void cancel() => isCanceled = true;
}

class _Page extends Fake implements PdfPage {
  _Page(this.text);
  final String text;
  int reads = 0;
  @override
  double get width => 320;
  @override
  double get height => 480;
  @override
  PdfPageRotation get rotation => PdfPageRotation.none;
  @override
  Future<PdfPageRawText?> loadText() async {
    reads++;
    return PdfPageRawText(text, const []);
  }

  @override
  PdfPageRenderCancellationToken createCancellationToken() => _Token();
  @override
  Future<PdfImage?> render(
          {int x = 0,
          int y = 0,
          int? width,
          int? height,
          double? fullWidth,
          double? fullHeight,
          int? backgroundColor,
          PdfPageRotation? rotationOverride,
          PdfAnnotationRenderingMode annotationRenderingMode =
              PdfAnnotationRenderingMode.annotationAndForms,
          int flags = 0,
          PdfPageRenderCancellationToken? cancellationToken}) async =>
      null;
}

// 三页纯色 PDF，首尾色块不同，核对真实 PDFium 渲染与附图顺序。
Uint8List _pdf() {
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  void object(String value) {
    offsets.add(buffer.length);
    buffer.write('${offsets.length} 0 obj\n$value\nendobj\n');
  }

  object('<< /Type /Catalog /Pages 2 0 R >>');
  object('<< /Type /Pages /Count 3 /Kids [3 0 R 5 0 R 7 0 R] >>');
  for (final color in ['1 0 0', '0 1 0', '0 0 1']) {
    object('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 160 320] '
        '/Resources <<>> /Contents ${offsets.length + 2} 0 R >>');
    final data = '$color rg 0 0 160 320 re f\n';
    object('<< /Length ${data.length} >>\nstream\n${data}endstream');
  }
  final start = buffer.length;
  buffer.write('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    buffer.write('${offset.toString().padLeft(10, "0")} 00000 n \n');
  }
  buffer.write(
      'trailer\n<< /Root 1 0 R /Size ${offsets.length + 1} >>\nstartxref\n$start\n%%EOF\n');
  return Uint8List.fromList(ascii.encode(buffer.toString()));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('无复制权限、只有打印权限或权限不明时，读取正文和选图之前停止', () async {
    for (final bit in [0, 4, null, 16]) {
      final document = _Doc(['文字'],
          isEncrypted: true,
          permissions: bit == null ? null : PdfPermissions(bit, 3));
      final read = readAgentPdf(document, '文.pdf',
          limit: 2, active: () => true, choose: (_) async => []);
      if (bit == 16) {
        expect((await read)!.text, '文字');
      } else {
        await expectLater(read, throwsFormatException);
        expect(document.pages.single.reads, 0);
      }
    }
  });

  test('扫描版 PDF 只转换所选页，扫码后清理，普通照片和升序页图一一对应且不存入历史', () async {
    final paths = PathProviderPlatform.instance;
    final platform = AppPlatforms.currentOverrides;
    final original = MobileScannerPlatform.instance;
    final scanner = _Scanner();
    addTearDown(() {
      PathProviderPlatform.instance = paths;
      AppPlatforms.currentOverrides = platform;
      MobileScannerPlatform.instance = original;
    });
    PathProviderPlatform.instance = _Paths();
    AppPlatforms.currentOverrides = AppPlatform.android;
    MobileScannerPlatform.instance = scanner;
    FilePicker.platform = _FilePicker();
    Future<AgentFile?> read(List<int>? chosen, {int limit = 2}) =>
        pickAgentFile(
            pageLimit: limit,
            active: () => true,
            choosePages: (document, name, text) async {
              expect(name, '色页.PDF');
              expect(text, hasLength(3));
              expect(document.pages, hasLength(3));
              return chosen;
            });
    expect(await read(null), isNull);
    expect(await read([]), isNull);
    await expectLater(read([1], limit: 0), throwsFormatException);
    await expectLater(read([4]), throwsFormatException);
    await expectLater(read([1, 2, 3]), throwsFormatException);
    expect(scanner.scanned, isEmpty);
    final file = (await read([3, 1]))!;
    expect(file.readable, isTrue);
    expect(file.pageImages.keys, [1, 3]);
    expect(file.text, isNull);
    expect(scanner.scanned, hasLength(2));
    final first = im.decodeJpg(file.pageImages[1]!)!;
    expect((first.width, first.height), (1024, 2048));
    expect(first.getPixel(0, 0).r, greaterThan(245));
    expect(first.getPixel(0, 0).b, lessThan(10));
    final originalPhoto =
        (bytes: Uint8List.fromList([2, 3]), path: 'other.jpg');
    final turn = AgentTurn('比较色块', file: file, photos: [originalPhoto])
      ..finish();
    final parts = turn.userMessage['content'] as List;
    expect(parts, hasLength(4));
    expect(parts.first['text'], contains('附图 2 为 PDF 第 1 页'));
    expect(parts.first['text'], contains('附图 3 为 PDF 第 3 页'));
    expect(parts.first['text'], isNot(contains('PDF 第 2 页')));
    for (final (i, bytes)
        in [originalPhoto.bytes, ...file.pageImages.values].indexed) {
      expect(parts[i + 1]['image_url']['url'],
          'data:image/jpeg;base64,${base64Encode(bytes)}');
    }
    expect(jsonEncode(turn.toJson()),
        isNot(contains(base64Encode(file.pageImages[1]!))));
    expect(file.removePageImage(1)!.message, contains('附图 1 为 PDF 第 3 页'));
    expect(file.removePageImage(1)!.removePageImage(3), isNull);
    scanner.blocked = true;
    await expectLater(read([2]), throwsFormatException);
    expect(scanner.scanned, hasLength(3));
    for (final f in scanner.scanned) {
      expect(f.existsSync(), isFalse);
    }
  });
  test('短 PDF 仅使用文字时保留原页码和空页位置，不自动附图', () {
    final file = AgentFile.pdf('读本.pdf', ['前言', '', '尾注']);
    final message = AgentTurn('解释第三页', file: file).userMessage;
    expect(message['content'], isA<String>());
    expect(message['content'], contains('第 1 页'));
    expect(message['content'], contains('第 3 页'));
    expect(message['content'], contains('尾注'));
    expect(message['content'], isNot(contains('image_url')));
  });

  test('长文保留文字层按页读取，禁发字段和失效会话仍受限制', () async {
    final file = AgentFile.pdf('材料.pdf', ['长' * 12001, '', '正文末尾'],
        images: {2: Uint8List(4)});
    expect(file.onDemand, isTrue);
    expect(file.message, contains('附图 1 为 PDF 第 2 页'));
    expect(file.message, isNot(contains('只提供文字层')));
    expect(file.message, isNot(contains('正文末尾')));
    expect(file.removePageImage(2)!.message, contains('只提供文字层'));
    final value = await file.tools.first.execute({'part': 3});
    expect(value, contains('正文末尾'));
    expect(
        AgentFile.pdf('文件.pdf', ['设备码：123ABC'], images: {1: Uint8List(1)})
            .contains(privateAgentInput),
        isTrue);
    final doc = _Doc(['内容']);
    var current = true;
    final result = await readAgentPdf(doc, '文件.pdf',
        limit: 1,
        active: () => current,
        choose: (_) async {
          current = false;
          return [1];
        });
    expect(result, isNull);
  });

  testWidgets('选页默认空选，少字页筛选、放大预览、数量限制、跳转、只用文字和取消相互独立', (tester) async {
    tester.view
      ..physicalSize = const Size(360, 760)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final text = [
      for (var n = 1; n <= 35; n++) n == 2 || n == 35 ? '' : '文字较多' * 12
    ];
    final document = _Doc(text);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final returned = <List<int>?>[];
    Future<void> open(int limit) async {
      selectAgentPdfPages(tester.element(find.byType(Scaffold)), document,
              '原件.pdf', text, limit)
          .then(returned.add);
      await tester.pumpAndSettle();
    }

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Finder page(int page) => find.byKey(ValueKey('pdf-page-$page'));
    await open(1);
    expect(find.text('已选 0/1'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    await tap(find.text('少字页 2'));
    await tap(find.byTooltip('预览第 35 页'));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tap(find.text('选中此页'));
    await tap(page(2));
    expect(find.text('已选 1/1 · 第 35 页'), findsOneWidget);
    await tap(page(35));
    await tap(page(2));
    await tap(find.text('加入 1 张页图'));
    expect(returned, [
      [2]
    ]);
    await open(2);
    await tester.enterText(find.byType(TextField), '0');
    await tap(find.text('跳转'));
    expect(find.textContaining('请输入 1 到 35'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '35');
    await tap(find.text('跳转'));
    expect(page(35).hitTestable(), findsOneWidget);
    await tap(page(35));
    await tap(find.text('只用文字'));
    expect(returned.last, isEmpty);
    await open(2);
    await tap(page(1));
    await tap(find.byType(CloseButton));
    expect(returned.last, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('小屏大字下键盘弹出时仍可跳转，也能跳过页图', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 570)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final text = ['文字层' * 20, ...List.filled(199, '')];
    await tester.pumpWidget(MaterialApp(
        builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!),
        home: const Scaffold()));
    final result = selectAgentPdfPages(
        tester.element(find.byType(Scaffold)), _Doc(text), '阅读.pdf', text, 3);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '200');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳转'));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pdf-page-200')).hitTestable(),
        findsOneWidget);
    await tester.tap(find.text('只用文字'));
    await tester.pumpAndSettle();
    expect(await result, isEmpty);
  });
}
