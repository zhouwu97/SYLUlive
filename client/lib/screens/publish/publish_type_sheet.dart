import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:timetable/campus_theme.dart' show AppSheetHandle;
import 'package:flutter/material.dart';

import '../../theme/app_radius.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import '../../widgets/app_art_icon.dart';

enum PublishType { waterPost, poll }

class PublishTypeSheet extends StatefulWidget {
  const PublishTypeSheet({super.key});

  static Future<PublishType?> show(BuildContext context) {
    return showAppModalBottomSheet<PublishType>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const PublishTypeSheet(),
    );
  }

  @override
  State<PublishTypeSheet> createState() => _PublishTypeSheetState();
}

class _PublishTypeSheetState extends State<PublishTypeSheet> {
  bool _selected = false;

  void _choose(PublishType type) {
    if (_selected) return;
    setState(() => _selected = true);
    Navigator.pop(context, type);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return AppCardSurface(
      followCardOpacity: false,
      padding: EdgeInsets.fromLTRB(
          16, 10, 16, 6 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(
        color: tokens.background,
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const AppSheetHandle(),
          const SizedBox(height: 14),
          Text(
            '发布',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 14),
          SettingsSection(
            children: [
              SettingsTile(
                art: AppArt.write,
                title: '写帖子',
                subtitle: '分享生活、提问或求助',
                onTap: () => _choose(PublishType.waterPost),
              ),
              SettingsTile(
                art: AppArt.vote,
                title: '发起投票',
                subtitle: '单选或多选，收集同学意见',
                onTap: () => _choose(PublishType.poll),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
