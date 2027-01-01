import '../widgets/app_page_background.dart';
import 'package:flutter/material.dart';
import '../widgets/app_card.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class ScamReportPlaceholder extends StatelessWidget {
  const ScamReportPlaceholder({super.key});

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    return Scaffold(
      appBar: FadingAppBar(child: AppBar(title: const Text('骗子曝光'))),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(AppIcons.toolbox, size: 80, color: Colors.grey[400]),
            const SizedBox(height: 16),
            Text(
              '即将开放',
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(color: Colors.grey[600]),
            ),
            const SizedBox(height: 8),
            AppContentSurface.reading(
                child: Text(
              '骗子曝光功能正在开发中\n敬请期待',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey[500]),
            )),
          ],
        ),
      ),
    );
  }
}
