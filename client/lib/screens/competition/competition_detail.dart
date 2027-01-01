part of 'competition_center_screen.dart';

class CompetitionDetailScreen extends StatefulWidget {
  final int eventId;
  const CompetitionDetailScreen({super.key, required this.eventId});

  @override
  State<CompetitionDetailScreen> createState() =>
      _CompetitionDetailScreenState();
}

class _CompetitionDetailScreenState extends State<CompetitionDetailScreen> {
  late final _EventDetailController _model;
  @override
  void initState() {
    super.initState();
    _model = _EventDetailController(_repository(context), widget.eventId)
      ..addListener(_refresh)
      .._load();
  }

  void _refresh() => setState(() {});
  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _addToPlan(CompetitionEvent event) async {
    try {
      await _model.repository.copyToCalendar(event.id);
      if (!mounted) return;
      DomainChangeBus.instance.emit(DomainChange.competitionPlan);
      AppFeedback.showSnackBar(context, '已加入我的计划');
    } on DioException catch (e) {
      if (!mounted) return;
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(e, fallback: '加入失败，请先登录'),
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final event = _model._event;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = CompetitionUiTokens.pageBg(isDark);
    final titleColor = CompetitionUiTokens.titleColor(isDark);

    return Scaffold(
      backgroundColor: AppPageBackground.color(context, pageBg),
      appBar: FadingAppBar(child: AppBar(
        backgroundColor: AppPageBackground.color(context, pageBg),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        foregroundColor: titleColor,
        title: Text('比赛详情', style: TextStyle(color: titleColor)),
      )),
      body: _model._loading
          ? Center(
              child: CircularProgressIndicator(
                color: CompetitionUiTokens.accent(isDark),
              ),
            )
          : _model._error != null
              ? ListView(
                  padding: const EdgeInsets.only(top: 24),
                  children: [
                    CompetitionEmptyState(
                      title: '比赛详情加载失败',
                      message: _model._error!,
                      primaryText: '重试',
                      onPrimaryTap: _model._load,
                      secondaryText: '返回',
                      onSecondaryTap: () => Navigator.maybePop(context),
                    ),
                  ],
                )
              : event == null
                  ? Center(
                      child: AppContentSurface.reading(
                          child: Text(
                        '比赛不存在',
                        style: TextStyle(
                            color: CompetitionUiTokens.subColor(isDark)),
                      )),
                    )
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        _detailCard(
                          isDark: isDark,
                          children: [
                            Text(
                              event.title,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: titleColor,
                                height: 1.25,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                if (BetaReleasePolicy
                                    .competitionRecommendations)
                                  _detailChip(
                                      '${event.recommendationLevel}推荐', isDark),
                                _detailChip(
                                  event.primaryCategory?.name ?? '未分类',
                                  isDark,
                                ),
                                _detailChip(
                                    _competitionTimeStateLabel(event), isDark),
                              ],
                            ),
                            if (BetaReleasePolicy.competitionRecommendations &&
                                event.recommendationReason.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Text(
                                event.recommendationReason,
                                style: TextStyle(
                                  color: CompetitionUiTokens.subColor(isDark),
                                  height: 1.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                        _detailCard(
                          title: '时间安排',
                          isDark: isDark,
                          children: [
                            _detailInfo(
                              '报名安排',
                              competitionRegistrationText(event),
                              isDark,
                            ),
                            _detailInfo('比赛时间', competitionEventTimeText(event),
                                isDark),
                            _detailInfo(
                              '时间状态',
                              _competitionTimeStateLabel(event),
                              isDark,
                            ),
                            _detailInfo(
                                '时间精度', event.timePrecisionLabel, isDark),
                            _detailInfo('时间说明', event.timeNote, isDark),
                          ],
                        ),
                        _detailCard(
                          title: '报名通知与资料',
                          isDark: isDark,
                          children: [
                            CompetitionRegistrationResources(event: event),
                          ],
                        ),
                        _detailCard(
                          title: '参赛信息',
                          isDark: isDark,
                          children: [
                            _detailInfo(
                              '学校认定',
                              competitionRecognitionLabel(
                                event.schoolRecognitionStatus,
                              ),
                              isDark,
                            ),
                            _detailInfo(
                                '学校等级', event.schoolRecognitionGrade, isDark),
                            if (BetaReleasePolicy
                                .competitionRecommendations) ...[
                              _detailInfo(
                                  '推荐等级', event.recommendationLevel, isDark),
                              _detailInfo(
                                  '推荐理由', event.recommendationReason, isDark),
                            ],
                            _detailInfo(
                              '适合对象',
                              event.targetAudience.trim().isEmpty
                                  ? '适用对象待确认'
                                  : event.targetAudience,
                              isDark,
                            ),
                            _detailInfo('年级参考',
                                event.eligibleEntryYears.join('、'), isDark),
                            _detailInfo('学院参考',
                                event.eligibleColleges.join('、'), isDark),
                            _detailInfo(
                                '专业参考', event.eligibleMajors.join('、'), isDark),
                            _detailInfo(
                              '资格说明',
                              '以上为目录适配参考，具体报名资格以当届通知为准；未录入不代表不限。',
                              isDark,
                            ),
                            _detailInfo(
                              '参赛形式',
                              competitionParticipationLabel(
                                  event.participationType),
                              isDark,
                            ),
                            _detailInfo(
                                '参赛人数', competitionTeamSizeText(event), isDark),
                          ],
                        ),
                        _detailCard(
                          title: '基本信息',
                          isDark: isDark,
                          children: [
                            _detailInfo(
                              '主办方',
                              event.organizer.trim().isEmpty
                                  ? '主办信息待补充'
                                  : event.organizer,
                              isDark,
                            ),
                            _detailInfo('主办单位', event.hostUnit, isDark),
                            _detailInfo('承办单位',
                                _model._rawValue('undertake_unit'), isDark),
                            _detailInfo(
                                '比赛级别',
                                competitionLevelLabel(event.competitionLevel),
                                isDark),
                            _detailInfo(
                              '地点',
                              event.isOnline
                                  ? '线上'
                                  : event.location.trim().isEmpty
                                      ? '比赛地点待确认'
                                      : event.location,
                              isDark,
                            ),
                          ],
                        ),
                        _detailCard(
                          title: '比赛说明',
                          isDark: isDark,
                          children: [
                            Text(
                              event.description.trim().isNotEmpty
                                  ? event.description.trim()
                                  : event.summary.trim().isNotEmpty
                                      ? event.summary.trim()
                                      : '比赛内容、作品要求与评审规则待补充，请以当届通知及附件为准。',
                              style: TextStyle(height: 1.6, color: titleColor),
                            ),
                          ],
                        ),
                        _detailCard(
                          title: '信息来源',
                          isDark: isDark,
                          children: [
                            _detailInfo(
                                '来源类型',
                                competitionSourceLabel(event.sourceChannel),
                                isDark),
                            _detailInfo('来源说明', event.sourceNote, isDark),
                            _detailInfo(
                                '核验说明',
                                _model._rawValue('evidence_summary_public'),
                                isDark),
                            _detailInfo(
                              '最近更新',
                              event.updatedAt == null
                                  ? '更新时间未提供'
                                  : competitionDateText(event.updatedAt!),
                              isDark,
                            ),
                            _detailInfo(
                                '更新说明', '更新时间仅表示目录更新，不代表当届信息已核验。', isDark),
                          ],
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: () => _addToPlan(event),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.brandFill(isDark),
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(AppIcons.plus),
                          label: const Text('加入我的计划'),
                        ),
                      ],
                    ),
    );
  }
}

Widget _detailCard({
  String? title,
  required bool isDark,
  required List<Widget> children,
}) {
  return AppCardSurface(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: CompetitionUiTokens.cardDecoration(isDark),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ...[
          Text(
            title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: CompetitionUiTokens.titleColor(isDark),
            ),
          ),
          const SizedBox(height: 10),
        ],
        ...children,
      ],
    ),
  );
}

Widget _detailChip(String label, bool isDark) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(
      color: CompetitionUiTokens.accentSoft(isDark),
      borderRadius: BorderRadius.circular(CompetitionUiTokens.chipRadius),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: CompetitionUiTokens.accent(isDark),
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

Widget _detailInfo(String label, String value, bool isDark) {
  if (value.trim().isEmpty) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 74,
          child: Text(
            label,
            style: TextStyle(
              color: CompetitionUiTokens.subColor(isDark),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              color: CompetitionUiTokens.titleColor(isDark),
              fontSize: 13,
              height: 1.4,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}
