import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:flutter/services.dart' show PlatformException;
import 'package:pointycastle/export.dart';
import '../../../platform/contracts/secure_store.dart';
import '../../../platform/contracts/preferences_store.dart';
import '../../academic/domain/academic_provider.dart';
import '../../academic/storage/academic_connection_store.dart';

import 'account_cache_namespace.dart';
import 'personal_snapshot_file_backend.dart';
import 'personal_snapshot_file_backend_base.dart';
import 'personal_snapshot_models.dart';

abstract interface class PersonalSnapshotSecureStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class PlatformPersonalSnapshotSecureStore
    implements PersonalSnapshotSecureStore {
  const PlatformPersonalSnapshotSecureStore();

  static final AppSecretStore _storage = AppSecretStore.current();

  @override
  Future<String?> read(String key) => _storage.read(key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key, value);

  @override
  Future<void> delete(String key) => _storage.delete(key);
}

abstract interface class AccountScopedSnapshotStore {
  String get accountFingerprint;

  Future<PersonalSnapshot?> read({
    required PersonalDataType type,
    required String sourceSystem,
    required String sourceAccountId,
  });

  Future<void> write({
    required PersonalDataType type,
    required int schemaVersion,
    required String sourceSystem,
    required String sourceAccountId,
    required Map<String, dynamic> payload,
    DateTime? fetchedAt,
    DateTime? expiresAt,
  });

  Future<void> deleteType(PersonalDataType type);

  /// 先删除账号密钥，再删除密文，形成加密擦除。
  Future<void> clearUser();

  Future<void> close();
}

/// AES-256-GCM 文件保险箱。
///
/// 数据密钥和设备盐只存在 FlutterSecureStorage；文件系统只保存密文信封。
class AesGcmAccountScopedSnapshotStore implements AccountScopedSnapshotStore {
  AesGcmAccountScopedSnapshotStore({
    required String appUserId,
    String? identityNamespace,
    PersonalSnapshotSecureStore secureStore =
        const PlatformPersonalSnapshotSecureStore(),
    PersonalSnapshotFileBackend? fileBackend,
    Uint8List Function(int length)? randomBytes,
  })  : _appUserId = appUserId,
        _accountHash = _validateAccount(appUserId),
        _storageHash = _validateStorageNamespace(
          identityNamespace,
          fallback: _validateAccount(appUserId),
        ),
        _secureStore = secureStore,
        _fileBackend = fileBackend ?? createPersonalSnapshotFileBackend(),
        _randomBytes = randomBytes ?? _secureRandomBytes;

  static const int encryptionVersion = 1;
  static const int envelopeVersion = 1;
  static const int _keyLength = 32;
  static const int _nonceLength = 12;
  static const int _tagBits = 128;
  static const int _maxPayloadBytes = 10 * 1024 * 1024;
  static const String _keyPrefix = 'ai_personal_vault_key/';
  static const String _deviceSaltKey = 'ai_personal_vault_device_salt/v1';

  static final Map<String, Future<Uint8List>> _inFlightSecrets =
      <String, Future<Uint8List>>{};

  final String _accountHash;
  final String _appUserId;
  final String _storageHash;
  final PersonalSnapshotSecureStore _secureStore;
  final PersonalSnapshotFileBackend _fileBackend;
  final Uint8List Function(int length) _randomBytes;

  @override
  String get accountFingerprint => _accountHash;

  /// 同一 App 账号下的不同 Provider 使用独立物理目录和数据密钥。
  String get storageNamespace => _storageHash;

  String get _storageKey => '$_keyPrefix$_storageHash/v1';

  static final Map<String, Future<void>> _mutationTails = {};

  Future<T> _mutate<T>(Future<T> Function() action) {
    final previous = _mutationTails[_storageHash] ?? Future<void>.value();
    final operation = previous.then((_) => action());
    final tail = operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _mutationTails[_storageHash] = tail;
    // 仅在尾部 Future 完成后清理队列；调用方收到 operation 完成时，尾部
    // 回调可能尚未运行，过早清理会让相邻读改写操作并发覆盖快照。
    tail.whenComplete(() {
      if (identical(_mutationTails[_storageHash], tail)) {
        _mutationTails.remove(_storageHash);
      }
    });
    return operation;
  }

