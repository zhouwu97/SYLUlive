import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../features/competition/competition_repository.dart';
import '../../config/beta_release_policy.dart';
import '../../models/competition_capability_profile.dart';
import '../../models/competition_dashboard_summary.dart';
import '../../models/competition_preference.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/competition/competition_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import '../../widgets/competition/competition_ui_tokens.dart';
import 'competition_award_screen.dart';
import 'competition_capability_profile_screen.dart';
import 'competition_preference_screen.dart';
import '../../widgets/app_card.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../../widgets/settings/settings_switch.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class CompetitionMyHubScreen extends StatefulWidget {
  final CompetitionRepository repository;
  final Object accountKey;

  const CompetitionMyHubScreen({
    super.key,
    required this.repository,
    required this.accountKey,
  });

  @override
  State<CompetitionMyHubScreen> createState() => _CompetitionMyHubScreenState();
}

class _CompetitionMyHubScreenState extends State<CompetitionMyHubScreen> {
  CompetitionDashboardSummary? _dashboard;
  CompetitionCapabilityProfile? _profile;
  CompetitionCapabilityAIAccess? _aiAccess;
  bool _dashboardLoading = true;
  bool _profileLoading = true;
  bool _accessLoading = true;
  bool _savingAccess = false;
  int _accessSerial = 0;
  bool _candidateLoading = true;
  int? _candidateCount;
  String? _candidateError;
  String? _candidateServiceStatus;
  int _candidateRequestSerial = 0;
  String? _dashboardError;
  String? _profileError;
  String? _accessError;
  int _loadSerial = 0;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void didUpdateWidget(covariant CompetitionMyHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountKey != widget.accountKey ||
        !oldWidget.repository.sharesClient(widget.repository)) {
      _loadSerial++;
      _dashboard = null;
      _profile = null;
      _aiAccess = null;
      _savingAccess = false;
      _candidateRequestSerial++;
      _candidateCount = null;
      _candidateServiceStatus = null;
      _candidateError = null;
      _loadAll();
    }
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadDashboard(),
      _loadProfile(),
      _loadAIAccess(),
      if (BetaReleasePolicy.competitionCandidateMatching) _loadCandidateCount(),
    ]);
  }

  Future<void> _loadCandidateCount() async {
    final account = widget.accountKey;
    final request = ++_candidateRequestSerial;
    setState(() {
      _candidateLoading = true;
      _candidateError = null;
      _candidateServiceStatus = null;
    });
    try {
      final response = await widget.repository
          .events(isFit: true, filters: const {}, page: 1, pageSize: 1);
      if (!mounted ||
          account != widget.accountKey ||
          request != _candidateRequestSerial) {
        return;
      }
      final data = Map<String, dynamic>.from(response.data as Map);
      setState(() {
        _candidateCount = (data['total'] as num?)?.toInt() ?? 0;
        _candidateLoading = false;
      });
    } catch (error) {
      if (!mounted ||
          account != widget.accountKey ||
          request != _candidateRequestSerial) {
        return;
      }
      setState(() {
        _candidateLoading = false;
        final status =
            error is DioException ? error.response?.statusCode : null;
        final unavailable = status == 404 || (status != null && status >= 500);
        _candidateServiceStatus = status == 404
            ? '未开放'
            : unavailable
                ? '暂不可用'
                : null;
        _candidateError = status == 404
            ? '当前服务尚未开放候选匹配，请稍后重试'
            : unavailable
                ? '匹配服务暂不可用，请稍后重试'
                : error is DioException
                    ? AppFeedback.dioErrorMessage(error, fallback: '匹配候选加载失败')
                    : '匹配候选解析失败';
      });
    }
  }

  Future<void> _loadDashboard() async {
    final serial = ++_loadSerial;
    setState(() {
      _dashboardLoading = true;
      _dashboardError = null;
    });
    try {
      final response = await widget.repository.dashboard();
      if (!mounted || serial != _loadSerial) return;
      setState(() {
        _dashboard = CompetitionDashboardSummary.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
        _dashboardLoading = false;
      });
    } catch (error) {
      if (!mounted || serial != _loadSerial) return;
      setState(() {
        _dashboardLoading = false;
        _dashboardError = error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '竞赛档案摘要加载失败')
            : '竞赛档案摘要解析失败';
      });
    }
  }

  Future<void> _loadProfile() async {
    final account = widget.accountKey;
    setState(() {
      _profileLoading = true;
      _profileError = null;
    });
    try {
      final response = await widget.repository.profile();
      if (!mounted || account != widget.accountKey) return;
      setState(() {
        _profile = CompetitionCapabilityProfile.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
        _profileLoading = false;
      });
    } catch (error) {
      if (!mounted || account != widget.accountKey) return;
      setState(() {
        _profileLoading = false;
        _profileError = error is DioException
            ? AppFeedback.dioErrorMessage(error, fallback: '能力画像摘要加载失败')
            : '能力画像摘要解析失败';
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
        _accessError = null;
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
    if (mounted) {
      await Future.wait([_loadDashboard(), _loadProfile()]);
    }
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
    if (mounted) {
      await Future.wait([_loadDashboard(), _loadProfile()]);
    }
  }

  Future<void> _openProfile() async {
    final session = widget.repository.accessSession;
    final profile = CompetitionCapabilityProfileScreen(
      repository: widget.repository,
      accountKey: widget.accountKey,
    );
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: competitionSessionBuilder(session, (_) => profile),
      ),
    );
    if (mounted) {
      await Future.wait([_loadDashboard(), _loadAIAccess()]);
    }
  }

  @override
  Widget build(BuildContext context) {
    return CompetitionPageScaffold(
      title: '我的竞赛',
      body: AppRefreshIndicator(
        onRefresh: _loadAll,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            if (_dashboardError != null && _dashboard == null)
              _errorBanner(_dashboardError!, _loadDashboard),
            SettingsSection(children: _hubItems()),
            _aiAccessCard(),
          ],
        ),
      ),
    );
  }

  List<Widget> _hubItems() {
    final dashboard = _dashboard;
    final profile = _profile;
    return [
      SettingsTile(
        title: '竞赛目标',
        value: _dashboardLoading && dashboard == null
            ? '读取中'
            : dashboard?.preferenceConfigured == true
                ? '已设置'
                : '待完善',
        subtitle: _preferenceSubtitle(dashboard),
        onTap: _openPreference,
      ),
      SettingsTile(
        title: '竞赛经历',
        value: _dashboardLoading && dashboard == null
            ? '读取中'
            : '${dashboard?.awardTotal ?? 0}段',
        subtitle: _awardSubtitle(dashboard),
        onTap: _openAwards,
      ),
      SettingsTile(
        title: '能力画像',
        value: _profileLoading && profile == null
            ? '读取中'
            : dashboard?.capabilityReady == true
                ? '可查看'
                : '待生成',
        subtitle: _profileSubtitle(profile),
        onTap: _openProfile,
      ),
      if (BetaReleasePolicy.competitionCandidateMatching)
        SettingsTile(
          title: '匹配候选',
          value: _candidateLoading && _candidateCount == null
              ? '读取中'
              : _candidateError != null
                  ? (_candidateServiceStatus ?? '重试')
                  : '${_candidateCount ?? 0}项',
          subtitle: _candidateError ?? '根据专业、资格和目标筛选',
          onTap: _candidateError != null
              ? _loadCandidateCount
              : () => Navigator.of(context).pop('fit'),
        ),
    ];
  }

  String _preferenceSubtitle(CompetitionDashboardSummary? value) {
    if (value == null) return _dashboardError ?? '正在读取竞赛目标';
    if (!value.preferenceConfigured) return '设置参赛方向、角色和可投入时间';
    final goal = competitionGoalLabels[value.primaryGoal] ?? value.primaryGoal;
    return [
      if (goal.isNotEmpty) goal,
      if (value.primaryDirection.isNotEmpty) value.primaryDirection,
      competitionWeeklyHourLabels[value.weeklyHours] ??
          '每周 ${value.weeklyHours} 小时',
    ].join(' · ');
  }

  String _awardSubtitle(CompetitionDashboardSummary? value) {
    if (value == null) return _dashboardError ?? '正在读取竞赛经历';
    if (value.awardTotal == 0) return '记录参赛、获奖和团队贡献';
    return [
      '${value.verifiedAwardCount}项已核验',
      '${value.selfReportedAwardCount}项本人填写',
      if (value.pendingAwardCount > 0) '${value.pendingAwardCount}项核验中',
      if (value.rejectedAwardCount > 0) '${value.rejectedAwardCount}项需修改',
    ].join(' · ');
  }

  String _profileSubtitle(CompetitionCapabilityProfile? value) {
    if (value == null) return _profileError ?? '正在汇总技能和角色';
    final roles = value.roleSummary
        .take(2)
        .map((item) => competitionRoleLabels[item.value] ?? item.value)
        .join('、');
    return [
      '${value.skillSummary.length}项技能',
      if (roles.isNotEmpty) '主要角色：$roles',
    ].join(' · ');
  }

  Widget _aiAccessCard() {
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
          trailing: IconButton(
            tooltip: '重试',
            onPressed: _loadAIAccess,
            icon: const Icon(AppIcons.refresh),
          ),
        ),
      ]);
    }
    return SettingsSection(children: [
      SettingsTile(
        title: '允许 AI 解释竞赛匹配',
        subtitle: '会使用年级、专业、目标、投入时间及技能与角色汇总；'
            '不会使用姓名、学号、证明材料、经历原文或教务凭据。关闭后规则候选仍可使用。',
        maxSubtitleLines: 6,
        trailing: SettingsSwitch(
          key: const Key('competition-hub-ai-access'),
          value: access.enabled,
          onChanged: _savingAccess ? null : _setAIAccess,
        ),
      ),
    ]);
  }

  Widget _errorBanner(String message, VoidCallback onRetry) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AppCardSurface(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        color: CompetitionUiTokens.warningColor(isDark).withValues(alpha: .10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          IconButton(
            tooltip: '重试',
            onPressed: onRetry,
            icon: const Icon(AppIcons.refresh),
          ),
        ],
      ),
    );
  }
}
