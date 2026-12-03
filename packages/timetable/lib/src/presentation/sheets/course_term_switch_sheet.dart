import 'package:timetable/timetable_core.dart';
import 'package:timetable/timetable_theme.dart';
import 'package:flutter/material.dart';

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
    return showModalBottomSheet<CourseTerm>(
      context: context,
      backgroundColor: Colors.transparent,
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
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              margin: const EdgeInsets.symmetric(vertical: 12),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: TimetableColors.of(context).textTertiary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Row(
                children: [
                  Text(
                    '切换学期',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: TimetableColors.of(context).textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 300,
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: widget.terms.length,
                itemBuilder: (context, index) {
                  final term = widget.terms[index];
                  final isSelected = term.year == _selectedYear &&
                      term.semester == _selectedSemester;

                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? TimetableColors.of(context)
                              .primary
                              .withValues(alpha: 0.1)
                          : widget.customBackground
                              ? Colors.transparent
                              : TimetableColors.of(context).card,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isSelected
                            ? TimetableColors.of(context)
                                .primary
                                .withValues(alpha: 0.3)
                            : Colors.transparent,
                      ),
                    ),
                    child: ListTile(
                      onTap: () {
                        setState(() {
                          _selectedYear = term.year;
                          _selectedSemester = term.semester;
                        });
                      },
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16)),
                      title: Text(
                        term.title,
                        style: TextStyle(
                          color: isSelected
                              ? TimetableColors.of(context).primary
                              : (TimetableColors.of(context).textPrimary),
                          fontWeight:
                              isSelected ? FontWeight.bold : FontWeight.w500,
                        ),
                      ),
                      trailing: isSelected
                          ? Icon(Icons.check_circle_rounded,
                              color: TimetableColors.of(context).primary)
                          : null,
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: ElevatedButton(
                onPressed: () {
                  final term = widget.terms.firstWhere((t) =>
                      t.year == _selectedYear &&
                      t.semester == _selectedSemester);
                  Navigator.pop(context, term);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: TimetableColors.of(context).primary,
                  foregroundColor: TimetableColors.of(context).onPrimary,
                  elevation: 0,
                  minimumSize: const Size(double.infinity, 50),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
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
