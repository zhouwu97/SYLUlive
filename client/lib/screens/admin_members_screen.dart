import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../widgets/app_page_background.dart';
import '../models/admin_user_summary.dart';
import '../providers/auth_provider.dart';
import '../providers/theme_provider.dart';
import '../widgets/app_card.dart';
import '../theme/app_theme_tokens.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class AdminMembersScreen extends StatefulWidget {
  const AdminMembersScreen({super.key});

  @override
  State<AdminMembersScreen> createState() => _AdminMembersScreenState();
}

class _AdminMembersScreenState extends State<AdminMembersScreen> {
  late Future<List<AdminUserSummary>> _future;

  @override
  void initState() {
    super.initState();
    _future = _loadMembers();
  }

  Future<List<AdminUserSummary>> _loadMembers() async {
    final auth = context.read<AuthProvider>();
    try {
      final response = await auth.dio.get('/admin/members');
      return _decodeUsers(response.data);
    } on DioException catch (e) {
      final isMissingMembersRoute = e.response?.statusCode == 404;
      if (isMissingMembersRoute && auth.user?.isSuperAdmin == true) {
        final fallback = await auth.dio.get('/super/users');
        return _decodeUsers(fallback.data);
      }
      rethrow;
    }
  }

  List<AdminUserSummary> _decodeUsers(dynamic data) {
    final values = data as List? ?? const [];
    return values
        .whereType<Map>()
        .map((value) => AdminUserSummary.fromJson(
              Map<String, dynamic>.from(value),
            ))
        .toList();
  }

  Future<void> _refresh() async {
    final future = _loadMembers();
    if (mounted) setState(() => _future = future);
    await future;
  }

  @override
  Widget build(BuildContext context) => AppPageBackground(builder: _buildPage);

  Widget _buildPage(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final auth = context.watch<AuthProvider>();

    return Scaffold(
      backgroundColor: AppPageBackground.color(context, isDark ? const Color(0xFF10131A) : kCleanBackgroundLight),
      appBar: FadingAppBar(child: AppBar(
        title: const Text('管理人员'),
        backgroundColor: AppPageBackground.color(context, Colors.transparent),
        elevation: 0,
      )),
      body: SafeArea(
        top: false,
        child: FutureBuilder<List<AdminUserSummary>>(
          future: _future,
          builder: (_, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return Center(
                child: AppContentSurface.reading(child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(AppIcons.offline, size: 36),
                    const SizedBox(height: 12),
                    Text(
                      '加载管理人员失败',
                      style: TextStyle(
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonal(
                      style: AppThemeTokens.of(context).tonalButton,
                      onPressed: _refresh,
                      child: const Text('重试'),
                    ),
                  ],
                )),
              );
            }

            final members = (snap.data ?? const <AdminUserSummary>[])
                .where((user) => user.isAdmin)
                .toList()
              ..sort((a, b) {
                final roleA = a.isSuperAdmin ? 0 : 1;
                final roleB = b.isSuperAdmin ? 0 : 1;
                if (roleA != roleB) return roleA.compareTo(roleB);
                return a.nickname.compareTo(b.nickname);
              });

            if (members.isEmpty) {
              return const Center(child: AppContentSurface.reading(child: Text('暂无管理人员')));
            }

            return AppRefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  MediaQuery.viewPaddingOf(context).bottom + 24,
                ),
                children: [
                  AppCardSurface(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: LinearGradient(
                        colors: isDark
                            ? const [Color(0xFF191D2D), Color(0xFF131724)]
                            : const [Color(0xFFEDEBFF), Color(0xFFF8F3FF)],
                      ),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : const Color(0xFFD8D4FF),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            color: const Color(
                              0xFF6D5EF9,
                            ).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            AppIcons.shield,
                            color: Color(0xFF6D5EF9),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '当前共 ${members.length} 名管理人员',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '超级管理员与管理员统一收纳在这里',
                              style: TextStyle(
                                fontSize: 13,
                              color: isDark ? Colors.white60 : Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  ...members.map((member) {
                    final isCurrentUser = member.id == auth.user?.id;
                    final isSuperAdmin = member.isSuperAdmin;
                    final accent = isSuperAdmin
                        ? const Color(0xFF7C4DFF)
                        : const Color(0xFFFF8F00);

                    return AppCardSurface(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF1E2126) : Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.05)
                              : const Color(0xFFE8ECF4),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isDark ? 0.16 : 0.04,
                            ),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 24,
                            backgroundColor: accent.withValues(alpha: 0.14),
                            child: Text(
                              member.nickname.isNotEmpty
                                  ? member.nickname.substring(0, 1)
                                  : '?',
                              style: TextStyle(
                                color: accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        member.nickname,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black87,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        isSuperAdmin ? '超级管理员' : '管理员',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  member.publicIdLabel,
                                style: TextStyle(
                                  fontSize: 13,
                                color:
                                    isDark ? Colors.white60 : Colors.black54,
                                  ),
                                ),
                                Text(
                                  member.accountLabel,
                                style: TextStyle(
                                  fontSize: 13,
                                color:
                                    isDark ? Colors.white60 : Colors.black54,
                                  ),
                                ),
                                Text(
                                  member.academicStatusLabel,
                                style: TextStyle(
                                  fontSize: 13,
                                color:
                                    isDark ? Colors.white60 : Colors.black54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (isCurrentUser)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(
                                  0xFF22C55E,
                                ).withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Text(
                                '当前账号',
                                style: TextStyle(
                                  color: Color(0xFF22C55E),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