  @override
  Future<void> write({
    required PersonalDataType type,
    required int schemaVersion,
    required String sourceSystem,
    required String sourceAccountId,
    required Map<String, dynamic> payload,
    DateTime? fetchedAt,
    DateTime? expiresAt,
  }) => _mutate(() => _write(type: type, schemaVersion: schemaVersion,
      sourceSystem: sourceSystem, sourceAccountId: sourceAccountId,
      payload: payload, fetchedAt: fetchedAt, expiresAt: expiresAt));

  /// 迁移旧共享保险箱时必须验证密文内的来源身份，不能直接删账号 DEK。
  /// 与写入共用物理目录队列，防止校验后误删刚被另一个身份覆盖的快照。
  Future<void> deleteMatchingSource({
    required PersonalDataType type,
    required String sourceSystem,
    required String sourceAccountId,
  }) => _mutate(() async {
    final snapshot = await read(type: type, sourceSystem: sourceSystem,
        sourceAccountId: sourceAccountId);
    if (snapshot != null) {
      await _fileBackend.deleteType(accountHash: _storageHash, type: type);
    }
  });

  Future<void> _write({
    required PersonalDataType type,
    required int schemaVersion,
    required String sourceSystem,
    required String sourceAccountId,
    required Map<String, dynamic> payload,
    DateTime? fetchedAt,
    DateTime? expiresAt,
  }) async {
    if (schemaVersion < 1) {
      throw const PersonalSnapshotStoreException('个人数据 SchemaVersion 必须大于 0');
    }
    final normalizedSystem = sourceSystem.trim().toLowerCase();
    final normalizedAccount = sourceAccountId.trim().toLowerCase();
    final preferences = AppPreferencesStore.maybeInstance;
    if (_storageHash == _accountHash && normalizedSystem == 'edu' &&
        (type == PersonalDataType.academic || type == PersonalDataType.schedule) &&
        preferences != null) {
      final identity = AcademicIdentityKey(appUserId: _appUserId,
          providerId: AcademicProviderId.syluUndergraduate, studentId: sourceAccountId);
      // 旧兼容写入也要遵守身份清理墓碑，不能在新身份启用缓存后复活旧快照。
      final connection = AcademicConnectionStore(identity, preferences);
      // 未建立过教务生命周期记录时允许初始化快照；一旦记录存在且已断开，
      // 才由墓碑阻止旧身份数据重新落盘。
      if (connection.cleanupPending ||
          (connection.initialized && !connection.connected)) {
        if (type == PersonalDataType.schedule) {
          throw const PersonalSnapshotStoreException('教务连接已失效，未写入课表');
        }
        return;
      }
    }
    if (normalizedSystem.isEmpty || normalizedAccount.isEmpty) {
      throw const PersonalSnapshotStoreException('个人数据缺少可校验的来源账号');
    }

    final payloadJson = jsonEncode(payload);
    final payloadBytes = utf8.encode(payloadJson);
    if (payloadBytes.length > _maxPayloadBytes) {
      throw const PersonalSnapshotStoreException('个人数据快照超过本地容量限制');
    }
    final sourceFingerprint = await _sourceFingerprintForWrite(
      normalizedSystem,
      normalizedAccount,
    );
    final fetchedAtUtc = (fetchedAt ?? DateTime.now()).toUtc();
    final expiresAtUtc = expiresAt?.toUtc();

    final key = await _loadOrCreateSecret(
      keyName: _storageKey,
      expectedLength: _keyLength,
    );
    final nonce = _randomBytes(_nonceLength);
    if (nonce.length != _nonceLength) {
      throw const PersonalSnapshotStoreException('无法生成个人数据加密随机数');
    }
    final envelopeBytes = await _runCrypto(
      _sealSnapshot,
      (
        payloadJson: payloadJson,
        payloadBytes: payloadBytes,
        record: <String, Object?>{
          'app_user_id': _accountHash,
          'source_account_fingerprint': sourceFingerprint,
          'data_type': type.storageValue,
          'schema_version': schemaVersion,
          'encryption_version': encryptionVersion,
          'fetched_at': fetchedAtUtc.toIso8601String(),
          'expires_at': expiresAtUtc?.toIso8601String(),
        },
        envelope: <String, Object?>{
          'envelope_version': envelopeVersion,
          'encryption_version': encryptionVersion,
          'account_hash': _storageHash,
          'data_type': type.storageValue,
          'nonce': base64Encode(nonce),
        },
        key: key,
        nonce: nonce,
        aad: _aad(type),
      ),
      payloadBytes.length,
    );
    await _fileBackend.write(
      accountHash: _storageHash,
      type: type,
      bytes: envelopeBytes,
    );
  }

