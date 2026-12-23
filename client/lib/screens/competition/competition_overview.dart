part of 'competition_center_screen.dart';

extension _CompetitionOverview on _CompetitionCenterScreenState {
  Widget _buildStatBand(
    bool isDark,
    List<(String, String, VoidCallback?)> items,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CompetitionUiTokens.pagePadding,
        0,
        CompetitionUiTokens.pagePadding,
        14,
      ),
      child: AppCardSurface(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: CompetitionUiTokens.cardDecoration(isDark),
        child: Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              Expanded(
                child: InkWell(
                  onTap: items[i].$3,
                  borderRadius: BorderRadius.circular(8),
                  child: Column(
                    children: [
                      Text(
                        items[i].$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: items[i].$2.length > 4 ? 14 : 18,
                          fontWeight: FontWeight.w900,
                          color: CompetitionUiTokens.titleColor(isDark),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        items[i].$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: CompetitionUiTokens.subColor(isDark),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (i != items.length - 1)
                Container(
                  width: 1,
                  height: 30,
                  color: CompetitionUiTokens.borderColor(isDark),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStudentFocusTabs(bool isDark) {
    final isLoggedIn = context.watch<AuthProvider>().isLoggedIn;
    final tabs = [
      ('all', '全部'),
      if (BetaReleasePolicy.competitionCandidateMatching && isLoggedIn)
        ('fit', '适合我'),
      ('deadline', '临近截止'),
      ('recognized', '学校认定'),
      ('pending', '时间待核实'),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CompetitionUiTokens.pagePadding,
        0,
        CompetitionUiTokens.pagePadding,
        14,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var index = 0; index < tabs.length; index++) ...[
              SizedBox(
                height: 34,
                child: AppChoiceChip(
                  label: Text(tabs[index].$2),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 7),
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  visualDensity: const VisualDensity(vertical: -2),
                  selected: _model._studentFocusFilter == tabs[index].$1,
                  onSelected: (_) {
                    // 进入「适合我」即开始一次新的浏览会话：曝光按会话去重，
                    // 换会话重新计数，避免同一用户跨天浏览被永久去重。
                    if (tabs[index].$1 == 'fit') {
                      _model._signals.startSession();
                      unawaited(
                        _model._signals.recordFitTabExposure(
                          algorithmVersion: _model._candidateAlgorithmVersion,
                        ),
                      );
                    }
                    _model._change(
                        () => _model._studentFocusFilter = tabs[index].$1);
                    _model._loadEvents(reset: true);
                  },
                  selectedColor: CompetitionUiTokens.accent(isDark),
                  backgroundColor: CompetitionUiTokens.cardBg(isDark),
                  side: BorderSide(
                    color: _model._studentFocusFilter == tabs[index].$1
                        ? CompetitionUiTokens.accent(isDark)
                        : CompetitionUiTokens.borderColor(isDark),
                  ),
                  labelStyle: TextStyle(
                    color: _model._studentFocusFilter == tabs[index].$1
                        ? Colors.white
                        : CompetitionUiTokens.titleColor(isDark),
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                  showCheckmark: false,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              if (index != tabs.length - 1) const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }

  /// 候选提示区只在「有内容可解释」时出现：空结果与服务不可用由空态承担说明与引导，
  /// 否则同一屏会出现两套措辞相近的解释和两个重复的按钮。
  bool get _showCandidateNotice =>
      _model._studentFocusFilter == 'fit' && _model._events.isNotEmpty;

  /// 候选提示区的四态：服务不可用 / 画像未就绪 / 有结果 / 零结果。
  ///
  /// 四态共用同一块 surface，是为了让「有没有解释」不再取决于是否有数据：
  /// 旧实现在零结果与未就绪时都不给任何说明，用户只能看到一个空列表。
  Widget _buildCandidateNotice(bool isDark) {
    final String title;
    final String message;
    final String actionText;
    final VoidCallback onActionTap;
    final bool warning;

    if (_model._candidateUnavailable) {
      warning = true;
      title = '匹配服务暂不可用';
      message = '可以先浏览全部比赛，稍后回到「适合我」重试';
      actionText = '查看全部';
      onActionTap = _model._switchToAllEvents;
    } else if (!_model._profileReady) {
      warning = false;
      title = '登记教务配置并补齐竞赛资料';
      final missing = _model._candidateMissingFields
          .map(_profileFieldLabel)
          .where((label) => label.isNotEmpty)
          .toList();
      message = missing.isEmpty
          ? '请登记教务配置，并确认入学年份、学院和专业。'
          : '还需要：${missing.join('、')}。竞赛画像只用于资格和方向匹配。';
      actionText = _model._candidateMissingFields.any(
        (field) =>
            field == 'entry_year' || field == 'college' || field == 'major',
      )
          ? '填写匹配画像'
          : '去配置教务';
      onActionTap = _openMissingCompetitionPrerequisite;
    } else if (_model._eventTotal > 0) {
      warning = false;
      title = '根据专业、资格和目标筛出 ${_model._eventTotal} 项候选';
      message = '当前为候选解释，不代表获奖概率';
      actionText = '查看依据';
      onActionTap = _openCandidateBasis;
    } else {
      warning = false;
      title = '暂未找到匹配的比赛';
      message = _model._candidateReasonCode == 'cluster_unmapped'
          ? '你的专业还没有匹配口径，可以手动指定专业方向'
          : '可以补充偏好，或放宽筛选条件再看看';
      actionText = '去设置偏好';
      onActionTap = () => unawaited(_openPreference());
    }

    final accent = warning
        ? CompetitionUiTokens.warningColor(isDark)
        : CompetitionUiTokens.accent(isDark);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CompetitionUiTokens.pagePadding,
        0,
        CompetitionUiTokens.pagePadding,
        14,
      ),
      child: AppCardSurface(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(
          color: warning
              ? CompetitionUiTokens.warningSoft(isDark)
              : CompetitionUiTokens.accentSoft(isDark),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
              warning
                  ? Icons.cloud_off_outlined
                  : (_model._profileReady
                      ? Icons.auto_awesome_outlined
                      : Icons.badge_outlined),
              size: 18,
              color: accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: CompetitionUiTokens.titleColor(isDark),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    message,
                    style: TextStyle(
                      fontSize: 12,
                      color: CompetitionUiTokens.subColor(isDark),
                    ),
                  ),
                ],
              ),
            ),
            TextButton(onPressed: onActionTap, child: Text(actionText)),
          ],
        ),
      ),
    );
  }

  /// 画像未就绪的字段码转成用户看得懂的说法。未知字段码直接不显示，
  /// 宁可少说一句，也不要把内部字段名甩给用户。
  String _profileFieldLabel(String field) {
    switch (field) {
      case 'entry_year':
        return '入学年份';
      case 'college':
        return '学院';
      case 'major':
        return '专业';
      case 'academic_identity':
        return '教务配置';
      default:
        return '';
    }
  }
}
