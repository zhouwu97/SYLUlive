import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/features/dorm_devices/dorm_devices_screen.dart';
import 'package:shenliyuan/features/dorm_devices/laundry_controller.dart';
import 'package:shenliyuan/features/dorm_devices/ujing_api.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/features/dorm_devices/laundry_repository.dart';
import 'package:shenliyuan/services/publish_session_scope.dart';
import 'package:shenliyuan/platform/contracts/external_navigator.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/platform/contracts/reminder_notification_client.dart';
import 'package:shenliyuan/platform/contracts/secure_store.dart';
import 'package:shenliyuan/providers/auth_provider.dart';

import '../../helpers/golden_test_app.dart';
import '../../helpers/golden_viewport.dart';
import '../../helpers/load_test_fonts.dart';

const _code = '000000000000000001';
const _favorite = (code: _code, room: '甲楼一层', name: '靠窗');
const _busy = (code: '000000000000000002', room: '甲楼一层', name: '靠门');

class _Campus {
  final calls = <RequestOptions>[];
  final dorms = [
    // 两列大字时产生超过一个视口的数据，列表规模独立于服务端种子。
    for (int i = 1;
        i <= 2 * (GoldenViewports.phone390x844.height ~/ 52 + 1);
        i++)
      {'id': i, 'name': '$i 号楼', 'active': true},
    {'id': 99, 'name': '停用楼', 'active': false},
    {'id': 120, 'name': '新苑', 'active': true},
  ];
  int? selected = 8;
  bool offline = false;
  bool conflict = false;
  Completer<void>? pending;
  final places = <Map<String, dynamic>>[];
  void populate() {
    places.addAll([
      for (final floor in [1, 3])
        for (int n = 1; n <= (floor == 1 ? 6 : 4); n++)
          {
            'building_id': 8,
            'floor': floor,
            'position': n,
            'code': '$floor$n'.padLeft(18, '0')
          }
    ]);
  }

  late final Dio dio = Dio()
    ..interceptors.add(InterceptorsWrapper(onRequest: (r, next) async {
      calls.add(r);
      final old = selected;
      await pending?.future;
      if (offline) {
        next.reject(
            DioException.connectionError(requestOptions: r, reason: 'offline'));
        return;
      }
      Object? body;
      switch (r.path) {
        case '/laundry':
          body = {
            'buildings': dorms,
            'building_id': old,
            'washers': places.where((p) => p['building_id'] == old).toList()
          };
        case '/laundry/building':
          selected = r.method == 'DELETE' ? null : r.data['building_id'];
          body = {'ok': true};
        case '/laundry/lookup':
          body = {
            'washer':
                places.where((p) => p['code'] == r.data['code']).firstOrNull
          };
        case '/admin/laundry/buildings':
          final newBuilding = {
            'id': (dorms.last['id'] as int) + 1,
            'name': r.data['name'] as String,
            'active': true
          };
          dorms.add(newBuilding);
          body = newBuilding;
        case final p when p.startsWith('/admin/laundry/buildings/'):
          dorms
              .firstWhere((d) => d['id'].toString() == p.split('/').last)
              .addAll(Map<String, Object>.from(r.data));
          body = {'ok': true};
        case final p when p.startsWith('/admin/laundry/washers?'):
          body = {
            'washers': places
                .where((place) =>
                    place['building_id'].toString() ==
                    r.uri.queryParameters['building_id'])
                .toList()
          };
        case '/admin/laundry/washers' when r.method == 'DELETE':
          places.removeWhere((p) => p['code'] == r.data['code']);
          body = {'ok': true};
        case '/admin/laundry/washers':
        case '/laundry/washers':
          if (conflict) {
            next.reject(DioException.badResponse(
                statusCode: 409,
                requestOptions: r,
                response: Response(requestOptions: r, statusCode: 409, data: {
                  'code': 'washer_conflict',
                  'error': '设备码或位置已有登记',
                  'washer': places.first
                })));
            return;
          }
          places.removeWhere((p) => p['code'] == r.data['code']);
          places.add(Map<String, dynamic>.from(r.data));
          body = {'washer': places.last, 'pending': false};
        default:
          throw StateError('unexpected ${r.path}');
      }
      next.resolve(Response(requestOptions: r, data: body, statusCode: 200));
    }));
  LaundryRepository repo([int account = 42]) => LaundryRepository(
      dio, PublishSessionScope(accountId: account, accountSessionEpoch: 0));
}

