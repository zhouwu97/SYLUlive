import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:timetable/campus_theme.dart' show AppSheetHandle;
import 'package:shenliyuan/utils/app_feedback.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../services/async_action_guard.dart';
import '../services/idempotency_key.dart';
import '../theme/app_theme_tokens.dart';

/// 举报原因选项
class ReportReason {
  final String label;
  final String value;
  final IconData icon;
  const ReportReason(this.label, this.value, this.icon);
}

const _reportReasons = [
  ReportReason('垃圾广告', 'spam', Icons.campaign_rounded),
  ReportReason('色情低俗', 'porn', Icons.no_adult_content_rounded),
  ReportReason('暴力血腥', 'violence', Icons.dangerous_rounded),
  ReportReason('虚假信息', 'fake', Icons.fact_check_rounded),
  ReportReason('侵犯隐私', 'privacy', Icons.privacy_tip_rounded),
  ReportReason('人身攻击', 'harassment', Icons.sentiment_very_dissatisfied_rounded),
  ReportReason('其他', 'other', Icons.more_horiz),
];

/// 弹出举报 BottomSheet
/// [targetType] = "post"、"reply" 或 "theme"
void showReportSheet(
  BuildContext context, {
  int targetId = 0,
  String? targetKey,
  String targetType = 'post',
}) {
  showAppModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _ReportSheetContent(
      targetId: targetId,
      targetKey: targetKey,
      targetType: targetType,
    ),
  );
}

class _ReportSheetContent extends StatefulWidget {
  final int targetId;
  final String? targetKey;
  final String targetType;
  const _ReportSheetContent({
    required this.targetId,
    this.targetKey,
    required this.targetType,
  });

  @override
  State<_ReportSheetContent> createState() => _ReportSheetContentState();
}

class _ReportSheetContentState extends State<_ReportSheetContent> {
  String? _selectedReason;
  final _reasonController = TextEditingController();
  bool _submitting = false;
  String? _idempotencyKey;
  String? _idempotencyFingerprint;
  final AsyncActionGuard _actionGuard = AsyncActionGuard();

  Future<void> _submit() async {
    final targetIdentity = widget.targetKey ?? '${widget.targetId}';
    await _actionGuard.run<void>(
      'report:${widget.targetType}:$targetIdentity',
      _submitOnce,
    );
  }

  Future<void> _submitOnce() async {
    final targetIdentity = widget.targetKey ?? '${widget.targetId}';
    final fingerprint =
        '${widget.targetType}:$targetIdentity:$_selectedReason:${_reasonController.text}';
    if (_idempotencyFingerprint != fingerprint) {
      _idempotencyFingerprint = fingerprint;
      _idempotencyKey = null;
    }
    if (mounted) setState(() => _submitting = true);

    try {
      final dio = context.read<AuthProvider>().dio;
      final detailText = _reasonController.text.trim();
      final selectedLabel = _reportReasons
          .firstWhere(
            (r) => r.value == _selectedReason,
            orElse: () => const ReportReason('其他', 'other', Icons.more_horiz),
          )
          .label;
      final payload = widget.targetType == 'theme'
          ? <String, dynamic>{
              'target_type': 'theme',
              'target_id': widget.targetKey ?? '',
              'reason_code': _selectedReason,
              'reason': detailText.isEmpty
                  ? selectedLabel
                  : '$selectedLabel：$detailText',
            }
          : <String, dynamic>{
              'target_type': widget.targetType,
              'target_id': widget.targetId,
              'reason': _selectedReason,
              'detail': _reasonController.text,
            };
      await dio.post(
        '/reports',
        data: payload,
        options: Options(headers: <String, dynamic>{
          'Idempotency-Key': _idempotencyKey ??= newIdempotencyKey('report'),
        }),
      );
      _idempotencyKey = null;
      if (mounted) {
        Navigator.pop(context);
        AppFeedback.success('举报已提交，管理员会尽快处理', context: context);
      }
    } on DioException catch (e) {
      String msg = '举报失败';
      if (e.response?.data is Map) {
        final data = e.response!.data as Map;
        msg = (data['message'] ?? data['error'])?.toString() ?? msg;
      }
      if (mounted) {
        AppFeedback.error(msg, context: context);
      }
    } catch (_) {
      if (mounted) {
        AppFeedback.error('举报失败，请稍后重试', context: context);
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final targetLabel = switch (widget.targetType) {
      'reply' => '举报评论',
      'theme' => '举报主题',
      _ => '举报帖子',
    };

    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: AppCardSurface(
        followCardOpacity: false,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .82,
        ),
        decoration: BoxDecoration(
          color: tokens.background,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppSheetHandle(margin: EdgeInsets.only(top: 10, bottom: 14)),
            Text(
              targetLabel,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                children: [
                  Material(
                    color: tokens.card,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (final (index, reason)
                            in _reportReasons.indexed) ...[
                          if (index > 0)
                            Divider(
                              height: 1,
                              thickness: .5,
                              indent: 54,
                              color: tokens.divider,
                            ),
                          _buildReasonTile(reason, tokens),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _reasonController,
                    maxLines: 3,
                    minLines: 2,
                    decoration: InputDecoration(
                      hintText: '补充说明（选填）',
                      hintStyle: TextStyle(color: tokens.textTertiary),
                      filled: true,
                      fillColor: tokens.card,
                      contentPadding: const EdgeInsets.all(16),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    style: TextStyle(fontSize: 15, color: tokens.textPrimary),
                  ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                    onPressed: _submitting || _selectedReason == null
                        ? null
                        : _submit,
                    style: FilledButton.styleFrom(
                      textStyle: Theme.of(context)
                          .textTheme
                          .labelLarge!
                          .copyWith(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    child: _submitting
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('提交举报'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReasonTile(ReportReason reason, AppThemeTokens tokens) {
    final selected = _selectedReason == reason.value;
    return Semantics(
      selected: selected,
      child: InkWell(
        onTap: () => setState(() => _selectedReason = reason.value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          child: Row(
            children: [
              Icon(reason.icon, size: 21, color: tokens.textSecondary),
              const SizedBox(width: 15),
              Expanded(
                child: Text(
                  reason.label,
                  style: TextStyle(fontSize: 16, color: tokens.textPrimary),
                ),
              ),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 22,
                color: selected ? tokens.primary : tokens.chevron,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
