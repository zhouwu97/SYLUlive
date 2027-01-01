import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/models/reply.dart';
import 'package:shenliyuan/widgets/motion/long_press_menu.dart';
import 'package:shenliyuan/widgets/post_reply/post_reply_list.dart';
import 'package:shenliyuan/theme/app_icons.dart';

Reply buildLikeTestReply({
  int id = 1,
  int likeCount = 12,
  bool isLiked = false,
}) {
  return Reply(
    id: id,
    postId: 1,
    authorId: 1,
    content: '测试评论内容',
    status: 'normal',
    likeCount: likeCount,
    isLiked: isLiked,
    createdAt: DateTime(2026, 8, 1),
  );
}

Future<void> pumpReplyItem(
  WidgetTester tester, {
  required Reply reply,
  VoidCallback? onLike,
  bool likePending = false,
  VoidCallback? onReply,
  List<LongPressMenuItem> Function()? menu,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(primaryColor: const Color(0xFF6B8EFF)),
      home: Scaffold(
        body: PostReplyItem(
          reply: reply,
          onReply: onReply ?? () {},
          menu: menu,
          onLike: onLike,
          likePending: likePending,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('很长的回复先收起，点「显示更多」原地展开', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PostReplyItem(
            reply: buildLikeTestReply()
                .copyWith(content: List.filled(20, '一行').join('\n')),
            foldLongText: true,
            onReply: () {},
          ),
        ),
      ),
    ));
    final item = find.byType(PostReplyItem);
    final folded = tester.getSize(item).height;
    await tester.tap(find.text('显示更多'));
    await tester.pump();
    expect(find.text('显示更多'), findsNothing);
    expect(tester.getSize(item).height, greaterThan(folded * 1.5));
  });

  testWidgets('isLiked=false 显示 favorite_border', (tester) async {
    await pumpReplyItem(tester, reply: buildLikeTestReply(), onLike: () {});
    expect(find.byIcon(AppIcons.heart), findsOneWidget);
    expect(find.byIcon(AppIcons.heartFill), findsNothing);
  });

  testWidgets('isLiked=true 显示 favorite', (tester) async {
    await pumpReplyItem(
      tester,
      reply: buildLikeTestReply(isLiked: true),
      onLike: () {},
    );
    expect(find.byIcon(AppIcons.heartFill), findsOneWidget);
    expect(find.byIcon(AppIcons.heart), findsNothing);
  });

  testWidgets('likeCount=12 显示 12', (tester) async {
    await pumpReplyItem(tester,
        reply: buildLikeTestReply(likeCount: 12), onLike: () {});
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('点击 like 触发 onLike 一次', (tester) async {
    var likeCalls = 0;
    await pumpReplyItem(
      tester,
      reply: buildLikeTestReply(),
      onLike: () => likeCalls++,
    );
    await tester.tap(find.byIcon(AppIcons.heart));
    await tester.pump();
    expect(likeCalls, 1);
  });

  testWidgets('pending 时点击不触发 onLike（防连点）', (tester) async {
    var likeCalls = 0;
    await pumpReplyItem(
      tester,
      reply: buildLikeTestReply(),
      onLike: () => likeCalls++,
      likePending: true,
    );
    await tester.tap(find.byIcon(AppIcons.heart));
    await tester.pump();
    expect(likeCalls, 0);
  });

  testWidgets('快速点回复里的按钮后，整条回复不会停在缩小状态', (tester) async {
    await pumpReplyItem(
      tester,
      reply: buildLikeTestReply(),
      menu: () => const [],
    );
    await tester.tap(find.byKey(const ValueKey('reply-comment-1')));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ScaleTransition>(find
                .ancestor(
                    of: find.byKey(const ValueKey('reply-comment-1')),
                    matching: find.byType(ScaleTransition))
                .first)
            .scale
            .value,
        1);
  });

  testWidgets('点 like 不触发 onReply（防止弹出输入框）', (tester) async {
    var replyCalls = 0;
    await pumpReplyItem(
      tester,
      reply: buildLikeTestReply(),
      onReply: () => replyCalls++,
      onLike: () {},
    );
    await tester.tap(find.byIcon(AppIcons.heart));
    await tester.pump();
    expect(replyCalls, 0);
  });

  testWidgets('点回复区域仍触发 onReply', (tester) async {
    var replyCalls = 0;
    await pumpReplyItem(
      tester,
      reply: buildLikeTestReply(),
      onReply: () => replyCalls++,
      onLike: () {},
    );
    await tester.tap(find.text('测试评论内容'));
    await tester.pump();
    expect(replyCalls, 1);
  });

  testWidgets('长按正文弹出操作菜单，并能打开选字弹窗', (tester) async {
    await pumpReplyItem(
      tester,
      reply: buildLikeTestReply(),
      menu: () => [
        LongPressMenuItem(label: '复制', icon: AppIcons.copy, onTap: () {}),
        LongPressMenuItem(label: '举报', icon: AppIcons.flag, onTap: () {}),
      ],
    );

    await tester.longPress(find.text('测试评论内容'));
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('举报'), findsOneWidget);

    await tester.tap(find.text('选择文字'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SelectableText, '测试评论内容'), findsOneWidget);
  });

  testWidgets('onLike 为 null 时不渲染点赞按钮', (tester) async {
    await pumpReplyItem(tester, reply: buildLikeTestReply());
    // 不传 onLike → 无点赞图标
    expect(find.byIcon(AppIcons.heart), findsNothing);
    expect(find.byIcon(AppIcons.heartFill), findsNothing);
  });
}
