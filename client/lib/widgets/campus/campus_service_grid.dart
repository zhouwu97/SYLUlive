import '../../theme/app_theme_tokens.dart';
import '../../config/team_recruitment_availability.dart';
import 'package:flutter/material.dart';
import '../../theme/app_theme_style.dart';
import '../../theme/app_palette.dart';
import 'campus_service_item.dart';
import '../app_card.dart';
import '../app_page_background.dart';
import '../app_art_icon.dart';

class CampusServiceGrid extends StatelessWidget {
  final VoidCallback? onDormDevicesTap;
  final VoidCallback onEduTap;
  final VoidCallback onCanteenTap;
  final VoidCallback onRateTap;
  final VoidCallback onTeamTap;
  final VoidCallback onCatsTap;
  final VoidCallback onMapTap;
  final VoidCallback onCalendarTap;
  final VoidCallback onCompetitionTap;
  final VoidCallback onToolboxTap;

  const CampusServiceGrid({
    super.key,
    this.onDormDevicesTap,
    required this.onEduTap,
    required this.onCanteenTap,
    required this.onRateTap,
    required this.onTeamTap,
    required this.onCatsTap,
    required this.onMapTap,
    required this.onCalendarTap,
    required this.onCompetitionTap,
    required this.onToolboxTap,
  });

  @override
  Widget build(BuildContext context) {
    final services = [
      CampusServiceItem(
        title: '教务中心',
        themeKey: 'edu',
        art: AppArt.edu,
        onTap: onEduTap,
      ),
      CampusServiceItem(
        title: '食堂',
        themeKey: 'canteen',
        art: AppArt.canteen,
        onTap: onCanteenTap,
      ),
      CampusServiceItem(
        title: '校园榜单',
        themeKey: 'ranking',
        art: AppArt.ranking,
        onTap: onRateTap,
      ),
      if (teamRecruitmentAvailable)
        CampusServiceItem(
          title: '组队',
          themeKey: 'team',
          art: AppArt.team,
          onTap: onTeamTap,
        ),
      CampusServiceItem(
        title: '校园猫',
        themeKey: 'cats',
        art: AppArt.cats,
        onTap: onCatsTap,
      ),
      CampusServiceItem(
        title: '校园地图',
        themeKey: 'map',
        art: AppArt.map,
        onTap: onMapTap,
      ),
      if (onDormDevicesTap != null)
        CampusServiceItem(
          title: '洗衣吹风',
          art: AppArt.laundry,
          onTap: onDormDevicesTap!,
        )
      else
        CampusServiceItem(
          title: '校历',
          themeKey: 'calendar',
          art: AppArt.calendar,
          onTap: onCalendarTap,
        ),
      CampusServiceItem(
        title: '竞赛',
        art: AppArt.contest,
        onTap: onCompetitionTap,
      ),
      CampusServiceItem(
        title: '工具箱',
        art: AppArt.toolbox,
        onTap: onToolboxTap,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const CampusSectionTitle('服务'),
        ThemeOrnamented(
          slot: 'campusServices',
          child: CampusServiceGroup(services),
        ),
      ],
    );
  }
}

/// 一组服务入口：一张卡里排四列单色图标，宽屏八列。
class CampusServiceGroup extends StatelessWidget {
  const CampusServiceGroup(this.services, {super.key});

  final List<CampusServiceItem> services;

  @override
  Widget build(BuildContext context) => AppCardSurface(
        decoration: BoxDecoration(
          color: AppThemeTokens.of(context).card,
          borderRadius: BorderRadius.circular(AppShape.of(context).lg),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 700 ? 8 : 4;
                return Wrap(
                  children: [
                    for (final service in services)
                      SizedBox(
                        width: constraints.maxWidth / columns,
                        child: CampusServiceCard(service: service),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      );
}

/// 校园首页的分组标题，右侧可放「全部」一类的入口。
class CampusSectionTitle extends StatelessWidget {
  const CampusSectionTitle(this.title, {super.key, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 0, 8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: PhotoTextGlow(
                      child: ThemeSectionTitle(
                    title,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: AppThemeTokens.of(context).textPrimary,
                    ),
                  )),
                ),
              ),
              if (action != null) action!,
            ],
          ),
        ),
      );
}
