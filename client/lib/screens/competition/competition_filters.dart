part of 'competition_center_screen.dart';

class _CompetitionFilterResult {
  final String? categorySlug;
  final Set<String> recommendations;
  final Set<String> recognitions;
  final Set<String> sources;

  const _CompetitionFilterResult({
    required this.categorySlug,
    required this.recommendations,
    required this.recognitions,
    required this.sources,
  });
}

class _CompetitionFilterSheet extends StatefulWidget {
  final List<CompetitionCategory> categories;
  final String? categorySlug;
  final Set<String> recommendations;
  final Set<String> recognitions;
  final Set<String> sources;
  final bool showRecommendations;

  const _CompetitionFilterSheet({
    required this.categories,
    required this.categorySlug,
    required this.recommendations,
    required this.recognitions,
    required this.sources,
    required this.showRecommendations,
  });

  @override
  State<_CompetitionFilterSheet> createState() =>
      _CompetitionFilterSheetState();
}

class _CompetitionFilterSheetState extends State<_CompetitionFilterSheet> {
  String? _categorySlug;
  late Set<String> _recommendations;
  late Set<String> _recognitions;
  late Set<String> _sources;

  @override
  void initState() {
    super.initState();
    _categorySlug = widget.categorySlug;
    _recommendations = {...widget.recommendations};
    _recognitions = {...widget.recognitions};
    _sources = {...widget.sources};
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (context, scrollController) {
        return AppCardSurface(
          decoration: BoxDecoration(
            color: CompetitionUiTokens.pageBg(isDark),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              const AppSheetHandle(),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '筛选比赛',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          color: CompetitionUiTokens.titleColor(isDark),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _categorySlug = null;
                        _recommendations.clear();
                        _recognitions.clear();
                        _sources.clear();
                      }),
                      child: const Text('重置'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                  children: [
                    _sheetSection('比赛领域'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _choiceChip(
                          '全部',
                          _categorySlug == null,
                          () => setState(() => _categorySlug = null),
                        ),
                        ...widget.categories.map(
                          (c) => _choiceChip(
                            c.name,
                            _categorySlug == c.slug,
                            () => setState(() => _categorySlug = c.slug),
                          ),
                        ),
                      ],
                    ),
                    if (widget.showRecommendations)
                      _sheetMulti(
                          '推荐程度',
                          {
                            'S': 'S强烈推荐',
                            'A': 'A推荐',
                            'B': 'B可参加',
                            'C': 'C兴趣',
                          },
                          _recommendations),
                    _sheetMulti(
                        '学校认定',
                        {
                          'recognized': '已认定',
                          'not_recognized': '未认定',
                          'pending': '待确认',
                          'unknown': '未知',
                        },
                        _recognitions),
                    _sheetMulti(
                        '来源类型',
                        {
                          'school_catalog': '学校目录',
                          'enterprise': '企业赛事',
                          'college_notice': '学院通知',
                          'industry_association': '行业协会',
                          'platform': '平台赛事',
                          'admin_manual': '管理员精选',
                          'ai_import': 'AI导入',
                        },
                        _sources),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                  child: FilledButton(
                    onPressed: () => Navigator.pop(
                      context,
                      _CompetitionFilterResult(
                        categorySlug: _categorySlug,
                        recommendations: {..._recommendations},
                        recognitions: {..._recognitions},
                        sources: {..._sources},
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: AppColors.brandFill(isDark),
                      foregroundColor: Colors.white,
                    ),
                    child: const Text('查看结果'),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sheetSection(String title) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Text(
      title,
      style: TextStyle(
        color: CompetitionUiTokens.titleColor(isDark),
        fontSize: 15,
        fontWeight: FontWeight.w700,
      ),
    );
  }

  Widget _sheetMulti(
    String title,
    Map<String, String> options,
    Set<String> set,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sheetSection(title),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: options.entries
                .map(
                  (entry) => _choiceChip(
                    entry.value,
                    set.contains(entry.key),
                    () => setState(() {
                      set.contains(entry.key)
                          ? set.remove(entry.key)
                          : set.add(entry.key);
                    }),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }

  Widget _choiceChip(String label, bool selected, VoidCallback onTap) =>
      AppChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
      );
}
