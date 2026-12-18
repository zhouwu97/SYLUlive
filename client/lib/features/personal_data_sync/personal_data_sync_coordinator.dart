import '../campus_data/erke/erke_repository.dart';
import 'erke_snapshot_upload.dart';
import 'personal_data_sync_result.dart';

/// 本次二课更新所需的临时凭据；不得序列化、缓存或上传到服务器。
class PersonalErkeCredentials {
  const PersonalErkeCredentials({
    required this.studentId,
    required this.casPassword,
    required this.erkePassword,
  });

  final String studentId;
  final String casPassword;
  final String erkePassword;
}

/// 二课适配器复用既有 WebVPN 和解析器，只持有调用期间的临时凭据。
class ErkeRepositoryPersonalSyncGateway {
  ErkeRepositoryPersonalSyncGateway({
    required ErkeRepository repository,
    required Future<PersonalErkeCredentials?> Function() requestCredentials,
    ErkeSnapshotUploadGateway? snapshotUploader,
    ErkeSnapshotUploadPolicyStore? uploadPolicyStore,
    Future<ErkeSnapshotUploadPolicy?> Function()? requestUploadPolicy,
    required bool Function() isCurrent,
  })  : _repository = repository,
        _requestCredentials = requestCredentials,
        _snapshotUploader = snapshotUploader,
        _uploadPolicyStore = uploadPolicyStore,
        _requestUploadPolicy = requestUploadPolicy,
        _isCurrent = isCurrent;

  final ErkeRepository _repository;
  final Future<PersonalErkeCredentials?> Function() _requestCredentials;
  final ErkeSnapshotUploadGateway? _snapshotUploader;
  final ErkeSnapshotUploadPolicyStore? _uploadPolicyStore;
  final Future<ErkeSnapshotUploadPolicy?> Function()? _requestUploadPolicy;
  final bool Function() _isCurrent;

  Future<PersonalSyncItemResult> syncErke() async {
    final credentials = _isCurrent() ? await _requestCredentials() : null;
    if (!_isCurrent()) {
      return const PersonalSyncItemResult(
        status: PersonalSyncItemStatus.skipped,
        message: '账号或页面已切换',
      );
    }
    if (credentials == null) {
      return const PersonalSyncItemResult(
        status: PersonalSyncItemStatus.permissionDenied,
        message: '未授权更新二课数据',
      );
    }
    final updated = await _repository.loginAndFetch(
      credentials.studentId,
      credentials.casPassword,
      credentials.erkePassword,
    );
    if (!_isCurrent()) {
      return const PersonalSyncItemResult(
        status: PersonalSyncItemStatus.skipped,
        message: '账号或页面已切换',
      );
    }
    if (updated) {
      String? uploadMessage;
      try {
        uploadMessage = await _uploadAuthorizedSnapshot();
      } catch (_) {
        uploadMessage = '二课已更新，但摘要上传未完成，可稍后重试';
      }
      final messages = [
        if (_repository.fetchError != null) _repository.fetchError!,
        if (uploadMessage != null) uploadMessage,
      ];
      return PersonalSyncItemResult(
        status: PersonalSyncItemStatus.success,
        isPartial: _repository.lastRefreshPartial,
        message: messages.isEmpty ? null : messages.join('；'),
      );
    }
    if (_repository.hasCachedData) {
      return PersonalSyncItemResult(
        status: PersonalSyncItemStatus.usingOldCache,
        message: _repository.fetchError ?? '二课更新失败，继续使用已有缓存',
      );
    }
    return PersonalSyncItemResult(
      status: PersonalSyncItemStatus.failed,
      message: _repository.fetchError ?? '更新二课数据失败',
    );
  }

  /// 上传只发生在本地更新成功之后；上传错误不能影响本地缓存和本次二课更新结果。
  Future<String?> _uploadAuthorizedSnapshot() async {
    final uploader = _snapshotUploader;
    final policyStore = _uploadPolicyStore;
    if (uploader == null || policyStore == null) return null;
    if (_repository.lastRefreshPartial) {
      return '部分二课数据未更新，摘要暂未上传，请完整刷新后重试';
    }

    var policy = await policyStore.read();
    if (!_isCurrent()) return null;
    if (policy == ErkeSnapshotUploadPolicy.askEveryUpdate) {
      policy = await _requestUploadPolicy?.call() ?? policy;
    }
    if (!_isCurrent()) return null;
    switch (policy) {
      case ErkeSnapshotUploadPolicy.askEveryUpdate:
        return '二课摘要未上传，下次更新时会再次询问';
      case ErkeSnapshotUploadPolicy.neverUpload:
        await policyStore.write(policy);
        return '已按你的设置保留二课摘要在本机';
      case ErkeSnapshotUploadPolicy.autoUploadSummary:
        await policyStore.write(policy);
        break;
      case ErkeSnapshotUploadPolicy.uploadThisTime:
        break;
    }

    final snapshot = await _repository.readSnapshotForAuthorizedUpload();
    if (!_isCurrent()) return null;
    if (snapshot == null) return '二课已更新，但未找到可上传的本地快照';
    if (snapshot.isPartial) return '缓存包含未更新数据，摘要暂未上传，请完整刷新后重试';
    try {
      await uploader.upload(snapshot);
      return '二课摘要已按授权上传';
    } on ErkeSnapshotUploadException {
      return '二课已更新，但摘要上传失败';
    }
  }
}
