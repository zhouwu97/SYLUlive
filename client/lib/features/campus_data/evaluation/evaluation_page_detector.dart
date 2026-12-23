/// Pure-Dart page-type classifier using probe result + boolean text flags.
library;

import 'evaluation_constants.dart';
import 'evaluation_models.dart';

/// Classifies a教务 evaluation page based on structured probe data.
class EvaluationPageDetector {
  const EvaluationPageDetector();

  EvaluationPageType classify(EvaluationProbeResult probe) {
    if (probe.error != null && probe.error!.isNotEmpty) {
      return EvaluationPageType.unknown;
    }

    if (probe.hasSessionExpiredText) {
      return EvaluationPageType.sessionExpired;
    }
    if (probe.hasAccessDeniedText || probe.hasMaintenanceText) {
      return EvaluationPageType.accessDenied;
    }
    final uri = Uri.tryParse(probe.url);
    final isEvaluationPage = uri != null &&
        uri.isScheme('https') &&
        uri.host.isNotEmpty &&
        uri.origin == EvaluationUrls.jxwBase &&
        uri.path.startsWith(EvaluationUrls.evaluationPathPrefix);
    final title = probe.title.toLowerCase();
    final body = probe.pageTextSample.trim();
    if (probe.hasLoginForm ||
        (title.contains('登录') && title.contains('认证')) ||
        body.contains('统一身份认证')) {
      return EvaluationPageType.login;
    }
    if (uri?.scheme == 'chrome-error' ||
        probe.url == 'about:blank' ||
        (isEvaluationPage &&
            !probe.hasSubmittedText &&
            !probe.hasAlreadyEvaluatedText &&
            body.isEmpty &&
            probe.radioCount == 0 &&
            probe.scoreInputs.isEmpty &&
            probe.buttons.isEmpty &&
            probe.possibleCourseRows.isEmpty)) {
      return EvaluationPageType.loadFailed;
    }
    if (isEvaluationPage && _isEvaluationFormPage(probe)) {
      return EvaluationPageType.evaluationForm;
    }
    if (probe.hasSubmittedText) {
      return EvaluationPageType.submitted;
    }
    if (isEvaluationPage && _isCourseList(probe, uri.path)) {
      return EvaluationPageType.courseList;
    }
    if (probe.hasAlreadyEvaluatedText ||
        body.contains('已评价') ||
        body.contains('已完成')) {
      return EvaluationPageType.submitted;
    }

    return EvaluationPageType.unknown;
  }

  bool _isEvaluationFormPage(EvaluationProbeResult probe) {
    final radioGroups =
        probe.radioGroups.where((group) => group.options.length >= 2).length;

    final scoreInputs =
        probe.scoreInputs.where((input) => input.isReliableScore).length;

    return radioGroups >= 3 || scoreInputs >= 3;
  }

  bool _isCourseList(EvaluationProbeResult probe, String path) {
    if (probe.possibleCourseRows.length >= 2 && probe.radioCount < 5) {
      return true;
    }

    // URL contains index/list pattern
    if (path.contains('xspjIndex') || path.contains('xspj_cx')) {
      // Unless we have many radio groups (actual evaluation form)
      if (probe.radioGroups.length < 3) return true;
    }

    return false;
  }

  static String label(EvaluationPageType type) {
    switch (type) {
      case EvaluationPageType.loading:
        return '加载中...';
      case EvaluationPageType.loadFailed:
        return '加载失败';
      case EvaluationPageType.login:
        return '登录页面';
      case EvaluationPageType.courseList:
        return '课程列表';
      case EvaluationPageType.evaluationForm:
        return '评价表单';
      case EvaluationPageType.submitted:
        return '评价结果';
      case EvaluationPageType.sessionExpired:
        return '会话已过期';
      case EvaluationPageType.accessDenied:
        return '访问受限';
      case EvaluationPageType.unknown:
        return '未知页面';
    }
  }

  static String? hint(EvaluationPageType type) {
    switch (type) {
      case EvaluationPageType.login:
        return '请在官方教务页面中登录。';
      case EvaluationPageType.loadFailed:
        return '教务页面未能加载，请检查网络后重试。';
      case EvaluationPageType.courseList:
        return '请先在网页中选择一门待评价课程。';
      case EvaluationPageType.evaluationForm:
        return '可以点击"一键填写"自动选择最优评价。';
      case EvaluationPageType.submitted:
        return '请核对网页上的保存或提交结果，避免重复操作。';
      case EvaluationPageType.sessionExpired:
        return '会话已过期，请重新登录。';
      case EvaluationPageType.accessDenied:
        return '当前无权限访问此页面。';
      case EvaluationPageType.unknown:
        return '页面结构无法识别，请确认已进入评价页面。';
      case EvaluationPageType.loading:
        return null;
    }
  }
}
