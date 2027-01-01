import 'package:shenliyuan/utils/app_feedback.dart';
import 'package:shenliyuan/widgets/app_popup_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../widgets/glass_capsule.dart';
import '../widgets/app_page_background.dart';
import '../models/course_evaluation.dart';
import '../providers/auth_provider.dart';
import '../providers/course_subject_provider.dart';
import '../providers/theme_provider.dart';
import '../widgets/rating_detail/ranking_row.dart';
import '../widgets/rating_detail/ranking_tokens.dart';
import '../widgets/stat_band.dart';
import 'admin_teacher_governance_screen.dart';
import 'teacher_detail_screen.dart';
import '../widgets/app_card.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 学科榜详情页。
///
/// 接收服务端标准学科 ID 与名称，按 ID 加载该学科的已审核教师；
/// 不再用教师文本分组，也不通过包含关系合并 A1/A2。
/// 教师详情评分返回后按 ID 刷新本页统计。
class SubjectRankingDetailScreen extends StatefulWidget {
  final int subjectId;
  final String subjectName;

  const SubjectRankingDetailScreen({
    super.key,
    required this.subjectId,
    required this.subjectName,
  });

  @override
  State<SubjectRankingDetailScreen> createState() =>
      _SubjectRankingDetailScreenState();
}

class _SubjectRankingDetailScreenState
    extends State<SubjectRankingDetailScreen> {
  CourseSubjectDetail? _detail;
  bool _loading = true;
  String? _error;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDetail());
  }

  Future<void> _loadDetail() async {
    final provider = context.read<CourseSubjectProvider>();
    // 评分返回后必须拿最新统计，这里始终强制刷新。
    final detail =
        await provider.loadSubjectDetail(widget.subjectId, force: true);
    if (!mounted) return;

    // 若课程已被合并，提示并重定向至目标保留课程
    if (detail != null &&
        detail.isMerged &&
        detail.mergedIntoId != null &&
        detail.mergedIntoId! > 0) {
      final targetName = (detail.mergedIntoName != null && detail.mergedIntoName!.isNotEmpty)
          ? detail.mergedIntoName!
          : widget.subjectName;
      AppFeedback.success('该课程已合并至「$targetName」，正在跳转...', context: context);
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => SubjectRankingDetailScreen(
            subjectId: detail.mergedIntoId!,
            subjectName: targetName,
          ),
        ),
      );
      return;
    }

    setState(() {
      _detail = detail;
      _loading = false;
      _error = detail == null ? '学科详情加载失败，请稍后重试' : null;
    });
  }

  Future<void> _openTeacherDetail(CourseSubjectTeacher teacher) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => TeacherDetailScreen(
          teacherId: teacher.id,
          teacherName: teacher.name,
        ),
      ),
    );
    if (!mounted) return;
    _changed = true;
    // 教师评价返回后（无论手势返回还是点击返回）按学科 ID 重新加载教师与统计。
    await _loadDetail();
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeProvider = context.watch<ThemeProvider>();
    final detail = _detail;
    final teachers = detail?.teachers ?? const <CourseSubjectTeacher>[];
    // 优先显示接口返回的当前规范课程名，传入名称只作为加载前的占位
    final displayName = (detail != null && detail.name.trim().isNotEmpty)
        ? detail.name
        : widget.subjectName;

    return PopScope(
      canPop: themeProvider.predictiveBack,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        Navigator.pop(context, _changed);
      },
      child: Scaffold(
        backgroundColor: AppPageBackground.color(context, RankingTokens.pageBg(isDark)),
        extendBodyBehindAppBar: false,
        appBar: FadingAppBar(child: AppBar(
          title: Text(
            displayName,
          ),
          backgroundColor: AppPageBackground.color(context, RankingTokens.pageBg(isDark)),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: true,
          systemOverlayStyle: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
          ),
          titleTextStyle: TextStyle(
            color: RankingTokens.titleColor(isDark),
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
          iconTheme: IconThemeData(color: RankingTokens.titleColor(isDark)),
          leading: IconButton(
            icon: const BackButtonIcon(),
            onPressed: () => Navigator.pop(context, _changed),
          ),
          actions: [
            Consumer<AuthProvider>(
              builder: (context, auth, _) {
                if (auth.user?.isAdmin != true) return const SizedBox.shrink();
                return GlassCapsuleActions(children: [AppPopupMenuButton<String>(
                  icon: const Icon(AppIcons.more),
                  onSelected: (value) async {
                    if (value == 'merge') {
                      await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AdminTeacherGovernanceScreen(
                            initialSubjectId: widget.subjectId,
                            initialSubjectName: displayName,
                            initialTab: 0,
                          ),
                        ),
                      );
                      if (!context.mounted) return;
                      _changed = true;
                      await _loadDetail();
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'merge',
                      child: Row(
                        children: [
                          Icon(AppIcons.merge, size: 18),
                          SizedBox(width: 8),
                          Text('合并此课程'),
                        ],
                      ),
                    ),
                  ],
                )]);
              },
            ),
          ],
        )),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: AppContentSurface.card(child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          style: TextStyle(
                            color: RankingTokens.subColor(isDark),
                          ),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _loadDetail,
                          icon: const Icon(AppIcons.refresh, size: 16),
                          label: const Text('重试'),
                        ),
                      ],
                    )),
                  )
                : AppRefreshIndicator(
                    onRefresh: _loadDetail,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      children: [
                        StatBand(items: [
                          ('教师', '${teachers.length}', null),
                          (
                            '均分',
                            (detail?.averageStar ?? 0).toStringAsFixed(1),
                            null
                          ),
                          ('评价', '${detail?.ratingCount ?? 0}', null),
                        ]),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                          child: Text(
                            '教师，按评分',
                            style: TextStyle(
                              fontSize: 14,
                              color: appContentSecondaryColor(
                                  context, RankingTokens.subColor(isDark)),
                            ),
                          ),
                        ),
                        if (teachers.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 48),
                            child: Center(
                              child: AppContentSurface.reading(child: Text(
                                '该学科暂无已审核教师',
                                style: TextStyle(
                                  color: RankingTokens.subColor(isDark),
                                ),
                              )),
                            ),
                          )
                        else
                          for (final (index, teacher) in teachers.indexed)
                            RankingRow(
                              first: index == 0,
                              last: index == teachers.length - 1,
                              rank: index + 1,
                              title: teacher.name,
                              subtitle: '${teacher.ratingCount} 条评价',
                              average: teacher.averageStar,
                              onTap: () => _openTeacherDetail(teacher),
                            ),
                      ],
                    ),
                  ),
      ),
    );
  }
}
