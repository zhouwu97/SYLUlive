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
      appBar: AppBar(
        title: Text(
          '教务系统',
          style: TextStyle(
            color: isDark ? Colors.white : CampusTheme.text,
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
        centerTitle: true,
        backgroundColor: AppPageBackground.color(context, Colors.transparent),
        elevation: 0,
        iconTheme: IconThemeData(
          color: isDark ? Colors.white : CampusTheme.text,
        ),
      ),
      body: Consumer<EduProvider>(
        builder: (context, eduProvider, child) {
          if (eduProvider.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
            children: [
              _buildEduStatusCard(context, eduProvider, isDark),
              TextButton.icon(
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => const AcademicDataSettingsScreen())),
                icon: const Icon(Icons.manage_accounts_outlined),
                label: const Text('教务身份与本机连接'),
              ),
              if (context.watch<AcademicSessionController>().identity != null)
                TextButton.icon(
                  onPressed: _unbinding ? null : _unbindAcademic,
                  icon: const Icon(Icons.link_off_outlined),
                  label: Text(_unbinding ? '正在处理…' : '解绑教务'),
                  style: TextButton.styleFrom(foregroundColor: CampusTheme.red),
                ),
              if (context
                  .watch<AcademicSessionController>()
                  .hasBoundIdentity) ...[
                const SizedBox(height: 24),
                _buildEduActionGrid(context, eduProvider, isDark),
              ],
              const SizedBox(height: 24),
              _buildEduHint(isDark,
                  context.watch<AcademicSessionController>().hasBoundIdentity),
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
                      ? Icons.check_circle_rounded
                      : Icons.warning_rounded,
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
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : CampusTheme.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (context
                        .watch<AcademicSessionController>()
                        .hasBoundIdentity)
                      Text(
                        '${context.watch<AcademicSessionController>().providerId?.displayName ?? ''} · 学号: ${eduProvider.studentId}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: CampusTheme.subText,
                        ),
                      )
                    else
                      const Text(
                        '绑定后按教务类型开放已接入功能',
                        style: TextStyle(
                          fontSize: 13,
                          color: CampusTheme.subText,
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
                color: context.watch<ThemeProvider?>()?.shouldShowCustomBackground == true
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
                              style: const TextStyle(
                                  fontSize: 12, color: CampusTheme.subText)),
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
              icon: const Icon(Icons.link_rounded, size: 20),
              label: const Text('立即绑定教务',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              style: ElevatedButton.styleFrom(
                backgroundColor: CampusTheme.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                minimumSize: const Size(double.infinity, 46),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEduActionGrid(
      BuildContext context, EduProvider eduProvider, bool isDark) {
    final providerId = context.read<AcademicSessionController>().providerId;
    final isGraduate = providerId == AcademicProviderId.syluGraduate;
    final capabilities = eduProvider.academicCapabilities;
    final cards = <Widget>[
      if (capabilities.supportsCourses)
        _buildActionCard(
          context: context,
          icon: Icons.schedule_rounded,
          iconColor: CampusTheme.blue,
          title: '课表',
          onTap: () => _showCourseDialog(context, eduProvider),
        ),
      if (capabilities.supportsGrades)
        _buildActionCard(
          context: context,
          icon: Icons.star_rounded,
          iconColor: CampusTheme.orange,
          title: '成绩',
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const EduGradeScreen()),
            );
          },
        ),
      // 研究生 Provider 当前只承诺课表；未探测的评价接口不能展示成可用。
      if (!isGraduate)
        _buildActionCard(
          context: context,
          icon: Icons.rate_review_rounded,
          iconColor: CampusTheme.cyan,
          title: '教学评价',
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const EvaluationScreen()),
            );
          },
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 12),
          child: Text(
            '教务功能',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : CampusTheme.text,
            ),
          ),
        ),
        Row(
          children: [
            for (var index = 0; index < cards.length; index++) ...[
              if (index > 0) const SizedBox(width: 12),
              Expanded(child: cards[index]),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildEduHint(bool isDark, bool isBound) {
    final providerId = context.read<AcademicSessionController>().providerId;
    final hint = !isBound
        ? '绑定后按教务类型开放已接入的功能'
        : providerId == AcademicProviderId.syluGraduate
            ? '研究生教务当前开放课表；成绩、考试和 GPA 暂未接入'
            : '绑定教务账号后，可以查看课表、成绩和教学评价';
    return AppCardSurface(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: CampusTheme.cardDecoration(isDark),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: CampusTheme.subText,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              hint,
              style: const TextStyle(
                fontSize: 12.5,
                color: CampusTheme.subText,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionCard({
    required BuildContext context,
    required IconData icon,
    required Color iconColor,
    required String title,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AppCardMaterial(
      color: isDark ? CampusTheme.darkCard : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : CampusTheme.softBorder,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          height: 86,
          padding: const EdgeInsets.all(1),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 20, color: iconColor),
              ),
              const SizedBox(height: 8),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : CampusTheme.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('教务账号已绑定')),
      );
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(sc.isMemoryOnly ? '本机保存已关闭，课表仅供本次查看' : '已导入，可到课表页查看'),
        backgroundColor: CampusTheme.primary,
      ),
    );
  }
}
