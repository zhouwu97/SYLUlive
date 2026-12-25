import 'app_dialog.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';

import '../utils/app_feedback.dart';
import '../theme/app_theme_tokens.dart';

const String kGroupChatNumber = '692905367';
const String kGroupChatQrAsset = 'assets/images/group_chat_qr.png';

Future<void> showGroupChatDialog(BuildContext context) {
  return showAppDialog<void>(
    context: context,
    builder: (_) => const _GroupChatDialog(),
  );
}

class _GroupChatDialog extends StatefulWidget {
  const _GroupChatDialog();

  @override
  State<_GroupChatDialog> createState() => _GroupChatDialogState();
}

class _GroupChatDialogState extends State<_GroupChatDialog> {
  Timer? _copyFeedbackTimer;
  bool _copied = false;

  @override
  void dispose() {
    _copyFeedbackTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyGroupNumber() async {
    await Clipboard.setData(const ClipboardData(text: kGroupChatNumber));
    if (!mounted) return;
    _copyFeedbackTimer?.cancel();
    setState(() => _copied = true);
    _copyFeedbackTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppThemeTokens.of(context);

    return AppAlertDialog(
      title: const Text('加入群聊'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => _handleDownload(context),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  width: 240,
                  child: Image.asset(
                    kGroupChatQrAsset,
                    key: const ValueKey('group-chat-qr-image'),
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '点二维码可以保存到相册',
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
            const SizedBox(height: 14),
            Text(
              'QQ 群 $kGroupChatNumber',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
          child: const Text('关闭'),
        ),
        FilledButton(
          onPressed: _copyGroupNumber,
          child: Text(_copied ? '已复制' : '复制群号'),
        ),
      ],
    );
  }
}

Future<void> _handleDownload(BuildContext context) async {
  final confirm = await showAppDialog<bool>(
    context: context,
    builder: (ctx) => AppAlertDialog(
      title: const Text('保存二维码？'),
      content: const Text('会保存到手机相册。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('保存'),
        ),
      ],
    ),
  );

  if (confirm != true) return;

  try {
    if (!await Gal.hasAccess()) {
      final access = await Gal.requestAccess();
      if (!access) {
        if (!context.mounted) return;
        AppFeedback.error('需要相册权限才能保存图片', context: context);
        return;
      }
    }

    final byteData = await rootBundle.load(kGroupChatQrAsset);
    final bytes = byteData.buffer.asUint8List();
    await Gal.putImageBytes(bytes);

    if (!context.mounted) return;
    AppFeedback.success('已保存到相册', context: context);
  } catch (e) {
    if (!context.mounted) return;
    AppFeedback.error('保存失败: $e', context: context);
  }
}
