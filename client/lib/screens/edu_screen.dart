import '../theme/app_theme_tokens.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_tile.dart';
import 'exam_schedule_screen.dart';
import '../providers/theme_provider.dart';
import '../utils/app_feedback.dart';
import '../widgets/app_page_background.dart';
import 'academic_data_settings_screen.dart';
import '../features/academic/presentation/academic_unbind_dialog.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../providers/edu_provider.dart';
import '../providers/course_schedule_provider.dart';
import '../features/academic/application/academic_session_controller.dart';
import '../features/academic/application/academic_login_coordinator.dart';
import '../features/academic/presentation/academic_login_dialog.dart';
import '../features/campus_data/evaluation/evaluation_screen.dart';
import 'edu_grade_screen.dart';
import '../widgets/campus/campus_theme.dart';
import '../widgets/course/course_import_sheet.dart';
import '../widgets/course/course_preview_sheet.dart';
import '../features/academic/domain/academic_provider.dart';
import '../widgets/app_card.dart';
import '../widgets/app_art_icon.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class EduScreen extends StatefulWidget {
  const EduScreen({super.key});

  @override
  State<EduScreen> createState() => _EduScreenState();
}

class _EduScreenState extends State<EduScreen> {
  final _studentIdController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _unbinding = false;

  Future<void> _unbindAcademic() async {
    setState(() => _unbinding = true);
    try {
      await confirmAcademicUnbind(context);
    } finally {
      if (mounted) setState(() => _unbinding = false);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final authProvider = context.read<AuthProvider>();
      final eduProvider = context.read<EduProvider>();
      if (authProvider.user != null) {
        eduProvider.setUserId(authProvider.user!.id.toString());
      }
      _tryAutoLogin();
    });
  }

  Future<void> _tryAutoLogin() async {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn || auth.user == null) return;
    final coordinator = _coordinatorOrNull();
    if (coordinator == null) return;
    final outcome = await coordinator.ensureAuthenticated();
    if (!mounted || !outcome.isSuccess) return;
    final session = context.read<AcademicSessionController>();
    if (session.profileStatus == AcademicProfileStatus.idle) {
      await session.loadProfile();
    }
    if (!mounted) return;
    await context.read<EduProvider>().refreshStatus();
  }

  Future<void> _reloadProfile() async {
    final session = context.read<AcademicSessionController>();
    final ready = await ensureAcademicSessionForRead(
      context,
      controller: session,
      coordinator: _coordinatorOrNull(),
    );
    if (!mounted || !ready) return;
    await session.loadProfile();
  }

  @override
  void dispose() {
    _studentIdController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: AppPageBackground.color(
          context, isDark ? CampusTheme.darkBg : CampusTheme.bg),
      appBar: FadingAppBar(child: AppBar(
        title: Text(
          '教务中心',
          style: TextStyle(
            color: isDark ? Colors.white : CampusTheme.text,
            fontWeight: FontWeight.w600,
            fontSize: 17,
          ),
        ),
        centerTitle: true,
        backgroundColor: AppPageBackground.color(context, Colors.transparent),
        elevation: 0,
        iconTheme: IconThemeData(
          color: isDark ? Colors.white : CampusTheme.text,
        ),
      )),
      body: Consumer<EduProvider>(
        builder: (context, eduProvider, child) {
          if (eduProvider.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }

          final session = context.watch<AcademicSessionController>();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
            children: [
              _buildEduStatusCard(context, eduProvider, isDark),
              const SizedBox(height: 14),
              if (session.hasBoundIdentity)
                SettingsSection(
                  title: '功能',
                  children: _buildFeatureRows(eduProvider),
                ),
              SettingsSection(
                title: '账号',
                children: [
                  SettingsTile(
                    art: AppArt.idcard,
                    title: '教务身份与本机连接',
                    onTap: () => _push(const AcademicDataSettingsScreen()),
                  ),
                  if (session.identity != null)
                    SettingsTile(
                      title: _unbinding ? '正在处理…' : '解绑教务',
                      danger: true,
                      showChevron: false,
                      onTap: _unbinding ? null : _unbindAcademic,
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  !session.hasBoundIdentity
                      ? '绑定后按教务类型开放已接入的功能'
                      : session.providerId == AcademicProviderId.syluGraduate
                          ? '研究生教务当前开放课表；成绩、考试和 GPA 暂未接入'
                          : '课表和成绩从教务系统读取，选课和退课仍要去教务系统操作',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: appContentSecondaryColor(
                        context, AppThemeTokens.of(context).textSecondary),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildEduStatusCard(
      BuildContext context, EduProvider eduProvider, bool isDark) {
    final session = context.watch<AcademicSessionController>();
    final educationSummary = [
      if (eduProvider.grade.isNotEmpty) '${eduProvider.grade}级',
      if (eduProvider.college.isNotEmpty) eduProvider.college,
    ].join(' · ');
    return AppCardSurface(
      decoration: CampusTheme.cardDecoration(isDark),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: context
                          .watch<AcademicSessionController>()
                          .hasBoundIdentity
                      ? CampusTheme.green.withValues(alpha: 0.12)
                      : CampusTheme.orange.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  context.watch<AcademicSessionController>().hasBoundIdentity
                      ? AppIcons.okFill
                      : AppIcons.warn,
                  color: context
                          .watch<AcademicSessionController>()
                          .hasBoundIdentity
                      ? CampusTheme.green
                      : CampusTheme.orange,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context
                              .watch<AcademicSessionController>()
                              .hasBoundIdentity
                          ? (context
                                  .watch<AcademicSessionController>()
                                  .isAuthenticated
                              ? '教务已配置 · 本机已连接'
                              : '教务已配置 · 本机待连接')
                          : '未配置教务账号',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : CampusTheme.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (context
                        .watch<AcademicSessionController>()
                        .hasBoundIdentity)
                      Text(
                        '${context.watch<AcademicSessionController>().providerId?.displayName ?? ''} · 学号: ${eduProvider.studentId}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      )
                    else
                      Text(
                        '绑定后按教务类型开放已接入功能',
                        style: TextStyle(
                          fontSize: 13,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (session.hasBoundIdentity &&
              session.providerId != AcademicProviderId.syluGraduate) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: context
                            .watch<ThemeProvider?>()
                            ?.shouldShowCustomBackground ==
                        true
                    ? Colors.transparent
                    : isDark
                        ? Colors.white.withValues(alpha: 0.04)
                        : const Color(0xFFF8F9FA),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (session.profileStatus !=
                            AcademicProfileStatus.loaded) ...[
                          Text(!session.isAuthenticated
                              ? '本机尚未连接，请先连接教务后读取个人资料'
                              : session.hasProfileError
                                  ? '个人资料读取失败，请重试'
                                  : '个人资料尚未加载完成'),
                          TextButton(
                            onPressed: session.profileStatus ==
                                    AcademicProfileStatus.loading
                                ? null
                                : _reloadProfile,
                            child: Text(session.profileStatus ==
                                    AcademicProfileStatus.loading
                                ? '正在读取…'
                                : session.isAuthenticated
                                    ? '重新读取资料'
                                    : '连接并读取资料'),
                          ),
                        ] else ...[
                          Text(
                              educationSummary.isNotEmpty
                                  ? educationSummary
                                  : '当前教务接口未提供年级和学院',
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? Colors.white70
                                      : CampusTheme.text
                                          .withValues(alpha: 0.85))),
                          const SizedBox(height: 4),
                          Text(
                              eduProvider.major.isNotEmpty
                                  ? eduProvider.major
                                  : '当前教务接口未提供专业',
                              style: TextStyle(
                                  fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ] else if (!session.hasBoundIdentity) ...[
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: () => _showBindDialog(context, eduProvider),
              icon: const Icon(AppIcons.link, size: 20),
              label: const Text('立即绑定教务',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              style: ElevatedButton.styleFrom(
                backgroundColor: CampusTheme.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                minimumSize: const Size(double.infinity, 46),
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildFeatureRows(EduProvider eduProvider) {
    final capabilities = eduProvider.academicCapabilities;
    final graduate = context.read<AcademicSessionController>().providerId ==
        AcademicProviderId.syluGraduate;
    return [
      if (capabilities.supportsCourses)
        SettingsTile(
          art: AppArt.timetable,
          title: '课表',
          onTap: () => _showCourseDialog(context, eduProvider),
        ),
      if (capabilities.supportsGrades)
        SettingsTile(
          art: AppArt.grade,
          title: '成绩与学业总览',
          onTap: () => _push(const EduGradeScreen()),
        ),
      SettingsTile(
        art: AppArt.exam,
        title: '考试安排',
        onTap: () => _push(const ExamScheduleScreen()),
      ),
      // 研究生 Provider 当前只承诺课表；未探测的评价接口不能展示成可用。
      if (!graduate)
        SettingsTile(
          art: AppArt.review,
          title: '教学评价',
          onTap: () => _push(const EvaluationScreen()),
        ),
    ];
  }

  void _push(Widget page) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _showBindDialog(
    BuildContext context,
    EduProvider eduProvider, {
    bool changeIdentity = false,
  }) async {
    final controller = context.read<AcademicSessionController>();
    final success = await AcademicLoginDialog.show(
      context,
      controller: controller,
      coordinator: _coordinatorOrNull(),
      changeIdentity: changeIdentity,
    );
    if (!context.mounted || success != true) return;
    await eduProvider.refreshStatus();
    if (context.mounted) {
      AppFeedback.success('教务账号已绑定', context: context);
    }
  }

  AcademicLoginCoordinator? _coordinatorOrNull() {
    try {
      return context.read<AcademicLoginCoordinator>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  Future<void> _showCourseDialog(
      BuildContext context, EduProvider eduProvider) async {
    final controller = context.read<AcademicSessionController>();
    final ready = await ensureAcademicSessionForRead(
      context,
      controller: controller,
      coordinator: _coordinatorOrNull(),
    );
    if (!ready || !context.mounted) return;

    final result = await CourseImportSheet.show(
      context,
      eduProvider: eduProvider,
    );
    if (result == null || !context.mounted) return;

    final confirm = await CoursePreviewSheet.show(
      context,
      courses: result.courses,
      year: result.year,
      semester: result.semester,
      termTitle: result.term.title,
      eduProvider: eduProvider,
    );

    if (confirm != true || !context.mounted) return;

    final sc = context.read<CourseScheduleProvider>();
    final session = sc.sessionKey;
    final imported = await sc.applyFetchedCoursesForTerm(
      term: result.term,
      rawCourses: result.courses,
    );
    if (!context.mounted || session != sc.sessionKey) return;
    if (imported == 0) {
      AppFeedback.showErrorDialog(context,
          title: '导入未完成', message: sc.errorMessage ?? '没有可导入的课程');
      return;
    }
    AppFeedback.success(sc.isMemoryOnly ? '本机保存已关闭，课表仅供本次查看' : '已导入，可到课表页查看', context: context);
  }
}
