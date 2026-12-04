import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/models/exam_paper.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/screens/exam_papers/exam_paper_preview_screen.dart';
import 'package:shenliyuan/services/exam_paper_service.dart';
import 'package:shenliyuan/services/publish_session_scope.dart';

class _RetryPreviewService extends ExamPaperService {
  _RetryPreviewService() : super(Dio());

  final retryCompleter = Completer<Uint8List>();
  CancelToken? request;
  PublishSessionScope? requestSession;
  int calls = 0;

  @override
  Future<Uint8List> downloadPreview(
    ExamPaper paper, {
    CancelToken? cancelToken,
    PublishSessionScope? session,
  }) {
    calls += 1;
    request = cancelToken;
    requestSession = session;
    if (calls == 1) {
      throw const ExamPaperApiException(
        message: '首次加载失败',
        code: 'preview_failed',
      );
    }
    return retryCompleter.future;
  }
}

class _PreviewAuthProvider extends AuthProvider {
  _PreviewAuthProvider() : super(Dio(), loadStoredAuth: false);

  @override
  final user = User.fromJson({'id': 1, 'nickname': '测试用户'});
  int _epoch = 1;

  @override
  int get accountSessionEpoch => _epoch;

  void signInAgain() {
    _epoch++;
    notifyListeners();
  }
}

void main() {
  testWidgets('预览失败后重新加载会清除旧错误并显示加载状态', (tester) async {
    final service = _RetryPreviewService();
    await tester.pumpWidget(
      MaterialApp(
        home: ExamPaperPreviewScreen(
          paper: _paper(),
          service: service,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('首次加载失败'), findsOneWidget);
    await tester.tap(find.text('重新加载'));
    await tester.pump();

    expect(service.calls, 2);
    expect(find.text('首次加载失败'), findsNothing);
    expect(find.text('正在准备安全预览…'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(service.request!.isCancelled, isTrue);
  });

  testWidgets('同账号重新登录会取消旧预览并阻止旧响应显示', (tester) async {
    final service = _RetryPreviewService()..calls = 1;
    final auth = _PreviewAuthProvider();
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          home: ExamPaperPreviewScreen(paper: _paper(), service: service),
        ),
      ),
    );
    expect(service.requestSession!.accountSessionEpoch, 1);

    auth.signInAgain();
    await tester.pump();
    expect(service.request!.isCancelled, isTrue);
    service.retryCompleter.complete(Uint8List(0));
    await tester.pump();

    expect(find.text('登录状态已变化，请返回后重新打开试卷'), findsOneWidget);
    expect(find.text('重新加载'), findsNothing);
  });
}

ExamPaper _paper() {
  return ExamPaper.fromJson({
    'id': 1,
    'status': 'published',
    'source': 'user',
    'course_name': '高等数学',
    'academic_year': '2025-2026',
    'semester': 'first',
    'exam_type': 'final',
    'title': '高等数学 · 2025-2026 · 第一学期 · 期末',
    'file_size': 1024,
    'download_count': 0,
    'created_at': '2026-07-10T10:00:00Z',
    'contributor': {
      'id': 1,
      'avatar': '',
      'nickname': '测试用户',
      'level': 1,
    },
  });
}
