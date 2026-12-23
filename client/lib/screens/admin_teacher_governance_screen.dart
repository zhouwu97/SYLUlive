import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/governance_alias_repository.dart';

import '../models/teacher_governance.dart';
import '../services/course_merge.dart';
import '../services/governance_lists.dart';
import '../providers/auth_provider.dart';
import '../providers/course_subject_provider.dart';
import '../providers/teacher_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text_styles.dart';
import '../utils/app_feedback.dart';
import '../widgets/app_card.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_glass_button_style.dart';
import '../widgets/app_page_background.dart';
import '../widgets/app_tab_bar_surface.dart';
import 'teacher_governance/course_teacher_editor.dart';
import 'teacher_governance/merge_impact.dart';
import 'teacher_governance/teacher_merge_sheet.dart';

part 'teacher_governance/alias_target_picker.dart';
part 'teacher_governance/aliases_tab.dart';
part 'teacher_governance/course_impact.dart';
part 'teacher_governance/course_merge_tab.dart';
part 'teacher_governance/course_picker.dart';
part 'teacher_governance/course_selection.dart';
part 'teacher_governance/duplicates_tab.dart';
part 'teacher_governance/governance_list.dart';
part 'teacher_governance/governance_widgets.dart';
part 'teacher_governance/records_tab.dart';
part 'teacher_governance/teachers_tab.dart';

class AdminTeacherGovernanceScreen extends StatelessWidget {
  final int initialTab;
  final int? initialSubjectId;
  final String? initialSubjectName;
  final int? initialTeacherId;
  final String? initialTeacherName;

  const AdminTeacherGovernanceScreen({
    super.key,
    this.initialTab = 0,
    this.initialSubjectId,
    this.initialSubjectName,
    this.initialTeacherId,
    this.initialTeacherName,
  });

  @override
  Widget build(BuildContext context) {
    final session =
        context.select<AuthProvider, _GovernanceSession>(_governanceSession);
    if (!session.isAdmin) {
      return Scaffold(
          appBar: AppBar(title: const Text('教师与课程治理')),
          body: const Center(child: Text('仅管理员可访问教师与课程治理')));
    }
    return _GovernanceWorkspace(key: ValueKey(session), options: this);
  }
}

typedef _GovernanceSession = ({int? userId, int epoch, bool isAdmin});

_GovernanceSession _governanceSession(AuthProvider auth) {
  final user = auth.user;
  return (
    userId: user?.id,
    epoch: auth.accountSessionEpoch,
    isAdmin: user?.isAdmin ?? false
  );
}

// 弹层独立于底下的标签页。切号或撤权时同时移除上一会话的预览与提交按钮。
WidgetBuilder _governanceDialog(BuildContext context, WidgetBuilder builder) {
  final session = _governanceSession(context.read<AuthProvider>());
  return (context) => Builder(builder: (context) {
        final current = context
            .select<AuthProvider, _GovernanceSession>(_governanceSession);
        if (current == session) return builder(context);
        return SafeArea(
            child: Center(
                child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('账号或权限已变更，关闭窗口'))));
      });
}

typedef _OpenTeacherMerge = void Function(
    BuildContext context, List<TeacherGovernanceTeacherItem> teachers,
    {int? initialKeeperId});

class _GovernanceWorkspace extends StatefulWidget {
  const _GovernanceWorkspace({required super.key, required this.options});
  final AdminTeacherGovernanceScreen options;
  @override
  State<_GovernanceWorkspace> createState() => _GovernanceWorkspaceState();
}