class _Auth extends ChangeNotifier implements AuthProvider {
  _Auth([_Campus? campus]) : dio = (campus ?? _Campus()).dio;
  @override
  final Dio dio;
  @override
  User? user =
      User(id: 42, studentId: '', nickname: '甲', createdAt: DateTime(2025));
  @override
  bool get isLoggedIn => user != null;
  @override
  int accountSessionEpoch = 0;
  void changeAccount(User? next) {
    accountSessionEpoch++;
    user = next;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Secrets extends MemorySecretStore {
  bool locked = false;
  @override
  Future<void> delete(String key) async {
    if (locked) throw StateError('locked');
    await super.delete(key);
  }
}

class _Api implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  int result = 0;
  Completer<void>? pending;
  Object? payload;
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls.add(options);
    await requestStream?.drain<void>();
    await pending?.future;
    final data = payload ??
        switch (options.uri.pathSegments.last) {
          'captcha' => null,
          'login' => {'token': 'fixture'},
          'running' => [
              {
                'status': 40,
                'storeName': '甲楼',
                'deviceNo': '02',
                'remainTime': 1200
              },
              {'status': 30, 'remainTime': 60},
              {'status': '40', 'isPauseStatus': 1, 'remainTime': 300},
            ],
          'near' => {
              'storeList': [
                {
                  'id': 1,
                  'name': '甲楼洗衣房',
                  'storeInfo': [
                    {'category': 1, 'access': 2, 'num': 5},
                    {'category': 2, 'access': 1, 'num': 3}
                  ]
                },
                {
                  'id': 2,
                  'name': '乙楼洗衣房',
                  'storeInfo': [
                    {'category': 1, 'num': 5}
                  ]
                },
              ]
            },
          'scanWasherCode' => {
              'result': {
                'deviceId': '5',
                'deviceNo': '01',
                'createOrderEnabled':
                    options.data['qrCode'] == washerLink(_code).toString(),
                'reason': '使用中'
              }
            },
          'info' when options.uri.path.contains('/store/') => {
              'deviceTags': [
                {
                  'deviceTypeId': 8,
                  'deviceTypeName': '滚筒',
                  'idleNum': 1,
                  'totalNum': 2
                }
              ]
            },
          'info' => {
              'deviceWashModel': [
                {'workModelName': '标准洗', 'basePrice': 345, 'time': 45},
                {'workModelName': '隐藏套餐', 'hide': 1}
              ]
            },
          _ => throw StateError('意外请求 ${options.path}'),
        };
    return ResponseBody.fromString(
        jsonEncode({'data': data, 'code': result}), 200,
        headers: {
          'content-type': ['application/json']
        });
  }
}

class _External implements ExternalNavigator {
  final links = <Uri>[];
  @override
  Future<bool> open(Uri uri) async {
    links.add(uri);
    return links.length > 1;
  }
}

class _Alarm implements ReminderNotificationClient {
  bool allowed = false;
  int? id;
  @override
  Future<void> initializeCourseReminders() async {}
  @override
  Future<bool> requestCourseReminderPermissions() async => allowed;
  @override
  Future<bool> scheduleCalendarReminder(
      {required int id,
      required String title,
      required String body,
      required DateTime scheduledTime,
      required String payload}) async {
    this.id = id;
    return true;
  }

  @override
  Future<void> cancelCalendarReminder(int id) async {
    expect(this.id, id);
    this.id = null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);
  late _Api http;
  late _Campus campus;
  late UjingApi api;
  late LaundryController model;
  bool current = true;
  setUp(() {
    current = true;
    AppPreferencesStore.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    campus = _Campus();
    http = _Api();
    api = UjingApi(adapter: http);
    model = LaundryController(42, () => current,
        repository: campus.repo(), api: api);
  });
  tearDown(() => model.dispose());