  @override
  Future<PersonalSnapshot?> read({
    required PersonalDataType type,
    required String sourceSystem,
    required String sourceAccountId,
  }) async {
    final encrypted = await _fileBackend.read(
      accountHash: _storageHash,
      type: type,
    );
    if (encrypted == null || encrypted.isEmpty) return null;

    try {
      // DEK 缺失（或已随密文级损坏自愈清理）：该 namespace 不再有可读密文，
      // 清掉该类型残留密文并返回无缓存，交给上层重新拉取重建，而不是让
      // 用户无限重试 restoreFailed。这里不能再进 _mutate 队列：read 可能
      // 已在某个 _mutate 任务内被调用（如 deleteMatchingSource），内层排队
      // 会互相等待死锁；此清理只发生在 namespace 已整体作废时，竞争无害。
      // 密钥先读出再交给解密任务；信封校验仍先于“密钥缺失”判断。
      final key = await _readExistingSecret(
        keyName: _storageKey,
        expectedLength: _keyLength,
      );
      final opened = await _runCrypto(
        _openSnapshot,
        (
          encrypted: encrypted,
          key: key,
          aad: _aad(type),
          storageHash: _storageHash,
          accountHash: _accountHash,
          dataType: type.storageValue,
        ),
        encrypted.length,
      );
      if (opened == null) {
        await _fileBackend.deleteType(accountHash: _storageHash, type: type);
        return null;
      }
      final record = opened.record;

      final expectedSource = await _sourceFingerprintForRead(
        sourceSystem.trim().toLowerCase(),
        sourceAccountId.trim().toLowerCase(),
      );
      if (record['source_account_fingerprint'] != expectedSource) {
        return null;
      }

      final actualHash = opened.contentHash;
      final payloadValue = opened.payload;
      if (record['content_hash'] != actualHash || payloadValue == null) {
        throw const FormatException('个人数据内容哈希不匹配');
      }

      final fetchedAt = DateTime.tryParse(
        record['fetched_at'] as String,
      )?.toUtc();
      final expiresAtValue = record['expires_at'];
      final expiresAt = expiresAtValue == null
          ? null
          : DateTime.tryParse(expiresAtValue as String)?.toUtc();
      if (fetchedAt == null || (expiresAtValue != null && expiresAt == null)) {
        throw const FormatException('个人数据时间格式错误');
      }

      return PersonalSnapshot(
        appUserFingerprint: _accountHash,
        sourceAccountFingerprint:
            record['source_account_fingerprint'] as String,
        type: type,
        schemaVersion: record['schema_version'] as int,
        encryptionVersion: encryptionVersion,
        fetchedAt: fetchedAt,
        expiresAt: expiresAt,
        contentHash: actualHash,
        payload: Map<String, dynamic>.from(payloadValue),
      );
    } on PersonalSnapshotStoreException {
      rethrow;
    } on InvalidCipherTextException {
      throw const PersonalSnapshotStoreException('个人数据密文认证失败，已拒绝读取');
    } on FormatException {
      throw const PersonalSnapshotStoreException('个人数据密文无效，已拒绝读取');
    } catch (_) {
      throw const PersonalSnapshotStoreException('个人数据读取失败，已拒绝使用');
    }
  }

