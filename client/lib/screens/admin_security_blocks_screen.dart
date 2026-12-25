import 'package:shenliyuan/utils/app_feedback.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../widgets/app_page_background.dart';
import '../providers/auth_provider.dart';
import '../services/admin_security_service.dart';
import '../services/publish_session_scope.dart';
import '../widgets/security_session_guard.dart';
import '../theme/app_spacing.dart';
import '../widgets/app_card.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../widgets/fading_app_bar.dart';

/// 管理员查看并解除当前生效的来源封禁；来源键原值只有超级管理员接口才返回。
class AdminSecurityBlocksScreen extends StatefulWidget {
  const AdminSecurityBlocksScreen({super.key});

  @override
  State<AdminSecurityBlocksScreen> createState() =>
      _AdminSecurityBlocksScreenState();
}

class _AdminSecurityBlocksScreenState extends State<AdminSecurityBlocksScreen> {
  List<SecurityBlockGroup> _blocks = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  PublishSessionScope? _session;
  int? _observedEpoch;
  int? _observedUserId;
  String? _observedRole;
  int _generation = 0;

  AdminSecurityService get _service =>
      AdminSecurityService(context.read<AuthProvider>().dio);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthProvider>();
    if (_observedEpoch == auth.accountSessionEpoch &&
        _observedUserId == auth.user?.id &&
        _observedRole == auth.user?.role) {
      return;
    }
    _observedEpoch = auth.accountSessionEpoch;
    _observedUserId = auth.user?.id;
    _observedRole = auth.user?.role;
    _session = auth.isLoggedIn && auth.user?.isAdmin == true
        ? PublishSessionScope(
            accountId: auth.user!.id,
            accountSessionEpoch: auth.accountSessionEpoch)
        : null;
    _generation++;
    _blocks = const [];
    _busy = false;
    _loading = _session != null;
    _error = _session == null ? '需要管理员权限，请返回安全中心' : null;
    final session = _session;
    if (session != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_owns(session)) _load();
      });
    }
  }

  bool _owns(PublishSessionScope session) =>
      mounted &&
      SecuritySessionGuard.owns(context.read<AuthProvider>(), session,
          requireAdmin: true);

  Future<void> _load() async {
    final session = _session;
    if (session == null || !_owns(session)) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final blocks = await _service.loadBlocks(session: session);
      if (!_owns(session) || generation != _generation) return;
      setState(() {
        _blocks = blocks;
        _loading = false;
      });
    } catch (_) {
      if (!_owns(session) || generation != _generation) return;
      setState(() {
        _error = '读取生效封禁失败';
        _loading = false;
      });
    }
  }

  Future<void> _revoke(SecurityBlockGroup block) async {
    final session = _session;
    if (_busy || session == null || !_owns(session)) return;
    setState(() => _busy = true);
    try {
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (dialogContext) => SecuritySessionGuard(
            auth: context.read<AuthProvider>(),
            session: session,
            requireAdmin: true,
            child: AppAlertDialog(
              title: const Text('解除来源封禁'),
              content: Text('将一次解除此操作的全部 ${block.routePrefixes.length} 个路由封禁。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('确认解除'),
                ),
              ],
            )),
      );
      if (confirmed != true || !_owns(session)) return;
      await _service.revokeBlock(block.id, session: session);
      if (mounted && _owns(session)) {
        AppFeedback.success('封禁已解除', context: context);
        await _load();
      }
    } catch (_) {
      if (mounted && _owns(session)) {
        AppFeedback.error('解除失败，请刷新后重试', context: context);
      }
    } finally {
      if (_owns(session)) setState(() => _busy = false);
    }
  }

  String _remaining(DateTime expiry) {
    final duration = expiry.difference(DateTime.now());
    if (duration.isNegative) return '已到期，等待刷新';
    if (duration.inHours > 0) {
      return '剩余 ${duration.inHours} 小时 ${duration.inMinutes % 60} 分钟';
    }
    return '剩余 ${duration.inMinutes + 1} 分钟';
  }

  @override
  Widget build(BuildContext context) => AppPageBackground(builder: _buildPage);

  Widget _buildPage(BuildContext context) {
    return Scaffold(
      appBar: FadingAppBar(child: AppBar(title: const Text('当前生效封禁'))),
      body: AppRefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            AppContentSurface.reading(
                child: Text(
              '校园网、宿舍和运营商出口可能由多人共用。误封时请及时解除。',
              style: Theme.of(context).textTheme.bodyMedium,
            )),
            const SizedBox(height: AppSpacing.md),
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else if (_error != null)
              Center(
                child: AppContentSurface.reading(
                    child: Column(children: [
                  Text(_error!),
                  if (_session != null)
                    TextButton(onPressed: _load, child: const Text('重试')),
                ])),
              )
            else if (_blocks.isEmpty)
              const Center(
                  child: AppContentSurface.reading(child: Text('当前没有生效封禁')))
            else
              for (final block in _blocks)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: AppCard(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('来源 ${block.sourceFingerprint}',
                              style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: AppSpacing.sm),
                          Text(_remaining(block.expiresAt)),
                          Text(
                              '作用域：${block.routePrefixes.map((value) => value.isEmpty ? '全部高风险接口' : value).join('、')}'),
                          if (block.reason.isNotEmpty)
                            Text('原因：${block.reason}'),
                          Text('创建人：管理员 ${block.createdBy}'),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.standard),
                              onPressed: _busy ? null : () => _revoke(block),
                              child: const Text('解除封禁'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
