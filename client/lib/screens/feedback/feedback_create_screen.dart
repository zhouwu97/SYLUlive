import 'dart:convert';

import 'package:shenliyuan/widgets/app_glass_button_style.dart';
import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dio/dio.dart';
import '../../widgets/app_page_background.dart';
import '../../providers/auth_provider.dart';
import '../../providers/theme_provider.dart';
import '../../services/device_diagnostics_service.dart';
import '../../services/idempotency_key.dart';
import '../../services/publish_session_scope.dart';
import '../../theme/app_theme_tokens.dart';
import '../../theme/app_radius.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/image_upload_widget.dart';
import '../../widgets/app_card.dart';

class FeedbackCreateScreen extends StatefulWidget {
  final String? initialRouteName;

  /// 从其他入口带入的类型与标题，例如“举报版块”预选“其他”并填好版块名，用户仍可修改。
  final String? initialType;
  final String? initialTitle;

  const FeedbackCreateScreen({
    super.key,
    this.initialRouteName,
    this.initialType,
    this.initialTitle,
  });

  @override
  State<FeedbackCreateScreen> createState() => _FeedbackCreateScreenState();
}

class _FeedbackCreateScreenState extends State<FeedbackCreateScreen> {
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _descController = TextEditingController();
  final TextEditingController _stepsController = TextEditingController();
  final TextEditingController _actualController = TextEditingController();
  final TextEditingController _expectedController = TextEditingController();

  String _type = 'bug'; // 'bug', 'suggestion', 'other'
  List<UploadedImage> _uploadedImages = [];
  bool _includeDiagnostics = true;
  bool _userToggledDiagnostics = false;
  bool _expandRepro = false;
  bool _isSubmitting = false;
  String? _submitIdempotencyKey;
  String? _submitFingerprint;
  PublishSessionScope? _submitScope;

  DeviceDiagnosticsInfo? _diagInfo;
  bool _diagnosticsLoaded = false;

  @override
  void initState() {
    super.initState();
    if (const {'bug', 'suggestion', 'other'}.contains(widget.initialType)) {
      _type = widget.initialType!;
    }
    _includeDiagnostics = _type == 'bug';
    _titleController.text = widget.initialTitle ?? '';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_diagnosticsLoaded) {
      _diagnosticsLoaded = true;
      _loadDiagnostics();
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _stepsController.dispose();
    _actualController.dispose();
    _expectedController.dispose();
    super.dispose();
  }

  Future<void> _loadDiagnostics() async {
    final auth = context.read<AuthProvider>();
    final theme = context.read<ThemeProvider>();
    final mq = MediaQuery.maybeOf(context);
    final viewport = mq == null
        ? null
        : '${mq.size.width.round()}x${mq.size.height.round()}@${mq.devicePixelRatio.toStringAsFixed(1)}';
    final accountId = auth.user?.id;
    final sessionEpoch = auth.accountSessionEpoch;

    final info = await DeviceDiagnosticsService.collect(
      currentRoute: widget.initialRouteName ?? '客户端反馈',
      viewport: viewport,
      appState: DiagnosticAppState(
        accountLoggedIn: auth.user != null,
        academicBound: auth.user?.eduBound ?? false,
        themeMode: theme.themeMode.name,
      ),
    );
    if (!mounted) return;
    if (auth.user?.id != accountId ||
        auth.accountSessionEpoch != sessionEpoch) {
      return;
    }
    setState(() => _diagInfo = info);
  }

