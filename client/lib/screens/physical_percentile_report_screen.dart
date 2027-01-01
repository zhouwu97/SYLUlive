import 'package:flutter/material.dart';

import '../widgets/settings/campus_segmented_control.dart';
import '../widgets/app_page_background.dart';
import '../features/physical/physical_percentile_models.dart';
import '../features/physical/physical_percentile_service.dart';
import '../theme/app_colors.dart';
import '../widgets/app_card.dart';
import '../theme/app_theme_tokens.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class PhysicalPercentileReportScreen extends StatefulWidget {
  final List<PhysicalRawScore> scores;
  final PhysicalGender gender;
  final PhysicalPercentileService? serviceOverride;

  const PhysicalPercentileReportScreen({
    super.key,
    required this.scores,
    required this.gender,
    this.serviceOverride,
  });

  @override
  State<PhysicalPercentileReportScreen> createState() =>
      _PhysicalPercentileReportScreenState();
}

class _PhysicalPercentileReportScreenState
    extends State<PhysicalPercentileReportScreen> {
  PhysicalCompareGroup _group = PhysicalCompareGroup.all;
  late final Future<PhysicalPercentileService> _serviceFuture;

  @override
  void initState() {
    super.initState();
    _serviceFuture = widget.serviceOverride != null
        ? Future.value(widget.serviceOverride)
        : PhysicalPercentileService.loadFromAsset();
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: AppPageBackground.color(
          context,
          isDark
              ? AppColors.surfacePrimaryDark
              : AppColors.surfacePrimaryLight),
      appBar: FadingAppBar(child: AppBar(
        title: const Text('超越了多少大学生'),
        backgroundColor: AppPageBackground.color(
            context,
            isDark
                ? AppColors.surfacePrimaryDark
                : AppColors.surfacePrimaryLight),
        elevation: 0,
      )),
      body: FutureBuilder<PhysicalPercentileService>(
        future: _serviceFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Center(
              child: CircularProgressIndicator(
                  color: Theme.of(context).colorScheme.primary),
            );
          }
          if (snapshot.hasError || !snapshot.hasData) {
            return _buildErrorState(isDark);
          }

          final studentResults =
              PhysicalPercentileService.normalizeStudentResults(widget.scores);
          if (studentResults.isEmpty) {
            return _buildEmptyState(isDark);
          }

          final service = snapshot.data!;
          final effectiveGender = widget.gender == PhysicalGender.unknown
              ? PhysicalPercentileService.inferGenderFromMetricIds(
                  studentResults.map((result) => result.metricId),
                )
              : widget.gender;
          final report = service.buildSnapshot(
            studentResults: studentResults,
            group: _group,
            gender: effectiveGender,
          );

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildSummaryCard(report, isDark),
                  const SizedBox(height: 14),
                  _buildGroupSelector(),
                  const SizedBox(height: 18),
                  _buildHighlights(report, isDark),
                  const SizedBox(height: 18),
                  _buildSectionTitle('项目列表', isDark),
                  const SizedBox(height: 10),
                  _buildMetricList(report.sportMetrics, isDark),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSummaryCard(PhysicalReportSnapshot report, bool isDark) {
    final groupText = PhysicalPercentileService.groupLabel(_group);
    return _SurfaceCard(
      isDark: isDark,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppCardSurface(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.brandSurfaceDark
                      : AppColors.brandSurfaceLight,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  AppIcons.views,
                  color: Theme.of(context).colorScheme.primary,
                  size: 23,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '你的运动表现超过了$groupText ${report.sportAveragePercentile}% 的大学生',
                  style: TextStyle(
                    fontSize: 18,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                    color: isDark
                        ? AppColors.textPrimaryDark
                        : AppColors.textPrimaryLight,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: report.sportAveragePercentile / 100,
              minHeight: 8,
              backgroundColor:
                  isDark ? Colors.white12 : AppColors.brandSurfaceLight,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '娱乐参考结果，按匿名样本分布计算，不代表官方排名。',
            style: TextStyle(
              fontSize: 12,
              color: isDark
                  ? AppColors.textSecondaryDark
                  : AppColors.textSecondaryLight,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupSelector() {
    const groups = [
      PhysicalCompareGroup.all,
      PhysicalCompareGroup.male,
      PhysicalCompareGroup.female,
    ];
    return CampusSegmentedControl<PhysicalCompareGroup>(
      items: [
        for (final group in groups)
          CampusSegmentItem(
            value: group,
            label: PhysicalPercentileService.groupLabel(group),
          ),
      ],
      selectedValue: _group,
      onSelectionChanged: (group) => setState(() => _group = group),
    );
  }

  Widget _buildHighlights(PhysicalReportSnapshot report, bool isDark) {
    if (report.highlights.isEmpty) {
      return _SurfaceCard(
        isDark: isDark,
        child: Text(
          '暂无可展示亮点',
          style: TextStyle(
            color: isDark
                ? AppColors.textSecondaryDark
                : AppColors.textSecondaryLight,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle('亮点项目', isDark),
        const SizedBox(height: 10),
        _SurfaceCard(
          isDark: isDark,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Column(
            children: report.highlights
                .map((metric) => _HighlightRow(metric: metric, isDark: isDark))
                .toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionTitle(String text, bool isDark) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight,
      ),
    );
  }

  Widget _buildMetricList(List<PhysicalReportMetric> metrics, bool isDark) {
    if (metrics.isEmpty) {
      return _SurfaceCard(
        isDark: isDark,
        child: Text(
          '暂无可比项目',
          style: TextStyle(
            color: isDark
                ? AppColors.textSecondaryDark
                : AppColors.textSecondaryLight,
          ),
        ),
      );
    }

    return _SurfaceCard(
      isDark: isDark,
      padding: EdgeInsets.zero,
      child: Column(
        children: metrics.asMap().entries.map((entry) {
          return Column(
            children: [
              _MetricRow(metric: entry.value, isDark: isDark),
              if (entry.key < metrics.length - 1)
                const AppCardDivider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                ),
            ],
          );
        }).toList(),
      ),
    );
  }

  Widget _buildErrorState(bool isDark) {
    return Center(
      child: AppContentSurface.card(
          child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              AppIcons.offline,
              size: 46,
              color:
                  isDark ? AppColors.iconMutedDark : AppColors.textMutedLight,
            ),
            const SizedBox(height: 14),
            Text(
              '匿名统计数据暂时加载失败',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '原体测成绩查询不受影响，可以稍后再试。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
            ),
          ],
        ),
      )),
    );
  }

  Widget _buildEmptyState(bool isDark) {
    return Center(
      child: AppContentSurface.card(
          child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          '当前成绩里没有可用于对比的体测项目',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            color: isDark
                ? AppColors.textSecondaryDark
                : AppColors.textSecondaryLight,
          ),
        ),
      )),
    );
  }
}

class _HighlightRow extends StatelessWidget {
  final PhysicalReportMetric metric;
  final bool isDark;

  const _HighlightRow({
    required this.metric,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppColors.warning.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              AppIcons.starFill,
              size: 20,
              color: AppThemeTokens.of(context).warning,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              metric.metricInfo.label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
          ),
          Text(
            '超过 ${metric.comparison.percentile}%',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  final PhysicalReportMetric metric;
  final bool isDark;

  const _MetricRow({
    required this.metric,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final comparison = metric.comparison;
    final comparable = comparison.isComparable;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      metric.metricInfo.label,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: isDark
                            ? AppColors.textPrimaryDark
                            : AppColors.textPrimaryLight,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '成绩：${metric.studentResult.rawResult}',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? AppColors.textSecondaryDark
                            : AppColors.textSecondaryLight,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    comparable ? '超过 ${comparison.percentile}%' : '暂无可比样本',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: comparable
                          ? Theme.of(context).colorScheme.primary
                          : (isDark
                              ? AppColors.iconMutedDark
                              : AppColors.textMutedLight),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    comparable ? '样本 ${comparison.sampleSize}' : '样本 0',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark
                          ? AppColors.iconMutedDark
                          : AppColors.textMutedLight,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: comparable ? comparison.percentile / 100 : 0,
              minHeight: 6,
              backgroundColor:
                  isDark ? Colors.white10 : AppColors.brandSurfaceLight,
              color: comparable
                  ? Theme.of(context).colorScheme.primary
                  : (isDark ? Colors.white24 : AppColors.borderSubtleLight),
            ),
          ),
        ],
      ),
    );
  }
}

class _SurfaceCard extends StatelessWidget {
  final bool isDark;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const _SurfaceCard({
    required this.isDark,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    return AppCardSurface(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.surfaceSecondaryDark
            : AppColors.surfaceSecondaryLight,
        borderRadius: BorderRadius.circular(20),
      ),
      child: child,
    );
  }
}
