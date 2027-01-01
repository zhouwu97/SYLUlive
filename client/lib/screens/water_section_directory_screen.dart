import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../widgets/app_page_background.dart';
import '../theme/app_theme_tokens.dart';
import '../providers/water_section_provider.dart';
import '../models/water_section.dart';
import '../widgets/water_section/section_avatar.dart';
import 'water_category_feed_route.dart';
import 'poll/poll_center_screen.dart';
import '../widgets/glass_container.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_tile.dart';
import '../widgets/app_art_icon.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class WaterSectionDirectoryScreen extends StatefulWidget {
  const WaterSectionDirectoryScreen({super.key});

  @override
  State<WaterSectionDirectoryScreen> createState() =>
      _WaterSectionDirectoryScreenState();
}

class _WaterSectionDirectoryScreenState
    extends State<WaterSectionDirectoryScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    // loadSections 会同步通知监听者，而 initState 仍处在 build 期间，
    // 直接调用会触发「setState() or markNeedsBuild() called during build」。
    // 推迟到这一帧之后：既保住自动加载，也不越过框架的构建阶段规则。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(context.read<WaterSectionProvider>().loadSections());
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  void _openSection(WaterSection section) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WaterCategoryFeedRoute.fromSection(section,
            initialFilterKey: 'mode:recommend'),
      ),
    );
  }

  Widget _buildPageWithBackground(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final provider = context.watch<WaterSectionProvider>();
    final allSections = provider.activeSections;
    final query = _searchQuery.trim().toLowerCase();
    final matched = allSections.where((s) =>
        s.title.toLowerCase().contains(query) ||
        s.subtitle.toLowerCase().contains(query) ||
        s.description.toLowerCase().contains(query));
    // 关注的排在前面，其余保持后台配置的顺序。
    final sections = [
      ...matched.where((s) => s.isFollowed),
      ...matched.where((s) => !s.isFollowed),
    ];
    final showPollEntry =
        query.isEmpty || const ['投票', '选择', '意见', '调查'].any(query.contains);
    final loading = provider.isLoading && allSections.isEmpty;

    return Scaffold(
      backgroundColor: AppPageBackground.color(context, tokens.background),
      appBar: FadingAppBar(child: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('社区版块'),
      )),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
            16, 4, 16, 32 + MediaQuery.paddingOf(context).bottom),
        children: [
          _buildSearchBar(),
          const SizedBox(height: 14),
          if (loading)
            const Padding(
              padding: EdgeInsets.only(top: 120),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (sections.isEmpty && !showPollEntry)
            Padding(
              padding: const EdgeInsets.only(top: 120),
              child: Text(
                '没有找到相关版块，换个关键词试试',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: tokens.textSecondary),
              ),
            )
          else
            SettingsSection(children: [
              for (final section in sections)
                SettingsTile(
                  customIcon:
                      SectionAvatar(section: section, size: 30, radius: 8),
                  title: section.title,
                  subtitle: section.description.isNotEmpty
                      ? section.description
                      : section.subtitle,
                  maxSubtitleLines: 1,
                  value: section.isFollowed ? '已关注' : null,
                  onTap: () => _openSection(section),
                ),
              if (showPollEntry)
                SettingsTile(
                  art: AppArt.vote,
                  title: '校园投票',
                  subtitle: '参与校园话题、选择与意见征集',
                  maxSubtitleLines: 1,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PollCenterScreen()),
                  ),
                ),
            ]),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return GlassContainer(
      borderRadius: 22,
      blur: 10,
      showHighlight: false,
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _searchQuery = value),
        textInputAction: TextInputAction.search,
        textAlignVertical: TextAlignVertical.center,
        decoration: const InputDecoration(
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          isDense: true,
          contentPadding: EdgeInsets.zero,
          prefixIconConstraints: BoxConstraints(minWidth: 44, minHeight: 44),
          hintText: '搜索版块、关键词',
          prefixIcon: Icon(AppIcons.search, size: 20),
        ),
      ),
    );
  }
}
