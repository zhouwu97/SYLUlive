import '../../features/competition/competition_repository.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import '../../widgets/app_choice_chip.dart';
import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../widgets/app_page_background.dart';
import '../../widgets/responsive_content.dart';
import '../../config/beta_release_policy.dart';
import '../../models/competition.dart';
import '../../models/competition_dashboard_summary.dart';
import '../../providers/auth_provider.dart';
import '../../services/competition_signal_service.dart';
import '../../services/domain_change_bus.dart';
import '../../utils/app_feedback.dart';

import '../academic_data_settings_screen.dart';
import '../../widgets/competition/competition_empty_state.dart';
import '../../widgets/competition/competition_match_reason_sheet.dart';
import '../../widgets/competition/competition_module_theme.dart';
import '../../widgets/competition/competition_profile_compact_card.dart';
import '../../widgets/competition/competition_registration_resources.dart';
import '../../widgets/competition/competition_status_helper.dart';
import '../../widgets/competition/competition_student_event_card.dart';
import '../../widgets/competition/competition_ui_tokens.dart';
import '../../widgets/competition/my_competition_plan_card.dart';
import '../../widgets/competition/competition_batch_selection_bar.dart';
import '../../widgets/competition/competition_batch_confirm_dialog.dart';
import '../../widgets/competition/competition_batch_action_sheet.dart';
import 'competition_calendar_item_detail_screen.dart';
import 'competition_my_hub_screen.dart';
import 'competition_preference_screen.dart';

import 'competition_admin_center_screen.dart';
import '../../widgets/app_card.dart';

part 'competition_center_controller.dart';
part 'competition_overview.dart';
part 'competition_filters.dart';
part 'competition_detail.dart';
part 'competition_calendar.dart';
part 'competition_calendar_controller.dart';
part 'competition_calendar_forms.dart';
part 'competition_calendar_editor.dart';
part 'competition_share_import.dart';

CompetitionRepository _repository(BuildContext context) =>
    CompetitionRepository(context.read<AuthProvider>().dio);

class CompetitionCenterScreen extends StatefulWidget {
  const CompetitionCenterScreen({super.key});

  @override
  State<CompetitionCenterScreen> createState() =>
      _CompetitionCenterScreenState();
}

class _CompetitionCenterScreenState extends State<CompetitionCenterScreen> {
  late final _CompetitionCenterController _model;
  @override
  void initState() {
    super.initState();
    _model = _CompetitionCenterController(context.read<AuthProvider>())
      ..addListener(_refresh);
  }

  void _refresh() => setState(() {});
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _model.sessionChanged(context.watch<AuthProvider>().sessionGeneration);
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final isAdmin = user?.isAdmin == true || user?.isSuperAdmin == true;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = CompetitionUiTokens.pageBg(isDark);