  test('只识别机身原始链接或 18 位码，拒绝吹风机、外站和附加参数', () {
    const link = 'https://q.ujing.com.cn/ucqrc/index.html?cd=$_code';
    for (final input in [_code, link]) {
      expect(washerCode(input), _code);
    }
    for (final input in [
      'https://h5.qiekj.com/skip?NQT=foo',
      'https://example.org/?cd=$_code',
      '$link&next=x',
      '1234'
    ]) {
      expect(washerCode(input), isNull);
    }
  });

  test('本机收藏按账号隔离，过期立即移除登录和旧状态，保留本人收藏', () async {
    await model.init();
    await model.saveFavorites([_favorite]);
    expect(http.calls, isEmpty);
    final other =
        LaundryController(43, () => true, repository: campus.repo(43));
    addTearDown(other.dispose);
    await other.init();
    expect(other.favorites, isEmpty);
    await model.connect('10000000000', '0000');
    await pumpEventQueue();
    expect(model.states[_code]?.free, isTrue);
    expect(model.orders.map((o) => o.finish != null), [true, false, false]);
    http.result = 401;
    await model.refresh();
    expect(model.connected, isFalse);
    expect(model.states, isEmpty);
    expect(model.orders, isEmpty);
    final reopened =
        LaundryController(42, () => true, repository: campus.repo());
    addTearDown(reopened.dispose);
    await reopened.init();
    expect(reopened.connected, isFalse);
    expect(reopened.favorites, [_favorite]);
  });

  test('登录与查询严格分离，空闲字段缺失不计作可用，拒绝访问不当作空列表', () async {
    await api.sendCode('10000000000');
    final token = await api.login('10000000000', '0000');
    expect(
        http.calls.every((call) => !call.headers.containsKey('Authorization')),
        isTrue);
    final rooms = await api.rooms(token);
    expect(rooms.first.free, 2);
    expect(rooms.last.free, isNull);
    expect(http.calls.last.headers['Authorization'], 'Bearer fixture');
    expect(
        http.calls.every((call) =>
            call.uri.host == 'phoenix.ujing.online' && !call.followRedirects),
        isTrue);
    http.payload = {
      'result': {'deviceId': '5'}
    };
    await expectLater(api.washer(token, _code), throwsA(isA<UjingFailure>()));
    http.result = 403;
    await expectLater(api.rooms(token), throwsA(isA<UjingFailure>()));
  });

  test('短信验证码走双 v1 登录入口，用占位参数跳过一键登录风控', () async {
    await api.sendCode('10000000000');
    final request = http.calls.single;
    expect(request.uri.path, '/api/v1/v1/captcha');
    expect(request.uri.queryParameters, {
      'mobile': '10000000000',
      'type': '1',
      'sessionId': 'AFS_SWITCH_OFF',
      'token': 'AFS_SWITCH_OFF',
      'sig': 'AFS_SWITCH_OFF',
    });
    expect(request.headers['x-app-code'], 'ZA');
    expect(request.headers.containsKey('Authorization'), isFalse);
  });

  test('换号后旧登录响应丢弃，不保存会话和查询订单', () async {
    await model.init();
    http.pending = Completer<void>();
    final login = model.connect('10000000000', '0000');
    current = false;
    http.pending!.complete();
    await login;
    expect(model.connected, isFalse);
    expect(http.calls, hasLength(1));
  });

  test('拒绝通知权限不记录提醒，授权后可替换和取消', () async {
    final previous = ReminderNotificationClient.instance;
    final alarm = _Alarm();
    ReminderNotificationClient.register(alarm);
    addTearDown(() => ReminderNotificationClient.register(previous));
    await model.init();
    final time = DateTime.now().add(const Duration(minutes: 20));
    await expectLater(model.setAlarm(time), throwsA(isA<UjingFailure>()));
    expect(model.alarm, isNull);
    alarm.allowed = true;
    await model.setAlarm(time);
    final firstId = alarm.id;
    expect(firstId, isNotNull);
    await model.setAlarm(time.add(const Duration(minutes: 10)));
    expect(alarm.id, firstId);
    await model.setAlarm(null);
    expect(alarm.id, isNull);
    expect(model.alarm, isNull);
  });

