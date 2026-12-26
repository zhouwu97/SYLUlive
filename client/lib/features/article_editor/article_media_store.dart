import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/post.dart';
import '../../models/publish_image_item.dart';
import '../../services/publish_session_scope.dart';

enum ArticleMediaStatus { idle, uploading, done, failed, missing }

/// 单个文章图片资源的上传与本地副本状态。
class ArticleMediaAsset {
  ArticleMediaAsset({
    required this.assetId,
    this.localPath,
    this.remoteImage,
    this.fileId = 0,
    this.status = ArticleMediaStatus.idle,
    this.progress = 0,
    this.errorMessage,
  });

  final String assetId;
  String? localPath;
  final PostImage? remoteImage;
  int fileId;
  ArticleMediaStatus status;
  double progress;
  String? errorMessage;

  bool get isReady => status == ArticleMediaStatus.done && fileId > 0;
}

typedef ArticleImageUploader = Future<UploadImageResult> Function(
  XFile file, {
  required PublishSessionScope session,
  void Function(int sent, int total)? onProgress,
});

/// 独立维护文章图片资源的上传状态与草稿本地副本。
///
/// 撤销删图时不移除映射，重做时直接复用已成功的 `fileId`，避免重复上传。
class ArticleMediaStore extends ChangeNotifier {
  ArticleMediaStore({
    required ArticleImageUploader uploader,
    required bool Function() isSessionValid,
    required PublishSessionScope Function() sessionOf,
    Future<Directory> Function(int userId, String draftId)? draftDirResolver,
  })  : _uploader = uploader,
        _isSessionValid = isSessionValid,
        _sessionOf = sessionOf,
        _draftDirResolver = draftDirResolver;

  final ArticleImageUploader _uploader;
  final bool Function() _isSessionValid;
  final PublishSessionScope Function() _sessionOf;
  final Future<Directory> Function(int userId, String draftId)?
      _draftDirResolver;

  static const int maxConcurrentUploads = 3;
  final Map<String, ArticleMediaAsset> _assets = {};
  final List<String> _uploadQueue = [];
  int _activeUploads = 0;
  int _seq = 0;

  String _nextId() {
    _seq++;
    return 'a_${DateTime.now().millisecondsSinceEpoch}_$_seq';
  }

  ArticleMediaAsset? get(String assetId) => _assets[assetId];

  int fileIdOf(String assetId) => _assets[assetId]?.fileId ?? 0;

  bool hasActiveUploads(Iterable<String> assetIds) => assetIds.any((id) {
        final a = _assets[id];
        return a != null &&
            (a.status == ArticleMediaStatus.uploading ||
                _uploadQueue.contains(id));
      });

  bool hasFailedUploads(Iterable<String> assetIds) => assetIds.any((id) {
        final a = _assets[id];
        return a != null && a.status == ArticleMediaStatus.failed;
      });

  bool hasMissingAssets(Iterable<String> assetIds) => assetIds.any((id) {
        final a = _assets[id];
        return a == null || a.status == ArticleMediaStatus.missing;
      });

  bool allReady(Iterable<String> assetIds) => assetIds.every((id) {
        final a = _assets[id];
        return a != null && a.isReady;
      });

  /// 注册缺失图片占位，保留块位置与图注，等待用户显式重新选图或删除。
  String registerMissing({String? preferredId, String? reason}) {
    final id = preferredId ?? _nextId();
    _assets[id] = ArticleMediaAsset(
      assetId: id,
      status: ArticleMediaStatus.missing,
      errorMessage: reason ?? '图片资源不可用',
    );
    notifyListeners();
    return id;
  }

  /// 就地替换缺失或失败图片的本地文件并重新上传，保持原块 ID 与图注不变。
  void replaceWithLocalAndUpload(String assetId, String localPath) {
    _assets[assetId] = ArticleMediaAsset(
      assetId: assetId,
      localPath: localPath,
      status: ArticleMediaStatus.idle,
    );
    notifyListeners();
    upload(assetId);
  }

  /// 注册已发布文章的远程图片（编辑模式，无需重新上传）。
  String registerRemote(PostImage image) {
    final id = _nextId();
    _assets[id] = ArticleMediaAsset(
      assetId: id,
      remoteImage: image,
      fileId: image.fileId,
      status: ArticleMediaStatus.done,
      progress: 1,
    );
    return id;
  }

  /// 注册本地图片并立刻启动异步预上传。
  String registerLocalAndUpload(String localPath, {String? preferredId}) {
    final id = preferredId ?? _nextId();
    final asset = ArticleMediaAsset(
      assetId: id,
      localPath: localPath,
      status: ArticleMediaStatus.idle,
    );
    _assets[id] = asset;
    notifyListeners();
    upload(id);
    return id;
  }

