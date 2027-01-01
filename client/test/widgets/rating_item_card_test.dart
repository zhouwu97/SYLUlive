import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/widgets/cached_avatar.dart';
import 'package:shenliyuan/widgets/rating_detail/rating_item_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

void main() {
  testWidgets('评价卡在用户没有头像时显示默认用户图标', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RatingItemCard(
            userName: 'Konien',
            comment: '上得最爽的一节',
            star: 5,
          ),
        ),
      ),
    );

    expect(find.byType(CachedAvatar), findsOneWidget);
    expect(find.byIcon(AppIcons.meFill), findsOneWidget);
    expect(find.text('K'), findsNothing);
  });

  testWidgets('评价卡展示用户头像并保持紧凑高度', (tester) async {
    const avatarUrl = 'https://example.com/avatar.png';

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 360,
              child: RatingItemCard(
                userName: '柯同学',
                userAvatar: avatarUrl,
                comment: '课程讲解清楚',
                star: 5,
              ),
            ),
          ),
        ),
      ),
    );

    final avatar = tester.widget<CachedAvatar>(find.byType(CachedAvatar));
    expect(avatar.imageUrl, avatarUrl);
    expect(avatar.radius, 19);
    expect(
      tester.getSize(find.byType(RatingItemCard)).height,
      lessThan(150),
    );
  });
}
