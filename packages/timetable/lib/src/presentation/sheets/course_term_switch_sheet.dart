import '../../theme/sheet_handle.dart';
import 'package:timetable/timetable_core.dart';
import 'package:timetable/timetable_theme.dart';
import 'package:flutter/material.dart';
import '../../theme/app_icons.dart';

class CourseTermSwitchSheet extends StatefulWidget {
  final CourseTerm currentTerm;
  final List<CourseTerm> terms;
  final bool customBackground;

  const CourseTermSwitchSheet({
    super.key,
    required this.currentTerm,
    required this.terms,
    this.customBackground = false,
  });

  static Future<CourseTerm?> show(
    BuildContext context, {
    required CourseTerm currentTerm,
    required List<CourseTerm> terms,
    bool customBackground = false,
  }) {
    return showTimetableSheet<CourseTerm>(
      context: context,
      isScrollControlled: true,
      builder: (_) => CourseTermSwitchSheet(
        currentTerm: currentTerm,
        terms: terms,
        customBackground: customBackground,
      ),
    );
  }

  @override
  State<CourseTermSwitchSheet> createState() => _CourseTermSwitchSheetState();
}

class _CourseTermSwitchSheetState extends State<CourseTermSwitchSheet> {
  late String _selectedYear;
  late int _selectedSemester;

  @override
  void initState() {
    super.initState();
    _selectedYear = widget.currentTerm.year;
    _selectedSemester = widget.currentTerm.semester;
  }

  @override
  Widget build(BuildContext context) {
    return TimetableSurface(
      followCardOpacity: false,
      decoration: BoxDecoration(
        color: TimetableColors.of(context).background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppSheetHandle(margin: EdgeInsets.symmetric(vertical: 12)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Row(
                children: [
                  Text(
                    '切换学期',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: TimetableColors.of(context).textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 300,
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: widget.terms.length,
                itemBuilder: (context, index) {
                  final term = widget.terms[index];
                  final isSelected = term.year == _selectedYear &&
                      term.semester == _selectedSemester;

                  // 首尾两行带圆角，各行连起来是一张分组卡。
                  final radius =
                      Radius.circular(TimetableShape.of(context).lg);
                  return Material(
                    color: widget.customBackground
                        ? Colors.transparent
                        : TimetableColors.of(context).card,
                    clipBehavior: Clip.antiAlias,
                    borderRadius: BorderRadius.vertical(
                      top: index == 0 ? radius : Radius.zero,
                      bottom: index == widget.terms.length - 1
                          ? radius
                          : Radius.zero,
                    ),
                    child: Column(
                      children: [
                        if (index > 0)
                          Divider(
                            height: 1,
                            thickness: .5,
                            indent: 16,
                            color: TimetableColors.of(context).divider,
                          ),
                        ListTile(
                          onTap: () => setState(() {
                            _selectedYear = term.year;
                            _selectedSemester = term.semester;
                          }),
                          title: Text(
                            term.title,
                            style: TextStyle(
                              color: isSelected
                                  ? TimetableColors.of(context).primary
                                  : TimetableColors.of(context).textPrimary,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                          trailing: isSelected
                              ? Icon(AppIcons.check,
                                  color: TimetableColors.of(context).primary)
                              : null,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: ElevatedButton(
                onPressed: () {
                  final term = widget.terms.firstWhere((t) =>
                      t.year == _selectedYear &&
                      t.semester == _selectedSemester);
                  Navigator.pop(context, term);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: TimetableColors.of(context).primaryFill,
                  foregroundColor: TimetableColors.of(context).onPrimaryFill,
                  elevation: 0,
                  minimumSize: const Size(double.infinity, 48),
                ),
                child: const Text(
                  '切换到该学期',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
