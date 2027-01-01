import 'package:shenliyuan/utils/app_feedback.dart';
import 'package:shenliyuan/widgets/app_popup_menu.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../widgets/glass_capsule.dart';
import '../widgets/app_page_background.dart';
import '../models/teacher.dart';
import '../providers/auth_provider.dart';
import '../providers/teacher_provider.dart';
import '../providers/theme_provider.dart';
import '../widgets/grouped_list_row.dart';
import '../widgets/rating_detail/ranking_tokens.dart';
import '../widgets/rating_detail/rating_subject_header.dart';
import '../widgets/rating_detail/rating_score_panel.dart';
import '../widgets/rating_detail/my_rating_card.dart';
import '../widgets/rating_detail/rating_item_card.dart';
import '../widgets/rating_detail/rating_policy_tip.dart';
import '../widgets/rating_detail/rating_report_sheet.dart';
import '../widgets/rating_detail/rating_write_bar.dart';
import '../widgets/rating_detail/rating_input_sheet.dart';
import 'admin_teacher_governance_screen.dart';
import '../theme/app_theme_tokens.dart';
import '../theme/app_colors.dart';
import '../widgets/app_card.dart';
import 'package:shenliyuan/theme/app_haptics.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class TeacherDetailScreen extends StatefulWidget {
  final int teacherId;
  final String teacherName;
  final int redirectCount;

  const TeacherDetailScreen({
    super.key,
    required this.teacherId,
    required this.teacherName,
    this.redirectCount = 0,
  });

  @override
  State<TeacherDetailScreen> createState() => _TeacherDetailScreenState();
}

