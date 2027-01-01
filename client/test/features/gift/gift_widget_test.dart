import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shenliyuan/features/gift/gift_controller.dart';
import 'package:shenliyuan/features/gift/gift_models.dart';
import 'package:shenliyuan/features/gift/gift_repository.dart';
import 'package:shenliyuan/features/gift/gift_scene.dart';
import 'package:shenliyuan/features/gift/gift_ticket.dart';
import 'package:shenliyuan/widgets/group_chat_dialog.dart' show kGroupChatNumber;
import 'package:shenliyuan/features/gift/letter/gift_letter_view.dart';
import 'package:shenliyuan/features/gift/letter/letter_paper.dart';
import 'package:shenliyuan/platform/app_platform.dart';

class _Store implements GiftRepository {
  _Store(
      {this.replyEnabled = true,
      this.mode = 'instant',
      this.verified = true,
      this.test = false});
  final String mode;
  final bool replyEnabled, test;
  bool verified, failOpen = false, failReply = false, failDraw = false;
  int opens = 0, draws = 0, joins = 0, fetches = 0;
  GiftEntry? entry;
  Completer<void>? waiting;

  @override
  Future<GiftState> fetch() async {
    fetches++;
    return GiftState(
      verified: verified,
      entry: entry,
      campaign: GiftCampaign(
        id: 1,
        title: '新年快乐',
        mode: mode,
        replyEnabled: replyEnabled,
        test: test,
        skin: const GiftSkin(id: 1, files: {}),
        lottery: mode == 'timed'
            ? GiftLottery(
                id: 8,
                joined: joins > 0,
                status: entry?.result == null ? 0 : 1,
                drawTime: DateTime(2027, 1, 5, 10))
            : null,
        letter: const GiftLetter(
            body: '沈理的同学：\n新年好！\n这几天沈阳下了雪。去图书馆复习，记得绕开门前结冰的那段路。\n'
                '谢谢你这一年告诉我们哪节课排错了，哪家窗口换了菜单。我们也在用这张课表，也常去那儿吃饭。\n祝考试顺利，平安到家！',
            signer: '沈理校园开发者',
            date: '2027-01-01'),
      ),
    );
  }

  @override
  Future<Map<String, Uint8List>> loadSkin(GiftSkin skin) async {
    // 走正式的图片解码和释放路径，测试不依赖开发机的皮肤文件。
    final image = img.encodePng(img.Image(width: 6, height: 6));
    return {
      for (final key in [
        'closed',
        'back',
        'bare',
        'env',
        'r',
        'l',
        'gift-mask',
        'day',
        'dusk',
        'night',
        'lit'
      ])
        '$key.webp': image,
      'frames.json': utf8.encode(jsonEncode({
        'r': List.filled(21, []),
        'l': List.filled(13, []),
      })),
    };
  }

  @override
  Future<GiftEntry> open(int id) async {
    opens++;
    if (failOpen) throw StateError('离线');
    return entry ??= const GiftEntry(ticketNo: '006183');
  }

  @override
  Future<GiftEntry> reply(int id,
      {required int? score,
      required List<String> topics,
      required String text}) async {
    if (failReply) throw StateError('离线');
    return entry = GiftEntry(
        ticketNo: '006183',
        score: score,
        topics: topics,
        text: text,
        repliedAt: DateTime(2027));
  }

  @override
  Future<GiftEntry> draw(int id, {String? prize}) async {
    draws++;
    if (waiting != null) await waiting!.future;
    if (failDraw) throw StateError('离线');
    return entry = GiftEntry(
        ticketNo: '006183',
        repliedAt: entry?.repliedAt,
        score: entry?.score,
        topics: entry?.topics ?? [],
        text: entry?.text ?? '',
        drawnAt: DateTime(2027),
        result: prize == 'secret'
            ? const GiftResult(kind: 'secret', name: '滚木一根', animation: 'log')
            : const GiftResult(kind: 'bili', name: '大会员', animation: 'fire'));
  }

  @override
  Future<void> join(int lotteryId) async {
    joins++;
  }

  @override
  Future<Uint8List> media(String url) => throw UnsupportedError(url);
}

final _open = find.byKey(const Key('gift-open'));
final _input = find.byKey(const Key('gift-reply-text'));
final _ticket = find.descendant(
    of: find.byType(GiftTicket), matching: find.byType(GestureDetector));

Future<void> _until(WidgetTester tester, bool Function() done) async {
  // 仅等待异步图片解码，礼盒和雪花的时钟由 pump 显式驱动。
  for (int i = 0; i < 150 && !done(); i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 6)));
    await tester.pump(const Duration(milliseconds: 240));
  }
  expect(done(), isTrue);
}