class _GovernanceWorkspaceState extends State<_GovernanceWorkspace>
    with SingleTickerProviderStateMixin {
  int _revision = 0;
  int _candidateCount = 0;

  late final TabController _tabController;
  bool _hasChanged = false;

  bool _isCheckingCapability = true;
  bool _serverUnsupported = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 5,
      initialIndex: widget.options.initialTab.clamp(0, 4),
      vsync: this,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkServerCapabilities();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();

    super.dispose();
  }

  Future<void> _checkServerCapabilities() async {
    setState(() {
      _isCheckingCapability = true;
      _serverUnsupported = false;
    });
    try {
      final dio = context.read<AuthProvider>().dio;
      Response? res;
      final configuredBaseUrl =
          dio.options.baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
      final endpoints = <String>['/version'];
      if (configuredBaseUrl.endsWith('/api')) {
        final serverRoot = configuredBaseUrl.substring(
          0,
          configuredBaseUrl.length - '/api'.length,
        );
        if (serverRoot.startsWith('http://') ||
            serverRoot.startsWith('https://')) {
          endpoints.add('$serverRoot/version');
        }
      } else {
        endpoints.add('/api/version');
      }
      endpoints.add('/health');
      for (final endpoint in endpoints) {
        try {
          if (!mounted) return;
          res = await dio.get(endpoint);
          break;
        } catch (_) {}
      }
      if (!mounted) return;
      if (res == null || res.data == null) {
        setState(() {
          _isCheckingCapability = false;
          _serverUnsupported = true;
        });
        return;
      }
      final caps = ServerCapabilities.fromJson(
        res.data is Map<String, dynamic> ? res.data : {},
      );
      if (!caps.teacherGovernanceV1) {
        setState(() {
          _isCheckingCapability = false;
          _serverUnsupported = true;
        });
        return;
      }
      setState(() {
        _isCheckingCapability = false;
        _serverUnsupported = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isCheckingCapability = false;
        _serverUnsupported = true;
      });
    }
  }

  void _onMerge() {
    if (!mounted) return;
    context.read<CourseSubjectProvider?>()?.clearCache();
    context.read<TeacherProvider?>()?.clearCache();
    setState(() {
      _hasChanged = true;
      _revision++;
    });
  }

  void _openTeacherMergeSheet(
    BuildContext context,
    List<TeacherGovernanceTeacherItem> teachers, {
    int? initialKeeperId,
  }) {
    if (teachers.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('至少需要选择 2 位教师进行合并治理')),
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: _governanceDialog(
          context,
          (_) => TeacherMergeBottomSheet(
                teachers: teachers,
                initialKeeperId: initialKeeperId,
                onSuccess: _onMerge,
              )),
    );
  }

  @override
  Widget build(BuildContext context) => AppPageBackground(builder: _buildPage);

  Widget _buildPage(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_isCheckingCapability) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(_hasChanged),
          ),
          centerTitle: true,
          elevation: 0,
          scrolledUnderElevation: 0,
          backgroundColor: AppPageBackground.color(
              context, isDark ? AppColors.surfaceSecondaryDark : Colors.white),
          title: Text(
            '教师与课程数据治理',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : AppColors.textPrimaryLight,
            ),
          ),
        ),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_serverUnsupported) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(_hasChanged),
          ),
          centerTitle: true,
          elevation: 0,
          scrolledUnderElevation: 0,
          backgroundColor: AppPageBackground.color(
              context, isDark ? AppColors.surfaceSecondaryDark : Colors.white),
          title: Text(
            '教师与课程数据治理',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : AppColors.textPrimaryLight,
            ),
          ),
        ),
        body: Center(
          child: AppContentSurface.card(
              child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xxl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_sync_outlined,
                    size: 56, color: Colors.orange),
                const SizedBox(height: AppSpacing.md),
                Text(
                  '服务端尚未升级',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : AppColors.textPrimaryLight,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  '当前连接的服务端版本未提供教师与课程治理能力（teacher_governance_v1）。\n请联系系统管理员部署包含治理后端的版本后再试。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: isDark ? Colors.white70 : Colors.black54,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                FilledButton.icon(
                  onPressed: _checkServerCapabilities,
                  icon: const Icon(Icons.refresh),
                  label: const Text('重新检测能力'),
                  style: appGlassButtonStyle(
                      context,
                      FilledButton.styleFrom(
                          backgroundColor: AppColors.brandPrimary),
                      fallbackBackground:
                          Theme.of(context).colorScheme.primary),
                ),
              ],
            ),
          )),
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        Navigator.of(context).pop(_hasChanged);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(_hasChanged),
          ),
          centerTitle: true,
          elevation: 0,
          scrolledUnderElevation: 0,
          backgroundColor: AppPageBackground.color(
              context, isDark ? AppColors.surfaceSecondaryDark : Colors.white),
          title: Text(
            '教师与课程数据治理',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : AppColors.textPrimaryLight,
            ),
          ),
          bottom: AppTabBarSurface(
              child: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: isDark
                ? Theme.of(context).primaryColor
                : AppColors.brandPrimary,
            unselectedLabelColor: isDark ? Colors.white60 : Colors.black54,
            indicatorColor: AppColors.brandPrimary,
            indicatorWeight: 3,
            labelPadding: const EdgeInsets.symmetric(horizontal: 4),
            tabs: [
              const Tab(text: '课程合并'),
              const Tab(text: '教师合并'),
              const Tab(text: '处理记录'),
              const Tab(text: '别名管理'),
              Tab(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text('疑似推荐'),
                    if (_candidateCount > 0) ...[
                      const SizedBox(width: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: Colors.amber,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$_candidateCount',
                          style: const TextStyle(
                            color: Colors.black,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          )),
        ),
        body: SafeArea(
          top: false,
          child: TabBarView(
            controller: _tabController,
            children: [
              _CourseMergeTab(
                  initialSubjectId: widget.options.initialSubjectId,
                  initialSubjectName: widget.options.initialSubjectName,
                  onMerged: _onMerge),
              _TeachersTab(
                  revision: _revision,
                  initialTeacherId: widget.options.initialTeacherId,
                  initialTeacherName: widget.options.initialTeacherName,
                  onMerge: _openTeacherMergeSheet),
              _RecordsTab(revision: _revision),
              _AliasesTab(
                  revision: _revision,
                  onChanged: () {
                    _hasChanged = true;
                  }),
              _DuplicatesTab(
                  revision: _revision,
                  onMerge: _openTeacherMergeSheet,
                  onCount: (count) {
                    if (mounted && _candidateCount != count) {
                      setState(() => _candidateCount = count);
                    }
                  }),
            ],
          ),
        ),
      ),
    );
  }
}