  @override
  Future<void> deleteType(PersonalDataType type) {
    return _mutate(() => _fileBackend.deleteType(accountHash: _storageHash, type: type));
  }

  @override
  Future<void> clearUser() => _mutate(() async {
    // 先删除密钥；即使文件清理失败，残留密文也无法继续解密。
    await _secureStore.delete(_storageKey);
    await _fileBackend.deleteUser(_storageHash);
  });

  /// 仅用于“清除全部本地个人数据”设置项，不删除其他业务密钥。
  static Future<void> clearAllVaultData({
    PersonalSnapshotSecureStore secureStore =
        const PlatformPersonalSnapshotSecureStore(),
    PersonalSnapshotFileBackend? fileBackend,
  }) async {
    // 只能删除设备盐，使所有账号的数据失效（加密擦除）。无法使用 readAll 获取其他密钥。
    await secureStore.delete(_deviceSaltKey);
    await (fileBackend ?? createPersonalSnapshotFileBackend()).deleteAll();
  }

  @override
  Future<void> close() async {
    // 密钥不在实例中缓存；每次操作结束后 Vault 即处于关闭状态。
  }

  Future<String> _sourceFingerprintForWrite(
    String sourceSystem,
    String sourceAccountId,
  ) async {
    _validateSource(sourceSystem, sourceAccountId);
    final salt = await _loadOrCreateSecret(
      keyName: _deviceSaltKey,
      expectedLength: _keyLength,
    );
    return _hashSource(sourceSystem, sourceAccountId, salt);
  }

  Future<String> _sourceFingerprintForRead(
    String sourceSystem,
    String sourceAccountId,
  ) async {
    _validateSource(sourceSystem, sourceAccountId);
    // 设备盐密文级损坏时在此处自愈（清空全部 Vault 并删除盐）；本次读取
    // 报告设备盐不可用，重试时文件已清空、走无缓存重新拉取。
    final salt = await _readSecretOrDiscardCorrupted(
      _deviceSaltKey,
      _keyLength,
    );
    if (salt == null) {
      throw const PersonalSnapshotStoreException('个人数据设备盐不可用，已拒绝读取本地密文');
    }
    return _hashSource(sourceSystem, sourceAccountId, salt);
  }

  String _hashSource(
    String sourceSystem,
    String sourceAccountId,
    Uint8List salt,
  ) {
    final material = '$sourceSystem|$sourceAccountId|${base64Encode(salt)}';
    return sha256.convert(utf8.encode(material)).toString();
  }

  void _validateSource(String sourceSystem, String sourceAccountId) {
    if (sourceSystem.isEmpty || sourceAccountId.isEmpty) {
      throw const PersonalSnapshotStoreException('个人数据缺少可校验的来源账号');
    }
  }

  Future<Uint8List> _loadOrCreateSecret({
    required String keyName,
    required int expectedLength,
  }) async {
    final inFlightKey = '${identityHashCode(_secureStore)}|$keyName';
    final inFlight = _inFlightSecrets[inFlightKey];
    if (inFlight != null) return Uint8List.fromList(await inFlight);

    final future = () async {
      final existing =
          await _readSecretOrDiscardCorrupted(keyName, expectedLength);
      if (existing != null) return existing;

      final generated = _randomBytes(expectedLength);
      if (generated.length != expectedLength) {
        throw const PersonalSnapshotStoreException('无法生成个人数据安全密钥');
      }
      await _secureStore.write(keyName, base64Encode(generated));
      final verified = await _decodeSecret(keyName, expectedLength);
      if (verified == null) {
        throw const PersonalSnapshotStoreException('个人数据安全密钥保存失败');
      }
      return verified;
    }();
    _inFlightSecrets[inFlightKey] = future;

    try {
      final value = await future;
      return Uint8List.fromList(value);
    } finally {
      _inFlightSecrets.remove(inFlightKey);
    }
  }

  Future<Uint8List?> _readExistingSecret({
    required String keyName,
    required int expectedLength,
  }) {
    return _readSecretOrDiscardCorrupted(keyName, expectedLength);
  }

