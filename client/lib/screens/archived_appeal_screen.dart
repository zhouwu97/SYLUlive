import 'package:shenliyuan/widgets/app_dialog.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../widgets/app_page_background.dart';
import '../app_bootstrap.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../widgets/app_page_app_bar.dart';
import '../widgets/app_card.dart';

class ArchivedAppealScreen extends StatefulWidget {
  final int appealId;
  const ArchivedAppealScreen({super.key, required this.appealId});

  @override
  State<ArchivedAppealScreen> createState() => _ArchivedAppealScreenState();
}

class _ArchivedAppealScreenState extends State<ArchivedAppealScreen> {
  Map<String, dynamic>? _appeal;
  bool _loading = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final response = await getSharedDio().get('/appeals/${widget.appealId}');
      final data = response.data;
      final raw = data is Map && data['appeal'] is Map ? data['appeal'] : data;
      if (mounted) {
        setState(
            () => _appeal = raw is Map ? Map<String, dynamic>.from(raw) : null);
      }
    } on DioException catch (error) {
      if (mounted) {
        setState(() => _error = error.response?.data is Map
            ? (error.response?.data['error']?.toString() ?? '申诉详情加载失败')
            : '申诉详情加载失败');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = '申诉详情加载失败');
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _manualResolve(String decision) async {
    final isPass = decision == 'pass';
    final reason = await _showReasonDialog(
      title: isPass ? '确认支持申诉' : '确认维持原处理',
      description: '请结合原内容快照、申诉理由和治理理由填写复核依据。',
      label: '人工复核意见（必填）',
      hint: isPass ? '说明为什么应恢复原内容' : '说明为什么应维持原治理决定',
      confirmLabel: '提交裁决',
      icon: Icons.gavel_outlined,
      maxLength: 500,
    );
    if (reason == null || reason.trim().isEmpty) return;
    setState(() => _submitting = true);
    try {
      await getSharedDio()
          .post('/admin/appeals/${widget.appealId}/review', data: {
        'decision': decision,
        'reason': reason.trim(),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('人工复核已完成')));
      Navigator.pop(context, true);
    } on DioException catch (error) {
      if (!mounted) return;
      final message = error.response?.data is Map
          ? error.response?.data['error']?.toString()
          : null;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message ?? '人工复核失败')));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<String?> _showReasonDialog({
    required String title,
    required String description,
    required String label,
    required String hint,
    required String confirmLabel,
    required IconData icon,
    required int maxLength,
  }) async {
    final controller = TextEditingController();
    final scheme = Theme.of(context).colorScheme;
    final result = await showAppDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final canSubmit = controller.text.trim().isNotEmpty;
          return AppAlertDialog(
            insetPadding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg, vertical: AppSpacing.xxl),
            titlePadding: const EdgeInsets.fromLTRB(
                AppSpacing.xxl, AppSpacing.xl, AppSpacing.xxl, AppSpacing.sm),
            contentPadding: const EdgeInsets.fromLTRB(
                AppSpacing.xxl, 0, AppSpacing.xxl, AppSpacing.sm),
            actionsPadding: const EdgeInsets.fromLTRB(
                AppSpacing.md, 0, AppSpacing.md, AppSpacing.md),
            title: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Icon(icon, color: scheme.onPrimaryContainer),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                  child: Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(title),
              )),
            ]),
            content: SingleChildScrollView(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(description,
                        style: Theme.of(dialogContext).textTheme.bodySmall),
                    const SizedBox(height: AppSpacing.md),
                    TextField(
                      controller: controller,
                      autofocus: true,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      minLines: 3,
                      maxLines: 5,
                      maxLength: maxLength,
                      onChanged: (_) => setDialogState(() {}),
                      decoration: InputDecoration(
                        labelText: label,
                        hintText: hint,
                        alignLabelWithHint: true,
                        filled: true,
                        fillColor: scheme.surfaceContainerHighest
                            .withValues(alpha: 0.42),
                        contentPadding: const EdgeInsets.all(AppSpacing.md),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(color: scheme.outlineVariant),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(color: scheme.outlineVariant),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide:
                              BorderSide(color: scheme.primary, width: 2),
                        ),
                      ),
                    ),
                  ]),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('取消')),
              FilledButton(
                  onPressed: canSubmit
                      ? () => Navigator.pop(dialogContext, controller.text)
                      : null,
                  child: Text(confirmLabel)),
            ],
          );
        },
      ),
    );
    controller.dispose();
    return result;
  }

  @override
  Widget build(BuildContext context) => AppPageBackground(builder: _buildPage);

  Widget _buildPage(BuildContext context) {
    final appeal = _appeal;
    return Scaffold(
      appBar: const AppPageAppBar(title: Text('历史申诉复核')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: FilledButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh),
                      label: Text(_error!)))
              : appeal == null
                  ? const Center(child: AppContentSurface.reading(child: Text('申诉不存在')))
                  : _content(appeal),
    );
  }

  Widget _content(Map<String, dynamic> appeal) {
    final status = appeal['status']?.toString() ?? 'pending';
    final awaitingReview = status == 'pending' || status == 'review_required';
    final post = appeal['post'] is Map
        ? Map<String, dynamic>.from(appeal['post'])
        : const <String, dynamic>{};
    final snapshot = _snapshot(appeal['evidence_snapshot']);
    final snapshotTitle = snapshot['title'] ?? post['title'] ?? '未提供标题';
    final snapshotContent = snapshot['content'] ?? post['content'] ?? '未提供内容';
    final imageFileIds = snapshot['image_file_ids'] is List
        ? (snapshot['image_file_ids'] as List)
            .whereType<num>()
            .map((id) => id.toInt())
            .where((id) => id > 0)
            .toList()
        : const <int>[];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Row(children: [
          Expanded(
              child: Text('案件 #${appeal['id'] ?? widget.appealId}',
                  style: Theme.of(context).textTheme.titleLarge)),
          Chip(label: Text(_status(status))),
        ]),
        const SizedBox(height: 6),
        Text('社区帖子治理复核', style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 20),
        _EvidenceSection(
            title: '原内容快照', content: '$snapshotTitle\n\n$snapshotContent'),
        if (imageFileIds.isNotEmpty)
          _EvidenceImages(appealId: widget.appealId, fileIds: imageFileIds),
        _EvidenceSection(
            title: '申诉理由',
            content: (appeal['appellant_reason'] ?? '未填写').toString()),
        _EvidenceSection(
            title: '原治理理由',
            content: (appeal['admin_reason'] ?? '暂无处理理由').toString()),
        if (!awaitingReview)
          _EvidenceSection(
              title: '复核结果',
              content: (appeal['result'] ?? _status(status)).toString()),
        if (awaitingReview) ...[
          const SizedBox(height: 16),
          _ManualReviewPanel(
            submitting: _submitting,
            onPass: () => _manualResolve('pass'),
            onReject: () => _manualResolve('reject'),
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  String _status(String status) => switch (status) {
        'pending' => '待人工复核',
        'pass' => '申诉通过',
        'reject' => '维持原处理',
        'review_required' => '待人工复核',
        _ => status,
      };

  Map<String, dynamic> _snapshot(dynamic value) {
    if (value is! String || value.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(value);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
    } catch (_) {
      return const {};
    }
  }

}

class _ManualReviewPanel extends StatelessWidget {
  final bool submitting;
  final VoidCallback onPass;
  final VoidCallback onReject;

  const _ManualReviewPanel(
      {required this.submitting, required this.onPass, required this.onReject});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('人工复核意见', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          const Text('请先核对原内容快照、申诉理由、治理理由和社区评议记录，再提交最终裁决。'),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: FilledButton(
                    onPressed: submitting ? null : onPass,
                    child: const Text('支持申诉'))),
            const SizedBox(width: 10),
            Expanded(
                child: OutlinedButton(
                    onPressed: submitting ? null : onReject,
                    child: const Text('维持处理'))),
          ]),
        ]),
      ),
    );
  }
}