    return Theme(
      data: CompetitionModuleTheme.of(context),
      child: Scaffold(
        backgroundColor: AppPageBackground.color(context, pageBg),
        appBar: AppBar(
          backgroundColor: AppPageBackground.color(context, pageBg),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: true,
          title: const Text(
            '竞赛中心',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          actions: [
            if (isAdmin)
              TextButton.icon(
                onPressed: _openAdminCenter,
                icon: const Icon(Icons.admin_panel_settings_rounded, size: 18),
                label: const Text('管理'),
                style: TextButton.styleFrom(
                  foregroundColor: CompetitionUiTokens.accent(isDark),
                ),
              ),
          ],
        ),
        body: ResponsiveContent.page(
            child: RefreshIndicator(
          onRefresh: _model._loadAll,
          child: ListView(
            controller: _model._scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 32),
            children: _buildStudentHome(isDark),
          ),
        )),
      ),
    );
  }

  List<Widget> _buildStudentHome(bool isDark) {
    return [
      _buildSearchAndFilters(isDark),
      _buildStudentOverview(isDark),
      if (!_model._overviewLoading &&
          _model._overviewError == null &&
          _model._registrationPendingCount > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: AppContentSurface.reading(
              child: Text(
            '${_model._registrationPendingCount} 项报名时间待核实，截止提醒尚未覆盖。',
            key: const Key('competition-registration-coverage'),
            style: TextStyle(
                color: CompetitionUiTokens.subColor(isDark), fontSize: 12),
          )),
        ),
      CompetitionProfileCompactCard(
        isLoggedIn: context.watch<AuthProvider>().isLoggedIn,
        summary: _model._competitionDashboard,
        loading: _model._dashboardLoading,
        error: _model._dashboardError,
        onTap: _openCompetitionHub,
        onRetry: _model._loadCompetitionDashboard,
      ),
      _buildStudentFocusTabs(isDark),
      if (_showCandidateNotice) _buildCandidateNotice(isDark),
      _buildSectionTitle(
        title: _studentFocusTitle,
        subtitle: _model._eventsLoading
            ? '正在加载比赛'
            : '共 ${_model._eventTotal} 个结果 · ${_model._filterSummary == '全部比赛' ? '全部分类' : _model._filterSummary}',
        isDark: isDark,
      ),
      _buildEventList(isAdmin: false, isDark: isDark),
    ];
  }

  Widget _buildSearchAndFilters(bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CompetitionUiTokens.pagePadding,
        0,
        CompetitionUiTokens.pagePadding,
        12,
      ),
      child: Column(
        children: [
          AppCardSurface(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: CompetitionUiTokens.cardBg(isDark),
              borderRadius: BorderRadius.circular(
                CompetitionUiTokens.cardRadius,
              ),
              border: Border.all(
                color: CompetitionUiTokens.borderColor(isDark),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.search_rounded,
                  color: CompetitionUiTokens.subColor(isDark),
                  size: 21,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _model._searchController,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _model._submitSearch(),
                    decoration: InputDecoration(
                      filled: false,
                      hintText: '搜索比赛 / 专业方向 / 标签',
                      hintStyle: TextStyle(
                        color: CompetitionUiTokens.subColor(isDark),
                        fontSize: 14,
                      ),
                      border: InputBorder.none,
                      isCollapsed: true,
                    ),
                    style: TextStyle(
                      fontSize: 14,
                      color: CompetitionUiTokens.titleColor(isDark),
                    ),
                  ),
                ),
                if (_model._searchController.text.isNotEmpty)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      _model._searchController.clear();
                      _model._submitSearch();
                    },
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: CompetitionUiTokens.subColor(isDark),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _buildSoftButton(
                icon: Icons.tune_rounded,
                label: _model._categoriesLoading ? '分类…' : '分类',
                isDark: isDark,
                highlight: _model._filterSummary != '全部比赛',
                onTap: _openFilters,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _model._filterSummary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _model._filterSummary == '全部比赛'
                        ? CompetitionUiTokens.subColor(isDark)
                        : CompetitionUiTokens.accent(isDark),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (_model._filterSummary != '全部比赛' ||
                  _model._searchController.text.trim().isNotEmpty)
                TextButton(
                    onPressed: _model._resetFilters, child: const Text('重置')),
            ],
          ),
          if (_model._categoriesError != null)
            Align(
              alignment: Alignment.centerLeft,
              child: AppContentSurface.reading(
                  child: TextButton.icon(
                onPressed: _model._loadCategories,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(_model._categoriesError!),
              )),
            ),
        ],
      ),
    );
  }

  Widget _buildStudentOverview(bool isDark) {
    final isLoggedIn = context.watch<AuthProvider>().isLoggedIn;
    final planValue = !isLoggedIn
        ? '登录后使用'
        : _model._stateError != null
            ? '重试'
            : (_model._stateLoading && _model._calendarCount == null)
                ? '—'
                : '${_model._calendarCount ?? 0}';
    final deadlineValue = _model._overviewLoading
        ? '—'
        : _model._overviewError != null
            ? '重试'
            : '${_model._deadlineSoonCount}';
    return _buildStatBand(isDark, [
      (
        '我的计划',
        planValue,
        () {
          if (_model._stateError != null) {
            _model._loadUserState();
            return;
          }
          _openCalendar();
        },
      ),
      (
        '14天内截止',
        deadlineValue,
        () {
          if (_model._overviewError != null) {
            _model._loadOverview();
            return;
          }
          _model._change(() => _model._studentFocusFilter = 'deadline');
          _model._loadEvents(reset: true);
        },
      ),
    ]);
  }

  Future<void> _openCompetitionHub() async {
    var auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) {
      await Navigator.pushNamed(context, '/login');
      if (!mounted) return;
      auth = context.read<AuthProvider>();
      if (!auth.isLoggedIn) return;
    }
    final accountID = auth.user?.id;
    if (accountID == null) return;
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => CompetitionMyHubScreen(
            repository: _model.repository, accountKey: accountID),
      ),
    );
    if (!mounted || context.read<AuthProvider>().user?.id != accountID) return;
    await Future.wait(
        [_model._loadCompetitionDashboard(), _model._loadUserState()]);
    if (result == 'fit' && BetaReleasePolicy.competitionCandidateMatching) {
      _model._change(() => _model._studentFocusFilter = 'fit');
      await _model._loadEvents(reset: true);
      return;
    }
    if (mounted && _model._studentFocusFilter == 'fit') {
      await _model._loadEvents(reset: true);
    }
  }

  /// 打开偏好设置页，返回后立即重新匹配：
  /// 偏好是可选增强，但改完必须让用户看到结果发生变化，否则等于没有反馈。
  Future<void> _openPreference() async {
    var auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) {
      await Navigator.pushNamed(context, '/login');
      if (!mounted) return;
      auth = context.read<AuthProvider>();
      if (!auth.isLoggedIn) return;
    }
    final accountID = auth.user?.id;
    if (accountID == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CompetitionPreferenceScreen(
            repository: _model.repository, accountKey: accountID),
      ),
    );
    if (!mounted || context.read<AuthProvider>().user?.id != accountID) return;
    if (_model._studentFocusFilter == 'fit') {
      await _model._loadEvents(reset: true);
    }
  }

  Future<void> _openMissingCompetitionPrerequisite() async {
    final needsProfile = _model._candidateMissingFields.any(
      (field) =>
          field == 'entry_year' || field == 'college' || field == 'major',
    );
    if (needsProfile) {
      await _openPreference();
      return;
    }
    var auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) {
      await Navigator.pushNamed(context, '/login');
      if (!mounted) return;
      auth = context.read<AuthProvider>();
      if (!auth.isLoggedIn) return;
    }
    final accountID = auth.user?.id;
    final epoch = auth.accountSessionEpoch;
    if (accountID == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const AcademicDataSettingsScreen()),
    );
    if (!mounted) return;
    final currentAuth = context.read<AuthProvider>();
    if (currentAuth.user?.id != accountID ||
        currentAuth.accountSessionEpoch != epoch) {
      return;
    }
    await Future.wait(
        [_model._loadCompetitionDashboard(), _model._loadUserState()]);
    if (_model._studentFocusFilter == 'fit') {
      await _model._loadEvents(reset: true);
    }
  }

  Widget _buildSectionTitle({
    required String title,
    required String subtitle,
    required bool isDark,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CompetitionUiTokens.pagePadding,
        2,
        CompetitionUiTokens.pagePadding,
        12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: CompetitionUiTokens.titleColor(isDark),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 13,
              color: CompetitionUiTokens.subColor(isDark),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEventList({required bool isAdmin, required bool isDark}) {
    if (_model._eventsLoading && _model._events.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Center(
          child: CircularProgressIndicator(
            color: CompetitionUiTokens.accent(isDark),
          ),
        ),
      );
    }
    if (_model._events.isEmpty) {
      if (_model._eventsError != null) {
        // 候选接口不可用时，除了重试还要给一条明确的退路：
        // 用户此刻最需要的是看到内容，而不是盯着一个报错反复刷新。
        if (_model._candidateUnavailable &&
            _model._studentFocusFilter == 'fit') {
          return CompetitionEmptyState(
            title: '匹配服务暂不可用',
            message: _model._eventsError!,
            primaryText: '重试',
            onPrimaryTap: () => _model._loadEvents(reset: true),
            secondaryText: '查看全部比赛',
            onSecondaryTap: _model._switchToAllEvents,
          );
        }
        return CompetitionEmptyState(
          title: _model._studentFocusFilter == 'fit' ? '匹配候选加载失败' : '比赛加载失败',
          message: _model._eventsError!,
          primaryText: '重试',
          onPrimaryTap: () => _model._loadEvents(reset: true),
          secondaryText: '刷新全部',
          onSecondaryTap: _model._loadAll,
        );
      }
      // 候选为空不是「没有比赛」，而是「没有匹配到」，两者的下一步动作完全不同：
      // 前者给导入计划，后者必须给「去完善画像 / 去设置偏好」。
      if (_model._studentFocusFilter == 'fit') {
        if (!_model._profileReady) {
          return CompetitionEmptyState(
            title: '先补齐竞赛匹配条件',
            message: _model._candidateMissingFields.isEmpty
                ? '确认年级、学院和专业，并登记教务配置后即可生成候选。'
                : '还需要：${_model._candidateMissingFields.map(_profileFieldLabel).where((label) => label.isNotEmpty).join('、')}。',
            primaryText: _model._candidateMissingFields.any(
              (field) =>
                  field == 'entry_year' ||
                  field == 'college' ||
                  field == 'major',
            )
                ? '填写匹配画像'
                : '去配置教务',
            onPrimaryTap: _openMissingCompetitionPrerequisite,
            secondaryText: '浏览全部比赛',
            onSecondaryTap: _model._switchToAllEvents,
          );
        }
        return CompetitionEmptyState(
          title: '暂未找到匹配的比赛',
          message: _model._candidateReasonCode == 'cluster_unmapped'
              ? '你的专业还没有匹配口径，可以手动指定专业方向后再试。'
              : '可以补充偏好方向与技能，或放宽筛选条件再看看。',
          primaryText: '去设置偏好',
          onPrimaryTap: () => unawaited(_openPreference()),
          secondaryText: '浏览全部比赛',
          onSecondaryTap: _model._switchToAllEvents,
        );
      }
      return CompetitionEmptyState(
        title: isAdmin ? '列表还没有内容' : '暂时没有符合条件的比赛',
        message: isAdmin ? '可以 AI 导入或手动新建官方草稿。' : '换一个筛选条件看看，或先导入同学整理的计划。',
        primaryText: '导入计划',
        onPrimaryTap: _openShareImport,
        secondaryText: '刷新',
        onSecondaryTap: () => _model._loadEvents(reset: true),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: CompetitionUiTokens.pagePadding,
      ),
      child: Column(
        children: [
          if (_model._studentFocusFilter == 'fit' &&
              _model._candidateGroups.isNotEmpty)
            for (final group in _model._candidateGroups) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${group.label} · ${group.count}项',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: CompetitionUiTokens.titleColor(isDark),
                    ),
                  ),
                ),
              ),
              ...group.items.map((event) => _buildEventCard(event, isAdmin)),
              const SizedBox(height: 4),
            ]
          else
            ..._model._events.map((e) => _buildEventCard(e, isAdmin)),
          if (_model._loadingMore)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: CircularProgressIndicator(
                color: CompetitionUiTokens.accent(isDark),
              ),
            ),
          if (_model._eventsError != null && _model._events.isNotEmpty)
            TextButton.icon(
              onPressed: () => _model._loadEvents(reset: false),
              icon: const Icon(Icons.refresh_rounded),
              label: Text('下一页加载失败，点击重试：${_model._eventsError}'),
            ),
        ],
      ),
    );
  }

  String get _studentFocusTitle {
    switch (_model._studentFocusFilter) {
      case 'deadline':
        return '临近截止';
      case 'recognized':
        return '学校认定';
      case 'fit':
        return '适合我';
      case 'pending':
        return '时间待核实';
      case 'recommended':
        return '推荐关注';
      default:
        return '比赛目录';
    }
  }

  // 已移除头图、导入按钮、统计项、搜索框和筛选栏

  Widget _buildEventCard(CompetitionEvent event, bool isAdmin) {
    final position = _model._events.indexWhere((item) => item.id == event.id);
    return CompetitionStudentEventCard(
      event: event,
      onTap: () {
        unawaited(
          _model._signals.recordClick(
            event,
            position: position < 0 ? 0 : position,
            algorithmVersion: _model._candidateAlgorithmVersion,
          ),
        );
        _openDetail(event);
      },
      joined: _model._joinedEventIds.contains(event.id),
      isAdding: _model._addingEventIds.contains(event.id),
      onAddPlan: () => _copyToCalendar(event.id),
      onJoinedTap: _openCalendar,
      onWhyTap: event.coreReason.trim().isEmpty
          ? null
          : () {
              unawaited(
                _model._signals.recordMatchReasonOpen(
                  event,
                  position: position < 0 ? 0 : position,
                  algorithmVersion: _model._candidateAlgorithmVersion,
                ),
              );
              showCompetitionMatchReasonSheet(context, event);
            },
      showRecommendations: false,
    );
  }

  void _openCandidateBasis() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: AppCardSurface(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          decoration: BoxDecoration(
            color: CompetitionUiTokens.pageBg(isDark),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '候选筛选依据',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              const Text(
                '候选由服务端按发布状态、参赛资格、专业和学院范围筛选。'
                '当前目录不允许画像改变顺序，也不开放强推荐。',
                style: TextStyle(height: 1.55),
              ),
              const SizedBox(height: 12),
              Text(
                '目录版本：${_model._candidateCatalog.datasetVersion}',
                style: TextStyle(color: CompetitionUiTokens.subColor(isDark)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSoftButton({
    required IconData icon,
    required String label,
    required bool isDark,
    required bool highlight,
    required VoidCallback onTap,
  }) {
    return Material(
      color: highlight
          ? CompetitionUiTokens.titleColor(isDark)
          : Colors.transparent,
      shape: StadiumBorder(
        side: BorderSide(
          color: highlight
              ? Colors.transparent
              : CompetitionUiTokens.borderColor(isDark),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: highlight
                    ? CompetitionUiTokens.pageBg(isDark)
                    : CompetitionUiTokens.titleColor(isDark),
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: highlight ? FontWeight.w600 : FontWeight.normal,
                  color: highlight
                      ? CompetitionUiTokens.pageBg(isDark)
                      : CompetitionUiTokens.titleColor(isDark),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _copyToCalendar(int eventId) async {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) {
      await Navigator.pushNamed(context, '/login');
      if (!mounted || !context.read<AuthProvider>().isLoggedIn) return;
      await _model._loadUserState();
    }
    if (_model._joinedEventIds.contains(eventId) ||
        _model._addingEventIds.contains(eventId)) {
      await _openCalendar();
      return;
    }

    try {
      final alreadyExists = await _model.add(eventId);
      if (!mounted || alreadyExists == null) return;
      AppFeedback.showSnackBar(
        context,
        alreadyExists ? '比赛已在我的计划中' : '已加入我的竞赛计划',
      );
    } on DioException catch (e) {
      if (!mounted) return;
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(e, fallback: '加入失败，请先登录'),
        isError: true,
      );
    }
  }

  Future<void> _openDetail(CompetitionEvent event) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CompetitionDetailScreen(eventId: event.id),
      ),
    );
    if (mounted && context.read<AuthProvider>().isLoggedIn) {
      await _model._loadUserState();
    }
  }

  Future<void> _openFilters() async {
    final result = await showModalBottomSheet<_CompetitionFilterResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CompetitionFilterSheet(
        categories: _model._categories,
        categorySlug: _model._categorySlug,
        recommendations: _model._recommendations,
        showRecommendations: BetaReleasePolicy.competitionRecommendations,
        recognitions: _model._recognitions,
        sources: _model._sources,
      ),
    );
    if (result == null) return;
    await _model.applyFilters(result);
  }

  Future<void> _openCalendar() async {
    if (!context.read<AuthProvider>().isLoggedIn) {
      await Navigator.pushNamed(context, '/login');
      if (!mounted || !context.read<AuthProvider>().isLoggedIn) return;
      await _model._loadUserState();
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CompetitionCalendarScreen()),
    );
    if (mounted) await _model._loadUserState();
  }

  void _openShareImport() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CompetitionShareImportScreen()),
    );
  }

  Future<void> _openAdminCenter() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CompetitionAdminCenterScreen()),
    );
  }
}