  /// 读取密钥材料。密文与 KeyStore 永久失配时自愈：按 [_discardCorruptedSecret]
  /// 清理后返回 null（视为不存在）；临时存储故障向上抛出，保持可重试语义。
  Future<Uint8List?> _readSecretOrDiscardCorrupted(
    String keyName,
    int expectedLength,
  ) async {
    try {
      return await _decodeSecret(keyName, expectedLength);
    } catch (error) {
      if (error is! PlatformException ||
          classifySecretStoreFailure(error) !=
              SecretStoreFailureKind.corruptedCiphertext) {
        rethrow;
      }
      await _discardCorruptedSecret(keyName);
      return null;
    }
  }

  Future<void> _discardCorruptedSecret(String keyName) async {
    try {
      if (keyName == _deviceSaltKey) {
        // 设备盐是全部快照来源指纹的根；换盐后旧密文的指纹全部失效，
        // 必须一并清除，防止出现“文件在但指纹不匹配”的幽灵缓存。
        await _secureStore.delete(_deviceSaltKey);
        await _fileBackend.deleteAll();
      } else {
        // 单个身份的 DEK 损坏只废弃该 namespace 的密文，可重新拉取重建。
        await _secureStore.delete(keyName);
        await _fileBackend.deleteUser(_storageHash);
      }
    } catch (cleanupError) {
      debugPrint('清理损坏的个人数据安全密钥失败: $cleanupError');
    }
  }

  Future<Uint8List?> _decodeSecret(String keyName, int expectedLength) async {
    final raw = await _secureStore.read(keyName);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = base64Decode(raw);
      if (decoded.length != expectedLength) {
        throw const FormatException('安全密钥长度错误');
      }
      return decoded;
    } on FormatException {
      throw const PersonalSnapshotStoreException('个人数据安全密钥无效');
    }
  }

  /// 小快照直接在当前 isolate 处理；后台 isolate 的启动开销只值得花在大快照上。
  static const int _backgroundCryptoBytes = 32 * 1024;

  /// pointycastle 的 AES-GCM 是纯 Dart 实现，几百 KB 的成绩快照要数百毫秒，
  /// 在 UI isolate 上执行会让动画整段停住。
  static Future<R> _runCrypto<Q, R>(R Function(Q) work, Q input, int bytes) =>
      bytes < _backgroundCryptoBytes
          ? Future.sync(() => work(input))
          : compute(work, input);

  Uint8List _aad(PersonalDataType type) {
    return Uint8List.fromList(
      utf8.encode(
        '$_storageHash|${type.storageValue}|'
        '$envelopeVersion|$encryptionVersion',
      ),
    );
  }

  static Uint8List _processGcm({
    required bool encrypting,
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List aad,
    required Uint8List input,
  }) {
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        encrypting,
        AEADParameters(KeyParameter(key), _tagBits, nonce, aad),
      );
    return cipher.process(input);
  }

  static String _validateAccount(String appUserId) {
    final fingerprint = AccountCacheNamespace.fingerprint(appUserId);
    if (fingerprint.isEmpty) {
      throw ArgumentError.value(appUserId, 'appUserId');
    }
    return fingerprint;
  }

  static String _validateStorageNamespace(
    String? raw, {
    required String fallback,
  }) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return fallback;
    // AcademicIdentityKey.storageId 已是 64 位十六进制；其他调用方按
    // 完整字符串重新哈希，禁止把学号或 App 用户 ID直接作为文件名。
    if (RegExp(r'^[a-f0-9]{64}$').hasMatch(value)) return value;
    return AccountCacheNamespace.fingerprint(value);
  }

  static Uint8List _secureRandomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }
}

typedef _SealInput = ({
  String payloadJson,
  Uint8List payloadBytes,
  Map<String, Object?> record,
  Map<String, Object?> envelope,
  Uint8List key,
  Uint8List nonce,
  Uint8List aad,
});