class _TeacherDetailScreenState extends State<TeacherDetailScreen> {
  bool _didChange = false;
  bool _isDeletingRating = false;
  bool _hasRedirected = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<TeacherProvider>().loadTeacherDetail(widget.teacherId);
    });
  }

  void _handleMergedRedirect(Teacher teacher) {
    if (_hasRedirected) return;
    final keeperId = teacher.mergedIntoId;
    if (keeperId == null || keeperId == widget.teacherId) return;
    if (widget.redirectCount >= 3) return;

    _hasRedirected = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppFeedback.success('该教师资料已合并，正在跳转到最新资料', context: context);
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => TeacherDetailScreen(
            teacherId: keeperId,
            teacherName: teacher.mergedIntoName.isNotEmpty
                ? teacher.mergedIntoName
                : teacher.name,
            redirectCount: widget.redirectCount + 1,
          ),
        ),
      );
    });
  }

  Future<void> _deleteTeacher(BuildContext context) async {
    final dio = context.read<AuthProvider>().dio;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除教师「${widget.teacherName}」吗？此操作不可撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.dangerFill),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await dio.delete('/teachers/${widget.teacherId}/reject');
      if (mounted) {
        messenger.showSnackBar(const SnackBar(content: Text('教师已删除')));
        navigator.pop(true);
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text('删除失败: $e')));
      }
    }
  }

  bool _isOwnRating(TeacherRating rating) {
    final userId = context.read<AuthProvider>().user?.id;
    return userId != null && userId == rating.userId;
  }

  Future<void> _confirmDeleteRating(TeacherRating rating) async {
    if (!_isOwnRating(rating) || _isDeletingRating) return;

    final provider = context.read<TeacherProvider>();
    final messenger = ScaffoldMessenger.of(context);

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Text('删除评价'),
        content: const Text('确定删除自己的这条评价吗？删除后评分会重新计算。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('删除', style: TextStyle(color: AppThemeTokens.of(context).error)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isDeletingRating = true);
    final ok = await provider.deleteRating(rating.id, widget.teacherId);
    if (!mounted) return;

    setState(() {
      _isDeletingRating = false;
      if (ok) {
        _didChange = true;
      }
    });

    messenger.showSnackBar(
      SnackBar(content: Text(ok ? '评价已删除' : '删除失败，请稍后再试')),
    );
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeProvider = context.watch<ThemeProvider>();
    final accent = RankingTokens.teacherAccent(isDark);

    return PopScope(
      canPop: themeProvider.predictiveBack,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        Navigator.pop(context, _didChange);
      },
      child: Scaffold(
        backgroundColor:
            AppPageBackground.color(context, RankingTokens.pageBg(isDark)),
        extendBodyBehindAppBar: false,
        appBar: FadingAppBar(child: AppBar(
          systemOverlayStyle: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
          ),
          centerTitle: true,
          titleTextStyle: TextStyle(
            color: RankingTokens.titleColor(isDark),
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
          iconTheme: IconThemeData(color: RankingTokens.titleColor(isDark)),
          leading: IconButton(
            icon: const BackButtonIcon(),
            onPressed: () => Navigator.pop(context, _didChange),
          ),
          title: const Text('教师评价'),
          backgroundColor:
              AppPageBackground.color(context, RankingTokens.pageBg(isDark)),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          actions: [
            if (context.watch<AuthProvider>().user?.isAdmin == true)
              GlassCapsuleActions(children: [AppPopupMenuButton<String>(
                icon: Icon(
                  AppIcons.more,
                  color: RankingTokens.titleColor(isDark),
                ),
                onSelected: (value) async {
                  if (value == 'merge') {
                    await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AdminTeacherGovernanceScreen(
                          initialTeacherId: widget.teacherId,
                          initialTeacherName: widget.teacherName,
                          initialTab: 1,
                        ),
                      ),
                    );
                    if (!context.mounted) return;
                    _didChange = true;
                    context
                        .read<TeacherProvider>()
                        .loadTeacherDetail(widget.teacherId, force: true);
                  } else if (value == 'delete') {
                    _deleteTeacher(context);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'merge',
                    child: Row(
                      children: [
                        Icon(AppIcons.merge, size: 18),
                        SizedBox(width: 8),
                        Text('合并此教师'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(AppIcons.trash,
                            size: 18, color: AppThemeTokens.of(context).error),
                        const SizedBox(width: 8),
                        Text('删除教师', style: TextStyle(color: AppThemeTokens.of(context).error)),
                      ],
                    ),
                  ),
                ],
              )]),
          ],
        )),
        body: Consumer<TeacherProvider>(
          builder: (context, provider, _) {
            final detail = provider.detailOf(widget.teacherId);
            if (detail.isLoading && detail.teacher == null) {
              return const Center(child: CircularProgressIndicator());
            }

            final teacher = detail.teacher;
            if (teacher == null) {
              return Center(
                child: AppContentSurface.reading(
                    child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(detail.errorMessage ?? '教师信息加载失败'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () {
                        provider.loadTeacherDetail(
                          widget.teacherId,
                          force: true,
                        );
                      },
                      child: const Text('重新加载'),
                    ),
                  ],
                )),
              );
            }

            if (teacher.isMerged && teacher.mergedIntoId != null) {
              if (widget.redirectCount >= 3) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(AppIcons.info,
                            size: 48, color: AppThemeTokens.of(context).warning),
                        const SizedBox(height: 16),
                        Text(
                          '该教师资料已合并至「${teacher.mergedIntoName.isNotEmpty ? teacher.mergedIntoName : '目标教师'}」，但重定向层级过多，已停止跳转。',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                );
              }
              _handleMergedRedirect(teacher);
              return const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 16),
                    Text('该教师资料已合并，正在跳转到最新资料...'),
                  ],
                ),
              );
            }

            return Column(
              children: [
                Expanded(
                    child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                  children: [
                    RatingSubjectHeader(
                      title: teacher.name,
                      subtitle: teacher.course,
                    ),
                    const SizedBox(height: 8),
                    RatingScorePanel(
                      averageStar: detail.averageStar,
                      ratingCount: detail.ratingCount,
                      starCounts: detail.starCounts,
                      accentOverride: accent,
                    ),
                    const SizedBox(height: 10),
                    if (detail.myRating != null) ...[
                      MyRatingCard(
                        currentStar: detail.myRating!.star,
                        currentComment: detail.myRating!.comment,
                        isDeleting: _isDeletingRating,
                        accentOverride: accent,
                        onEdit: () {
                          showRatingInputSheet(
                            context: context,
                            initialStar: detail.myRating!.star,
                            initialComment: detail.myRating!.comment,
                            title: '修改评价',
                            maxCommentLength: 200,
                            accentOverride: accent,
                            onSubmit: (star, comment) async {
                              final ok = await provider.rateTeacher(
                                  widget.teacherId, star, comment);
                              if (ok) {
                                _didChange = true;
                                if (context.mounted) {
                                  AppFeedback.success('评价修改成功', context: context);
                                }
                              }
                              return ok;
                            },
                          );
                        },
                        onDelete: () => _confirmDeleteRating(detail.myRating!),
                      ),
                      const SizedBox(height: 10),
                    ],
                    _buildRatingSection(provider, detail, isDark, accent),
                  ],
                )),
                RatingWriteBar(
                  onPressed: () {
                    if (!context.read<AuthProvider>().isLoggedIn) {
                      AppFeedback.info('请先登录后评价', context: context);
                      return;
                    }
                    showRatingInputSheet(
                      context: context,
                      initialStar: detail.myRating?.star ?? 0,
                      initialComment: detail.myRating?.comment ?? '',
                      title: detail.myRating == null ? '写评价' : '修改评价',
                      maxCommentLength: 200,
                      accentOverride: accent,
                      onSubmit: (star, comment) async {
                        final ok = await provider.rateTeacher(
                            widget.teacherId, star, comment);
                        if (ok) {
                          _didChange = true;
                          if (context.mounted) {
                            AppHaptics.success();
                            AppFeedback.success('评价成功', context: context);
                          }
                        }
                        return ok;
                      },
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildRatingSection(
    TeacherProvider provider,
    TeacherDetailState detail,
    bool isDark,
    Color accent,
  ) {
    return Padding(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
            child: Text.rich(
              TextSpan(
                text: '评价',
                children: [
                  TextSpan(
                    text: '  ${detail.ratingCount} 条',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      color: RankingTokens.subColor(isDark),
                    ),
                  ),
                ],
              ),
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: RankingTokens.titleColor(isDark),
              ),
            ),
          ),
          const RatingPolicyTip(
            text: '请只评价课堂体验，避免人身攻击和隐私信息。',
          ),
          if (detail.ratings.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 20, bottom: 20),
              child: Center(
                child: AppContentSurface.reading(
                    child: Text(
                  '还没有同学评价',
                  style: TextStyle(
                    fontSize: 13,
                    color: RankingTokens.subColor(isDark),
                  ),
                )),
              ),
            )
          else
            Column(
              children: [
                for (final (index, r) in detail.ratings.indexed)
                  GroupedListRow(
                    first: index == 0,
                    last: index == detail.ratings.length - 1,
                    child: RatingItemCard(
                      userName: r.userName,
                      userAvatar: r.userAvatar,
                      comment: r.comment,
                      star: r.star,
                      isOwn: _isOwnRating(r),
                      createdAt: r.createdAt,
                      updatedAt: r.updatedAt,
                      helpfulCount: r.helpfulCount,
                      unhelpfulCount: r.unhelpfulCount,
                      myVote: r.myVote,
                      onHelpful: () =>
                          provider.voteRating(r.id, widget.teacherId, 'up'),
                      onUnhelpful: () =>
                          provider.voteRating(r.id, widget.teacherId, 'down'),
                      onReport: () {
                        showRatingReportSheet(
                          context: context,
                          targetType: 'teacher_rating',
                          targetId: r.id,
                          onSubmit: (code, desc) async {
                            final success = await provider.reportRating(
                              r.id,
                              widget.teacherId,
                              code,
                              desc,
                            );
                            if (success && mounted) {
                              AppHaptics.success();
                              AppFeedback.success('举报已提交，我们会尽快处理', context: context);
                            } else if (!success && mounted) {
                              AppFeedback.error('举报失败或已提交过', context: context);
                            }
                            return success;
                          },
                        );
                      },
                      onEdit: _isOwnRating(r)
                          ? () {
                              showRatingInputSheet(
                                context: context,
                                initialStar: r.star,
                                initialComment: r.comment,
                                title: '修改评价',
                                maxCommentLength: 200,
                                accentOverride: accent,
                                onSubmit: (star, comment) async {
                                  final ok = await provider.rateTeacher(
                                      widget.teacherId, star, comment);
                                  if (ok) {
                                    _didChange = true;
                                  }
                                  return ok;
                                },
                              );
                            }
                          : null,
                      onDelete: _isOwnRating(r)
                          ? () => _confirmDeleteRating(r)
                          : null,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
