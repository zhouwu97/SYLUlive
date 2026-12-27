import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/agent_photo_picker.dart';

final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

class _Library implements PhotoLibrary {
  _Library([this.state = PhotoAccess.granted]);
  final PhotoAccess state;
  @override
  Future<PhotoAccess> access() async => state;
  @override
  Future<void> openSettings() async {}
  @override
  Future<void> manageLimited() async {}
  @override
  Future<List<PhotoAlbum>> albums() async => [
        (id: 'all', name: '最近项目', count: 9, raw: null),
        (id: 'shots', name: '截图', count: 2, raw: null),
      ];
  @override
  Future<List<PhotoItem>> page(PhotoAlbum album, int page, int size) async => [
        for (var i = 0; i < album.count; i++)
          PhotoItem('${album.id}$i', 1080, 2400)
      ];
  @override
  Future<Uint8List?> image(
          PhotoItem item, int width, int height, int quality) async =>
      _png;
}

void main() {
  Future<List<PhotoPick?>> open(WidgetTester tester, PhotoLibrary library,
      {int limit = 3}) async {
    final result = <PhotoPick?>[];
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    showAgentPhotoPicker(tester.element(find.byType(Scaffold)), library, limit)
        .then(result.add);
    await tester.pumpAndSettle();
    return result;
  }

  Finder photo(String id) => find.byKey(ValueKey(id));

  testWidgets('按点选顺序返回，选满后不再增加，换相册保留已选', (tester) async {
    final result = await open(tester, _Library(), limit: 2);
    expect(find.text('还能选 2 张'), findsOneWidget);
    await tester.tap(photo('all4'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最近项目'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('截图'));
    await tester.pumpAndSettle();
    await tester.tap(photo('shots1'));
    await tester.tap(photo('shots0'));
    await tester.pumpAndSettle();
    expect(find.text('已选满'), findsOneWidget);
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect((result.single as PickedPhotos).items.map((p) => p.id),
        ['all4', 'shots1']);
  });

  testWidgets('长按看大图，可在大图里选中并添加', (tester) async {
    final result = await open(tester, _Library());
    await tester.longPress(photo('all1'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 9'), findsOneWidget);
    await tester.tap(find.byTooltip('选中'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加 1 张'));
    await tester.pumpAndSettle();
    expect((result.single as PickedPhotos).items.single.id, 'all1');
  });

  testWidgets('部分授权时可从已允许的照片中选一张替换', (tester) async {
    final result = await open(tester, _Library(PhotoAccess.limited), limit: 1);
    expect(find.text('只显示你允许访问的照片'), findsOneWidget);
    expect(find.text('添加更多'), findsOneWidget);
    await tester.tap(photo('all0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect((result.single as PickedPhotos).items.single.id, 'all0');
  });

  testWidgets('没有相册权限时可改用系统相册', (tester) async {
    final result = await open(tester, _Library(PhotoAccess.denied));
    await tester.tap(find.text('用系统相册选择'));
    await tester.pumpAndSettle();
    expect(result.single, isA<PickWithSystem>());
  });

  test('普通照片压到 1280，手机截图保留到 2400', () {
    expect(photoSendSize(4000, 3000), (width: 1280, height: 960));
    expect(photoSendSize(1080, 2400), (width: 1080, height: 2400));
    expect(photoSendSize(1000, 6000), (width: 400, height: 2400));
  });
}
