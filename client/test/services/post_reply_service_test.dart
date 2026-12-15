import 'package:shenliyuan/features/emoji/domain/emoji_asset_ref.dart';
import 'dart:io';
import 'dart:convert';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shenliyuan/services/reply_submission_store.dart';
import 'package:shenliyuan/platform/contracts/blob_store.dart';
import 'package:shenliyuan/platform/contracts/secure_store.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';
import 'package:shenliyuan/controllers/post_reply_composer_controller.dart';
import 'package:shenliyuan/services/post_reply_service.dart';
import 'package:shenliyuan/services/publish_session_scope.dart';
import 'package:shenliyuan/models/reply.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => AppPreferencesStore.setMockInitialValues({}));
  test('本地评论图片先上传并通过 file_ids 提交', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'post-reply-service-test-',
    );
    addTearDown(() => tempDirectory.delete(recursive: true));
    final imageFile = File('${tempDirectory.path}/reply.jpg');
    await imageFile.writeAsBytes(const [1, 2, 3, 4]);

    final dio = Dio();
    final requestPaths = <String>[];
    final sessions = <Map<String, dynamic>>[];
    String? submittedFileIds;
    String? submittedAssetKey;
    String? submittedPackId;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requestPaths.add(options.path);
          sessions.add(options.extra);
          if (options.path == '/upload') {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: const {'file_id': 73},
              ),
            );
            return;
          }
          if (options.path == '/posts/8/replies') {
            final form = options.data as FormData;
            submittedAssetKey =
                Map<String, String>.fromEntries(form.fields)['asset_key'];
            submittedPackId =
                Map<String, String>.fromEntries(form.fields)['pack_id'];
            submittedFileIds =
                Map<String, String>.fromEntries(form.fields)['file_ids'];
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'id': 9,
                  'post_id': 8,
                  'author_id': 1,
                  'content': '带图评论',
                  'created_at': DateTime(2026).toIso8601String(),
                },
              ),
            );
            return;
          }
          handler.reject(DioException(requestOptions: options));
        },
      ),
    );

    final reply = await PostReplyService(dio,
            submissions: ReplySubmissionStore(MemoryBlobStore()))
        .submit(
      8,
      PostReplyDraft(
        text: '带图评论',
        emojiAsset:
            const EmojiAssetRef(assetKey: 'official:test:a', packId: 'test'),
        localImage: XFile(imageFile.path, name: 'reply.jpg'),
      ),
      session: const PublishSessionScope(accountId: 1, accountSessionEpoch: 7),
    );

    expect(sessions, everyElement(containsPair('expectedAuthUserId', 1)));
    expect(sessions, everyElement(containsPair('expectedAuthSessionEpoch', 7)));
    expect(requestPaths, ['/upload', '/posts/8/replies']);
    expect(submittedFileIds, '73');
    expect(submittedAssetKey, 'official:test:a');
    expect(submittedPackId, 'test');
    expect(reply.id, 9);
  });

  test('丢失响应后重建服务仍复用原键，成功后同文是新的提交', () async {
    final dir = await Directory.systemTemp.createTemp('reply-retry-');
    final oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(dir.path);
    addTearDown(() async {
      PathProviderPlatform.instance = oldPaths;
      await dir.delete(recursive: true);
    });
    final imageFile = File('${dir.path}/send.jpg');
    await imageFile.writeAsBytes([1, 2, 3, 4]);
    final secret = MemorySecretStore();
    final dio = Dio();
    final keys = <String>[];
    var uploads = 0;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/upload') {
        uploads++;
        handler.resolve(Response(
            requestOptions: options, statusCode: 200, data: {'file_id': 73}));
        return;
      }
      expect(
          Map.fromEntries((options.data as FormData).fields)['file_ids'], '73');
      keys.add(options.headers['Idempotency-Key'] as String);
      if (keys.length == 1) {
        handler.reject(DioException(
            requestOptions: options, type: DioExceptionType.receiveTimeout));
        return;
      }
      handler.resolve(Response(requestOptions: options, statusCode: 201, data: {
        'id': keys.length == 2 ? 10 : 11,
        'post_id': 8,
        'author_id': 1,
        'content': '你好',
        'created_at': DateTime(2026).toIso8601String(),
      }));
    }));
    Future<Reply> submit() => PostReplyService(dio,
            submissions:
                ReplySubmissionStore(EncryptedBlobStore(secretStore: secret)))
        .submit(
            8, PostReplyDraft(text: '你好', localImage: XFile(imageFile.path)),
            session: PublishSessionScope(
                accountId: 1, accountSessionEpoch: keys.isEmpty ? 7 : 1));
    await expectLater(submit(), throwsA(isA<DioException>()));
    final encrypted = dir
        .listSync(recursive: true)
        .whereType<File>()
        .singleWhere((f) => f.path.endsWith('.enc'));
    final bytes = await encrypted.readAsString();
    expect(bytes, isNot(contains('你好')));
    expect(bytes, isNot(contains(keys.first)));
    expect((await submit()).id, 10);
    expect(uploads, 1);
    expect(await encrypted.exists(), isFalse);
    expect(keys[0], keys[1]);
    expect((await submit()).id, 11);
    expect(keys[2], isNot(keys[0]));
  });

  test('失败后只对同会话同草稿复用幂等键，修改提及或切号单独发送', () async {
    final dio = Dio();
    final keys = <String>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      keys.add(options.headers['Idempotency-Key'] as String);
      handler.reject(DioException(requestOptions: options));
    }));
    final replies = PostReplyService(dio,
        submissions: ReplySubmissionStore(MemoryBlobStore()));
    for (final (epoch, mention) in [(7, 2), (7, 2), (7, 3), (8, 2)]) {
      await expectLater(
          replies.submit(
              8, PostReplyDraft(text: '@同名', mentionUserIds: [mention]),
              session: PublishSessionScope(
                  accountId: 1, accountSessionEpoch: epoch)),
          throwsA(isA<DioException>()));
    }
    expect(keys[0], keys[1]);
    expect(keys.toSet(), hasLength(3));
  });

  test('未确认评论按账号隔离，清理或到期后不复用旧键', () async {
    final storage = MemoryBlobStore();
    final submissions = ReplySubmissionStore(storage);
    final keys = <String>[];
    Future<void> attempt(int user) => expectLater(
        submissions.submit<void>(
          session: PublishSessionScope(accountId: user, accountSessionEpoch: 1),
          action: '同一条草稿',
          suppliedKey: null,
          upload: () async => null,
          send: (pending) async {
            keys.add(pending.key);
            throw StateError('模拟响应丢失');
          },
        ),
        throwsStateError);
    await attempt(1);
    await attempt(2);
    expect(keys[1], isNot(keys[0]));
    await submissions.clear(2);
    expect(storage.values.keys, ['1']);
    await attempt(1);
    expect(keys[2], keys[0]);
    final entries = jsonDecode(storage.values['1']!);
    entries['同一条草稿']['expires'] = 0;
    storage.values['1'] = jsonEncode(entries);
    await attempt(1);
    expect(keys[3], isNot(keys[0]));
  });

  test('5MiB 内 JPEG 评论图片保留原始质量与字节', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'post-reply-compress-test-',
    );
    addTearDown(() => tempDirectory.delete(recursive: true));
    final imageFile = File('${tempDirectory.path}/reply-large.jpg');
    final source = image.fill(
      image.Image(width: 3000, height: 1200),
      color: image.ColorRgb8(50, 100, 180),
    );
    final sourceBytes = image.encodeJpg(source, quality: 95);
    await imageFile.writeAsBytes(sourceBytes);

    MultipartFile? uploadedFile;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/upload') {
            uploadedFile = (options.data as FormData).files.single.value;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: const {'file_id': 74},
              ),
            );
            return;
          }
          if (options.path == '/posts/8/replies') {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'id': 10,
                  'post_id': 8,
                  'author_id': 1,
                  'content': '压缩评论',
                  'created_at': DateTime(2026).toIso8601String(),
                },
              ),
            );
            return;
          }
          handler.reject(DioException(requestOptions: options));
        },
      ),
    );

    await PostReplyService(dio).submit(
      8,
      PostReplyDraft(
        text: '压缩评论',
        localImage: XFile(imageFile.path, name: 'reply-large.jpg'),
      ),
    );

    expect(uploadedFile, isNotNull);
    expect(uploadedFile!.length, sourceBytes.length);
    final uploadedBytes =
        await uploadedFile!.finalize().expand((chunk) => chunk).toList();
    expect(uploadedBytes, sourceBytes);
  });

  for (final format in ['png', 'gif']) {
    test('小体积 $format 评论保留格式与完整字节', () async {
      final directory = await Directory.systemTemp.createTemp('reply-$format-');
      addTearDown(() => directory.delete(recursive: true));
      final source = image.fill(image.Image(width: 24, height: 24),
          color: image.ColorRgba8(50, 100, 180, 120));
      final bytes =
          format == 'png' ? image.encodePng(source) : image.encodeGif(source);
      final file = File('${directory.path}/reply.$format');
      await file.writeAsBytes(bytes);
      MultipartFile? uploaded;
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        if (options.path == '/upload') {
          uploaded = (options.data as FormData).files.single.value;
          handler.resolve(Response(
              requestOptions: options, statusCode: 200, data: {'file_id': 74}));
        } else {
          handler.resolve(
              Response(requestOptions: options, statusCode: 200, data: {
            'id': 10,
            'post_id': 8,
            'author_id': 1,
            'content': '图片回复',
            'created_at': DateTime(2026).toIso8601String(),
          }));
        }
      }));
      await PostReplyService(dio).submit(
          8,
          PostReplyDraft(
            text: '图片回复',
            localImage: XFile(file.path, name: 'reply.$format'),
          ));
      expect(uploaded!.contentType.toString(), 'image/$format');
      expect(uploaded!.filename, endsWith('.$format'));
      expect(
          await uploaded!.finalize().expand((chunk) => chunk).toList(), bytes);
    });
  }
}
