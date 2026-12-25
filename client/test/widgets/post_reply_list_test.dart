import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/models/reply.dart';
import 'package:shenliyuan/widgets/post_reply/post_reply_list.dart';
import 'package:shenliyuan/widgets/post_reply/reply_image_media.dart';

void main() {
  testWidgets('子回复与主回复同样排法，直接回复层主时不写 @', (tester) async {
    final root = Reply(
      id: 1,
      postId: 100,
      authorId: 1,
      content: '根评论',
      createdAt: DateTime(2026, 9, 24),
    );
    final child = Reply(
      id: 2,
      postId: 100,
      parentReplyId: root.id,
      replyToUserId: root.authorId,
      replyToName: '目标 同学',
      authorId: 2,
      content: '带图片的楼中楼回复',
      createdAt: DateTime(2026, 9, 24),
      images: [
        ReplyImage(
          id: 20,
          replyId: 2,
          fileId: 30,
          thumbUrl: '/uploads/reply-thumb.jpg',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PostReplyList(
            replies: [root, child],
            onReply: (_) {},
          ),
        ),
      ),
    );

    expect(find.byType(PostReplyItem), findsNWidgets(2));
    expect(find.text('带图片的楼中楼回复'), findsOneWidget);
    expect(find.byType(ReplyImageMedia), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-thread-more')), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PostReplyList(
            replies: [
              root.copyWith(childReplyCount: 4),
              child.copyWith(replyToUserId: 9, replyToName: '别的同学'),
            ],
            onReply: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('@别的同学 带图片的楼中楼回复'), findsOneWidget);
    expect(find.text('展开其余 3 条回复'), findsOneWidget);
  });
}
