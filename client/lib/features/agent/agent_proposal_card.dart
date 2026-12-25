import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import 'agent_tools.dart';
import 'agent_motion.dart';

class AgentProposalCard extends StatefulWidget {
  const AgentProposalCard(
      {super.key,
      required this.card,
      required this.registry,
      required this.onResult});
  final AgentProposal card;
  final ProposalRegistry registry;
  final ValueChanged<String> onResult;
  @override
  State<AgentProposalCard> createState() => _ProposalCardState();
}

class _ProposalCardState extends State<AgentProposalCard> {
  Timer? timer;
  String? status;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    final remaining = widget.card.expiresAt.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      status = '已过期';
    } else {
      timer = Timer(remaining, () => setState(() => status = '已过期'));
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void finish(String result) {
    timer?.cancel();
    setState(() {
      status = result;
      busy = false;
    });
    widget.onResult(result);
  }

  Future<void> confirm() async {
    if (busy || status != null) return;
    timer?.cancel();
    setState(() => busy = true);
    String result;
    try {
      await widget.registry.confirm(widget.card);
      result = widget.card.result!;
    } on StateError {
      result = '提案已失效，请重新生成';
    } on AiEndpointException catch (e) {
      result = e.message;
    } catch (_) {
      result = '未收到执行结果，请到对应页面核对';
    }
    if (mounted) finish(result);
  }

  @override
  Widget build(BuildContext context) {
    final disabled = status != null || busy;
    return Container(
        decoration: BoxDecoration(
            color: AppThemeTokens.of(context).surfaceMuted,
            borderRadius: BorderRadius.circular(16)),
        margin: const EdgeInsets.symmetric(vertical: 8),
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(widget.card.display['title'],
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(widget.card.display['details']),
                  const SizedBox(height: 12),
                  Text(status ?? (busy ? '正在处理…' : '等待确认 · 5 分钟内有效'),
                      style: Theme.of(context).textTheme.bodySmall),
                  Wrap(alignment: WrapAlignment.end, spacing: 10, children: [
                    for (final (label, action) in [
                      ('取消', () => finish('已取消')),
                      ('确认', confirm)
                    ])
                      AiPressable(
                          onTap: disabled ? null : action,
                          child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 18, vertical: 10),
                              decoration: BoxDecoration(
                                  color: label == '确认'
                                      ? AppThemeTokens.of(context).primaryFill
                                      : AppThemeTokens.of(context).card,
                                  borderRadius: BorderRadius.circular(20)),
                              child: Text(label,
                                  style: TextStyle(
                                      color: label == '确认'
                                          ? AppThemeTokens.of(context)
                                              .onPrimaryFill
                                          : AppThemeTokens.of(context)
                                              .textPrimary))))
                  ])
                ])));
  }
}
