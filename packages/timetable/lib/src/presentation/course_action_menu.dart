import 'package:flutter/material.dart';

import '../../timetable_theme.dart';
import '../theme/app_icons.dart';

enum CourseMenuAction {
  syncFromEdu,
  switchTerm,
  setSemesterStart,
  archives,
  cancelledCourses,
  addCustomCourse,
  share,
  settings,
}

class CourseActionMenu extends StatelessWidget {
  final ValueChanged<CourseMenuAction> onSelected;
  final bool showSync;

  const CourseActionMenu({
    super.key,
    this.showSync = true,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<CourseMenuAction>(
      icon: Icon(
        AppIcons.more,
        color: TimetableColors.of(context).textPrimary,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: TimetableColors.of(context).card,
      elevation: 8,
      onSelected: onSelected,
      itemBuilder: buildItems,
    );
  }

  /// 菜单项；宿主换自己的菜单容器时复用。
  List<PopupMenuEntry<CourseMenuAction>> buildItems(BuildContext context) => [
        if (showSync)
          _buildItem(context, CourseMenuAction.syncFromEdu,
              AppIcons.download, '课表拉取'),
        _buildItem(context, CourseMenuAction.switchTerm,
            AppIcons.swap, '切换学期'),
        _buildItem(context, CourseMenuAction.setSemesterStart,
            AppIcons.cal, '设置开学日期'),
        const PopupMenuDivider(),
        _buildItem(
            context, CourseMenuAction.archives, AppIcons.box, '课表存档'),
        _buildItem(context, CourseMenuAction.cancelledCourses,
            AppIcons.restore, '已删除课程'),
        _buildItem(context, CourseMenuAction.addCustomCourse,
            AppIcons.plusCircle, '添加自定义课程'),
        _buildItem(
            context, CourseMenuAction.share, AppIcons.share, '分享课表'),
        const PopupMenuDivider(),
        _buildItem(
            context, CourseMenuAction.settings, AppIcons.gear, '课表设置'),
      ];

  PopupMenuItem<CourseMenuAction> _buildItem(BuildContext context,
      CourseMenuAction action, IconData icon, String label) {
    return PopupMenuItem<CourseMenuAction>(
      value: action,
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: TimetableColors.of(context).textSecondary,
          ),
          const SizedBox(width: 12),
          Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: TimetableColors.of(context).textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