/// 摘要、记录序列化、AES-GCM 与信封编码；纯计算，可在后台 isolate 执行。
Uint8List _sealSnapshot(_SealInput input) {
  final plaintext = jsonEncode(<String, Object?>{
    ...input.record,
    'content_hash': sha256.convert(input.payloadBytes).toString(),
    'payload_json': input.payloadJson,
  });
  final ciphertext = AesGcmAccountScopedSnapshotStore._processGcm(
    encrypting: true,
    key: input.key,
    nonce: input.nonce,
    aad: input.aad,
    input: Uint8List.fromList(utf8.encode(plaintext)),
  );
  final envelope = jsonEncode(<String, Object?>{
    ...input.envelope,
    'ciphertext': base64Encode(ciphertext),
  });
  return Uint8List.fromList(utf8.encode(envelope));
}

typedef _OpenInput = ({
  Uint8List encrypted,
  Uint8List? key,
  Uint8List aad,
  String storageHash,
  String accountHash,
  String dataType,
});

typedef _OpenedSnapshot = ({
  Map<String, dynamic> record,
  String contentHash,
  Map<String, dynamic>? payload,
});

/// 校验信封、解密并解析记录；密钥缺失时返回 null。
/// 内容哈希不符时 payload 为 null，由调用方在来源指纹核对后拒绝。
_OpenedSnapshot? _openSnapshot(_OpenInput input) {
  final envelopeValue = jsonDecode(utf8.decode(input.encrypted));
  if (envelopeValue is! Map) {
    throw const FormatException('密文信封格式错误');
  }
  final envelopeValid = envelopeValue['envelope_version'] ==
          AesGcmAccountScopedSnapshotStore.envelopeVersion &&
      envelopeValue['encryption_version'] ==
          AesGcmAccountScopedSnapshotStore.encryptionVersion &&
      envelopeValue['account_hash'] == input.storageHash &&
      envelopeValue['data_type'] == input.dataType &&
      envelopeValue['nonce'] is String &&
      envelopeValue['ciphertext'] is String;
  if (!envelopeValid) {
    throw const FormatException('密文信封归属校验失败');
  }
  final key = input.key;
  if (key == null) return null;

  final nonce = base64Decode(envelopeValue['nonce'] as String);
  final ciphertext = base64Decode(envelopeValue['ciphertext'] as String);
  if (nonce.length != AesGcmAccountScopedSnapshotStore._nonceLength ||
      ciphertext.length <= AesGcmAccountScopedSnapshotStore._tagBits ~/ 8) {
    throw const FormatException('密文参数错误');
  }
  final plaintext = AesGcmAccountScopedSnapshotStore._processGcm(
    encrypting: false,
    key: key,
    nonce: nonce,
    aad: input.aad,
    input: ciphertext,
  );

  final recordValue = jsonDecode(utf8.decode(plaintext));
  if (recordValue is! Map) {
    throw const FormatException('个人数据内容格式错误');
  }
  final record = Map<String, dynamic>.from(recordValue);
  final recordValid = record['app_user_id'] == input.accountHash &&
      record['data_type'] == input.dataType &&
      record['schema_version'] is int &&
      (record['schema_version'] as int) > 0 &&
      record['encryption_version'] ==
          AesGcmAccountScopedSnapshotStore.encryptionVersion &&
      record['source_account_fingerprint'] is String &&
      record['fetched_at'] is String &&
      (record['expires_at'] == null || record['expires_at'] is String) &&
      record['content_hash'] is String &&
      record['payload_json'] is String;
  if (!recordValid) {
    throw const FormatException('个人数据内容归属校验失败');
  }

  final payloadJson = record.remove('payload_json') as String;
  final contentHash = sha256.convert(utf8.encode(payloadJson)).toString();
  if (record['content_hash'] != contentHash) {
    return (record: record, contentHash: contentHash, payload: null);
  }
  final payloadValue = jsonDecode(payloadJson);
  if (payloadValue is! Map) {
    throw const FormatException('个人数据 Payload 格式错误');
  }
  return (
    record: record,
    contentHash: contentHash,
    payload: Map<String, dynamic>.from(payloadValue),
  );
}