  Future<void> _submit() async {
    final title = _titleController.text.trim();
    final desc = _descController.text.trim();

    if (title.isEmpty) {
      AppFeedback.showSnackBar(context, '请输入问题标题', isError: true);
      return;
    }
    if (desc.isEmpty) {
      AppFeedback.showSnackBar(context, '请详细描述发生了什么', isError: true);
      return;
    }

    final auth = context.read<AuthProvider>();
    final accountId = auth.user?.id;
    if (accountId == null) return;
    final scope = PublishSessionScope(
      accountId: accountId,
      accountSessionEpoch: auth.accountSessionEpoch,
    );
    if (_submitScope?.owns(
            userId: accountId, sessionEpoch: auth.accountSessionEpoch) !=
        true) {
      _submitIdempotencyKey = null;
    }
    _submitScope = scope;
    setState(() => _isSubmitting = true);

    try {
      final data = <String, dynamic>{
        'type': _type,
        'title': title,
        'description': desc,
        'steps_to_reproduce': _type == 'bug' && _expandRepro
            ? _stepsController.text.trim()
            : null,
        'actual_result': _type == 'bug' && _expandRepro
            ? _actualController.text.trim()
            : null,
        'expected_result': _type == 'bug' && _expandRepro
            ? _expectedController.text.trim()
            : null,
        'image_ids': _uploadedImages.map((e) => e.fileId).toList(),
      };

      if (_includeDiagnostics && _diagInfo != null) {
        data['app_version'] = _diagInfo!.appVersion;
        data['build_number'] = _diagInfo!.buildNumber;
        data['os_version'] = _diagInfo!.osVersion;
        data['device_model'] = _diagInfo!.deviceModel;
        data['current_route'] = _diagInfo!.currentRoute;
        data['diagnostics_json'] = _diagInfo!.toJsonString();
      }

      final fingerprint = jsonEncode(data);
      _submitIdempotencyKey = resolveIdempotencyKey(
        fingerprint: fingerprint,
        pendingFingerprint: _submitFingerprint,
        pendingKey: _submitIdempotencyKey,
      );
      _submitFingerprint = fingerprint;
      final response = await auth.dio.post(
        '/feedback/tickets',
        data: data,
        options: Options(
          extra: scope.requestExtra,
          headers: {
            'Idempotency-Key': _submitIdempotencyKey,
          },
        ),
      );
      if (!mounted ||
          !scope.owns(
              userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
        return;
      }

      if (response.statusCode == 200 || response.statusCode == 201) {
        if (mounted) {
          _submitIdempotencyKey = null;
          AppFeedback.showSnackBar(context, '工单已提交，我们会持续跟进！');
          Navigator.pop(context, true);
        }
      } else {
        if (mounted) {
          AppFeedback.showSnackBar(context, '提交失败，请稍后重试', isError: true);
        }
      }
    } catch (e) {
      if (mounted &&
          scope.owns(
              userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
        AppFeedback.showSnackBar(
            context,
            e is DioException
                ? AppFeedback.dioErrorMessage(e, fallback: '提交失败，请稍后重试')
                : '提交失败，请稍后重试',
            isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  void _showDiagnosticsDialog() {
    final diag = _diagInfo;
    if (diag == null) return;
    final colors = AppThemeTokens.of(context);
    final env = diag.rawDetails['environment'] is Map<String, dynamic>
        ? diag.rawDetails['environment'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final status = diag.rawDetails['runtime_status'] is Map<String, dynamic>
        ? diag.rawDetails['runtime_status'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final fullJson = diag.toJsonString();

    showAppModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.card,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
      ),
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.all(20),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.78,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    '将发送的诊断数据',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Row(
                  children: [
                    Icon(Icons.shield_outlined,
                        size: 16, color: colors.onPrimaryContainer),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '不包含 JWT、Cookie、教务密码、学号及聊天正文；下方完整 JSON 即为实际发送内容。',
                        style: TextStyle(
                            fontSize: 12, color: colors.onPrimaryContainer),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '环境与运行状态',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.surfaceMuted,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          border: Border.all(
                            color: colors.cardBorder,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ...env.entries.map(
                              (e) => Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 2),
                                child: Text(
                                  '${e.key}: ${e.value}',
                                  style: const TextStyle(
                                      fontFamily: 'monospace', fontSize: 12),
                                ),
                              ),
                            ),
                            ...status.entries.map(
                              (e) => Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 2),
                                child: Text(
                                  '${e.key}: ${e.value}',
                                  style: const TextStyle(
                                      fontFamily: 'monospace', fontSize: 12),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        '诊断日志统计',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        diag.logIncluded > 0
                            ? '共 ${diag.logIncluded} 条：${diag.errorCount} 错误 · ${diag.warningCount} 警告 · ${diag.infoCount} 信息'
                            : (diag.logReadFailed
                                ? '本地日志读取失败，已仅附带基础环境'
                                : '未附带本地诊断日志'),
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Theme(
                        data: Theme.of(context)
                            .copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: Text(
                            '查看完整 JSON',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: colors.primary,
                            ),
                          ),
                          children: [
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: colors.surfaceMuted,
                                borderRadius:
                                    BorderRadius.circular(AppRadius.md),
                                border: Border.all(
                                  color: colors.cardBorder,
                                ),
                              ),
                              child: SelectableText(
                                fullJson,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: appGlassButtonStyle(
                      context,
                      ElevatedButton.styleFrom(
                        backgroundColor: colors.primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                      )),
                  child: const Text('我知道了'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTypeChip(String type, String label, IconData icon) {
    final isSelected = _type == type;
    final colors = AppThemeTokens.of(context);
    final foreground =
        isSelected ? colors.onPrimaryContainer : colors.textSecondary;
    final labelWidth = MediaQuery.textScalerOf(context).scale(13) * 4;

    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() {
          _type = type;
          // 复现信息只属于问题反馈，切换类型后立即收起，避免误填。
          if (type != 'bug') _expandRepro = false;
          // 未手动调整开关时，仅 bug 默认勾选附带诊断。
          if (!_userToggledDiagnostics) {
            _includeDiagnostics = type == 'bug';
          }
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isSelected ? colors.primaryContainer : colors.surface,
            border: Border.all(
              color: isSelected ? colors.primary : colors.cardBorder,
              width: isSelected ? 1.6 : 0.8,
            ),
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: LayoutBuilder(builder: (context, constraints) {
            // 三类标签按最长的四个汉字统一判断，窄屏大字时保留完整文字。
            final showIcon = constraints.maxWidth >= labelWidth + 28;
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (showIcon) ...[
                  Icon(icon, size: 18, color: foreground),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }

  Widget _buildDiagnosticsCard() {
    final colors = AppThemeTokens.of(context);
    return AppCardSurface(
      themeArt: false,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: colors.cardBorder,
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Icon(Icons.phonelink_setup_rounded,
                        size: 18, color: colors.primary),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '附带设备状态与最近诊断日志（最多 30 条）',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: _includeDiagnostics,
                activeTrackColor: colors.primary,
                onChanged: (val) => setState(() {
                  _userToggledDiagnostics = true;
                  _includeDiagnostics = val;
                }),
              ),
            ],
          ),
          if (_includeDiagnostics && _diagInfo != null) ...[
            const SizedBox(height: 6),
            Text(
              _diagInfo!.summaryText,
              style: TextStyle(
                fontSize: 12,
                color: colors.textSecondary,
                height: 1.4,
              ),
            ),
            if (_diagInfo!.logReadFailed) ...[
              const SizedBox(height: 6),
              const Text(
                '本地日志读取失败，已仅附带基础环境',
                style: TextStyle(fontSize: 12, color: Color(0xFFD97706)),
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: GestureDetector(
                onTap: _showDiagnosticsDialog,
                child: Text(
                  '查看将发送的数据 >',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AppPageBackground(builder: _buildPage);

  Widget _buildPage(BuildContext context) {
    final colors = AppThemeTokens.of(context);
    final pageBg = AppPageBackground.color(context, colors.background);
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      borderSide: BorderSide(color: colors.outline),
    );
    final input = InputDecoration(
      filled: true,
      fillColor: colors.inputFill,
      hintStyle: TextStyle(fontSize: 14, color: colors.textSecondary),
      counterStyle: TextStyle(color: colors.textSecondary),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: outline,
      enabledBorder: outline,
      focusedBorder: outline.copyWith(
        borderSide: BorderSide(color: colors.primary, width: 2),
      ),
    );

    return Scaffold(
      backgroundColor: pageBg,
      appBar: AppBar(
        title: Text(
          '创建工单',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
        ),
        centerTitle: true,
        elevation: 0,
        backgroundColor: pageBg,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 反馈类型
            const Text(
              '反馈类型',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _buildTypeChip('bug', '问题反馈', Icons.bug_report_outlined),
                const SizedBox(width: 10),
                _buildTypeChip('suggestion', '功能建议', Icons.lightbulb_outline),
                const SizedBox(width: 10),
                _buildTypeChip('other', '其他', Icons.chat_bubble_outline),
              ],
            ),
            const SizedBox(height: 20),

            // 问题标题
            const Text(
              '问题标题',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _titleController,
              maxLength: 60,
              decoration: input.copyWith(
                hintText:
                    _type == 'bug' ? '例如：课表重新同步后课程时间没有更新' : '例如：希望课表支持临时调整课程',
                counterText: '',
              ),
            ),
            const SizedBox(height: 20),

            // 详细描述
            const Text(
              '详细描述',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _descController,
              maxLines: 5,
              maxLength: 1000,
              decoration: input.copyWith(
                hintText:
                    _type == 'bug' ? '请描述发生了什么，什么情况下会出现……' : '请描述你的想法与期望如何使用……',
              ),
            ),
            const SizedBox(height: 8),

            // 复现信息只对问题反馈开放，建议和其他类型保持简洁描述链路。
            if (_type == 'bug')
              GestureDetector(
                onTap: () => setState(() => _expandRepro = !_expandRepro),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Icon(
                        _expandRepro
                            ? Icons.remove_circle_outline
                            : Icons.add_circle_outline,
                        size: 18,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _expandRepro ? '收起复现信息' : '＋ 补充复现信息 (可选)',
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            if (_type == 'bug' && _expandRepro) ...[
              const SizedBox(height: 8),
              AppCardSurface(
                themeArt: false,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.card,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(
                    color: colors.cardBorder,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('复现步骤',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _stepsController,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        hintText: '1. 点击……\n2. 切换到……\n3. 出现报错……',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('实际结果',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _actualController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        hintText: '实际看到的结果……',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('期望结果',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _expectedController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        hintText: '期望应该发生什么……',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 20),

            // 相关截图（最多6张）
            const Text(
              '相关截图 (最多 6 张)',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            ImageUploadWidget(
              maxImages: 6,
              onImagesUploaded: (imgs) {
                setState(() => _uploadedImages = imgs);
              },
            ),

            const SizedBox(height: 24),

            // 设备诊断信息卡片
            _buildDiagnosticsCard(),

            const SizedBox(height: 32),

            // 提交按钮
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _isSubmitting ? null : _submit,
                style: appGlassButtonStyle(
                    context,
                    ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                    )),
                child: _isSubmitting
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          valueColor: AlwaysStoppedAnimation(Colors.white),
                        ),
                      )
                    : Text(
                        '提交反馈',
                        style: TextStyle(
                          fontFamily: Theme.of(context)
                              .textTheme
                              .labelLarge
                              ?.fontFamily,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }
}
