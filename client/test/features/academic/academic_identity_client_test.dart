import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/academic/data/academic_identity_client.dart';
import 'package:shenliyuan/features/academic/domain/academic_provider.dart';

/// 只记录路由和脱敏请求字段，模拟已由 AuthProvider 注入 JWT 的 Dio。
final class _IdentityHttpAdapter implements HttpClientAdapter {
  final List<({int status, Object? body})> responses = [];
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    requests.add(options);
    if (responses.isEmpty) throw StateError('缺少身份接口测试响应');
    final response = responses.removeAt(0);
    return ResponseBody.fromString(
      jsonEncode(response.body),
      response.status,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  AcademicIdentityClient createClient(_IdentityHttpAdapter adapter) {
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid/api'))
      ..httpClientAdapter = adapter;
    return AcademicIdentityClient(dio);
  }

  test('自动绑定只传最小学校会话并固定 App 账号代次', () async {
    final adapter = _IdentityHttpAdapter()
      ..responses.add((
        status: 200,
        body: {
          'provider_id': 'sylu_undergraduate',
          'student_id': 'U-001',
          'verified': true,
          'verification_method': 'school_profile',
        }
      ));
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid/api'))
      ..httpClientAdapter = adapter;
    final client = AcademicIdentityClient(dio, sessionEpoch: () => 12);
    const identity = AcademicIdentityKey(
        appUserId: '493',
        providerId: AcademicProviderId.syluUndergraduate,
        studentId: 'U-001');
    final artifact = ProviderSessionArtifact(
        providerId: identity.providerId,
        studentId: identity.studentId,
        artifactVersion: 1,
        createdAt: DateTime.now(),
        validatedAt: DateTime.now(),
        opaqueProviderState: {
          'cookies': ['SID=fixture'],
          'password': 'never-upload',
          'profile_html': 'never-upload',
          'session_path_prefix': 'not-for-undergraduate'
        });
    expect(
        (await client.verifyLocalSession(identity, artifact)).isSchoolVerified,
        true);
    final request = adapter.requests.single;
    expect(request.path, '/student-identity/verify-session');
    expect(request.headers['X-Expected-App-User'], '493');
    expect(request.extra['expectedAuthUserId'], 493);
    expect(request.extra['expectedAuthSessionEpoch'], 12);
    expect(request.extra['disable_safe_retry'], true);
    expect(request.data, {
      'provider_id': 'sylu_undergraduate',
      'student_id': 'U-001',
      'school_session': {
        'cookies': ['SID=fixture']
      }
    });
  });

  test('研究生 URL 会话可单独发起学校核验', () async {
    const identity = AcademicIdentityKey(
        appUserId: '493',
        providerId: AcademicProviderId.syluGraduate,
        studentId: 'G-001');
    final adapter = _IdentityHttpAdapter()
      ..responses.add((status: 200, body: {
        'provider_id': identity.providerId.value,
        'student_id': identity.studentId,
        'verified': true,
        'verification_method': 'school_profile',
      }));
    final artifact = ProviderSessionArtifact(
        providerId: identity.providerId,
        studentId: identity.studentId,
        artifactVersion: 1,
        createdAt: DateTime.now(),
        validatedAt: null,
        opaqueProviderState: {
          'cookies': <String>[],
          'session_path_prefix': '/(S(abc))',
        });
    final binding = await createClient(adapter).verifyLocalSession(identity, artifact);
    expect(binding.isSchoolVerified, true);
    expect(adapter.requests.single.data['school_session'],
        artifact.opaqueProviderState);
  });

  Future<AcademicIdentityBinding> verifySession(_IdentityHttpAdapter adapter) {
    const identity = AcademicIdentityKey(
        appUserId: '493',
        providerId: AcademicProviderId.syluGraduate,
        studentId: 'G-001');
    return createClient(adapter).verifyLocalSession(
      identity,
      ProviderSessionArtifact(
        providerId: identity.providerId,
        studentId: identity.studentId,
        artifactVersion: 1,
        createdAt: DateTime.now(),
        validatedAt: null,
        opaqueProviderState: {
          'cookies': ['SID=fixture'],
        },
      ),
    );
  }

  test('认证冻结明确说明连接不等于认证且不自动重试', () async {
    final adapter = _IdentityHttpAdapter()
      ..responses.add((
        status: 410,
        body: <String, dynamic>{
          'code': 'ACADEMIC_IDENTITY_FROZEN',
          'message': 'opaque-sensitive-response',
        }
      ));
    await expectLater(
      verifySession(adapter),
      throwsA(isA<AcademicIdentityApiException>()
          .having((e) => e.code, 'code', 'ACADEMIC_IDENTITY_FROZEN')
          .having((e) => e.isRetryable, 'retryable', false)
          .having((e) => e.message, 'message', contains('暂未开放'))
          .having((e) => e.message, 'message',
              isNot(contains('opaque-sensitive')))),
    );
  });

  test('HTTP 密码拒绝保留安全映射说明', () async {
    final adapter = _IdentityHttpAdapter()
      ..responses.add((
        status: 422,
        body: <String, dynamic>{
          'code': 'ACADEMIC_CREDENTIAL_REJECTED',
        }
      ));
    await expectLater(
      verifySession(adapter),
      throwsA(isA<AcademicIdentityApiException>()
          .having((e) => e.message, 'message', '教务密码需要更新')),
    );
  });

  test('GET 身份保留学校核验和历史继承项', () async {
    final adapter = _IdentityHttpAdapter()
      ..responses.add((
        status: 200,
        body: <String, dynamic>{
          'identities': <Map<String, dynamic>>[
            <String, dynamic>{
              'provider_id': 'sylu_graduate',
              'student_id': 'G-001',
              'verified': true,
              'verification_method': 'school_profile',
            },
            <String, dynamic>{
              'provider_id': 'sylu_undergraduate',
              'student_id': 'U-001',
              'verified': false,
              'verification_method': 'local_academic_login',
            },
            <String, dynamic>{
              'provider_id': 'sylu_undergraduate',
              'student_id': 'U-002',
              // 旧服务端可能仍把历史回填项报告为 verified=true。
              'verified': true,
              'verification_method': 'legacy_migration',
              'assurance_level': 'school_verified',
            },
          ],
        },
      ));
    final client = createClient(adapter);

    final identities = await client.listIdentities();

    expect(identities, hasLength(2));
    expect(identities.first.providerId, AcademicProviderId.syluGraduate);
    expect(identities.first.isSchoolVerified, isTrue);
    expect(identities.last.studentId, 'U-002');
    expect(identities.last.verified, isTrue);
    expect(identities.last.isSchoolVerified, isFalse);
    expect(identities.last.assuranceLevel, academicAssuranceLegacyInherited);
    expect(
      academicIdentityStandingLabel(identities.last),
      '历史学号绑定',
    );
    expect(adapter.requests.single.path, '/student-identity');
  });

  test('解绑携带预期 App 用户并设置请求超时', () async {
    final adapter = _IdentityHttpAdapter()
      ..responses.add((status: 200, body: <String, dynamic>{'unbound': true}));
    final client = createClient(adapter);
    const identity = AcademicIdentityKey(
      appUserId: 'app-user-1',
      providerId: AcademicProviderId.syluGraduate,
      studentId: 'G-001',
    );

    await client.unbind(identity);

    expect(adapter.requests.single.method, 'DELETE');
    expect(
        adapter.requests.single.headers['X-Expected-App-User'], 'app-user-1');
    expect(adapter.requests.single.sendTimeout, const Duration(seconds: 12));
    expect(adapter.requests.single.receiveTimeout, const Duration(seconds: 12));
  });

  test('学校会话核验纯文本 404 明确提示服务未开放而非密码错误', () async {
    final adapter = _IdentityHttpAdapter()
      ..responses.add((status: 404, body: '404 page not found'));
    await expectLater(
      verifySession(adapter),
      throwsA(isA<AcademicIdentityApiException>()
          .having((e) => e.code, 'code', 'ACADEMIC_IDENTITY_ROUTE_UNAVAILABLE')
          .having((e) => e.message, 'message', contains('无需修改教务密码'))
          .having((e) => e.statusCode, 'statusCode', 404)),
    );
    expect(adapter.requests, hasLength(1));
  });

  group('本机声明回执契约', () {
    const identity = AcademicIdentityKey(
      appUserId: 'u-1',
      providerId: AcademicProviderId.syluUndergraduate,
      studentId: 'U-001',
    );

    Map<String, dynamic> localDeclaration(
            {String provider = 'sylu_undergraduate',
            String student = 'U-001',
            Object? verified = false,
            Object? method = 'local_academic_login',
            Object? assurance = 'local_declaration'}) =>
        <String, dynamic>{
          'provider_id': provider,
          'student_id': student,
          'verified': verified,
          'verification_method': method,
          'assurance_level': assurance,
          'binding_version': 1,
        };

    test('verified=false 的正常回执被当作「声明已接收」，不再是身份不一致', () async {
      final adapter = _IdentityHttpAdapter()
        ..responses.add((status: 200, body: localDeclaration()));
      final binding = await createClient(adapter).bindLocal(identity);
      expect(binding.providerId, AcademicProviderId.syluUndergraduate);
      expect(binding.studentId, 'U-001');
      // 本机声明永远不构成可信学生认证。
      expect(binding.isSchoolVerified, isFalse);
      expect(binding.verified, isFalse);
      expect(binding.assuranceLevel, academicAssuranceLocalDeclaration);
    });

    test('旧服务端自称 verified=true 也不会被当成学校核验', () async {
      final adapter = _IdentityHttpAdapter()
        ..responses.add((status: 200, body: localDeclaration(verified: true)));
      final binding = await createClient(adapter).bindLocal(identity);
      expect(binding.isSchoolVerified, isFalse);
    });

    test('回执身份不一致属于契约错误，不重试', () async {
      final adapter = _IdentityHttpAdapter()
        ..responses
            .add((status: 200, body: localDeclaration(student: 'OTHER')));
      await expectLater(
        createClient(adapter).bindLocal(identity),
        throwsA(isA<AcademicIdentityApiException>()
            .having((e) => e.code, 'code', 'IDENTITY_MISMATCH')
            .having((e) => e.isRetryable, 'isRetryable', isFalse)),
      );
    });

    test('回执核验方式不是本机声明属于契约错误，不重试', () async {
      final adapter = _IdentityHttpAdapter()
        ..responses.add(
            (status: 200, body: localDeclaration(method: 'school_profile')));
      await expectLater(
        createClient(adapter).bindLocal(identity),
        throwsA(isA<AcademicIdentityApiException>()
            .having((e) => e.code, 'code', 'ACADEMIC_BINDING_CONTRACT_ERROR')
            .having((e) => e.isRetryable, 'isRetryable', isFalse)),
      );
    });

    test('回执自称学校核验属于契约错误，不重试', () async {
      final adapter = _IdentityHttpAdapter()
        ..responses.add((
          status: 200,
          body: localDeclaration(assurance: 'school_verified')
        ));
      await expectLater(
        createClient(adapter).bindLocal(identity),
        throwsA(isA<AcademicIdentityApiException>()
            .having((e) => e.code, 'code', 'ACADEMIC_BINDING_CONTRACT_ERROR')
            .having((e) => e.isRetryable, 'isRetryable', isFalse)),
      );
    });

    test('网络故障属于临时问题，允许重试', () async {
      final adapter = _IdentityHttpAdapter()
        ..responses
            .add((status: 503, body: <String, dynamic>{'code': 'UNAVAILABLE'}));
      await expectLater(
        createClient(adapter).bindLocal(identity),
        throwsA(isA<AcademicIdentityApiException>()
            .having((e) => e.isRetryable, 'isRetryable', isTrue)),
      );
    });

    test('依据等级区分学校核验、历史回填和本机声明', () {
      expect(
          assuranceLevelFor('school_profile'), academicAssuranceSchoolVerified);
      expect(assuranceLevelFor('legacy_migration'),
          academicAssuranceLegacyInherited);
      expect(assuranceLevelFor('local_academic_login'),
          academicAssuranceLocalDeclaration);
      expect(assuranceLevelFor(null), academicAssuranceLocalDeclaration);
      expect(assuranceLevelFor(''), academicAssuranceLocalDeclaration);
      // 与服务端一致：精确匹配，未登记与带空白都不算可信。
      expect(assuranceLevelFor('test'), academicAssuranceLocalDeclaration);
      expect(assuranceLevelFor(' school_profile'),
          academicAssuranceLocalDeclaration);
      expect(assuranceLevelFor('school_profile_v2'),
          academicAssuranceLocalDeclaration);
    });

    test('旧版迁移身份不能凭服务端旧 verified 回执获得本次核验状态', () {
      const legacy = AcademicIdentityBinding(
        providerId: AcademicProviderId.syluUndergraduate,
        studentId: 'U-002',
        verified: true,
        verificationMethod: academicVerificationMethodLegacyMigration,
        assuranceLevel: academicAssuranceSchoolVerified,
      );
      expect(legacy.isSchoolVerified, isFalse);
      expect(
        academicIdentityStandingLabel(legacy),
        '历史学号绑定',
      );
    });

    test('服务端撤销历史回填资格后显示待重新认证', () {
      const legacy = AcademicIdentityBinding(
        providerId: AcademicProviderId.syluUndergraduate,
        studentId: 'U-002',
        verified: false,
        verificationMethod: academicVerificationMethodLegacyMigration,
        assuranceLevel: academicAssuranceLegacyInherited,
      );
      expect(legacy.isSchoolVerified, isFalse);
      expect(academicIdentityStandingLabel(legacy), '历史学号绑定待确认');
    });
  });
  group('身份状态的分开表达', () {
    AcademicIdentityBinding binding({
      required AcademicProviderId providerId,
      required String studentId,
      bool verified = false,
      String? method,
    }) =>
        AcademicIdentityBinding(
          providerId: providerId,
          studentId: studentId,
          verified: verified,
          verificationMethod: method,
        );

    test('「本机已连接」不等于「身份已核验」', () {
      final localOnly = binding(
        providerId: AcademicProviderId.syluUndergraduate,
        studentId: 'U-001',
        verified: true,
        method: academicVerificationMethodLocalDeclaration,
      );
      expect(localOnly.isSchoolVerified, isFalse);
      expect(academicIdentityStandingLabel(localOnly), '尚无学号归属核验记录');

      final schoolVerified = binding(
        providerId: AcademicProviderId.syluUndergraduate,
        studentId: 'U-001',
        verified: true,
        method: academicVerificationMethodSchoolProfile,
      );
      expect(schoolVerified.isSchoolVerified, isTrue);
      expect(academicIdentityStandingLabel(schoolVerified), '学校已核验此学号');
    });

    test('首次可信身份读取失败时不把本机账号断言为未认证', () {
      final localOnly = binding(
        providerId: AcademicProviderId.syluUndergraduate,
        studentId: 'U-001',
      );
      expect(
        academicIdentityStandingLabel(
          localOnly,
          readStatus: AcademicIdentityReadStatus.error,
          hasServerBinding: false,
        ),
        '学号归属记录暂未确认',
      );
      expect(
        academicIdentityStandingLabel(
          localOnly,
          readStatus: AcademicIdentityReadStatus.empty,
          hasServerBinding: false,
        ),
        '尚无学号归属核验记录',
      );
    });

    test('本机账号与服务端可信绑定合并，不能一律显示成未认证', () {
      final local = binding(
        providerId: AcademicProviderId.syluUndergraduate,
        studentId: 'U-001',
      );
      final trusted = binding(
        providerId: AcademicProviderId.syluUndergraduate,
        studentId: 'U-001',
        verified: true,
        method: academicVerificationMethodSchoolProfile,
      );

      final merged = mergeAcademicIdentityStanding(
        localAccounts: [local],
        serverBindings: [trusted],
      );
      expect(merged, hasLength(1));
      expect(merged.single.isSchoolVerified, isTrue,
          reason: '已有学校核验的用户不能被显示成"没有认证"');

      final unverified = mergeAcademicIdentityStanding(
        localAccounts: [local],
        serverBindings: const [],
      );
      expect(unverified.single.isSchoolVerified, isFalse);
    });

    test('只有服务端绑定的设备直接显示其核验状态', () {
      final trusted = binding(
        providerId: AcademicProviderId.syluGraduate,
        studentId: 'G-001',
        verified: true,
        method: academicVerificationMethodSchoolProfile,
      );
      expect(
        mergeAcademicIdentityStanding(
          localAccounts: const [],
          serverBindings: [trusted],
        ),
        [trusted],
      );
    });

    test('本机换号后仍显示只存在服务端的旧可信身份', () {
      final local = binding(
        providerId: AcademicProviderId.syluUndergraduate,
        studentId: 'U-002',
      );
      final trustedOld = binding(
        providerId: AcademicProviderId.syluUndergraduate,
        studentId: 'U-001',
        verified: true,
        method: academicVerificationMethodSchoolProfile,
      );

      final merged = mergeAcademicIdentityStanding(
        localAccounts: [local],
        serverBindings: [trustedOld],
      );
      expect(merged, contains(local));
      expect(merged, contains(trustedOld));
    });
  });
}
