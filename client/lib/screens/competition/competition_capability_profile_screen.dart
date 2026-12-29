import '../../widgets/settings/settings_tile.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/stat_band.dart';
import '../../features/competition/competition_repository.dart';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../models/competition_capability_profile.dart';
import '../../models/competition_preference.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/competition/competition_page_scaffold.dart';
import '../../widgets/competition/competition_ui_tokens.dart';
import 'competition_award_screen.dart';
import 'competition_preference_screen.dart';
import '../../widgets/app_card.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../../widgets/settings/settings_switch.dart';

class CompetitionCapabilityProfileScreen extends StatefulWidget {
  final CompetitionRepository repository;
  final Object accountKey;

  const CompetitionCapabilityProfileScreen({
    super.key,
    required this.repository,
    required this.accountKey,
  });

  @override
  State<CompetitionCapabilityProfileScreen> createState() =>
      _CompetitionCapabilityProfileScreenState();
}

class _CompetitionCapabilityProfileScreenState
    extends State<CompetitionCapabilityProfileScreen> {
  CompetitionCapabilityProfile? _profile;
  CompetitionCapabilityAIAccess? _aiAccess;
  bool _profileLoading = true;
  bool _accessLoading = true;
  bool _savingAccess = false;
  int _accessSerial = 0;
  String? _profileError;
  String? _accessError;
  int _loadSerial = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CompetitionCapabilityProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountKey != widget.accountKey ||
        !oldWidget.repository.sharesClient(widget.repository)) {
      setState(() {
        _profile = null;
        _aiAccess = null;
        _profileLoading = true;
        _accessLoading = true;
        _savingAccess = false;
        _profileError = null;
        _accessError = null;
      });
      _load();
    }
  }

  Future<void> _load() async {
    await Future.wait([_loadProfile(), _loadAIAccess()]);
  }

  Future<void> _loadProfile() async {
    final serial = ++_loadSerial;
    if (mounted) {
      setState(() {
        _profileLoading = true;
        _profileError = null;
      });
    }
    try {
      final response = await widget.repository.profile();
      if (!mounted || serial != _loadSerial) return;
      setState(() {
        _profile = CompetitionCapabilityProfile.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
        _profileLoading = false;
      });
    } catch (error) {
      if (!mounted || serial != _loadSerial) return;
      setState(() {
        _profileLoading = false;
        _profileError = error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '能力画像加载失败')
            : '能力画像数据解析失败';
      });
    }
  }

  Future<void> _loadAIAccess() async {
    if (_savingAccess) return;
    final serial = ++_accessSerial;
    setState(() {
      _accessLoading = true;
      _accessError = null;
    });
    try {
      final response = await widget.repository.aiAccess();
      if (!mounted || serial != _accessSerial) return;
      setState(() {
        _aiAccess = CompetitionCapabilityAIAccess.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
        _accessLoading = false;
      });
    } catch (error) {
      if (!mounted || serial != _accessSerial) return;
      setState(() {
        _aiAccess = null;
        _accessLoading = false;
        _accessError = error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '暂时无法确认当前设置，请重试')
            : 'AI 授权状态解析失败';
      });
    }
  }

  Future<void> _setAIAccess(bool enabled) async {
    if (_savingAccess || _accessLoading) return;
    final serial = ++_accessSerial;
    setState(() => _savingAccess = true);
    try {
      final response = await widget.repository.setAiAccess(enabled);
      if (!mounted || serial != _accessSerial) return;
      final confirmed = CompetitionCapabilityAIAccess.fromJson(
        Map<String, dynamic>.from(response.data as Map),
        expected: enabled,
      );
      setState(() {
        _aiAccess = confirmed;
      });
      AppFeedback.showSnackBar(
        context,
        enabled ? '已允许 AI 解释竞赛匹配' : '已关闭 AI 竞赛匹配解释',
      );
    } catch (error) {
      if (!mounted || serial != _accessSerial) return;
      AppFeedback.showSnackBar(
        context,
        error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '授权设置失败')
            : '未收到有效的授权回执，正在核对当前设置',
        isError: true,
      );
      // 服务端可能已经保存。只复核当前值，不重复提交。
      _savingAccess = false;
      await _loadAIAccess();
    } finally {
      if (mounted && serial == _accessSerial) {
        setState(() => _savingAccess = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return CompetitionPageScaffold(title: '我的能力画像', body: _buildBody(isDark));
  }

  Widget _buildBody(bool isDark) {
    if (_profileLoading && _profile == null) {
      return Center(
        child: CircularProgressIndicator(
          color: CompetitionUiTokens.accent(isDark),
        ),
      );
    }
    if (_profileError != null || _profile == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_profileError ?? '能力画像暂不可用', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _loadProfile,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    final profile = _profile!;
    final ready = profile.preferenceConfigured ||
        profile.verifiedAwardCount + profile.selfReportedAwardCount > 0;
    return AppRefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: ready
            ? [
                _profileCompleteness(profile, isDark),
                const SizedBox(height: 12),
                StatBand(items: [
                  ('已核验经历', '${profile.verifiedAwardCount}', null),
                  ('本人填写经历', '${profile.selfReportedAwardCount}', null),
                ]),
                const SizedBox(height: 14),
                _summarySection('技能', profile.skillSummary, (v) => v,
                    '暂无可汇总的竞赛技能'),
                _summarySection('经历角色', profile.roleSummary,
                    (v) => competitionRoleLabels[v] ?? v, '暂无可汇总的竞赛角色'),
                _preferenceSummary(profile),
                _buildAIAccess(isDark),
              ]
            : [_emptyProfileCard(isDark)],
      ),
    );
  }

  Widget _buildAIAccess(bool isDark) {
    if (_accessLoading) {
      return const SettingsSection(children: [
        SettingsTile(
          title: '允许 AI 解释竞赛匹配',
          subtitle: '正在读取授权状态',
        ),
      ]);
    }
    final access = _aiAccess;
    if (access == null) {
      return SettingsSection(children: [
        SettingsTile(
          title: 'AI 授权状态读取失败',
          subtitle: _accessError,
          value: '重试',
          onTap: _loadAIAccess,
        ),
      ]);
    }
    return SettingsSection(children: [
      SettingsTile(
        title: '允许 AI 解释竞赛匹配',
        subtitle: '会使用年级、专业、目标、投入时间及技能与角色汇总；'
            '不会使用姓名、学号、证明材料、经历原文或教务凭据。',
        maxSubtitleLines: 5,
        trailing: SettingsSwitch(
          key: const Key('competition-capability-ai-access'),
          value: access.enabled,
          onChanged: _savingAccess ? null : _setAIAccess,
        ),
      ),
    ]);
  }

  Widget _profileCompleteness(
    CompetitionCapabilityProfile profile,
    bool isDark,
  ) {
    final items = <(String, bool)>[
      ('年级、学院和专业', true),
      ('参赛目标与方向', profile.preferenceConfigured),
      ('每周投入时间', profile.weeklyHours > 0),
      (
        '技能与偏好角色',
        profile.skillSummary.isNotEmpty || profile.preferredRoles.isNotEmpty,
      ),
    ];
    final complete = items.where((item) => item.$2).length;
    return AppCardSurface(
      padding: const EdgeInsets.all(16),
      decoration: CompetitionUiTokens.cardDecoration(isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '画像完整度 $complete/4',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: CompetitionUiTokens.titleColor(isDark),
            ),
          ),
          const SizedBox(height: 10),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(
                    item.$2
                        ? Icons.check_circle_outline_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 17,
                    color: item.$2
                        ? CompetitionUiTokens.accent(isDark)
                        : CompetitionUiTokens.subColor(isDark),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.$1,
                      style: TextStyle(
                        color: CompetitionUiTokens.titleColor(isDark),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _emptyProfileCard(bool isDark) {
    return AppCardSurface(
      padding: const EdgeInsets.fromLTRB(20, 30, 20, 24),
      decoration: CompetitionUiTokens.cardDecoration(isDark),
      child: Column(
        children: [
          Icon(
            Icons.diamond_outlined,
            size: 40,
            color: CompetitionUiTokens.accent(isDark),
          ),
          const SizedBox(height: 14),
          Text(
            '还不能生成能力画像',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: CompetitionUiTokens.titleColor(isDark),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '设置竞赛目标或添加竞赛经历后，\n这里会汇总你的技能、角色和参赛方向。',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: CompetitionUiTokens.subColor(isDark),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _openPreference,
                  child: const Text('设置竞赛目标'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: _openAwards,
                  child: const Text('添加竞赛经历'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openPreference() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: competitionSessionBuilder(
          widget.repository.accessSession,
          (_) => CompetitionPreferenceScreen(
            repository: widget.repository,
            accountKey: widget.accountKey,
          ),
        ),
      ),
    );
    if (mounted) await _loadProfile();
  }

  Future<void> _openAwards() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: competitionSessionBuilder(
          widget.repository.accessSession,
          (_) => CompetitionAwardScreen(
            repository: widget.repository,
            accountKey: widget.accountKey,
          ),
        ),
      ),
    );
    if (mounted) await _loadProfile();
  }

  Widget _summarySection(
    String title,
    List<CompetitionCapabilityCount> items,
    String Function(String value) label,
    String emptyText,
  ) =>
      SettingsSection(title: title, children: [
        if (items.isEmpty) SettingsTile(title: emptyText),
        for (final item in items)
          SettingsTile(
            title: label(item.value),
            value: [
              if (item.verifiedCount > 0) '${item.verifiedCount} 项已核验',
              if (item.selfReportedCount > 0)
                '${item.selfReportedCount} 项本人填写',
            ].join(' · '),
          ),
      ]);

  Widget _preferenceSummary(CompetitionCapabilityProfile profile) {
    if (!profile.preferenceConfigured) {
      return const SettingsSection(
        title: '竞赛目标',
        children: [SettingsTile(title: '尚未设置竞赛目标')],
      );
    }
    final roles = profile.preferredRoles
        .map((role) => competitionRoleLabels[role] ?? role)
        .join('、');
    return SettingsSection(title: '竞赛目标', children: [
      SettingsTile(
        title: '关注方向',
        subtitle: profile.directionTags.isEmpty
            ? '未设置'
            : profile.directionTags.join('、'),
      ),
      SettingsTile(title: '偏好角色', subtitle: roles.isEmpty ? '未设置' : roles),
      SettingsTile(
        title: '每周投入',
        value:
            profile.weeklyHours == 0 ? '暂不确定' : '${profile.weeklyHours} 小时',
      ),
      SettingsTile(
        title: '长期训练',
        value: profile.acceptLongTermTraining ? '可以接受' : '暂不考虑',
      ),
    ]);
  }
}
