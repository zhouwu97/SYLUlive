import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../app_card.dart';
import '../glass_container.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class ExamPaperToolbar extends StatelessWidget {
  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;
  final String academicYear;
  final String semester;
  final String examType;
  final String sort;
  final List<String> academicYears;
  final ValueChanged<String> onAcademicYearChanged;
  final ValueChanged<String> onSemesterChanged;
  final ValueChanged<String> onExamTypeChanged;
  final ValueChanged<String> onSortChanged;
  final int total;
  final int activeFilterCount;
  final VoidCallback onClearSearch;
  final VoidCallback onClearFilters;

  const ExamPaperToolbar({
    super.key,
    required this.searchController,
    required this.onSearchChanged,
    required this.academicYear,
    required this.semester,
    required this.examType,
    required this.sort,
    required this.academicYears,
    required this.onAcademicYearChanged,
    required this.onSemesterChanged,
    required this.onExamTypeChanged,
    required this.onSortChanged,
    required this.total,
    required this.activeFilterCount,
    required this.onClearSearch,
    required this.onClearFilters,
  });

  Widget _buildFilters(BuildContext context) {
    final academicYearItems = <String, String>{
      '': '全部学年',
      for (final year in academicYears) year: year,
    };

    final filters = [
      _CompactDropdown(
        value: academicYear,
        items: academicYearItems,
        onChanged: onAcademicYearChanged,
        menuMaxHeight: kMinInteractiveDimension * 4,
      ),
      _CompactDropdown(
        value: semester,
        items: const {
          '': '全部学期',
          'first': '第一学期',
          'second': '第二学期',
          'other': '其他',
        },
        onChanged: onSemesterChanged,
      ),
      _CompactDropdown(
        value: examType,
        items: const {
          '': '全部类型',
          'midterm': '期中',
          'final': '期末',
          'makeup': '补考',
          'retake': '重修',
          'other': '其他',
        },
        onChanged: onExamTypeChanged,
      ),
      _CompactDropdown(
        value: sort,
        items: const {
          'latest': '最新',
          'downloads': '下载最多',
        },
        onChanged: onSortChanged,
      ),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          for (final filter in filters)
            Padding(padding: const EdgeInsets.only(right: 8), child: filter),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final countStyle = TextStyle(fontSize: 13, color: tokens.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: GlassContainer(
            borderRadius: 22,
            blur: 10,
            showHighlight: false,
            child: TextField(
              controller: searchController,
              onChanged: onSearchChanged,
              textInputAction: TextInputAction.search,
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
                prefixIconConstraints:
                    const BoxConstraints(minWidth: 44, minHeight: 44),
                hintText: '搜索课程名或关键词',
                prefixIcon: const Icon(AppIcons.search, size: 20),
                suffixIcon: searchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除搜索',
                        onPressed: onClearSearch,
                        icon: const Icon(AppIcons.close, size: 18),
                      ),
              ),
            ),
          ),
        ),
        _buildFilters(context),
        SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.only(left: 20, right: 12),
            child: Row(
              children: [
                Expanded(child: Text('共 $total 份试卷', style: countStyle)),
                if (activeFilterCount > 0)
                  TextButton(
                    onPressed: onClearFilters,
                    child: Text('清除筛选（$activeFilterCount）'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CompactDropdown extends StatelessWidget {
  final String value;
  final Map<String, String> items;
  final ValueChanged<String> onChanged;
  final double? menuMaxHeight;

  const _CompactDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
    this.menuMaxHeight,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    // 第一项是默认值，选了别的就用墨色标出来。
    final active = value != items.keys.first;
    final foreground = active ? tokens.card : tokens.textPrimary;
    return AppCardSurface(
      decoration: BoxDecoration(
        color: active ? tokens.textPrimary : tokens.card,
        borderRadius: BorderRadius.circular(18),
      ),
      child: SizedBox(
        height: 36,
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: value,
            isDense: true,
            menuMaxHeight: menuMaxHeight,
            padding: const EdgeInsets.only(left: 14, right: 8),
            borderRadius: BorderRadius.circular(16),
            iconEnabledColor: foreground,
            icon: const Icon(AppIcons.down, size: 20),
            style: TextStyle(
              fontSize: 14,
              fontFamily: DefaultTextStyle.of(context).style.fontFamily,
              color: tokens.textPrimary,
            ),
            // 全部用当前项占位，胶囊宽度就跟着所选文字走。
            selectedItemBuilder: (_) => [
              for (final _ in items.entries)
                Center(
                  child: Text(
                    items[value] ?? value,
                    style: TextStyle(
                      color: foreground,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
            ],
            items: [
              for (final entry in items.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (next) {
              if (next != null) onChanged(next);
            },
          ),
        ),
      ),
    );
  }
}
