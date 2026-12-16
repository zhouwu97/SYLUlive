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

class _DeleteFailure extends MemoryBlobStore {
  @override
  Future<void> delete(String key) async => throw StateError('清理失败');
}

class _LogoutWriteFailure extends MemoryBlobStore {
  bool refuseWrites = false;

  @override
  Future<void> write(String key, String value) async {
    if (refuseWrites) throw StateError('退出时核对标记写入失败');
    await super.write(key, value);
  }
}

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
        .where((file) => file.path.endsWith('.enc'))
        .toList();
    expect(encrypted, hasLength(2));
    for (final file in encrypted) {
      final bytes = await file.readAsString();
      expect(bytes, isNot(contains('你好')));
      expect(bytes, isNot(contains(keys.first)));
      expect(bytes, isNot(contains('review:8')));
    }
    expect((await submit()).id, 10);
    expect(uploads, 1);
    for (final file in encrypted) {
      expect(await file.exists(), isFalse);
    }
    expect(keys[0], keys[1]);
    expect((await submit()).id, 11);
    expect(keys[2], isNot(keys[0]));
  });

  test('旧实例缺失成功回执时先核对，不把空对象当作已发送评论', () async {
    for (final empty in <Object>['', <String, dynamic>{}]) {
      final dio = Dio();
      var attempts = 0;
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        attempts++;
        handler.resolve(
            Response(requestOptions: options, statusCode: 201, data: empty));
      }));
      final service = PostReplyService(dio);
      Future<Reply> submit() =>
          service.submit(8, const PostReplyDraft(text: '确认结果'));
      await expectLater(submit(), throwsFormatException);
      await expectLater(submit(), throwsA(isA<ReplyReviewRequired>()));
      expect(attempts, 1);
    }
  });

  test('同一会话复用评论键，重新登录必须先核对，再由用户确认另发', () async {
    final dio = Dio();
    final keys = <String>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      keys.add(options.headers['Idempotency-Key'] as String);
      handler.reject(DioException(requestOptions: options));
    }));
    final replies = PostReplyService(dio,
        submissions: ReplySubmissionStore(MemoryBlobStore()));
    for (final (epoch, mention) in [(7, 2), (7, 2), (7, 3)]) {
      await expectLater(
          replies.submit(
              8, PostReplyDraft(text: '@同名', mentionUserIds: [mention]),
              session: PublishSessionScope(
                  accountId: 1, accountSessionEpoch: epoch)),
          throwsA(isA<DioException>()));
    }
    Future<Reply> afterLogin(bool confirmed) => replies.submit(
        8, const PostReplyDraft(text: '@同名', mentionUserIds: [2]),
        session:
            const PublishSessionScope(accountId: 1, accountSessionEpoch: 8),
        confirmResend: () async => confirmed);
    await expectLater(afterLogin(false), throwsA(isA<ReplyReviewRequired>()));
    expect(keys, hasLength(3));
    await expectLater(afterLogin(true), throwsA(isA<DioException>()));
    expect(keys[0], keys[1]);
    expect(keys.toSet(), hasLength(3));
    // 旧会话的图片处理晚于新会话结束，不能覆盖新会话的待确认项。
    Future<Reply> retry(int epoch) => replies.submit(
        8, const PostReplyDraft(text: '@同名', mentionUserIds: [2]),
        session: PublishSessionScope(accountId: 1, accountSessionEpoch: epoch));
    await expectLater(retry(7), throwsA(isA<PublishSessionChanged>()));
    await expectLater(retry(8), throwsA(isA<DioException>()));
    expect(keys, hasLength(5));
    expect(keys.last, keys[3]);
  });

  test('未确认评论按账号隔离，过期只保留核对提示，确认后才能另发', () async {
    final storage = MemoryBlobStore();
    final submissions = ReplySubmissionStore(storage);
    final keys = <String>[];
    Future<void> attempt(int user) => expectLater(
        submissions.submit<void>(
          session: PublishSessionScope(accountId: user, accountSessionEpoch: 1),
          postId: 8,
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
    expect(jsonDecode(storage.values['2']!), {
      'review:8': {'expires': 0}
    });
    await expectLater(
      ReplySubmissionStore(storage).submit<void>(
        session:
            const PublishSessionScope(accountId: 2, accountSessionEpoch: 2),
        postId: 8,
        action: '同一条草稿',
        suppliedKey: null,
        upload: () async => fail('核对前不得上传'),
        send: (_) async => fail('核对前不得另发'),
      ),
      throwsA(isA<ReplyReviewRequired>()),
    );
    await attempt(1);
    expect(keys[2], keys[0]);
    final entries = jsonDecode(storage.values['1']!);
    entries['同一条草稿']['expires'] = 0;
    storage.values['1'] = jsonEncode(entries);
    var sent = false;
    Future<void> retry({bool? confirmed}) =>
        ReplySubmissionStore(storage).submit<void>(
          session:
              const PublishSessionScope(accountId: 1, accountSessionEpoch: 1),
          postId: 8,
          action: '同一条草稿',
          confirmResend: confirmed == null ? null : () async => confirmed,
          suppliedKey: null,
          upload: () async => null,
          send: (pending) async {
            sent = true;
          },
        );
    await expectLater(retry(), throwsA(isA<ReplyReviewRequired>()));
    expect(storage.values['1'], isNot(contains('同一条草稿')));
    expect(storage.values['1'], isNot(contains(keys[0])));
    await expectLater(
        retry(confirmed: false), throwsA(isA<ReplyReviewRequired>()));
    expect(sent, isFalse);
    await retry(confirmed: true);
    expect(sent, isTrue);
    expect(storage.values.keys, ['2']);
  });

  for (final (code, status, mustReview, shouldUpload) in [
    ('idempotency_request_failed', 409, true, true),
    ('idempotency_request_expired', 409, true, true),
    ('idempotency_result_unavailable', 409, true, true),
    ('idempotency_replay_forbidden', 403, true, true),
    ('idempotency_key_reused', 409, true, true),
    ('idempotency_request_in_progress', 409, false, false),
    ('invalid_attachment', 400, false, true),
    ('not_authorized', 403, false, false),
    ('server_error', 500, false, false),
  ]) {
    test('$code 回复按执行结果处理上传和原请求身份', () async {
      final storage = MemoryBlobStore();
      final sent = <PendingReply>[];
      var uploads = 0;
      Future<int> submit({Future<bool> Function()? review}) =>
          ReplySubmissionStore(storage).submit<int>(
              session: const PublishSessionScope(
                  accountId: 2, accountSessionEpoch: 1),
              postId: 8,
              action: '同文评论',
              suppliedKey: null,
              confirmResend: review,
              upload: () async => ++uploads,
              send: (pending) async {
                sent.add(pending);
                if (sent.length > 1) return 10;
                final request = RequestOptions(path: '/posts/8/replies');
                throw DioException(
                    requestOptions: request,
                    response: Response(
                        requestOptions: request,
                        statusCode: status,
                        data: {'code': code}));
              });
      await expectLater(submit(), throwsA(isA<DioException>()));
      if (mustReview) {
        await expectLater(submit(), throwsA(isA<ReplyReviewRequired>()));
        expect(sent, hasLength(1));
        expect(uploads, 1);
      }
      var prompted = false;
      expect(
          await submit(review: () async {
            prompted = true;
            return true;
          }),
          10);
      expect(prompted, mustReview);
      expect(sent.first.key == sent.last.key, !shouldUpload);
      expect(sent.last.fileId, shouldUpload ? 2 : 1);
      expect(storage.values, isEmpty);
    });
  }

  test('退出时核对标记写失败，同号重登拒绝核对不上传不发送，确认后才另发', () async {
    final storage = _LogoutWriteFailure();
    var submissions = ReplySubmissionStore(storage);
    final sent = <PendingReply>[];
    var uploads = 0;
    var reviews = 0;
    Future<void> submit(int account, int epoch, {bool confirm = false}) =>
        submissions.submit<void>(
          session: PublishSessionScope(
              accountId: account, accountSessionEpoch: epoch),
          postId: 8,
          action: '未确认的带图评论',
          suppliedKey: null,
          upload: () async => ++uploads,
          send: (pending) async {
            sent.add(pending);
            if (sent.length == 1) throw StateError('评论响应丢失');
          },
          confirmResend: () async {
            reviews++;
            return confirm;
          },
        );

    await expectLater(submit(1, 1), throwsStateError);
    storage.refuseWrites = true;
    await expectLater(submissions.clear(1), throwsStateError);
    storage.refuseWrites = false;
    expect(jsonDecode(storage.values.values.single), {
      'review:8': {'expires': 0}
    });
    submissions = ReplySubmissionStore(storage);
    await expectLater(submit(1, 3), throwsA(isA<ReplyReviewRequired>()));
    expect((reviews, uploads, sent.length), (1, 1, 1));
    await submit(2, 1);
    expect((reviews, uploads, sent.length), (1, 2, 2));
    await submit(1, 3, confirm: true);
    expect((reviews, uploads, sent.length), (2, 3, 3));
    expect(sent.last.fileId, 3);
    expect(sent.last.key, isNot(sent.first.key));
    expect(storage.values, isEmpty);
  });

  test('清理已确认回复失败时，重启后再次同文发送使用新操作', () async {
    final storage = _DeleteFailure();
    Future<String> submit() => ReplySubmissionStore(storage).submit<String>(
          session:
              const PublishSessionScope(accountId: 2, accountSessionEpoch: 1),
          postId: 8,
          action: '再说一次',
          suppliedKey: null,
          upload: () async => null,
          send: (pending) async => pending.key,
        );
    final original = await submit();
    expect(await submit(), isNot(original));
  });

  test('旧路径记录先提示核对，确认时退出的账号不能继续上传', () async {
    final storage = _DeleteFailure();
    final submissions = ReplySubmissionStore(storage);
    storage.values['2'] = jsonEncode({
      jsonEncode([8, '原文', '/photo.jpg']): {
        'key': 'old',
        'file_id': 1,
        'expires':
            DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
      }
    });
    await expectLater(
        submissions.submit<int>(
          session:
              const PublishSessionScope(accountId: 2, accountSessionEpoch: 9),
          postId: 8,
          action: '新附件',
          suppliedKey: null,
          confirmResend: () async {
            expect(jsonDecode(storage.values['2']!).keys, ['review:8']);
            await submissions.clear(2);
            return true;
          },
          upload: () async => fail('账号已退出'),
          send: (_) async => fail('账号已退出'),
        ),
        throwsA(isA<PublishSessionChanged>()));
    expect(jsonDecode(storage.values['2']!), {
      'review:8': {'expires': 0}
    });
  });

  test('同一路径替换等长图片，重试只能复用实际内容一致的附件', () async {
    final dir = await Directory.systemTemp.createTemp('reply-replaced-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/same.jpg');
    final dio = Dio();
    final uploads = <List<int>>[];
    final fileIds = <String?>[];
    final keys = <String>[];
    dio.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) async {
      final form = options.data as FormData;
      if (options.path == '/upload') {
        uploads.add(
            await form.files.single.value.finalize().expand((b) => b).toList());
        handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {'file_id': uploads.length}));
        return;
      }
      fileIds.add(Map.fromEntries(form.fields)['file_ids']);
      keys.add(options.headers['Idempotency-Key'] as String);
      handler.reject(DioException(
          requestOptions: options, type: DioExceptionType.receiveTimeout));
    }));
    final disk = MemoryBlobStore();
    for (final byte in [4, 5, 5]) {
      await file.writeAsBytes([1, 2, 3, byte]);
      final service =
          PostReplyService(dio, submissions: ReplySubmissionStore(disk));
      await expectLater(
          service.submit(
              8, PostReplyDraft(text: '同文', localImage: XFile(file.path)),
              session: const PublishSessionScope(
                  accountId: 1, accountSessionEpoch: 1)),
          throwsA(isA<DioException>()));
    }
    expect(uploads, [
      [1, 2, 3, 4],
      [1, 2, 3, 5]
    ]);
    expect(fileIds, ['1', '2', '2']);
    expect(keys[0], isNot(keys[1]));
    expect(keys[1], keys[2]);
    expect(disk.values['1'], isNot(contains(file.path)));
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