  test('断开失败只重试清除凭据，不再查询旧账号', () async {
    final secrets = _Secrets();
    final active = LaundryController(42, () => true,
        repository: campus.repo(),
        api: UjingApi(adapter: http),
        secrets: secrets);
    addTearDown(active.dispose);
    await active.init();
    await active.connect('10000000000', '0000');
    await pumpEventQueue();
    secrets.locked = true;
    await active.disconnect();
    expect(active.cleanupFailed, isTrue);
    expect(active.orders, isEmpty);
    secrets.locked = false;
    await active.disconnect();
    expect(active.cleanupFailed, isFalse);
    expect(active.connected, isFalse);
    expect(http.calls.map((call) => call.path), ['login', 'orders/running']);
  });

  test('账号退出清除会话与定时提醒，保留本机收藏', () async {
    final previous = ReminderNotificationClient.instance;
    final alarm = _Alarm()..allowed = true;
    ReminderNotificationClient.register(alarm);
    addTearDown(() => ReminderNotificationClient.register(previous));
    await model.init();
    await model.saveFavorites([_favorite]);
    await model.connect('10000000000', '0000');
    await pumpEventQueue();
    await model.setAlarm(DateTime.now().add(const Duration(minutes: 20)));
    current = false;
    await LaundryController.clearConnection(42);
    expect(alarm.id, isNull);
    final restored = LaundryController(42, () => true,
        repository: campus.repo(), api: UjingApi(adapter: http));
    addTearDown(restored.dispose);
    await restored.init();
    expect(restored.alarm, isNull);
    expect(restored.connected, isFalse);
    expect(restored.favorites, [_favorite]);
  });

