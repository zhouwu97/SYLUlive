import 'package:flutter/material.dart';

import '../settings/campus_segmented_control.dart';

enum GradeCenterSection { term, overview }

class GradeCenterSectionTabs extends StatelessWidget {
  final GradeCenterSection selected;
  final ValueChanged<GradeCenterSection> onChanged;

  const GradeCenterSectionTabs({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: CampusSegmentedControl<GradeCenterSection>(
          key: const ValueKey('grade_section_tabs'),
          items: const [
            CampusSegmentItem(value: GradeCenterSection.term, label: '学期成绩'),
            CampusSegmentItem(
                value: GradeCenterSection.overview, label: '学业总览'),
          ],
          selectedValue: selected,
          onSelectionChanged: onChanged,
        ),
      );
}