Future<void> _launch(WidgetTester tester, _Store store,
    {bool reduced = true, Size size = const Size(360, 640)}) async {
  AppPlatforms.currentOverrides = AppPlatform.ohos;
  addTearDown(() => AppPlatforms.currentOverrides = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final c = GiftController(store);
  addTearDown(c.dispose);
  expect(await c.refresh(), isTrue);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData.dark(),
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: const TextScaler.linear(1.5)),
        child: child!),
    home: Builder(
        builder: (context) => Scaffold(
            body: TextButton(
                onPressed: () async {
                  if (!await c.prepareOpen() || !context.mounted) return;
                  Navigator.of(context).push(PageRouteBuilder<void>(
                      transitionDuration: Duration.zero,
                      reverseTransitionDuration: Duration.zero,
                      pageBuilder: (_, __, ___) => GiftScene(
                          controller: c,
                          onConnect: () async {
                            store.verified = true;
                          })));
                },
                child: const Text('礼盒入口')))),
  ));
  await tester.tap(find.text('礼盒入口'));
  await _until(tester, () => _open.evaluate().isNotEmpty);
  if (reduced) {
    await tester.tap(_open);
  } else {
    await tester.drag(_open, const Offset(0, 165));
  }
  if (store.failOpen) {
    await _until(tester, () {
      final retry = find.widgetWithText(TextButton, '重试');
      return retry.evaluate().isNotEmpty &&
          tester.widget<TextButton>(retry).onPressed != null;
    });
    expect(store.entry, isNull);
    store.failOpen = false;
    await _tap(tester, '重试');
  }
  await _letter(tester);
}

Future<void> _letter(WidgetTester tester) async {
  final letter = find.byType(GiftLetterView);
  await _until(tester, () {
    if (letter.evaluate().isEmpty) return false;
    final view = tester.widget<GiftLetterView>(letter);
    return view.reduced || view.ms >= (view.revisit ? 2170 : 6620);
  });
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pump();
}

