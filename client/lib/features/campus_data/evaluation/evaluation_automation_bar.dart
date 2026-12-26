import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shenliyuan/widgets/app_card.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'evaluation_automation_controller.dart';
import 'evaluation_automation_models.dart';
import 'evaluation_models.dart';

class EvaluationAutomationBar extends StatefulWidget {
  final EvaluationAutomationController controller;

  const EvaluationAutomationBar({
    super.key,
    required this.controller,
  });

  @override
  State<EvaluationAutomationBar> createState() =>
      _EvaluationAutomationBarState();
}

class _EvaluationAutomationBarState extends State<EvaluationAutomationBar> {
  static const int _submitWaitSeconds = 3;

  Timer? _countdownTimer;
  int _submitSecondsLeft = 0;
  bool _submitArmed = false;
  EvaluationProbeResult? _armedProbe;

  EvaluationAutomationController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant EvaluationAutomationBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      _resetSubmitCountdown(notify: false);
      widget.controller.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    controller.removeListener(_onControllerChanged);
    _countdownTimer?.cancel();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!_submitArmed) return;
    final stillValid = !controller.isRunning &&
        controller.canSubmit &&
        controller.webViewController.canEvaluate &&
        controller.webViewController.lastProbe == _armedProbe;
    if (!stillValid) {
      _resetSubmitCountdown(notify: true);
    }
  }

  void _resetSubmitCountdown({required bool notify}) {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (!_submitArmed && _submitSecondsLeft == 0) return;
    _submitArmed = false;
    _submitSecondsLeft = 0;
    _armedProbe = null;
    if (notify && mounted) {
      setState(() {});
    }
  }

  void _handleSubmitTap() {
    if (!controller.canSubmit || controller.isRunning) return;

    // First tap: start a 3-second waiting countdown before allowing real submit.
    if (!_submitArmed) {
      setState(() {
        _submitArmed = true;
        _submitSecondsLeft = _submitWaitSeconds;
        _armedProbe = controller.webViewController.lastProbe;
      });
      _countdownTimer?.cancel();
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (_submitSecondsLeft <= 1) {
          timer.cancel();
          _countdownTimer = null;
          setState(() => _submitSecondsLeft = 0);
        } else {
          setState(() => _submitSecondsLeft--);
        }
      });
      return;
    }

    // Ignore taps while the 3-second countdown is still running.
    if (_submitSecondsLeft > 0) return;

    // Guard against page changes between the first and second tap.
    if (controller.webViewController.lastProbe != _armedProbe) {
      _resetSubmitCountdown(notify: true);
      return;
    }

    _resetSubmitCountdown(notify: true);
    controller.startBatch(submitMode: true);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final progress = controller.progress;

        if (!controller.isRunning) {
          if (!controller.webViewController.canEvaluate) {
            return const SizedBox.shrink();
          }
          return _buildIdleBar(context, progress);
        }

        return _buildRunningBar(context, progress);
      },
    );
  }

  Widget _buildIdleBar(
      BuildContext context, EvaluationAutomationProgress progress) {
    final colors = Theme.of(context).colorScheme;
    final state = progress.state;
    String statusText = '空闲';
    Color statusColor = colors.onSurfaceVariant;

    if (state == EvaluationAutomationState.completed) {
      statusText = progress.message ?? '已完成';
      statusColor = Colors.green;
    } else if (state == EvaluationAutomationState.failed) {
      statusText = progress.message ?? '发生错误: ${progress.error}';
      statusColor = colors.error;
    } else if (state == EvaluationAutomationState.stopped) {
      statusText = progress.message ?? '已手动停止';
      statusColor = Colors.orange;
    }

    final showSubmit = controller.canSubmit;
    final isWaiting = _submitArmed && _submitSecondsLeft > 0;
    final isReadyToSubmit = _submitArmed && _submitSecondsLeft == 0;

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
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      _resetSubmitCountdown(notify: true);
                      controller.fillAndSaveCurrent();
                    },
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
                    onPressed: () {
                      _resetSubmitCountdown(notify: true);
                      _confirmSaveBatch(context);
                    },
                    child: const Text(
                      '批量仅保存',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
            if (showSubmit) ...[
              const SizedBox(height: 10),
              if (_submitArmed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          isWaiting
                              ? '提交后无法修改，请等待 $_submitSecondsLeft 秒后再点一次提交'
                              : '已满 $_submitWaitSeconds 秒，再次点击提交按钮就会真正提交',
                          style: TextStyle(
                            color: colors.error,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _resetSubmitCountdown(notify: true),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ),
              ElevatedButton(
                onPressed: isWaiting ? null : _handleSubmitTap,
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.error,
                  foregroundColor: colors.onError,
                ),
                child: Text(
                  isWaiting
                      ? '请等待 $_submitSecondsLeft 秒…'
                      : isReadyToSubmit
                          ? '再次点击提交'
                          : '提交已保存评价',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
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
          '会自动给所有待评价课程默认填满分并点“保存”。\n\n'
          '不会填评语，也不会直接提交。碰到没认出来的题会自动停下来。',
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
    await controller.startBatch(submitMode: false);
  }
}
