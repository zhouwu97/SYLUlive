import 'package:flutter/material.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme_tokens.dart';
import 'package:provider/provider.dart';

import '../../config/api_constants.dart';
import '../../providers/auth_provider.dart';
import '../../screens/account_security_screen.dart';
import '../../screens/login_screen.dart';
import '../cached_avatar.dart';
import '../app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 设置页账号摘要卡片组件 (恢复大气舒展样式)
class SettingsAccountHeader extends StatelessWidget {
  const SettingsAccountHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final isLoggedIn = auth.isLoggedIn && auth.user != null;
    final user = auth.user;

    String title;
    String subtitle;
    String? avatarUrl;

    if (isLoggedIn && user != null) {
      title = user.nickname.trim().isNotEmpty ? user.nickname.trim() : '沈理用户';
      subtitle = user.loginAccount.isNotEmpty
          ? user.loginAccount
          : 'App ID ${user.id}';
      if (user.avatar.trim().isNotEmpty) {
        avatarUrl = ApiConstants.fullUrl(user.avatar.trim());
      }
    } else {
      title = '登录沈理校园';
      subtitle = '登录后管理账号和教务数据';
      avatarUrl = null;
    }

    return AppCardSurface(
      margin: const EdgeInsets.only(bottom: 18),
      decoration: BoxDecoration(
        color: AppThemeTokens.of(context).card,
        borderRadius: BorderRadius.circular(AppShape.of(context).lg),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppShape.of(context).lg),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              if (isLoggedIn) {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const AccountSecurityScreen(),
                  ),
                );
              } else {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    settings: const RouteSettings(name: '/login'),
                    builder: (_) => const LoginScreen(),
                  ),
                );
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  SizedBox(
                    width: 60,
                    height: 60,
                    child: CachedAvatar(
                      imageUrl: avatarUrl,
                      radius: 30,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                            color: AppThemeTokens.of(context).textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            color: appContentSecondaryColor(
                                context, AppThemeTokens.of(context).textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    AppIcons.right,
                    size: 22,
                    color: AppThemeTokens.of(context).chevron,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