void main() {
  testWidgets('小屏大字号手写回信失败可继续编辑，票根重试，收好再看只读回信及领奖群号', (t) async {
    final store = _Store()
      ..failReply = true
      ..failDraw = true;
    await _launch(t, store, reduced: false);
    await _tap(t, '翻过来，后面还有');
    await t.pump(const Duration(milliseconds: 650));
    await _tap(t, '不及格');
    await _tap(t, '宿舍设备');
    await t.pump(const Duration(milliseconds: 700));
    await t.enterText(_input, '希望查洗衣机');
    t.view.viewInsets = const FakeViewPadding(bottom: 218);
    await t.pump();
    expect(t.getBottomRight(find.text('寄出')).dy, lessThan(422));
    expect(t.getTopLeft(_input).dy, greaterThan(0));
    await _tap(t, '寄出');
    t.view.resetViewInsets();
    await t.pump(const Duration(milliseconds: 300));
    expect(store.entry!.repliedAt, isNull);
    expect(find.text('希望查洗衣机'), findsOneWidget);
    await t.enterText(_input, '希望查空闲洗衣机');
    store.failReply = false;
    await _tap(t, '寄出');
    await _until(t, () => find.text('向右撕开副券').evaluate().isNotEmpty);
    expect(store.entry!.text, '希望查空闲洗衣机');
    expect(store.entry!.topics, ['宿舍设备']);
    expect(store.entry!.score, 1);
    expect(find.byTooltip('测试奖种'), findsNothing);
    store.waiting = Completer<void>();
    await t.pump(const Duration(milliseconds: 1700));
    await t.drag(_ticket, const Offset(155, 0));
    await t.pump(const Duration(seconds: 2));
    expect(_ticket, findsOneWidget);
    expect(store.draws, 1);
    expect(find.text('收好'), findsNothing);
    store.waiting!.complete();
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('重试'), findsOneWidget);
    store.failDraw = false;
    await _tap(t, '重试');
    await _until(t, () => find.text('收好').evaluate().isNotEmpty);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text(kGroupChatNumber), findsOneWidget);
    await _tap(t, '收好');
    await _until(t, () => find.byType(GiftScene).evaluate().isEmpty);
    await _tap(t, '礼盒入口');
    await _letter(t);
    await _tap(t, '翻过来，后面还有');
    await t.pump(const Duration(milliseconds: 650));
    expect(t.widget<TextField>(_input).readOnly, isTrue);
    await _tap(t, '看抽奖结果');
    await _until(t, () => find.text(kGroupChatNumber).evaluate().isNotEmpty);
    expect(store.opens, 1);
    expect(store.draws, 2);
    expect(t.takeException(), isNull);
  });

  testWidgets('礼盒打开失败可重试，读信时返回不会抽奖', (t) async {
    final store = _Store()..failOpen = true;
    await _launch(t, store, size: const Size(390, 844));
    expect(store.opens, 2);
    await t.binding.handlePopRoute();
    await _until(t, () => find.byType(GiftScene).evaluate().isEmpty);
    expect(store.draws, 0);
  });

  testWidgets('关闭回信，未认证只能连接教务，回来后可直接报名定时抽奖', (t) async {
    final store = _Store(mode: 'timed', verified: false, replyEnabled: false);
    await _launch(t, store);
    expect(find.text('翻过来，后面还有'), findsNothing);
    await _tap(t, '去抽奖');
    await _until(t, () => find.text('去连接教务').evaluate().isNotEmpty);
    await t.tap(_ticket);
    await t.pump();
    expect(store.joins, 0);
    await _tap(t, '去连接教务');
    await t.tap(_ticket);
    await t.pump();
    expect(store.joins, 1);
    expect(store.draws, 0);
    expect(find.text('已参加'), findsOneWidget);
  });

  testWidgets('已报名的定时礼盒回看前刷新一次，开奖后展示结果且不再报名', (t) async {
    final store = _Store(mode: 'timed', replyEnabled: false);
    await _launch(t, store);
    await _tap(t, '去抽奖');
    await _until(t, () => _ticket.evaluate().isNotEmpty);
    await t.tap(_ticket);
    await t.pump();
    expect(find.text('已参加'), findsOneWidget);
    await _tap(t, '收好');
    store.entry = const GiftEntry(
        ticketNo: '006183', result: GiftResult(kind: 'bili', name: '大会员'));
    for (var i = 0; i < 2; i++) {
      await _tap(t, '礼盒入口');
      await _letter(t);
      await _tap(t, '去抽奖');
      await _until(t, () => find.text(kGroupChatNumber).evaluate().isNotEmpty);
      expect(find.text('已参加'), findsNothing);
      await _tap(t, '收好');
    }
    expect(store.fetches, 2);
    expect(store.joins, 1);
    expect(store.draws, 0);
  });

  for (final reply in [true, false]) {
    testWidgets('不抽奖且回信$reply，横屏平板从信页收好', (t) async {
      final store = _Store(mode: 'off', replyEnabled: reply);
      await _launch(t, store, size: const Size(1194, 834));
      if (reply) await _tap(t, '翻过来，后面还有');
      await _tap(t, reply ? '先不写' : '收好');
      await _until(t, () => find.byType(GiftScene).evaluate().isEmpty);
      expect(store.draws, 0);
      expect(store.entry!.repliedAt, isNull);
    });
  }
  testWidgets('长信原样显示，未读完时提示上滑', (t) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final campaign = (await _Store().fetch()).campaign!;
    final body = '亲爱的同学：\n${'谢谢你这一年愿意把它留在手机里。\n' * 20}最后，新年快乐！';
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 326,
                height: 570,
                child: LetterFront(
                    campaign: GiftCampaign(
                        id: 1,
                        title: campaign.title,
                        mode: campaign.mode,
                        replyEnabled: true,
                        test: false,
                        skin: campaign.skin,
                        letter: GiftLetter(
                            body: body, signer: '', date: '2027-01-01')),
                    signature: null,
                    scroll: scroll,
                    corner: 0,
                    ink: 1,
                    seal: 1,
                    onTurn: () {},
                    staticOffset: null)))));
    expect(t.takeException(), isNull);
    expect(find.text('向上滑动读信'), findsOneWidget);
    final shown = t.widget<Text>(find.textContaining('亲爱的同学')).data!;
    expect(shown.trimRight(), endsWith('最后，新年快乐！'));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await t.pump();
    expect(find.text('向上滑动读信'), findsNothing);
  });

  testWidgets('测试活动可指定滚木，减少动画时直接显示隐藏奖', (t) async {
    final store = _Store(test: true, replyEnabled: false);
    await _launch(t, store);
    await _tap(t, '去抽奖');
    await _until(t, () => find.byTooltip('测试奖种').evaluate().isNotEmpty);
    await t.tap(find.byTooltip('测试奖种'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await _tap(t, '隐藏奖');
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(_ticket);
    await _until(t, () => store.entry?.result != null);
    await _until(t, () => find.text('收好').evaluate().isNotEmpty);
    expect(find.text('谢谢参与'), findsNothing);
    expect(find.text('滚木一根'), findsOneWidget);
    expect(find.text(kGroupChatNumber), findsNothing);
    expect(t.takeException(), isNull);
  });
}
