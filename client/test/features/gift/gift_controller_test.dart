import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/gift/gift_controller.dart';
import 'package:shenliyuan/features/gift/gift_models.dart';
import 'package:shenliyuan/features/gift/gift_repository.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/services/publish_session_scope.dart';

const _session = PublishSessionScope(accountId: 23, accountSessionEpoch: 5);

class _Repository extends GiftRepository {
  _Repository(Dio dio) : super(dio, _session);
  int skins = 0;
  bool failFetch = false;
  @override
  Future<GiftState> fetch() {
    if (failFetch) throw StateError('离线');
    return super.fetch();
  }

  bool failSkin = false;
  Completer<void>? skinGate;
  @override
  Future<Map<String, Uint8List>> loadSkin(GiftSkin skin) async {
    skins++;
    await skinGate?.future;
    if (failSkin) throw const FormatException();
    return {'closed.webp': Uint8List(1)};
  }
}

void main() {
  late GiftController gifts;
  late _Repository repository;
  late List<RequestOptions> sent;
  late Map<String, dynamic> state;
  late Map<String, dynamic> campaign;
  late int epoch;
  late DateTime now;
  late FutureOr<Map<String, dynamic>> Function(RequestOptions) respond;

  const opened = {
    'ticket_no': '006183',
    'opened_at': '2027-01-01T00:03:00+08:00'
  };
  const won = {
    'entry': {
      ...opened,
      'result': {'kind': 'bili', 'name': '大会员', 'animation': 'fire'},
    }
  };

  setUp(() {
    epoch = 5;
    now = DateTime(2027, 1, 1, 8);
    sent = [];
    campaign = {
      'id': 4,
      'title': '新年快乐',
      'mode': 'instant',
      'reply_enabled': true,
      'test': false,
      'skin': {'id': 17, 'files': {}},
      'letter': {'body': '信件', 'date': '2027-01-01', 'signer': '署名'},
    };
    state = {'campaign': campaign, 'verified': true};
    respond = (_) => won;
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) async {
      sent.add(o);
      try {
        final body = o.method == 'GET' ? state : await respond(o);
        h.resolve(Response<Map<String, dynamic>>(
            requestOptions: o, statusCode: 200, data: body));
      } on DioException catch (e) {
        h.reject(e);
      }
    }));
    repository = _Repository(dio);
    gifts = GiftController(repository,
        now: () => now, isCurrent: () => epoch == _session.accountSessionEpoch);
    addTearDown(() {
      gifts.dispose();
      dio.close(force: true);
    });
  });

  test('首页、首屏、更新、公告、皮肤全部就绪才自动弹出，按账号、活动及本地日期隔离', () async {
    AppPreferencesStore.setMockInitialValues({});
    final prefs = await AppPreferencesStore.getInstance();
    final day = DateTime(2027, 1, 1, 23, 58);
    bool eligible(
            {int user = 1, int id = 3, int blocked = -1, DateTime? now}) =>
        GiftPrompt(prefs, user).canShow(
            campaignId: id,
            now: now ?? day,
            homeVisible: blocked != 0,
            feedReady: blocked != 1,
            updatesDone: blocked != 2,
            noticesDone: blocked != 3,
            skinReady: blocked != 4);
    for (int i = 0; i < 5; i++) {
      expect(eligible(blocked: i), isFalse);
    }
    expect(eligible(), isTrue);
    await GiftPrompt(prefs, 1).markShown(3, day);
    expect(eligible(), isFalse);
    expect(eligible(user: 2), isTrue);
    expect(eligible(id: 4), isTrue);
    expect(eligible(now: day.add(const Duration(minutes: 3))), isTrue);
  });

  test('离线失败只在返回时重查，空活动超过十分钟且回前台才重查', () async {
    bool check({bool home = false, bool resumed = false}) =>
        gifts.shouldRefreshHome(entered: home, resumed: resumed);
    expect(check(home: true), isTrue);
    state = {'campaign': null};
    repository.failFetch = true;
    expect(await gifts.refresh(), isFalse);
    expect(check(), isFalse);
    expect(check(home: true), isTrue);
    expect(check(resumed: true), isTrue);
    repository.failFetch = false;
    expect(await gifts.refresh(), isTrue);
    now = now.add(const Duration(minutes: 10));
    expect(check(resumed: true), isFalse);
    now = now.add(const Duration(seconds: 1));
    expect(check(), isFalse);
    expect(check(home: true), isFalse);
    expect(check(resumed: true), isTrue);
    state = {'campaign': campaign, 'verified': true};
    expect(await gifts.refresh(), isTrue);
    expect(gifts.available, isTrue);
    now = now.add(const Duration(minutes: 11));
    expect(check(resumed: true), isFalse);
  });

  test('没有活动时不拉皮肤，下载失败可手动重试，撤回后不再展示', () async {
    state = {'campaign': null};
    expect(await gifts.refresh(), isTrue);
    expect(gifts.available, isFalse);
    expect(repository.skins, 0);
    state = {'campaign': campaign, 'verified': true};
    repository.failSkin = true;
    expect(await gifts.refresh(), isFalse);
    expect(gifts.skinFailed, isTrue);
    expect(gifts.available, isFalse);
    repository.failSkin = false;
    expect(await gifts.refresh(), isTrue);
    expect(gifts.available, isTrue);
    expect(gifts.skinFailed, isFalse);
    await gifts.refresh();
    expect(repository.skins, 2);
    state = {'campaign': null};
    await gifts.refresh();
    expect(gifts.available, isFalse);
    expect(gifts.skin, isEmpty);
  });

  test('下载皮肤期间提示加载中，完成或失败后都收起', () async {
    for (final fail in [true, false]) {
      final gate = repository.skinGate = Completer<void>();
      repository.failSkin = fail;
      final refreshing = gifts.refresh();
      await pumpEventQueue();
      expect(gifts.loadingSkin, isTrue);
      expect(gifts.available, isFalse);
      gate.complete();
      expect(await refreshing, !fail);
      expect(gifts.loadingSkin, isFalse);
    }
    await gifts.refresh();
    expect(repository.skins, 2);
  });

  test('同账号重新登录也丢弃旧开奖回执，重复点击不发第二次', () async {
    await gifts.refresh();
    final pending = Completer<Map<String, dynamic>>();
    respond = (_) => pending.future;
    final first = gifts.draw();
    expect(gifts.busy, isTrue);
    expect(await gifts.draw(), isFalse);
    epoch++;
    pending.complete(won);
    expect(await first, isFalse);
    expect(gifts.entry, isNull);
    expect(await gifts.open(), isFalse);
    expect(sent.map((r) => r.path), ['/gift', '/gift/4/draw']);
    for (final request in sent) {
      expect(request.extra, containsPair('expectedAuthSessionEpoch', 5));
      expect(request.extra, containsPair('expectedAuthUserId', 23));
    }
  });

  test('开盒和寄信失败原样重试，成功回执保留选题和文稿', () async {
    await gifts.refresh();
    respond = (o) => throw DioException(
        requestOptions: o, type: DioExceptionType.connectionError);
    expect(await gifts.open(), isFalse);
    expect(gifts.error, isNotEmpty);
    respond = (_) => {'entry': opened};
    expect(await gifts.open(), isTrue);
    expect(gifts.error, isNull);
    const draft = {
      'score': null,
      'topics': ['课表'],
      'text': '建议调课后发提醒'
    };
    Future<bool> submit() => gifts.reply(text: '建议调课后发提醒', topics: ['课表']);
    respond = (o) => throw DioException(
        requestOptions: o, type: DioExceptionType.receiveTimeout);
    expect(await submit(), isFalse);
    expect(gifts.entry?.repliedAt, isNull);
    respond = (_) => {
          'entry': {...opened, ...draft, 'replied_at': '2027-01-01T01:13:00Z'}
        };
    expect(await submit(), isTrue);
    expect(gifts.entry?.text, '建议调课后发提醒');
    expect(gifts.entry?.repliedAt, isNotNull);
    expect(sent.last.path, '/gift/4/reply');
    expect(sent.last.data, draft);
    expect(sent[sent.length - 2].data, draft);
  });

  test('正式活动不指定奖品，丢失回执时可重试，回看不再开奖', () async {
    await gifts.refresh();
    respond = (_) => {'entry': opened};
    expect(await gifts.draw(prize: 'secret'), isFalse);
    expect(gifts.entry, isNull);
    expect(gifts.error, isNotEmpty);
    respond = (_) => won;
    expect(await gifts.draw(prize: 'secret'), isTrue);
    expect(gifts.entry?.result?.kind, 'bili');
    expect(sent.last.data, isEmpty);
    expect(await gifts.draw(), isTrue);
    expect(sent.length, 3);
  });

  test('未认证不发请求，服务端撤销认证后展示连接入口并支持继续', () async {
    state['verified'] = false;
    await gifts.refresh();
    expect(await gifts.draw(), isFalse);
    expect(sent.length, 1);
    state['verified'] = true;
    await gifts.refresh();
    respond = (o) => throw DioException(
        requestOptions: o,
        response: Response(
            requestOptions: o,
            statusCode: 403,
            data: {'error': '请连接教务', 'code': 'academic_required'}));
    expect(await gifts.draw(), isFalse);
    expect(gifts.verified, isFalse);
    expect(gifts.error, '请连接教务');
    await gifts.refresh();
    respond = (_) => won;
    expect(await gifts.draw(), isTrue);
  });

  test('超管测试按指定奖项反复抽取', () async {
    campaign['test'] = true;
    await gifts.refresh();
    for (final prize in ['bili', 'secret']) {
      expect(await gifts.draw(prize: prize), isTrue);
      expect(sent.last.data, {'prize': prize});
    }
    expect(sent.length, 3);
  });

  test('定时抽奖使用原报名接口，失败重试保留幂等键，成功不重复提交', () async {
    campaign['mode'] = 'timed';
    campaign['lottery'] = {'id': 55, 'status': 0, 'joined': false};
    await gifts.refresh();
    expect(await gifts.draw(), isFalse);
    respond = (o) => throw DioException(
        requestOptions: o, type: DioExceptionType.connectionTimeout);
    expect(await gifts.join(), isFalse);
    expect(gifts.joined, isFalse);
    final key = sent.last.headers['Idempotency-Key'];
    expect(key, isNotEmpty);
    respond = (_) => {'weight': 1};
    expect(await gifts.join(), isTrue);
    expect(gifts.joined, isTrue);
    expect(sent.last.path, '/lottery/55/join');
    expect(sent.last.headers['Idempotency-Key'], key);
    expect(await gifts.join(), isTrue);
    expect(sent.length, 3);
  });
}
