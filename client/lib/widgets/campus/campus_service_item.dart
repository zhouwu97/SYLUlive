import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_theme_style.dart';
import '../../theme/app_theme_tokens.dart';
import '../app_art_icon.dart';

class CampusServiceItem {
  final String title;
  final AppArt art;
  final VoidCallback onTap;

  /// 主题包 serviceIcons 中对应的键；主题提供图片时替换 [art]。
  final String? themeKey;

  const CampusServiceItem({
    required this.title,
    required this.art,
    this.themeKey,
    required this.onTap,
  });
}

/// 单个服务入口：插画图标加文字。
class CampusServiceCard extends StatelessWidget {
  final CampusServiceItem service;

  const CampusServiceCard({super.key, required this.service});

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final themedIcon = AppThemeStyle.of(context)
        .serviceIcon(context, service.themeKey ?? service.art.name, size: 42);
    return InkWell(
      borderRadius: BorderRadius.circular(AppShape.of(context).md),
      onTap: service.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 42,
              child: themedIcon ?? AppArtIcon(service.art, size: 42),
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                service.title,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.3,
                  color: tokens.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
