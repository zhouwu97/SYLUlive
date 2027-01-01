import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:provider/provider.dart';

import '../../models/exam_paper.dart';
import '../../providers/auth_provider.dart';
import '../../services/exam_paper_service.dart';
import '../../services/publish_session_scope.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_page_background.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class ExamPaperPreviewScreen extends StatefulWidget {
  final ExamPaper paper;
  final ExamPaperService service;

  const ExamPaperPreviewScreen({
    super.key,
    required this.paper,
    required this.service,
  });

  @override
  State<ExamPaperPreviewScreen> createState() => _ExamPaperPreviewScreenState();
}

class _ExamPaperPreviewScreenState extends State<ExamPaperPreviewScreen> {
  late final ({int? epoch, int? userId}) _openingSession;
  CancelToken? _request;
  PdfDocumentRef? _document;
  String? _error;
  bool _sessionChanged = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthProvider?>();
    final session = (epoch: auth?.accountSessionEpoch, userId: auth?.user?.id);
    final request = _request;
    if (request == null) {
      _openingSession = session;
      _load();
    } else if (!_sessionChanged && session != _openingSession) {
      _sessionChanged = true;
      if (!request.isCancelled) request.cancel();
      _document = null;
      _error = '登录状态已变化，请返回后重新打开试卷';
    }
  }

  Future<void> _load() async {
    if (_sessionChanged ||
        (_request != null && _document == null && _error == null)) {
      return;
    }
    final request = CancelToken();
    final (epoch: epoch, userId: userId) = _openingSession;
    setState(() {
      _request = request;
      _document = null;
      _error = null;
    });
    try {
      final bytes = await widget.service.downloadPreview(
        widget.paper,
        cancelToken: request,
        session: epoch != null && userId != null
            ? PublishSessionScope(accountId: userId, accountSessionEpoch: epoch)
            : null,
      );
      if (!mounted || request.isCancelled) return;
      setState(() {
        // 阅读器按需读取已校验的内存数据，省去临时文件写入和读回。
        _document = PdfDocumentRefCustom(
          sourceName: 'exam-paper-preview',
          key: PdfDocumentRefKey('exam-paper-preview', [request]),
          fileSize: bytes.length,
          read: (buffer, position, size) {
            if (position < 0 || position >= bytes.length || size <= 0) {
              return 0;
            }
            final count =
                position + size > bytes.length ? bytes.length - position : size;
            buffer.setRange(0, count, bytes, position);
            return count;
          },
        );
      });
    } catch (error) {
      if (!mounted || _sessionChanged) return;
      setState(() {
        _error = error is ExamPaperApiException ? error.message : 'PDF 预览加载失败';
      });
    }
  }

  @override
  void dispose() {
    final request = _request;
    if (request != null && !request.isCancelled) request.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppPageBackground(builder: _buildPage);

  Widget _buildPage(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.paper.title)),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    final error = _error;
    if (error != null) return _buildError(error);
    final document = _document;
    if (document == null) return _buildLoading('正在准备安全预览…');
    return PdfViewer(
      document,
      params: PdfViewerParams(
        loadingBannerBuilder: (_, __, ___) => _buildLoading('正在打开 PDF…'),
        errorBannerBuilder: (_, __, ___, ____) => _buildError('PDF 预览加载失败'),
      ),
    );
  }

  Widget _buildError(String message) => Center(
        child: AppContentSurface.card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(AppIcons.file, size: 52),
                const SizedBox(height: 16),
                Text(message, textAlign: TextAlign.center),
                if (!_sessionChanged) ...[
                  const SizedBox(height: 16),
                  FilledButton(onPressed: _load, child: const Text('重新加载')),
                ],
              ],
            ),
          ),
        ),
      );

  Widget _buildLoading(String message) => Center(
        child: AppContentSurface.reading(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 14),
              Text(message),
            ],
          ),
        ),
      );
}
