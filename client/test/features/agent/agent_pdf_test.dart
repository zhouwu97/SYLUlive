import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_core/agent_core.dart' show AgentBudget, Completion;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shenliyuan/features/agent/agent_attachment.dart';
import 'package:shenliyuan/features/agent/agent_context.dart';
import 'package:shenliyuan/features/agent/agent_pdf_reading.dart';
import 'package:shenliyuan/features/agent/agent_turn.dart';
import 'package:shenliyuan/platform/app_platform.dart';

class _Clock extends Fake implements Stopwatch {
  @override
  Duration elapsed = Duration.zero;
  @override
  void start() {}
}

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
  test('内置图文随输入窗口和实发大小切批，临近时限只交付已取得的页', () async {
    for (final mode in ['small', 'split', 'late']) {
      final batches = <List<int>>[];
      final warnings = <String>[];
      final watch = _Clock();
      final budget = AgentBudget(
          maxRequests: 12,
          deadline: const Duration(minutes: 15),
          stopwatch: watch);
      final count = mode == 'small' ? 5 : 21;
      final book = AgentFile.pdf('草图.pdf', List.filled(count, '示意'),
          renderAll: (_) async* {
        for (var i = 0; i < count; i++) {
          yield Uint8List.fromList([i + 1]);
        }
      });
      final context = AgentContext(
          turn: AgentTurn('核对图示', file: book),
          previous: const [],
          window: mode == 'small' ? 4096 : 32768,
          personalAllowed: false,
          availableMemories: const {},
          prompt: '只读');
      final result = await prepareAgentPdf(
          context: context,
          builtIn: true,
          schemas: const [],
          budget: budget,
          byteLimit: 8 << 20,
          // 第一批估算只够放下六张图，溢出的部分应和后续页重新合批。
          envelopeBytes: (messages, _) => mode == 'split' && batches.isEmpty
              ? (8 << 20) - (64 << 10) - 6 * 132
              : utf8.encode(jsonEncode(messages)).length,
          checkAccess: budget.check,
          fileOverview: true,
          progress: (_) {},
          missing: warnings.add,
          read: (messages, attempts) async {
            budget.model();
            expect(context.remainingTokens(messages, const [], reading: true),
                greaterThanOrEqualTo(0));
            final content = messages.last['content'] as List;
            final rows = jsonDecode(content.first['text'])['pages'] as List;
            final pages = rows.map((e) => e['page'] as int).toList();
            batches.add(pages);
            for (final (i, p) in pages.indexed) {
              final url = content[i + 1]['image_url']['url'] as String;
              expect(base64Decode(url.split(',').last).single, p);
            }
            if (mode == 'late') watch.elapsed = const Duration(minutes: 13);
            return Completion()
              ..finishReason = 'stop'
              ..text = jsonEncode({
                'pages': [
                  for (final page in pages)
                    {'page': page, 'note': '标注 $page 号', 'imageRead': true}
                ]
              });
          });
      expect(
          batches.map((batch) => batch.length),
          switch (mode) {
            'small' => [1, 1, 1, 1, 1],
            'split' => [6, 10, 5],
            _ => [10],
          });
      final seen = mode == 'late' ? 10 : count;
      expect(batches.expand((b) => b), List.generate(seen, (i) => i + 1));
      for (var page = 1; page <= seen; page++) {
        expect(result['content'], contains('标注 $page 号'));
      }
      if (mode == 'late') {
        expect(warnings.single, contains('第 11–21 页'));
        expect(result['content'], isNot(contains('标注 11 号')));
      } else {
        expect(warnings, isEmpty);
      }
      expect(budget.active, isTrue);
    }
  });

  test('无复制权限、只有打印权限或权限不明时，读取正文和选图之前停止', () async {
    for (final bit in [0, 4, null, 16]) {
      final document = _Doc(['文字'],
          isEncrypted: true,
          permissions: bit == null ? null : PdfPermissions(bit, 3));
      final read =
          readAgentPdf(document, '文.pdf', limit: 2, active: () => true);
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
              return chosen == null
                  ? null
                  : (pages: chosen, mode: AgentPdfMode.onDemand);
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
    Future<AgentFile> all(AgentPdfMode mode) async => (await pickAgentFile(
        pageLimit: 0,
        active: () => true,
        choosePages: (_, __, ___) async =>
            (pages: const <int>[], mode: mode)))!;
    final blocked = await all(AgentPdfMode.allImages);
    expect(blocked.allImages, isTrue);
    expect(scanner.scanned, hasLength(3));
    await expectLater(
        blocked.takePdfImages()!(() {}).toList(), throwsFormatException);
    expect(scanner.scanned, hasLength(4));
    scanner.blocked = false;
    AgentPdfDraft? draft;
    final entire = (await pickAgentFile(
        pageLimit: 0,
        active: () => true,
        onPdfDraft: (selection) => draft = selection))!;
    expect(entire.allImages, isTrue);
    expect(entire.status, '整份图文 · 全 3 页');
    expect(await draft!.read(limit: 1, active: () => false), isNull);
    expect(
        await draft!.read(
            limit: 1,
            active: () => true,
            choosePages: (_, __, ___) async => null),
        isNull);
    expect(entire.pageImages, isEmpty);
    expect(entire.readable, isTrue);
    expect(entire.onDemand, isFalse);
    expect(entire.tools, isEmpty);
    expect(entire.message, isNot(contains('read_file')));
    final renderer = entire.takePdfImages()!;
    expect(entire.takePdfImages(), isNull);
    final pictures = await renderer(() {}).toList();
    expect(pictures, hasLength(3));
    expect(im.decodeJpg(pictures.first)!.height, 1536);
    expect(scanner.scanned, hasLength(7));
    expect(await draft!.page(3, 3, () {}), pictures.last);
    expect(scanner.scanned, hasLength(8));
    await expectLater(draft!.page(4, 3, () {}), throwsFormatException);
    await expectLater(draft!.page(1, 2, () {}), throwsFormatException);
    await expectLater(
        draft!.page(1, 3, () => throw StateError('已退出')), throwsStateError);
    expect(scanner.scanned, hasLength(8));
    scanner.blocked = true;
    await expectLater(draft!.page(1, 3, () {}), throwsFormatException);
    scanner.blocked = false;
    final reduced = await draft!.read(
        limit: 1,
        active: () => true,
        choosePages: (_, __, ___) async =>
            (pages: [2], mode: AgentPdfMode.onDemand));
    expect(reduced!.pageImages.keys, [2]);
    expect(reduced.allImages, isFalse);
    expect(reduced.takePdfImages(), isNull);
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
        AgentFile.pdf('文件.pdf', ['https://i.hnkzy.com/fixture'],
            images: {1: Uint8List(1)}).contains(privateAgentInput),
        isTrue);
    final doc = _Doc(['内容']);
    var current = true;
    final result = await readAgentPdf(doc, '文件.pdf',
        limit: 1,
        active: () => current,
        choose: (_) async {
          current = false;
          return (pages: [1], mode: AgentPdfMode.fullText);
        });
    expect(result, isNull);
  });

  testWidgets('文字层可用时明确选择本轮发送范围，选图名额已满仍能仅附全文', (tester) async {
    final text = ['文字层' * 20, ''];
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = selectAgentPdfPages(
        tester.element(find.byType(Scaffold)), _Doc(text), '阅读.pdf', text, 0);
    await tester.pumpAndSettle();
    expect(find.text('附上全文（仅文字）'), findsOneWidget);
    expect(find.text('按需读取'), findsOneWidget);
    expect(find.textContaining('分批'), findsOneWidget);
    await tester.tap(find.text('附上全文（仅文字）'));
    await tester.pumpAndSettle();
    final choice = (await result)!;
    expect(choice.pages, isEmpty);
    expect(choice.mode, AgentPdfMode.fullText);
  });

  testWidgets('选页默认空选，少字页筛选、放大预览、数量限制、跳转、文字范围和取消相互独立', (tester) async {
    tester.view
      ..physicalSize = const Size(360, 760)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final text = [
      for (var n = 1; n <= 35; n++) n == 2 || n == 35 ? '' : '文字较多' * 12
    ];
    final document = _Doc(text);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final returned = <AgentPdfChoice?>[];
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
    expect(find.text('手选页图 0/1'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull);
    await tap(find.text('少字页 2'));
    await tap(find.byTooltip('预览第 35 页'));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tap(find.text('选中此页'));
    await tap(page(2));
    expect(find.text('手选页图 1/1 · 第 35 页'), findsOneWidget);
    await tap(page(35));
    await tap(page(2));
    await tap(find.text('全文＋所选页图'));
    expect(returned.single!.pages, [2]);
    expect(returned.single!.mode, AgentPdfMode.fullText);
    await open(2);
    await tester.enterText(find.byType(TextField), '0');
    await tap(find.text('跳转'));
    expect(find.textContaining('请输入 1 到 35'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '35');
    await tap(find.text('跳转'));
    expect(page(35).hitTestable(), findsOneWidget);
    await tap(page(35));
    await tap(find.text('按需读取'));
    expect(returned.last!.pages, [35]);
    expect(returned.last!.mode, AgentPdfMode.onDemand);
    await open(2);
    await tap(page(1));
    await tap(find.byType(CloseButton));
    expect(returned.last, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('范围是可选草稿操作，手选和恢复整份都不再多弹确认', (tester) async {
    final text = List.filled(47, '');
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    for (final limit in [0, 1]) {
      final result = selectAgentPdfPages(tester.element(find.byType(Scaffold)),
          _Doc(text), '扫描页.pdf', text, limit);
      await tester.pumpAndSettle();
      expect(find.text('附上全文（仅文字）'), findsNothing);
      expect(find.text('按需读取'), findsNothing);
      if (limit == 0) {
        await tester.tap(find.text('整份图文（全部 47 页）'));
      } else {
        await tester.tap(find.byKey(const ValueKey('pdf-page-2')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('加入 1 张页图'));
      }
      await tester.pumpAndSettle();
      expect(find.text('发送整份图文？'), findsNothing);
      final choice = (await result)!;
      expect(choice.mode,
          limit == 0 ? AgentPdfMode.allImages : AgentPdfMode.onDemand);
      expect(choice.pages, limit == 0 ? isEmpty : [2]);
    }
  });

  testWidgets('整份发送前一次确认，支持取消和手动发送，不承诺次数或勾选延长', (tester) async {
    tester.view
      ..physicalSize = const Size(340, 700)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: const Scaffold()));
    for (final scanned in [true, false]) {
      final file = AgentFile.pdf(
          '扫描页.pdf', List.filled(47, scanned ? '' : '正文'),
          renderAll: (_) => const Stream.empty());
      for (final send in [false, true]) {
        final response = confirmAgentPdf(
            tester.element(find.byType(Scaffold)), file,
            recipient: '内置模型 alpha', seconds: 180);
        await tester.pumpAndSettle();
        expect(find.text('发送整份图文？'), findsOneWidget);
        expect(find.textContaining('内置模型 alpha'), findsOneWidget);
        expect(find.textContaining('47'), findsOneWidget);
        expect(find.textContaining('15 分钟'), findsOneWidget);
        expect(find.textContaining('不发送 PDF 原件'), findsOneWidget);
        expect(find.textContaining('本次对话'), findsOneWidget);
        expect(find.textContaining('按需'), findsOneWidget);
        expect(find.textContaining('同一'), findsOneWidget);
        expect(find.textContaining('至少'), findsNothing);
        expect(find.byType(CheckboxListTile), findsNothing);
        await tester.tap(find.text(send ? '确认发送' : '取消'));
        await tester.pumpAndSettle();
        expect(await response, send);
      }
      expect(file.takePdfImages(), isNotNull);
    }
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
    expect(find.text('整份图文（全部 200 页）').hitTestable(), findsOneWidget);
    await tester.tap(find.text('按需读取'));
    await tester.pumpAndSettle();
    final choice = (await result)!;
    expect(choice.pages, isEmpty);
    expect(choice.mode, AgentPdfMode.onDemand);
  });
}
