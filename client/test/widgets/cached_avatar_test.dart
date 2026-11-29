import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/config/api_constants.dart';
import 'package:shenliyuan/widgets/cached_avatar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (_) async {
      return Directory.systemTemp.path;
    });
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
  });

  test('全局头像缓存按显示尺寸复用缩略图 provider', () {
    const avatarUrl = 'https://example.com/avatar-cache-test.png';

    final compact = AvatarCache.provider(avatarUrl, radius: 17);
    final compactAgain = AvatarCache.provider(avatarUrl, radius: 17);
    final large = AvatarCache.provider(avatarUrl, radius: 24);
    final dense = AvatarCache.provider(
      avatarUrl,
      radius: 17,
      devicePixelRatio: 3,
    );

    expect(identical(compact, compactAgain), isTrue);
    expect(identical(compact, large), isFalse);
    expect(identical(compact, dense), isFalse);
    expect(compact.maxWidth, 34);
    expect(compact.maxHeight, 34);
    expect(large.maxWidth, 48);
    expect(large.maxHeight, 48);
    expect(dense.maxWidth, 102);
    expect(dense.maxHeight, 102);
  });

  test('头像缺少缩略图时按缩略图到原图顺序只回退一次', () {
    const source = '/uploads/avatar-fallback-test.jpg';
    final candidates = avatarImageCandidates(source);

    expect(candidates, [
      ApiConstants.fullUrl('/uploads/avatar-fallback-test_v1_thumb.jpg'),
      ApiConstants.fullUrl(source),
    ]);
    expect(avatarImageCandidates(''), isEmpty);
  });

  test('动图头像的静态封面直接使用 v2 PNG', () {
    const cover = '/uploads/user-avatar_v2_thumb.png?v=17';
    final url = ApiConstants.fullUrl(cover);
    expect(avatarImageCandidates(cover), [url]);
    expect(avatarViewerItem(cover).resolvedOriginalUrl, url);
  });

  testWidgets('头像占位保留完整的 emoji 字素，不截断 UTF-16', (tester) async {
    for (final initial in ['😀', '👩🏽‍🎓', 'e\u0301']) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CachedAvatar(fallbackText: '$initial同学'),
        ),
      ));
      expect(tester.takeException(), isNull);
      expect(find.text(initial.toUpperCase()), findsOneWidget);
    }
  });
}
