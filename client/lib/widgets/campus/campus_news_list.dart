import 'package:flutter/material.dart';

import '../../models/campus_article.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme_tokens.dart';
import '../app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 校园首页的资讯列表，每条一行标题加来源和日期。
class CampusNewsList extends StatelessWidget {
  const CampusNewsList({
    super.key,
    required this.articles,
    required this.onTap,
  });

  final List<CampusArticleSummary> articles;
  final ValueChanged<CampusArticleSummary> onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return AppCardSurface(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(AppShape.of(context).lg),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            for (final (index, article) in articles.indexed) ...[
              if (index > 0)
                const AppCardDivider(height: 1, thickness: .5, indent: 16),
              CampusNewsRow(article: article, onTap: () => onTap(article)),
            ],
          ],
        ),
      ),
    );
  }
}

/// 一条资讯：标题，下面是分类、日期和是否含附件。
class CampusNewsRow extends StatelessWidget {
  const CampusNewsRow({super.key, required this.article, required this.onTap});

  final CampusArticleSummary article;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 11, 12, 11),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    article.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.4,
                      fontWeight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      article.category.isNotEmpty ? article.category : '校园资讯',
                      _dateLabel(article),
                      if (article.hasAttachment) '含附件',
                    ].where((text) => text.isNotEmpty).join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(AppIcons.right,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron),
          ],
        ),
      ),
    );
  }

  String _dateLabel(CampusArticleSummary article) {
    final date = DateTime.tryParse(article.publishDate);
    return date == null ? article.shortDate : '${date.month} 月 ${date.day} 日';
  }
}
