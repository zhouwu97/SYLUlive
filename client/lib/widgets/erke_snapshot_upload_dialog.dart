import 'package:flutter/material.dart';

import '../features/personal_data_sync/erke_snapshot_upload.dart';
import 'app_dialog.dart';

Future<ErkeSnapshotUploadPolicy?> showErkeSnapshotUploadDialog(
  BuildContext context,
) {
  return showAppDialog<ErkeSnapshotUploadPolicy>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => const ErkeSnapshotUploadDialog(),
  );
}

class ErkeSnapshotUploadDialog extends StatelessWidget {
  const ErkeSnapshotUploadDialog({super.key});

  @override
  Widget build(BuildContext context) {
    void choose(ErkeSnapshotUploadPolicy policy) =>
        Navigator.pop(context, policy);
    return AppAlertDialog(
      title: const Text('是否上传二课摘要？'),
      content: const Text(
        '上传后，你可以授权已绑定的 QQ 助手查询。\n\n'
        '只上传分数汇总、分类缺口和最近活动；密码、登录状态和页面原文都留在本机。\n\n'
        '选“之后自动上传”，每次更新二课都会同步，可在二课页右上角菜单关闭或删除。',
        textAlign: TextAlign.start,
      ),
      actions: [
        TextButton(
          key: const ValueKey('erke-upload-never'),
          onPressed: () => choose(ErkeSnapshotUploadPolicy.neverUpload),
          child: const Text('永不上传'),
        ),
        TextButton(
          key: const ValueKey('erke-upload-later'),
          onPressed: () => choose(ErkeSnapshotUploadPolicy.askEveryUpdate),
          child: const Text('下次再问'),
        ),
        TextButton(
          key: const ValueKey('erke-upload-auto'),
          onPressed: () => choose(ErkeSnapshotUploadPolicy.autoUploadSummary),
          child: const Text('之后自动上传'),
        ),
        FilledButton(
          key: const ValueKey('erke-upload-once'),
          onPressed: () => choose(ErkeSnapshotUploadPolicy.uploadThisTime),
          child: const Text('仅本次上传'),
        ),
      ],
    );
  }
}