  Future<void> open(WidgetTester tester,
      {bool localOnly = false,
      bool compact = false,
      bool reduced = true,
      bool settle = true}) async {
    tester.view.devicePixelRatio = 1;
    await setGoldenViewport(
        tester, compact ? const Size(320, 720) : GoldenViewports.phone390x844);
    final controller = localOnly
        ? LaundryController(42, () => current,
            repository: campus.repo(),
            api: UjingApi(adapter: http, enableQueries: false))
        : model;
    if (localOnly) addTearDown(controller.dispose);
    unawaited(controller.init());
    await tester.pumpWidget(GoldenTestApp(
        disableAnimations: reduced,
        textScaler:
            compact ? const TextScaler.linear(1.5) : TextScaler.noScaling,
        home: ChangeNotifierProvider<LaundryController?>.value(
            value: controller, child: const DormDevicesPage())));
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('关闭 U净 查询时，收藏、菜单和前台恢复均不显示查询或发请求', (tester) async {
    FlutterSecureStorage.setMockInitialValues(
        {'ujing_session_42': 'old-fixture'});
    final previous = ReminderNotificationClient.instance;
    final alarm = _Alarm()..allowed = true;
    ReminderNotificationClient.register(alarm);
    addTearDown(() => ReminderNotificationClient.register(previous));
    await open(tester, localOnly: true);

    void expectLocalOnly() {
      for (final text in [
        '连接 U净',
        '重新连接',
        '附近洗衣房',
        '绑定 U净 账号',
        '未查询',
        '套餐',
        '进度',
        '我的洗衣',
        '我的订单'
      ]) {
        expect(find.textContaining(text), findsNothing, reason: text);
      }
      expect(http.calls, isEmpty);
    }

    expectLocalOnly();
    expect(find.text('打开 U净'), findsOneWidget);
    await tap(tester, '扫码');
    await tap(tester, '仅收藏到本机');
    expectLocalOnly();
    expect(find.text('相机扫码'), findsOneWidget);
    expect(find.text('从相册识别'), findsOneWidget);
    await tester.enterText(
        find.byType(TextField).first, washerLink(_code).toString());
    await tester.enterText(find.byType(TextField).last, '靠窗');
    await tap(tester, '保存到本机');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expectLocalOnly();
    await tap(tester, '靠窗');
    expectLocalOnly();
    expect(find.text('打开 U净 首页'), findsOneWidget);
    expect(find.text('打开机身链接'), findsOneWidget);
    expect(find.text('编辑或移除收藏'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, '自定');
    await tester.enterText(find.byType(TextField), '25');
    await tap(tester, '确定');
    await tap(tester, '开始计时');
    expect(find.text('25'), findsOneWidget);
    expect(campus.calls.map((e) => e.path), ['/laundry']);
    expect(alarm.id, isNotNull);
    expectLocalOnly();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('默认启用 U净 查询，启动时恢复已保存的会话并刷新', (tester) async {
    FlutterSecureStorage.setMockInitialValues(
        {'ujing_session_42': 'old-fixture'});
    await open(tester);
    expect(http.calls, isNotEmpty);
    expect(http.calls.first.uri.pathSegments.last, 'running');
    expect(http.calls.first.headers['Authorization'], 'Bearer old-fixture');
    expect(find.text('我的洗衣'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('绑定 U净 后从收藏和连接进入洗衣房与套餐，返回后可筛选空闲', (tester) async {
    await open(tester);
    await model.saveFavorites([_busy]);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('收藏洗衣机'));
    await tester.tap(find.byTooltip('收藏洗衣机'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, _code);
    await tester.enterText(find.byType(TextField).last, '靠窗');
    await tap(tester, '保存到本机');
    expect(find.text('靠窗'), findsOneWidget);
    expect(http.calls, isEmpty);
    await tap(tester, '绑定 U净 账号');
    await tester.enterText(find.byType(TextField).first, '10000000000');
    await tap(tester, '获取验证码');
    await tester.enterText(find.byType(TextField).last, '0000');
    await tap(tester, '绑定');
    expect(find.text('1 台空闲'), findsOneWidget);
    expect(find.text('我的洗衣'), findsOneWidget);
    http.result = 403;
    await tap(tester, '附近洗衣房');
    expect(find.textContaining('U净未允许'), findsOneWidget);
    http.result = 0;
    await tap(tester, '重试');
    expect(find.text('空闲数未知'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '丙楼');
    await tester.pumpAndSettle();
    expect(find.text('未找到匹配的洗衣房'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '甲楼');
    await tester.pumpAndSettle();
    expect(find.text('乙楼洗衣房'), findsNothing);
    await tap(tester, '甲楼洗衣房');
    await tap(tester, '滚筒');
    expect(find.text('¥3.45'), findsOneWidget);
    expect(find.text('隐藏套餐'), findsNothing);
    for (var i = 0; i < 3; i++) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(find.text('靠门'), findsOneWidget);
    await tap(tester, '只看空闲');
    expect(find.text('靠门'), findsNothing);
    expect(find.text('靠窗'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('切换校园账号会关闭收藏菜单与表单，不能继续查看旧账号资料', (tester) async {
    final auth = _Auth();
    addTearDown(auth.dispose);
    await model.init();
    await model.saveFavorites([_favorite]);
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth, child: const GoldenTestApp(home: DormDevicesScreen())));
    await tester.pumpAndSettle();
    await tap(tester, '靠窗');
    expect(find.text('编辑或移除收藏'), findsOneWidget);
    auth.changeAccount(
        User(id: 43, studentId: '', nickname: '乙', createdAt: DateTime(2025)));
    await tester.pumpAndSettle();
    expect(find.text('编辑或移除收藏'), findsNothing);
    expect(find.text('靠窗'), findsNothing);
    await tap(tester, '绑定 U净 账号');
    await tester.enterText(find.byType(TextField).first, '10000000000');
    auth.changeAccount(null);
    await tester.pumpAndSettle();
    expect(find.text('10000000000'), findsNothing);
    expect(find.text('登录沈理校园'), findsOneWidget);
    auth.changeAccount(User(
        id: 42,
        studentId: '',
        nickname: '甲',
        createdAt: DateTime(2025),
        legalConsentsRequired: true));
    await tester.pumpAndSettle();
    expect(find.text('查看协议'), findsOneWidget);
    expect(find.text('靠窗'), findsNothing);
  });

  testWidgets('吹风只唤起支付宝扫码器，失败保留现场操作和重试', (tester) async {
    final previous = ExternalNavigator.current();
    final external = _External();
    ExternalNavigator.register(external);
    addTearDown(() => ExternalNavigator.register(previous));
    await open(tester, localOnly: true);
    await tap(tester, '吹风机');
    await tap(tester, '打开支付宝扫一扫');
    expect(find.textContaining('未能打开支付宝'), findsOneWidget);
    await tap(tester, '打开支付宝扫一扫');
    expect(find.textContaining('未能打开支付宝'), findsNothing);
    expect(external.links.last.toString(),
        'alipays://platformapi/startApp?appId=10000007&showOthers=YES');
    await tap(tester, '洗衣机');
    await tap(tester, '打开 U净');
    expect(external.links.last.toString(), 'ujing://index');
    expect(http.calls, isEmpty);
  });
  test('换楼时丢弃旧响应，查找与登记只发送机身码及结构化位置', () async {
    await model.init();
    await pumpEventQueue();
    final delayed = campus.pending = Completer<void>();
    final first = model.reloadBuilding();
    await pumpEventQueue();
    campus.pending = null;
    campus.selected = 120;
    await model.reloadBuilding();
    delayed.complete();
    await first;
    expect(model.home!.selected, 120);
    expect(
        campus.calls.every((r) =>
            r.extra['expectedAuthUserId'] == 42 &&
            r.extra['expectedAuthSessionEpoch'] == 0),
        isTrue);
  });

  testWidgets('窄屏大字楼栋随接口滚动，确认固定、换楼、解绑和停用过滤', (tester) async {
    campus.selected = null;
    await open(tester, localOnly: true, compact: true);
    expect(find.text('选择宿舍楼'), findsOneWidget);
    await tap(tester, '选择宿舍楼');
    expect(find.text('停用楼'), findsNothing);
    final before = tester.getTopLeft(find.text('确定'));
    await tap(tester, campus.dorms.last['name'] as String);
    expect(tester.getTopLeft(find.text('确定')), before);
    await tap(tester, '确定');
    expect(find.text('新苑'), findsOneWidget);
    expect(find.text('登记第一台洗衣机'), findsOneWidget);
    await tap(tester, '换楼');
    await tap(tester, '8 号楼');
    await tap(tester, '确定');
    expect(campus.selected, 8);
    await tap(tester, '换楼');
    await tap(tester, '清除绑定');
    expect(campus.selected, isNull);
    expect(find.text('本楼洗衣机'), findsOneWidget);
  });

  testWidgets('加载和离线可重试，旧收藏保留在本机，主动登记才发设备码', (tester) async {
    campus.pending = Completer<void>();
    AppPreferencesStore.setMockInitialValues({
      'laundry_favorites_42': [
        jsonEncode({'code': _code, 'room': '旧楼', 'name': '旧收藏'})
      ]
    });
    await open(tester, localOnly: true, settle: false);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('正在读取宿舍楼'), findsOneWidget);
    campus.offline = true;
    campus.pending!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('无法连接洗衣服务'), findsOneWidget);
    expect(find.text('旧收藏'), findsOneWidget);
    campus.offline = false;
    await tap(tester, '重试');
    expect(
        campus.calls.every((e) => e.method == 'GET' && e.data == null), isTrue);
    await tap(tester, '旧收藏');
    await tap(tester, '查找或登记共享位置');
    expect(campus.calls.last.data, {'code': _code});
    expect(find.text('这是第几台？'), findsOneWidget);
    await tap(tester, '更换');
    await tester.enterText(find.byType(TextFormField).first, '7');
    await tap(tester, '确定');
    await tap(tester, '2');
    await tap(tester, '保存');
    expect(campus.places.single,
        {'code': _code, 'building_id': 8, 'floor': 7, 'position': 2});
    expect(find.text('七层'), findsOneWidget);
  });

  Future<void> scan(WidgetTester tester, String code) async {
    await tap(tester, '扫码');
    await tester.enterText(find.byType(TextField).first, code);
    await tap(tester, '查找洗衣机');
  }

  testWidgets('扫码命中另一栋楼不换楼，位置冲突可查看已有登记', (tester) async {
    campus.populate();
    campus.selected = 1;
    await open(tester, localOnly: true, compact: true);
    await scan(tester, campus.places.first['code']);
    expect(find.text('你面前的是第 1 台'), findsOneWidget);
    expect(find.text('8 号楼一层'), findsOneWidget);
    expect(campus.selected, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await scan(tester, _code);
    await tap(tester, '更换');
    await tester.enterText(find.byType(TextFormField).first, '1');
    await tap(tester, '确定');
    await tap(tester, '2');
    campus.conflict = true;
    await tap(tester, '保存');
    expect(find.text('设备码或位置已有登记'), findsOneWidget);
    expect(find.text('查看已有登记').hitTestable(), findsOneWidget);
    await tap(tester, '查看已有登记');
    expect(find.text('第 1 台'), findsOneWidget);
    expect(find.textContaining('你面前的是'), findsNothing);
    expect(campus.selected, 1);
  });

  testWidgets('分层、设为常用和纠错，关闭 U净 查询时仅提示去 U净 查看空闲情况', (tester) async {
    campus.populate();
    await open(tester, localOnly: true);
    expect(find.text('三层'), findsOneWidget);
    expect(find.textContaining('空闲情况请在 U净 查看'), findsOneWidget);
    await tester.tap(find.text('2').first);
    await tester.pumpAndSettle();
    expect(find.text('第 2 台'), findsOneWidget);
    await tap(tester, '设为常用');
    expect(campus.calls, hasLength(1));
    await tester.tap(find.text('2').first);
    await tester.pumpAndSettle();
    expect(find.text('取消常用'), findsOneWidget);
    await tap(tester, '位置不对，改一下');
    await tap(tester, '9');
    await tap(tester, '保存');
    expect(campus.calls.where((e) => e.method == 'PUT').single.data['position'],
        9);
    expect(find.text('9'), findsOneWidget);
    expect(http.calls, isEmpty);
  });

  testWidgets('计时水面仅在播放期间运动，到点可确认，减少动态时保留静态画面', (tester) async {
    final old = ReminderNotificationClient.instance;
    final alarm = _Alarm()..allowed = true;
    ReminderNotificationClient.register(alarm);
    addTearDown(() => ReminderNotificationClient.register(old));
    final wave = find.byKey(const ValueKey('laundry-wave'));
    await open(tester, localOnly: true, reduced: false);
    expect(wave, findsNothing);
    await tester.tap(find.text('开始计时'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final start = tester.widget<Transform>(wave).transform;
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.widget<Transform>(wave).transform, isNot(start));
    await tester.pumpWidget(const SizedBox());
    await open(tester, localOnly: true, compact: true);
    expect(find.text('改时间'), findsOneWidget);
    expect(wave, findsNothing);
    await tap(tester, '取消');
    expect(find.text('开始计时'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    AppPreferencesStore.setMockInitialValues({
      'laundry_alarm_42': DateTime.now().millisecondsSinceEpoch - 60000,
      'laundry_timer_42': ['45', '8 号楼一层，第 2 台']
    });
    alarm.id = 1500000011;
    await open(tester, localOnly: true, reduced: false);
    expect(find.text('该取衣服了'), findsOneWidget);
    expect(wave, findsNothing);
    await tap(tester, '取好了');
    expect(find.text('开始计时'), findsOneWidget);
  });

  testWidgets('管理入口按角色显示，可新增、改名、停用和删除设备', (tester) async {
    campus.populate();
    final auth = _Auth(campus);
    addTearDown(auth.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth, child: const GoldenTestApp(home: DormDevicesScreen())));
    await tester.pumpAndSettle();
    expect(find.text('管理楼栋和洗衣机'), findsNothing);
    auth.changeAccount(User(
        id: 11,
        studentId: '',
        nickname: '管',
        createdAt: DateTime(2025),
        role: 'admin'));
    await tester.pumpAndSettle();
    await tap(tester, '管理楼栋和洗衣机');
    await tap(tester, '新增楼栋');
    await tester.enterText(find.byType(TextFormField), '新楼');
    await tap(tester, '保存');
    await tap(tester, '新楼');
    await tap(tester, '编辑楼栋');
    await tester.enterText(find.byType(TextFormField), '东楼');
    await tap(tester, '启用楼栋');
    await tap(tester, '保存');
    expect(campus.dorms.last['active'], false);
    expect(find.text('东楼'), findsOneWidget);
    await tap(tester, '8 号楼');
    await tap(tester, '1 层第 1 台');
    await tap(tester, '10');
    await tap(tester, '保存');
    expect(find.text('1 层第 10 台'), findsOneWidget);
    final target = find.byTooltip('删除登记').last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
    await tap(tester, '确认删除');
    expect(find.text('1 层第 10 台'), findsNothing);
    auth.changeAccount(null);
    await tester.pumpAndSettle();
    expect(find.text('管理楼栋和洗衣机'), findsNothing);
  });
}
