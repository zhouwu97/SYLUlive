import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:package_info_plus/package_info_plus.dart';

import '../config/app_contacts.dart';
import '../platform/contracts/external_navigator.dart';
import '../theme/app_theme_style.dart';
import '../theme/app_theme_tokens.dart';
import '../utils/app_feedback.dart';
import '../utils/update_checker.dart';
import '../widgets/app_action_sheet.dart';
import '../widgets/app_card.dart';
import '../widgets/group_chat_dialog.dart';
import '../widgets/settings/settings_page_scaffold.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_tile.dart';

/// 关于沈理校园：版本、更新和联系方式。
class AboutAppScreen extends StatefulWidget {
  const AboutAppScreen({super.key});

  @override
  State<AboutAppScreen> createState() => _AboutAppScreenState();
}

class _AboutAppScreenState extends State<AboutAppScreen> {
  String? _version;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    final info = await PackageInfo.fromPlatform();
    if (mounted) setState(() => _version = info.version);
  }

  void _launch(String url) =>
      ExternalNavigator.current().open(Uri.parse(url));

  Future<void> _contactAuthor() async {
    final email = await showAppActionSheet<String>(
      context: context,
      title: '点一下复制邮箱',
      actions: const [
        AppSheetAction(
            AppContacts.pureHomozygoteEmail, AppContacts.pureHomozygoteName,
            subtitle: AppContacts.pureHomozygoteEmail,
            icon: Icons.alternate_email_rounded),
        AppSheetAction(
            AppContacts.scoreDropperEmail, AppContacts.scoreDropperName,
            subtitle: AppContacts.scoreDropperEmail,
            icon: Icons.alternate_email_rounded),
        AppSheetAction(AppContacts.nowEmail, AppContacts.nowName,
            subtitle: AppContacts.nowEmail,
            icon: Icons.alternate_email_rounded),
      ],
    );
    if (email == null) return;
    await Clipboard.setData(ClipboardData(text: email));
    if (mounted) AppFeedback.success('邮箱已复制', context: context);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final secondary = appContentSecondaryColor(context, tokens.textSecondary);
    return SettingsPageScaffold(
      title: '关于',
      children: [
        const SizedBox(height: 16),
        Center(
          child: Container(
            width: 84,
            height: 84,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .08),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Image.asset('assets/images/mingfeng.png', fit: BoxFit.cover),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          '沈理校园',
          textAlign: TextAlign.center,
          style: AppThemeStyle.of(context).title(TextStyle(
            fontSize: 23,
            height: 1.3,
            fontWeight: FontWeight.w700,
            color: tokens.textPrimary,
          )),
        ),
        const SizedBox(height: 4),
        Text(
          _version == null ? '' : '版本 $_version',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: secondary),
        ),
        const SizedBox(height: 26),
        SettingsSection(
          title: '更新',
          children: [
            SettingsTile(
              title: '检查更新',
              onTap: () => UpdateChecker.check(context,
                  showNoUpdateToast: true, manual: true),
            ),
            SettingsTile(
              title: '去 GitHub 下载',
              onTap: () =>
                  _launch('https://github.com/zhouwu97/SYLUlive/releases'),
            ),
          ],
        ),
        SettingsSection(
          title: '联系我们',
          children: [
            SettingsTile(
              title: '加入群聊',
              onTap: () => showGroupChatDialog(context),
            ),
            SettingsTile(
              title: '联系作者',
              onTap: _contactAuthor,
            ),
            SettingsTile(
              title: '开源仓库',
              onTap: () => _launch('https://github.com/zhouwu97/SYLUlive'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '${AppContacts.developerNames}\n用爱发电，写个自己觉得好用的课表和论坛',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, height: 1.7, color: secondary),
        ),
      ],
    );
  }
}