  /// 将图片入队并按并发上限 [maxConcurrentUploads] 调度上传，避免 20 图同时并发。
  Future<void> upload(String assetId) async {
    final asset = _assets[assetId];
    if (asset == null ||
        asset.localPath == null ||
        asset.localPath!.isEmpty ||
        asset.status == ArticleMediaStatus.uploading ||
        asset.isReady ||
        _uploadQueue.contains(assetId)) {
      return;
    }
    if (!File(asset.localPath!).existsSync()) {
      asset.status = ArticleMediaStatus.failed;
      asset.errorMessage = '本地图片文件不存在';
      notifyListeners();
      return;
    }
    if (_activeUploads >= maxConcurrentUploads) {
      _uploadQueue.add(assetId);
      notifyListeners();
      return;
    }
    await _runUpload(assetId);
  }

  Future<void> _runUpload(String assetId) async {
    final asset = _assets[assetId];
    if (asset == null ||
        asset.localPath == null ||
        asset.localPath!.isEmpty ||
        asset.status == ArticleMediaStatus.uploading ||
        asset.isReady) {
      return;
    }
    _activeUploads++;
    asset.status = ArticleMediaStatus.uploading;
    asset.progress = 0.05;
    asset.errorMessage = null;
    notifyListeners();

    final scope = _sessionOf();
    try {
      final result = await _uploader(
        XFile(asset.localPath!),
        session: scope,
        onProgress: (sent, total) {
          if (!_isSessionValid() || total <= 0) return;
          asset.progress = (sent / total).clamp(0.05, 0.99);
          notifyListeners();
        },
      );
      if (!_isSessionValid()) return;
      if (result.isSuccess && result.fileId != null && result.fileId! > 0) {
        asset.fileId = result.fileId!;
        asset.status = ArticleMediaStatus.done;
        asset.progress = 1;
        asset.errorMessage = null;
      } else {
        asset.status = ArticleMediaStatus.failed;
        asset.errorMessage = result.message ?? '图片上传失败';
      }
    } catch (e) {
      if (!_isSessionValid()) return;
      asset.status = ArticleMediaStatus.failed;
      asset.errorMessage = '图片上传失败';
    } finally {
      _activeUploads--;
      if (_isSessionValid()) {
        notifyListeners();
        _drainUploadQueue();
      }
    }
  }

  void _drainUploadQueue() {
    while (_activeUploads < maxConcurrentUploads && _uploadQueue.isNotEmpty) {
      final nextId = _uploadQueue.removeAt(0);
      _runUpload(nextId);
    }
  }

  /// 把草稿引用的本地图片复制到应用私有目录，防止系统清缓存导致杀进程后丢图。
  ///
  /// 若复制期间会话失效或草稿世代过期（[shouldContinue] 返回 false），立刻中止并停止写入，
  /// 不回写已过期的 `asset.localPath`。
  Future<Map<String, String>> persistLocalCopiesForDraft({
    required int userId,
    required String draftId,
    required Iterable<String> assetIds,
    bool Function()? shouldContinue,
  }) async {
    final result = <String, String>{};
    if (kIsWeb || userId <= 0 || assetIds.isEmpty) return result;
    if (shouldContinue != null && !shouldContinue()) return result;
    final resolver = _draftDirResolver;
    final dir = resolver != null
        ? await resolver(userId, draftId)
        : await _draftImagesDir(userId, draftId);
    for (final aid in assetIds) {
      if (shouldContinue != null && !shouldContinue()) return result;
      final asset = _assets[aid];
      final srcPath = asset?.localPath;
      if (srcPath == null || srcPath.isEmpty) continue;
      final srcFile = File(srcPath);
      if (!srcFile.existsSync()) continue;
      if (p.isWithin(dir.path, srcPath)) {
        result[aid] = srcPath;
        continue;
      }
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      final ext = p.extension(srcPath).isEmpty ? '.jpg' : p.extension(srcPath);
      final dstPath = p.join(dir.path, '$aid$ext');
      await srcFile.copy(dstPath);
      if (shouldContinue != null && !shouldContinue()) {
        try {
          await File(dstPath).delete();
        } catch (_) {}
        return result;
      }
      asset!.localPath = dstPath;
      result[aid] = dstPath;
    }
    return result;
  }

  static Future<Directory> _draftImagesDir(int userId, String draftId) async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'post_drafts', 'u_$userId', draftId));
  }

  static Future<void> deleteDraftFiles(int userId, String draftId) async {
    if (kIsWeb || userId <= 0) return;
    try {
      final dir = await _draftImagesDir(userId, draftId);
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  static Future<void> clearAccountDraftFiles(int userId) async {
    if (kIsWeb || userId <= 0) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'post_drafts', 'u_$userId'));
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (_) {}
  }
}