class _EvidenceImages extends StatelessWidget {
  final int appealId;
  final List<int> fileIds;

  const _EvidenceImages({required this.appealId, required this.fileIds});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('图片证据', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        SizedBox(
          height: 104,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: fileIds.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, index) => _EvidenceImage(
              appealId: appealId,
              fileId: fileIds[index],
            ),
          ),
        ),
      ]),
    );
  }
}

class _EvidenceImage extends StatefulWidget {
  final int appealId;
  final int fileId;

  const _EvidenceImage({required this.appealId, required this.fileId});

  @override
  State<_EvidenceImage> createState() => _EvidenceImageState();
}

class _EvidenceImageState extends State<_EvidenceImage> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final response = await getSharedDio().get<List<int>>(
        '/appeals/${widget.appealId}/evidence/files/${widget.fileId}',
        options: Options(responseType: ResponseType.bytes),
      );
      if (mounted && response.data != null) {
        setState(() => _bytes = Uint8List.fromList(response.data!));
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 104,
        height: 104,
        child: _bytes != null
            ? Image.memory(_bytes!, fit: BoxFit.cover)
            : _failed
                ? Container(
                    color:
                        Theme.of(context).colorScheme.surfaceContainerHighest,
                    alignment: Alignment.center,
                    child: const Icon(Icons.broken_image_outlined),
                  )
                : Container(
                    color:
                        Theme.of(context).colorScheme.surfaceContainerHighest,
                    alignment: Alignment.center,
                    child: const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
      ),
    );
  }
}

class _EvidenceSection extends StatelessWidget {
  final String title;
  final String content;
  const _EvidenceSection({required this.title, required this.content});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          AppContentSurface.reading(child: Text(content)),
        ]),
      );
}
