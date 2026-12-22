import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';

enum SyncLoginError {
  cas('统一认证拒绝登录，请检查统一认证密码', 0),
  erke('第二课堂登录未完成，请检查第二课堂密码后重试', 1),
  physical('体测密码不正确，请重新输入', 0),
  network('学校服务连接失败，请检查网络后重试'),
  save('已拉取数据，本机密码保存失败'),
  delete('已拉取数据，本机密码删除失败'),
  failed('同步失败，请稍后重试');

  const SyncLoginError(this.message, [this.field]);
  final String message;
  final int? field;
}

typedef SyncSubmit = Future<SyncLoginError?> Function(
    List<String> passwords, bool save);
typedef OpenSyncLogin = Future<bool> Function(String system, String student,
    List<String> fields, bool expired, SyncSubmit submit);

class AgentSyncSheet extends StatefulWidget {
  const AgentSyncSheet({
    super.key,
    required this.system,
    required this.student,
    required this.fields,
    required this.expired,
    required this.submit,
  });
  final String system;
  final String student;
  final List<String> fields;
  final bool expired;
  final SyncSubmit submit;

  @override
  State<AgentSyncSheet> createState() => _AgentSyncSheetState();
}

class _AgentSyncSheetState extends State<AgentSyncSheet> {
  late final controllers = [
    for (final _ in widget.fields) TextEditingController()
  ];
  late final visible = List.filled(widget.fields.length, false);
  bool save = true, busy = false;
  SyncLoginError? error;

  @override
  void dispose() {
    for (final controller in controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    SyncLoginError? failure;
    try {
      failure =
          await widget.submit([for (final c in controllers) c.text], save);
    } catch (_) {
      failure = SyncLoginError.failed;
    }
    if (!mounted) return;
    if (failure == null) {
      final route = ModalRoute.of<bool>(context)!;
      if (route.isCurrent) {
        Navigator.pop(context, true);
      } else if (route.isActive) {
        Navigator.of(context).removeRoute(route, true);
      }
    } else {
      setState(() {
        busy = false;
        error = failure;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final ready = !busy && controllers.every((c) => c.text.isNotEmpty);
    InputBorder line(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width));
    Widget label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text,
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: t.textSecondary)));
    return PopScope(
      canPop: !busy,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              24, 8, 24, MediaQuery.viewInsetsOf(context).bottom + 8),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
                child: Container(
                    width: 36,
                    height: 5,
                    decoration: BoxDecoration(
                        color: t.divider,
                        borderRadius: BorderRadius.circular(3)))),
            const SizedBox(height: 22),
            Text('登录${widget.system}',
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: t.textPrimary)),
            const SizedBox(height: 6),
            Text('密码只在本机登录学校系统，不会发给助手或模型。',
                style: TextStyle(
                    fontSize: 13, height: 1.5, color: t.textSecondary)),
            if (widget.expired) ...[
              const SizedBox(height: 4),
              Text('保存的密码已失效，请重新输入',
                  style: TextStyle(fontSize: 13, color: t.error)),
            ],
            const SizedBox(height: 18),
            label('学号'),
            Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                  color: t.surfaceMuted,
                  borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Expanded(
                    child: Text(widget.student,
                        style:
                            TextStyle(fontSize: 16, color: t.textSecondary))),
                Text('当前绑定',
                    style: TextStyle(fontSize: 12, color: t.textTertiary)),
              ]),
            ),
            for (final (i, name) in widget.fields.indexed) ...[
              const SizedBox(height: 18),
              label(name),
              TextField(
                controller: controllers[i],
                enabled: !busy,
                obscureText: !visible[i],
                enableSuggestions: false,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                keyboardType: TextInputType.visiblePassword,
                style: TextStyle(fontSize: 16, color: t.textPrimary),
                onChanged: (_) => setState(() => error = null),
                decoration: InputDecoration(
                  hintText: '输入$name',
                  hintStyle: TextStyle(fontSize: 15, color: t.textTertiary),
                  isDense: true,
                  filled: true,
                  fillColor: t.card,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  border: line(t.divider),
                  enabledBorder: line(t.divider),
                  disabledBorder: line(t.divider),
                  focusedBorder: line(t.primary, 1.4),
                  errorBorder: line(t.error, 1.2),
                  focusedErrorBorder: line(t.error, 1.4),
                  errorText: error?.field == i ? error!.message : null,
                  errorMaxLines: 3,
                  suffixIcon: IconButton(
                    tooltip: visible[i] ? '隐藏密码' : '显示密码',
                    onPressed: busy
                        ? null
                        : () => setState(() => visible[i] = !visible[i]),
                    icon: Icon(
                        visible[i]
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 20,
                        color: t.textTertiary),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: busy ? null : () => setState(() => save = !save),
              child: Row(children: [
                SizedBox.square(
                    dimension: 32,
                    child: Checkbox(
                        value: save,
                        activeColor: t.primary,
                        checkColor: t.onPrimary,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6)),
                        onChanged: busy
                            ? null
                            : (value) => setState(() => save = value!))),
                const SizedBox(width: 6),
                Text('在本机安全保存，下次自动同步',
                    style: TextStyle(fontSize: 14, color: t.textPrimary)),
              ]),
            ),
            const SizedBox(height: 16),
            if (error case SyncLoginError(field: null, :final message))
              Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(message,
                      style: TextStyle(fontSize: 13, color: t.error))),
            FilledButton(
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  shape: const StadiumBorder(),
                  backgroundColor: t.primary,
                  foregroundColor: t.onPrimary,
                  disabledBackgroundColor: t.primary.withValues(alpha: .4),
                  disabledForegroundColor: t.onPrimary.withValues(alpha: .9)),
              onPressed: ready ? submit : null,
              child: Text(busy ? '正在登录…' : '登录并同步',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(height: 6),
            TextButton(
              style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  foregroundColor: t.textSecondary),
              onPressed: busy ? null : () => Navigator.pop(context, false),
              child: Text('跳过${widget.system}',
                  style: const TextStyle(fontSize: 14)),
            ),
          ]),
        ),
      ),
    );
  }
}
