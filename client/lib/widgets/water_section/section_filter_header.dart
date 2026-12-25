import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../settings/campus_segmented_control.dart';

/// 版块 Feed 的排序栏，吸顶时用页面底色盖住下面滚过的帖子。
class SectionFilterHeader extends StatelessWidget {
  final String currentFilterKey;
  final ValueChanged<String> onFilterChanged;

  const SectionFilterHeader({
    super.key,
    required this.currentFilterKey,
    required this.onFilterChanged,
  });

  static const double height = 60;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppThemeTokens.of(context).background,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: CampusSegmentedControl<String>(
          items: const [
            CampusSegmentItem(value: 'mode:recommend', label: '推荐'),
            CampusSegmentItem(value: 'mode:latest', label: '最新'),
            CampusSegmentItem(value: 'mode:featured', label: '精华'),
          ],
          selectedValue: currentFilterKey,
          onSelectionChanged: onFilterChanged,
        ),
      ),
    );
  }
}
