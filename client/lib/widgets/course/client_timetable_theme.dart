import 'package:flutter/material.dart';
import 'package:timetable/campus_theme.dart' show AppThemeTokens;
import 'package:timetable/timetable_theme.dart';

import '../app_card.dart';

class ClientTimetableTheme extends StatelessWidget {
  const ClientTimetableTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => TimetableTheme(
        colors: (context) {
          return TimetableColors.fromCampusTheme(
            context,
            resolveContentSecondary: () => appContentSecondaryColor(
                context, AppThemeTokens.of(context).textSecondary),
          );
        },
        shape: TimetableShape.fromCampusTheme,
        surfaceBuilder: _surface,
        child: child,
      );

  static Widget _surface(BuildContext context, TimetableSurface surface) =>
      AppCardSurface(
        alignment: surface.alignment,
        padding: surface.padding,
        color: surface.color,
        decoration: surface.decoration,
        width: surface.width,
        height: surface.height,
        constraints: surface.constraints,
        margin: surface.margin,
        clipBehavior: surface.clipBehavior,
        blur: surface.blur,
        surfaceOpacity: surface.surfaceOpacity,
        applyCardStyle: surface.applyCardStyle,
        themeArt: surface.themeArt,
        followCardOpacity: surface.followCardOpacity,
        child: surface.child,
      );
}