/// 时间状态只用于展示文案，配色统一走 [CompetitionUiTokens]。
String _competitionTimeStateLabel(CompetitionEvent event) {
  return resolveCompetitionStatus(event, false).label;
}

bool _containsAny(String value, List<String> keywords) {
  return keywords.any(value.contains);
}

String _calendarItemTimeText(
  Map<String, dynamic> item,
  String dateKey,
  String textKey,
) {
  final text = '${item[textKey] ?? ''}'.trim();
  if (text.isNotEmpty) return text;
  final rawDate = '${item[dateKey] ?? ''}'.trim();
  final parsed = DateTime.tryParse(rawDate);
  if (parsed != null) {
    return competitionDateText(parsed);
  }
  return '${item[textKey] ?? ''}'.trim();
}

String _timeStatusLabel(String value) {
  switch (value) {
    case 'confirmed':
      return '已确认';
    case 'estimated':
      return '预计时间';
    case 'historical':
      return '往年参考';
    case 'pending':
      return '时间待核实';
    default:
      return value.isEmpty ? '时间待核实' : value;
  }
}

String _sourceLabel(String value) {
  switch (value) {
    case 'school_catalog':
      return '学校目录';
    case 'ministry_list':
      return '官方榜单';
    case 'college_notice':
      return '学院通知';
    case 'enterprise':
      return '企业赛事';
    case 'industry_association':
      return '行业协会';
    case 'platform':
      return '平台赛事';
    case 'user_submitted':
      return '用户补充';
    case 'admin_manual':
      return '管理员精选';
    case 'ai_import':
      return 'AI导入';
    default:
      return value.isEmpty ? '未知来源' : value;
  }
}
