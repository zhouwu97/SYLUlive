import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'evaluation_automation_controller.dart';
import 'evaluation_automation_models.dart';

class EvaluationAutomationBar extends StatelessWidget {
  final EvaluationAutomationController controller;

  const EvaluationAutomationBar({
    super.key,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final progress = controller.progress;

        if (!controller.isRunning) {
          final showUncertainOnly = !controller.webViewController.canEvaluate &&
              (progress.state == EvaluationAutomationState.needsVerification ||
                  controller.uncertainFingerprints.isNotEmpty);
          if (!controller.webViewController.canEvaluate && !showUncertainOnly) {
            return const SizedBox.shrink();
          }
          return _buildIdleBar(
            context,
            progress,
            actionsEnabled: controller.webViewController.canEvaluate,
          );
        }

        return _buildRunningBar(context, progress);
      },
    );
  }

  Widget _buildIdleBar(
    BuildContext context,
    EvaluationAutomationProgress progress, {
    bool actionsEnabled = true,
  }) {
    final colors = Theme.of(context).colorScheme;
    final state = progress.state;
    String statusText = '空闲';
    Color statusColor = colors.onSurfaceVariant;

    switch (state) {
      case EvaluationAutomationState.completed:
        statusText = progress.message ?? '已完成';
        statusColor = Colors.green;
      case EvaluationAutomationState.incomplete:
        statusText = progress.message ?? '扫描未完成，请人工核对';
        statusColor = Colors.orange;
      case EvaluationAutomationState.needsVerification:
        statusText = progress.message ?? '结果待人工核对，不会自动重试';
        statusColor = colors.error;
      case EvaluationAutomationState.failed:
        statusText = progress.message ?? '发生错误: ${progress.error}';
        statusColor = colors.error;
      case EvaluationAutomationState.stopped:
        statusText = progress.message ?? '已手动停止';
        statusColor = Colors.orange;
      default:
        break;
    }

    final visibleDetails = progress.detailLines
        .where((line) => line != progress.error)
        .toList();

    final hasUncertain = controller.uncertainFingerprints.isNotEmpty;
    if (!actionsEnabled && hasUncertain && state != EvaluationAutomationState.needsVerification) {
      statusText = '仍有 ${controller.uncertainFingerprints.length} 门课程结果待人工核对，请勿重复操作';
      statusColor = colors.error;
    }

    final eligibleToSubmit = controller.savedCourses
        .where((c) => !controller.uncertainFingerprints.contains(c.fingerprint))
        .toList();
    final buttonsEnabled = actionsEnabled && !controller.isExternalBusy;

    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          border: Border(
            top: BorderSide(
              color: appCardDividerColor(context, colors.outlineVariant),
            ),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    statusText,
                    style: TextStyle(
                        color: statusColor, fontWeight: FontWeight.bold),
                  ),
                ),
                if (progress.completedCount > 0)
                  Text(
                    '已处理: ${progress.completedCount} 项',
                    style: TextStyle(
                        color: colors.onSurfaceVariant, fontSize: 12),
                  ),
              ],
            ),
            if (progress.error != null) ...[
              const SizedBox(height: 4),
              Text(
                progress.error!,
                style: TextStyle(color: colors.error, fontSize: 12),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (visibleDetails.isNotEmpty) ...[
              const SizedBox(height: 4),
              for (final line in visibleDetails.take(3))
                Text(
                  '• $line',
                  style: TextStyle(color: statusColor, fontSize: 12),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              if (visibleDetails.length > 3)
                Text(
                  '另有 ${visibleDetails.length - 3} 条…',
                  style: TextStyle(color: statusColor, fontSize: 12),
                ),
            ],
            if (hasUncertain) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 96),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '待人工核对课程（${controller.uncertainFingerprints.length} 门，不会自动重试）：',
                        style: TextStyle(
                          color: colors.error,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      for (final fp in controller.uncertainFingerprints)
                        Text(
                          '• $fp',
                          style: TextStyle(color: colors.error, fontSize: 12),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            if (actionsEnabled) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: buttonsEnabled
                          ? () => controller.fillAndSaveCurrent()
                          : null,
                      child: const Text(
                        '填写并保存当前',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: buttonsEnabled
                          ? () => _confirmSaveBatch(context)
                          : null,
                      child: const Text(
                        '批量仅保存',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
              if (eligibleToSubmit.isNotEmpty) ...[
                const SizedBox(height: 10),
                ElevatedButton(
                  onPressed: buttonsEnabled
                      ? () => _openSubmitAuthorizationDialog(
                            context,
                            eligibleToSubmit,
                          )
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colors.error,
                    foregroundColor: colors.onError,
                  ),
                  child: Text(
                    '提交已保存评价 (${eligibleToSubmit.length} 门)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRunningBar(
      BuildContext context, EvaluationAutomationProgress progress) {
    final colors = Theme.of(context).colorScheme;
    final isPaused = progress.state == EvaluationAutomationState.paused;
    final isPauseRequested = progress.pauseRequested;

    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          border: Border(
            top: BorderSide(
              color: appCardDividerColor(context, colors.outlineVariant),
            ),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${progress.completedCount} 项已处理 ${progress.currentItemLabel != null ? '- ${progress.currentItemLabel}' : ''}',
                    style: TextStyle(
                      color: colors.onSurface,
                      fontWeight: FontWeight.bold,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (!isPaused && !isPauseRequested)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                if (!isPaused && !isPauseRequested) const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    progress.message ?? '运行中...',
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (isPaused)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => controller.resumeBatch(),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('继续'),
                    ),
                  )
                else
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: isPauseRequested
                          ? null
                          : () => controller.pauseBatch(),
                      icon: const Icon(Icons.pause),
                      label: Text(isPauseRequested ? '暂停中...' : '暂停'),
                    ),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => controller.stopBatch(),
                    icon: const Icon(Icons.stop),
                    label: const Text('停止'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.error,
                      foregroundColor: colors.onError,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmSaveBatch(BuildContext context) async {
    final page = controller.webViewController.lastProbe;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Text('批量仅保存'),
        content: const Text(
          '将从第 1 页开始扫描所有“未评”课程，未填写的项默认填满分并点“保存”，已手动填写的低分/评分保留不动。\n\n'
          '不会填评语，也不会提交。遇到未知/不支持控件或必填评语未填时会自动停下来。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('开始'),
          ),
        ],
      ),
    );
    if (!context.mounted ||
        confirmed != true ||
        controller.webViewController.lastProbe != page) {
      return;
    }
    await controller.startSaveBatch();
  }

  Future<void> _openSubmitAuthorizationDialog(
    BuildContext context,
    List<EvaluationSavedCourse> courses,
  ) async {
    final page = controller.webViewController.lastProbe;
    final confirmedMap = {for (final c in courses) c.fingerprint: c};
    final skippedUncertain = controller.uncertainFingerprints.toList();

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => _SubmitAuthorizationDialog(
        courses: courses,
        skippedUncertain: skippedUncertain,
      ),
    );

    if (!context.mounted ||
        confirmed != true ||
        controller.isRunning ||
        !controller.webViewController.canEvaluate ||
        controller.webViewController.lastProbe != page) {
      return;
    }
    final latestSaved = {
      for (final c in controller.savedCourses) c.fingerprint: c,
    };
    for (final entry in confirmedMap.entries) {
      final latest = latestSaved[entry.key];
      if (latest == null ||
          latest.formDigest != entry.value.formDigest ||
          controller.uncertainFingerprints.contains(entry.key)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('课程「${entry.value.label}」状态已变化，已取消提交')),
        );
        return;
      }
    }
    await controller.submitConfirmedCourses(confirmedMap);
  }
}

class _SubmitAuthorizationDialog extends StatefulWidget {
  final List<EvaluationSavedCourse> courses;
  final List<String> skippedUncertain;

  const _SubmitAuthorizationDialog({
    required this.courses,
    required this.skippedUncertain,
  });

  @override
  State<_SubmitAuthorizationDialog> createState() =>
      _SubmitAuthorizationDialogState();
}

class _SubmitAuthorizationDialogState
    extends State<_SubmitAuthorizationDialog> {
  static const int _waitSeconds = 3;

  Timer? _timer;
  int _secondsLeft = _waitSeconds;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsLeft <= 1) {
        timer.cancel();
        _timer = null;
        setState(() => _secondsLeft = 0);
      } else {
        setState(() => _secondsLeft--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final count = widget.courses.length;
    final waiting = _secondsLeft > 0;

    return AppAlertDialog(
      title: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: colors.error),
          const SizedBox(width: 8),
          Expanded(child: Text('确认提交 $count 门课程')),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '以下已保存课程将被提交。提交后无法修改；提交过程中不会重新填写或覆盖你已保存的评价内容，若课程内容变化会自动取消。',
              style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            for (final course in widget.courses)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      course.label,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      course.summary,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            if (widget.skippedUncertain.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '以下 ${widget.skippedUncertain.length} 门课程上次结果待人工核对，本次不会提交：',
                style: TextStyle(fontSize: 12, color: colors.error),
              ),
              for (final fp in widget.skippedUncertain)
                Text(
                  '• $fp',
                  style: TextStyle(fontSize: 12, color: colors.error),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        ElevatedButton(
          onPressed: waiting ? null : () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
          ),
          child: Text(
            waiting ? '请等待 $_secondsLeft 秒…' : '确认提交这 $count 门课程',
          ),
        ),
      ],
    );
  }
}
