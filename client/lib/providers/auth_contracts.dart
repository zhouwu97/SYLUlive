part of 'auth_provider.dart';

enum AuthState {
  unknown,
  loading,
  authenticated,
  guest,
  recovering,
  recoveryFailed,
  expired
}

/// 认证结果，包含成功状态和错误信息
class AuthResult {
  final bool success;
  final String? errorMessage;
  final int? statusCode;
  final String? errorCode;
  final int? retryAfterSeconds;

  const AuthResult(
      {required this.success,
      this.errorMessage,
      this.statusCode,
      this.errorCode,
      this.retryAfterSeconds});

  factory AuthResult.success() => const AuthResult(success: true);

  factory AuthResult.failure(String message,
          {int? statusCode, String? errorCode, int? retryAfterSeconds}) =>
      AuthResult(
          success: false,
          errorMessage: message,
          statusCode: statusCode,
          errorCode: errorCode,
          retryAfterSeconds: retryAfterSeconds);
}

/// 注册时提交的法律文件确认。服务端会校验并持久化每份文件的同意记录。
class RegistrationConsents {
  final bool userAgreementAccepted;
  final bool privacyPolicyAccepted;
  final bool communityRulesAccepted;
  final bool minorProtectionAccepted;
  final bool contentComplaintAccepted;
  final bool sdkDisclosureAccepted;
  final bool eduDataConsentAccepted;

  const RegistrationConsents({
    required this.userAgreementAccepted,
    required this.privacyPolicyAccepted,
    required this.communityRulesAccepted,
    required this.minorProtectionAccepted,
    required this.contentComplaintAccepted,
    required this.sdkDisclosureAccepted,
    this.eduDataConsentAccepted = false,
  });

  Map<String, bool> toJson() => {
        'user_agreement_accepted': userAgreementAccepted,
        'privacy_policy_accepted': privacyPolicyAccepted,
        'community_rules_accepted': communityRulesAccepted,
        'minor_protection_accepted': minorProtectionAccepted,
        'content_complaint_accepted': contentComplaintAccepted,
        'sdk_disclosure_accepted': sdkDisclosureAccepted,
        'edu_data_consent_accepted': eduDataConsentAccepted,
      };
}
