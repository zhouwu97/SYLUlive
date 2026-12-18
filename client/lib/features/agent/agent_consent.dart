import 'package:flutter/material.dart';
import '../../widgets/app_dialog.dart';

Future<bool?> askAgentConsent(BuildContext context) => showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Text('允许使用个人资料？'),
        content: const SingleChildScrollView(
            child: Text(
                '你的问题和工具结果会经本站服务端转发给模型。开启后，助手可按需读取成绩、课表、考试、二课、体测和个人日历，也可处理你选择的图片和文件正文。\n\n按本功能的数据处理要求，服务端和模型服务不得保存对话正文。本站保留调用次数和用量。会话在离开页面时清除。\n\n选择“仅公共查询”后，只提供公共信息工具。你可以在设置的“隐私与数据”中更改选择。')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('仅公共查询')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('同意并开启')),
        ],
      ),
    );
