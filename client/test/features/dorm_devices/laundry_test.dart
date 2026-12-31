import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/features/dorm_devices/dorm_devices_screen.dart';
import 'package:shenliyuan/features/dorm_devices/dorm_platform.dart';
import 'package:shenliyuan/features/dorm_devices/dryer_section.dart';
import 'package:shenliyuan/features/dorm_devices/laundry_controller.dart';
import 'package:shenliyuan/features/dorm_devices/penguin_api.dart';
import 'package:shenliyuan/features/dorm_devices/penguin_captcha.dart';
import 'package:shenliyuan/features/dorm_devices/penguin_gateway.dart';
import 'package:shenliyuan/features/dorm_devices/penguin_location.dart';
import 'package:shenliyuan/features/dorm_devices/penguin_protocol.dart';
import 'package:shenliyuan/features/dorm_devices/penguin_session.dart';
import 'package:shenliyuan/features/dorm_devices/ujing_api.dart';
import 'package:shenliyuan/features/dorm_devices/life798.dart';
import 'package:shenliyuan/features/dorm_devices/water_service.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/features/dorm_devices/laundry_repository.dart';
import 'package:shenliyuan/services/publish_session_scope.dart';
import 'package:shenliyuan/platform/app_platform.dart';
import 'package:shenliyuan/platform/contracts/external_navigator.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/platform/contracts/reminder_notification_client.dart';
import 'package:shenliyuan/platform/contracts/secure_store.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/widgets/settings/settings_switch.dart';
import 'package:shenliyuan/screens/scan_screen.dart';

import '../../../tool/dryer_demo.dart' as demo;
import '../../helpers/golden_test_app.dart';
import '../../helpers/golden_viewport.dart';
import '../../helpers/load_test_fonts.dart';

const _code = '000000000000000001';
const _nqt = '12345678-1234-4234-8234-123456789abc';
const _penguin =
    'https://h5.qiekj.com/skip?Company=qiekj&CommunicateType=1&Ver=4&NQT=$_nqt';
const _favorite = (code: _code, room: '甲楼一层', name: '靠窗');
const _busy = (code: '000000000000000002', room: '甲楼一层', name: '靠门');

Washer _washer(String code, int position) => (
      id: null,
      code: code,
      building: 8,
      floor: 1,
      position: position,
      brand: DormBrand.ujing,
      device: DormDevice.washer,
      pending: false,
      mine: false
    );

class _Water implements WaterService {
  WaterAccount? bound;
  WaterReceipt? finished;
  final log = <String>[];
  @override
  Future<WaterAccount?> account() async => bound;
  @override
  Future<void> sendCode(String phone) async => log.add('send');
  @override
  Future<void> bind(String phone, String code) async => bound =
      (phoneTail: '0000', balanceFen: 1260, todayCount: 2, todayFen: 24);
  @override
  Future<void> unbind() async => bound = null;
  @override
  Future<void> start(String code) async => log.add('start $code');
  @override
  Future<WaterReceipt?> progress(String code) async => finished;
  @override
  Future<WaterReceipt> stop(String code) async {
    log.add('stop');
    if (log.where((e) => e == 'stop').length == 1) {
      throw const WaterFailure('没有停下来，请重试');
    }
    return (paidFen: 12, milliliters: 800, balanceFen: 1248);
  }

  @override
  Future<List<WaterRecord>> records() async => const [];
  @override
  Future<Uri> topUp(int fen) async => Uri.parse('alipays://pay/$fen');
  @override
  Uri get support => Uri.parse('https://example.org');
}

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
  bool subscriptionsEnabled = false;
  bool offline = false;
  bool missingRoute = false;
  bool conflict = false;
  Completer<void>? pending;
  final shares = <Map<String, dynamic>>[];
  final observations = <Map<String, dynamic>>[];
  final pendingPlaces = <Map<String, dynamic>>[];
  Completer<void>? reviewing;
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
      if (missingRoute) {
        next.reject(DioException.badResponse(
            statusCode: 404,
            requestOptions: r,
            response: Response(
                requestOptions: r,
                statusCode: 404,
                data: '404 page not found')));
        return;
      }
      if (offline) {
        next.reject(
            DioException.connectionError(requestOptions: r, reason: 'offline'));
        return;
      }
      Object? body;
      switch (r.path) {
        case '/laundry/observations':
          body = {'ok': true};
        case '/laundry/live':
          body = {
            'estimates': <String, dynamic>{
              for (final row in shares) row['code']: row['ends_at']
            },
            'own': shares,
            'subscription': null,
            'observations': observations,
            'subscriptions_enabled': subscriptionsEnabled
          };
        case '/laundry/share':
          if (r.method == 'DELETE') {
            shares.clear();
            body = {'ok': true};
          } else {
            final row = <String, dynamic>{
              'id': 1,
              ...Map<String, dynamic>.from(r.data)
            };
            shares
              ..clear()
              ..add(row);
            body = row;
          }
        case '/laundry':
          body = {
            'buildings': dorms,
            'building_id': old,
            'washers': places
                .where((p) =>
                    p['building_id'] == old &&
                    (p['brand'] == null || p['brand'] == 'ujing'))
                .toList()
          };
        case final p when p == '/dorm' || p.startsWith('/dorm?'):
          final view =
              int.tryParse(r.uri.queryParameters['building_id'] ?? '') ?? old;
          body = {
            'buildings': [
              for (final d in dorms)
                {
                  ...d,
                  'brands': {
                    for (final device in ['washer', 'dryer', 'water'])
                      device: {
                        for (final p in [...places, ...pendingPlaces])
                          if (p['building_id'] == d['id'] &&
                              (p['device'] ?? 'washer') == device)
                            p['brand'] ?? 'ujing'
                      }.toList()
                  }
                }
            ],
            'home_id': old,
            'building_id': view,
            'devices': [
              for (final p in places)
                if (p['building_id'] == view)
                  {
                    ...p,
                    'brand': p['brand'] ?? 'ujing',
                    'device': p['device'] ?? 'washer',
                    'pending': false,
                    'mine': false
                  },
              for (final p in pendingPlaces)
                if (p['building_id'] == view)
                  {
                    ...p,
                    'brand': p['brand'] ?? 'ujing',
                    'device': p['device'] ?? 'washer',
                    'pending': true,
                    'mine': true,
                    if (p['brand'] != null && p['brand'] != 'ujing')
                      'id': pendingPlaces.indexOf(p) + 1
                  }
            ]
          };
        case '/laundry/building':
          selected = r.method == 'DELETE' ? null : r.data['building_id'];
          body = {'ok': true};
        case '/feedback/tickets':
          body = {'ok': true};
        case '/laundry/lookup':
          body = {
            'washer':
                places.where((p) => p['code'] == r.data['code']).firstOrNull
          };
        case '/dorm/lookup':
          body = {
            'device': [...places, ...pendingPlaces]
                .where((p) =>
                    p['code'] == r.data['code'] &&
                    p['brand'] == r.data['brand'])
                .firstOrNull
          };
        case '/laundry/registrations':
        case '/admin/laundry/registrations':
          body = {
            'registrations': [
              for (final w in pendingPlaces)
                if (w['brand'] == null || w['brand'] == 'ujing')
                  {
                    ...w,
                    'id': int.parse(w['code'].substring(14)),
                    'created_at': '2026-12-26T09:00:00Z'
                  }
            ]
          };
        case '/admin/dorm/pending':
          body = {
            'devices': [
              for (final w in pendingPlaces)
                if (w['brand'] != null && w['brand'] != 'ujing')
                  {
                    ...w,
                    'id': pendingPlaces.indexOf(w) + 1,
                    'created_at': '2026-12-26T09:00:00Z'
                  }
            ]
          };
        case final path when path.endsWith('/review'):
          await reviewing?.future;
          if (path.contains('/admin/dorm/')) {
            final id = int.parse(path.split('/')[4]);
            final submitted = pendingPlaces[id - 1];
            pendingPlaces.remove(submitted);
            if (r.data['decision'] == 'approve') places.add(submitted);
          } else {
            final id = int.parse(path.split('/')[4]);
            final submitted = pendingPlaces
                .firstWhere((w) => int.parse(w['code'].substring(14)) == id);
            pendingPlaces.remove(submitted);
            if (r.data['decision'] == 'approve') places.add(submitted);
          }
          body = {'ok': true};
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
        case final p
            when p.startsWith('/admin/dorm/devices/') && r.method == 'DELETE':
          final id = int.parse(p.split('/').last);
          places.removeWhere((place) => place['id'] == id);
          body = {'ok': true};
        case '/dorm/devices':
          pendingPlaces.add(Map<String, dynamic>.from(r.data));
          body = {'device': pendingPlaces.last, 'pending': true};
        case final p when p.startsWith('/dorm/devices/') && r.method == 'PUT':
          body = {'device': r.data, 'pending': false};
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
          final target = r.method == 'POST' ? pendingPlaces : places;
          target.add(Map<String, dynamic>.from(r.data));
          body = {'washer': target.last, 'pending': r.method == 'POST'};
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

class _FailedSharingPreferences extends MemoryPreferencesStore {
  @override
  Future<bool> setBool(String key, bool value) async {
    if (key.startsWith('laundry_status_')) return false;
    throw PlatformException(code: 'write_failed');
  }
}

class _Secrets extends MemorySecretStore {
  bool locked = false;
  @override
  Future<String?> read(String key) async {
    if (locked) throw StateError('locked');
    return super.read(key);
  }

  @override
  Future<void> delete(String key) async {
    if (locked) throw StateError('locked');
    await super.delete(key);
  }
}

class _TestUjing extends UjingApi {
  _TestUjing(_Api transport) : super(adapter: transport);
  @override
  bool checkoutEnabled = false;
}

class _Api implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  String? dropPath;
  int result = 0;
  int? storeResult;
  Completer<void>? pending;
  Object? payload;
  final idle = {_code};
  final remain = <String, int>{};
  int status = 10;
  int? afterCommand;
  List<Map<String, dynamic>>? running;
  int? countdown;
  bool? allowClean;
  String amount = '4.00';
  String deviceId = '5';
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls.add(options);
    await requestStream?.drain<void>();
    await pending?.future;
    if (options.path == dropPath) {
      throw DioException(
          requestOptions: options, type: DioExceptionType.receiveTimeout);
    }
    if (afterCommand != null &&
        (options.path.contains('/control/') ||
            options.path.endsWith('/cancel'))) {
      status = afterCommand!;
    }
    final data = payload ??
        switch (options.uri.pathSegments.last) {
          'captcha' => null,
          'create' => {'orderId': 'T-17'},
          'detail' => {
              'orderId': 'T-17',
              'storeId': '1',
              'deviceId': deviceId,
              'storeName': '甲楼洗衣房',
              'deviceNo': '01',
              'payPrice': amount,
              'status': status,
              if (countdown != null) 'countDown': countdown,
              if (allowClean != null) 'selfCleanEnable': allowClean,
              if (status == 51) 'statusRemark': '已取消'
            },
          'arguments' => {
              'payInfo': {'orderInfo': 'fixture-order'}
            },
          'cancel' || 'start' || 'selfClean' => null,
          'login' => {'token': 'fixture'},
          'running' => running ??
              [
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
                'deviceTypeId': 8,
                'deviceNo': '01',
                'createOrderEnabled':
                    idle.contains(washerCode(options.data['qrCode'])),
                'remainTime': remain[washerCode(options.data['qrCode'])],
                'reason': '此设备正在运行中，请使用其他设备'
              }
            },
          'reserve' => {
              'devices': [
                {
                  'device': {
                    'deviceTypeName': '滚筒',
                    'deviceTypeId': 8,
                    'free': 0,
                    'total': 8,
                    'waitTime': '12'
                  }
                },
                {
                  'device': {'deviceTypeName': '烘干机', 'total': 2}
                },
              ]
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
              'deviceNo': '01',
              'storeId': '1',
              'storeName': '甲楼洗衣房',
              'deviceWashModel': [
                {
                  'workModelName': '超强洗',
                  'workModelId': 3,
                  'time': 60,
                  'basePrice': 400,
                  'additionDevices': {
                    'washingPartnerFeature': [
                      for (final key in [
                        'wp_detergentGearId',
                        'wp_disinfectantGearId'
                      ])
                        {
                          'key': key,
                          'options': [
                            {'id': 2, 'name': '标准量', 'price': '120'},
                            {'name': '价格缺失'},
                            {'name': '已停用', 'price': 50, 'hide': 1}
                          ]
                        }
                    ]
                  }
                },
                {'workModelName': '标准洗', 'basePrice': 345, 'time': 45},
                {'workModelName': '隐藏套餐', 'hide': 1}
              ]
            },
          _ => throw StateError('意外请求 ${options.path}'),
        };
    final code = options.path == 'app/washer/store/info'
        ? storeResult ?? result
        : result;
    return ResponseBody.fromString(
        jsonEncode({'data': data, 'code': code}), 200,
        headers: {
          'content-type': ['application/json']
        });
  }
}

class _Camera extends MobileScannerPlatform {
  bool denied = false;
  static final seen = StreamController<BarcodeCapture?>.broadcast();
  @override
  Stream<BarcodeCapture?> get barcodesStream => seen.stream;
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  Stream<DeviceOrientation> get deviceOrientationChangedStream =>
      const Stream.empty();
  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    if (denied) {
      throw const MobileScannerException(
          errorCode: MobileScannerErrorCode.permissionDenied);
    }
    return const MobileScannerViewAttributes(
        cameraDirection: CameraFacing.back,
        currentTorchMode: TorchState.off,
        size: Size(1080, 1920));
  }

  @override
  Widget buildCameraView() => const ColoredBox(color: Color(0xFF5B5E63));
  @override
  Future<void> updateScanWindow(Rect? window) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

class _External implements ExternalNavigator {
  final links = <Uri>[];
  @override
  Future<bool> open(Uri uri) async {
    links.add(uri);
    return links.length > 1;
  }
}

class _PenguinWire implements HttpClientAdapter {
  _PenguinWire(this.reply);
  final FutureOr<Map<String, dynamic>> Function(RequestOptions options) reply;
  final calls = <RequestOptions>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls.add(options);
    await requestStream?.drain<void>();
    final data = await Future.sync(() => reply(options));
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8']
    });
  }
}

class _Alarm implements ReminderNotificationClient {
  bool allowed = false;
  final scheduled = <int, DateTime>{};
  int writes = 0;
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
    writes++;
    scheduled[id] = scheduledTime;
    return true;
  }

  @override
  Future<void> cancelCalendarReminder(int id) async {
    scheduled.remove(id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    MobileScannerPlatform.instance = _Camera();
    await loadTestFonts();
  });
  late _Api http;
  late _Campus campus;
  late _TestUjing api;
  late LaundryController model;
  bool current = true;
  setUp(() {
    current = true;
    AppPreferencesStore.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    campus = _Campus();
    http = _Api();
    api = _TestUjing(http);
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

  test('在洗订单缺少剩余秒数时用开洗时间估算，排除已结束订单和暂停计时', () async {
    final start = DateTime.now().toUtc().subtract(const Duration(minutes: 5));
    final wash = {
      'status': 40,
      'washStartTime': start.toIso8601String(),
      'workTime': '30'
    };
    http.payload = [
      wash,
      {...wash, 'isPauseStatus': true},
      {...wash, 'workTime': 1},
      {...wash, 'statusRemark': '已取消'},
      for (final end in [50, 51, 52, 53]) {...wash, 'status': end},
    ];
    final orders = await api.running('fixture');
    expect(orders.map((o) => o.finish), [
      start.add(const Duration(minutes: 30)).toLocal(),
      null,
      null,
    ]);
  });

  test('登录与查询严格分离，空闲字段缺失不计作可用，拒绝访问不当作空列表', () async {
    await api.sendCode('10000000000');
    final token = await api.login('10000000000', '0000');
    expect(
        http.calls.every((call) => !call.headers.containsKey('Authorization')),
        isTrue);
    await api.running(token);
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
    await expectLater(api.running(token), throwsA(isA<UjingFailure>()));
  });

  test('同号不同门店不串单，设备编号不符不套用本人倒计时', () async {
    http.payload = {
      'result': {
        'deviceId': 8,
        'storeId': 2,
        'deviceNo': '36',
        'createOrderEnabled': false,
        'reason': '运行中'
      }
    };
    final machine = await api.washer('fixture', _code);
    for (final (device, store, match) in [
      (8, 2, true),
      (7, 2, false),
      (null, 2, true),
      (null, 3, false)
    ]) {
      http.payload = [
        {
          'orderId': 'mine',
          'status': 40,
          'deviceId': device,
          'storeId': store,
          'deviceNo': '36',
          'remainTime': 180
        }
      ];
      model.orders = await api.running('fixture');
      expect(model.washerFreeAt(machine),
          match ? model.orders.single.finish : null);
    }
  });

  test('自动共享只发机器码和结束时间，进度变化更新，暂停撤回', () async {
    final wash = {
      'orderId': 'mine',
      'deviceId': 8,
      'status': 40,
      'remainTime': 900
    };
    FlutterSecureStorage.setMockInitialValues({'ujing_session_42': 'fixture'});
    http.payload = [wash];
    await model.init();
    await pumpEventQueue();
    model.home = (
      selected: 8,
      homeId: 8,
      buildings: <Dorm>[],
      washers: [_washer(_code, 1)]
    );
    http.payload = {
      'result': {'deviceId': 8, 'createOrderEnabled': false, 'reason': '运行中'}
    };
    model.states[_code] = await api.washer('fixture', _code);
    expect(campus.shares, isEmpty);
    await model.refreshLive();
    await model.autoShareOrders();
    final call = campus.calls.singleWhere((r) => r.method == 'PUT');
    expect((call.data as Map).keys, unorderedEquals(['code', 'ends_at']));
    expect(model.sharedEnd(_code), model.orders.single.finish);
    final reports = <Map<String, Object>>[];
    model.collectObservation(reports, _code, model.states[_code]!);
    expect(
        reports.single.keys, unorderedEquals(['code', 'free', 'observed_at']));
    await model.setStatusSharing(false);
    model.collectObservation(reports, _code, model.states[_code]!);
    expect(reports, hasLength(1));
    await model.setProgressSharing(false);
    expect(campus.shares, isEmpty);
    await model.autoShareOrders();
    expect(campus.shares, isEmpty);
    model.sharingProgress = true;
    await model.autoShareOrders();
    expect(campus.shares, hasLength(1));
    http.payload = [
      {...wash, 'remainTime': 600}
    ];
    await model.refresh();
    expect(DateTime.parse(campus.shares.single['ends_at']).toLocal(),
        model.orders.single.finish);
    http.payload = [
      {...wash, 'isPauseStatus': true}
    ];
    await model.refresh();
    expect(campus.shares, isEmpty);
  });

  test('本机保存共享选择失败时保留原设置，不发起共享或撤回', () async {
    AppPreferencesStore.setCustomInstance(_FailedSharingPreferences());
    await model.init();
    await pumpEventQueue();
    model.sharingStatus = false;
    final failed = throwsA(isA<LaundryFailure>()
        .having((e) => e.message, 'message', contains('共享设置未保存')));
    await expectLater(model.setStatusSharing(true), failed);
    await expectLater(model.setProgressSharing(false), failed);
    expect(model.sharingStatus, isFalse);
    expect(model.sharingProgress, isTrue);
    expect(campus.calls.map((r) => r.path), ['/dorm', '/laundry/live']);
  });

  test('付款标志和状态冲突时禁止再付', () async {
    http.payload = [
      {'orderId': 'one', 'status': 10, 'payFlag': 1},
      {'orderId': 'two', 'status': 20, 'payFlag': 0}
    ];
    final orders = await api.running('fixture');
    expect(orders.map((o) => o.orderId), everyElement(isNull));
    expect(orders.map((o) => o.phase), everyElement('支付中'));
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

  test('只对本人在洗订单自动排程，拒绝权限可恢复，暂停、改时和结束按订单独立处理', () async {
    final previous = ReminderNotificationClient.instance;
    final alarm = _Alarm();
    ReminderNotificationClient.register(alarm);
    addTearDown(() => ReminderNotificationClient.register(previous));
    FlutterSecureStorage.setMockInitialValues({'ujing_session_42': 'fixture'});
    final wash = {'status': 40, 'orderId': 'A', 'remainTime': 1200};
    http.payload = [
      wash,
      {...wash, 'orderId': 'B', 'remainTime': 600},
      for (final status in [10, 20, 21, 30, 35, 53])
        {...wash, 'orderId': 'p$status', 'status': status},
      {...wash, 'orderId': 'X', 'payFlag': false},
      {...wash, 'orderId': 'Y', 'remainTime': 0},
    ];
    await model.init();
    expect(model.pickupError, contains('允许通知'));
    expect(model.orders, isNotEmpty);
    expect(alarm.scheduled, isEmpty);
    alarm.allowed = true;
    await model.refresh();
    expect(alarm.scheduled.values,
        unorderedEquals(model.orders.take(2).map((o) => o.finish)));
    expect(alarm.writes, 2);
    await model.refresh();
    expect(alarm.writes, 2);
    http.payload = [
      {...wash, 'remainTime': 300},
      {...wash, 'orderId': 'B', 'isPauseStatus': true}
    ];
    await model.refresh();
    expect(alarm.scheduled.values.single, model.orders.first.finish);
    expect(model.pickupScheduled('B'), isFalse);
    await model.setPickupReminder('A', false);
    await model.refresh();
    expect(alarm.scheduled, isEmpty);
    await model.setPickupReminder('A', true);
    expect(alarm.scheduled, hasLength(1));
    http.result = 500;
    await model.refresh();
    expect(alarm.scheduled, hasLength(1));
    http.result = 0;
    http.payload = [];
    await model.refresh();
    expect(alarm.scheduled, isEmpty);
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
    http.payload = [
      {'orderId': 'A', 'status': 40, 'remainTime': 1200}
    ];
    await model.refresh();
    expect(alarm.scheduled, hasLength(1));
    current = false;
    await LaundryController.clearConnection(42);
    expect(alarm.scheduled, isEmpty);
    final restored = LaundryController(42, () => true,
        repository: campus.repo(), api: UjingApi(adapter: http));
    addTearDown(restored.dispose);
    await restored.init();
    expect(restored.pickupScheduled('A'), isFalse);
    expect(restored.connected, isFalse);
    expect(restored.favorites, [_favorite]);
  });

  Future<void> open(WidgetTester tester,
      {bool localOnly = false,
      PenguinSession? penguin,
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
        home: MultiProvider(providers: [
          ChangeNotifierProvider<LaundryController?>.value(value: controller),
          if (penguin != null)
            ChangeNotifierProvider<PenguinSession?>.value(value: penguin),
        ], child: const DormDevicesPage())));
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> tapTitle(WidgetTester tester) async {
    await tester.tap(find.byTooltip('换楼'));
    await tester.pumpAndSettle();
  }

  void frame(String code) {
    _Camera.seen.add(BarcodeCapture(
        barcodes: [Barcode(rawValue: code, format: BarcodeFormat.qrCode)]));
  }

  Future<void> scanCode(WidgetTester tester, String code,
      {String via = '扫码洗衣'}) async {
    await tap(tester, via);
    expect(find.byTooltip('输入编号'), findsNothing);
    frame(code);
    await tester.pumpAndSettle();
  }

  testWidgets('校园和桌面扫码打开对应设备，重复帧不重复弹窗', (tester) async {
    final auth = _Auth(campus);
    addTearDown(auth.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: GoldenTestApp(
            home: Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => ScanScreen.open(Navigator.of(context)),
                        child: const Text('打开扫一扫')))))));
    await tap(tester, '打开扫一扫');
    expect(find.text('扫一扫'), findsOneWidget);
    expect(find.byTooltip('粘贴同步链接'), findsNothing);
    frame(washerLink(_code).toString());
    frame(washerLink(_code).toString());
    await tester.pumpAndSettle();
    expect(find.text('设备尾号 0001'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DormDevicesPage), findsOneWidget);
    expect(find.text('设备尾号 0001'), findsNothing);
    expect(find.byType(MobileScanner), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, '打开扫一扫');
    auth.changeAccount(auth.user);
    frame(_penguin);
    await tester.pumpAndSettle();
    expect(find.text('账号已切换，请重新扫码'), findsOneWidget);
    expect(find.byType(DormDevicesPage), findsNothing);
    await tap(tester, '打开扫一扫');
    frame(_penguin);
    await tester.pumpAndSettle();
    expect(find.text('胖乖生活手机号登录'), findsOneWidget);
    expect(find.text('打开支付宝小程序'), findsNothing);
    auth.changeAccount(null);
    await tester.pumpAndSettle();
    expect(find.text('胖乖生活手机号登录'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, '打开扫一扫');
    frame(_penguin);
    await tester.pumpAndSettle();
    expect(find.text('登录沈理校园'), findsOneWidget);
    expect(find.text('胖乖生活手机号登录'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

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
    await scanCode(tester, washerLink(_code).toString());
    expectLocalOnly();
    expect(find.text('设备尾号 0001'), findsOneWidget);
    await tap(tester, '设为常用');
    await tester.enterText(find.byType(TextField).first, '靠窗');
    await tap(tester, '收藏');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expectLocalOnly();
    await tap(tester, '靠窗');
    expectLocalOnly();
    expect(find.text('支付宝打开 U净'), findsOneWidget);
    expect(find.text('备注名'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(alarm.scheduled, isEmpty);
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
    expect(find.text('02 号机'), findsOneWidget);
    expect(find.text('预计 ${clockTime(model.orders.first.finish!)} 洗完'),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('未绑定时只识别设备，主动打开小程序才传递设备码，返回不记账', (tester) async {
    final previous = ExternalNavigator.current();
    final external = _External();
    ExternalNavigator.register(external);
    addTearDown(() => ExternalNavigator.register(previous));
    await open(tester, compact: true);
    await tap(tester, '扫码看看');
    expect(find.text('支持洗衣机、吹风机和课表同步码'), findsOneWidget);
    expect(find.byTooltip('输入编号'), findsNothing);
    expect(find.byTooltip('相册'), findsOneWidget);
    expect(find.byTooltip('手电筒'), findsOneWidget);
    frame('https://example.org/?cd=$_code');
    await tester.pumpAndSettle();
    expect(find.text('还不认识这个码'), findsOneWidget);
    await tap(tester, '继续扫码');
    frame(washerLink(_code).toString());
    await tester.pumpAndSettle();
    expect(find.text('设备尾号 0001'), findsOneWidget);
    expect(external.links, isEmpty);
    await tap(tester, '支付宝打开 U净');
    final link = external.links.last;
    expect(link.scheme, 'alipays');
    expect(link.host, 'platformapi');
    expect(Uri.splitQueryString(link.queryParameters['query']!),
        {'qrCode': washerLink(_code).toString()});
    expect(http.calls, isEmpty);
    expect(campus.calls.map((c) => c.path), ['/dorm', '/laundry/live']);
    expect(model.history, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('查机时换号会丢弃设备响应，不再加载套餐', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ujing_session_42': 'fixture'});
    await open(tester);
    await tap(tester, '扫码洗衣');
    http.pending = Completer<void>();
    frame(_code);
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('正在查询 U净'), findsOneWidget);
    current = false;
    http.pending!.complete();
    await tester.pumpAndSettle();
    expect(http.calls.last.path, 'devices/scanWasherCode');
    expect(find.text('超强洗'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('扫码查到运行中不查套餐，空闲后按投放液档位试算，手填实付才记账', (tester) async {
    FlutterSecureStorage.setMockInitialValues(
        {'ujing_session_42': 'old-fixture'});
    await open(tester);
    await scanCode(tester, _busy.code);
    expect(find.text('使用中'), findsOneWidget);
    expect(find.text('空出来提醒我'), findsNothing);
    expect(http.calls.last.path, 'devices/scanWasherCode');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await scanCode(tester, _code);
    await tap(tester, '超强洗');
    expect(find.textContaining('价格缺失'), findsNothing);
    expect(find.textContaining('已停用'), findsNothing);
    final standard = find.text('标准量 +¥1.20');
    await tester.tap(standard.first);
    await tester.pumpAndSettle();
    expect(find.text('¥5.20'), findsOneWidget);
    await tester.tap(standard.last);
    await tester.pumpAndSettle();
    expect(find.text('¥6.40'), findsOneWidget);
    await tap(tester, '洗完了，记一笔');
    await tap(tester, '保存');
    expect(model.history, isEmpty);
    await tester.enterText(find.byType(TextField).last, '5.9');
    await tap(tester, '保存');
    expect(model.history.single.paidFen, 590);
    expect(model.history.single.program, '超强洗');
    expect(http.calls.map((c) => c.path), [
      'orders/running',
      'devices/scanWasherCode',
      'devices/scanWasherCode',
      'app/washer/devices/program/info'
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> prepareCheckout(WidgetTester tester,
      {bool compact = false}) async {
    api.checkoutEnabled = true;
    FlutterSecureStorage.setMockInitialValues({'ujing_session_42': 'fixture'});
    await open(tester, compact: compact);
    await scanCode(tester, _code);
    await tap(tester, '超强洗');
  }

  testWidgets('扫码下单先核对，双击只建一单，支付宝回执后以 U净 查单为准', (tester) async {
    const channel = MethodChannel('shenliyuan/laundry_pay');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return '9000';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await prepareCheckout(tester);
    http.amount = '5.20';
    await tester.tap(find.text('标准量 +¥1.20').first);
    await tester.pumpAndSettle();
    await tap(tester, '核对订单');
    expect(find.text('01 号机'), findsNWidgets(2));
    expect(find.text('超强洗 · 常温'), findsOneWidget);
    expect(find.text('洗衣液 标准量'), findsOneWidget);
    expect(find.text('合计'), findsOneWidget);
    expect(http.calls.last.path, 'app/washer/devices/program/info');
    http.pending = Completer<void>();
    await tester.tap(find.text('确认下单'));
    await tester.tap(find.text('确认下单'));
    await tester.pump();
    expect(find.text('正在提交订单'), findsOneWidget);
    http.pending!.complete();
    await tester.pumpAndSettle();
    final order = http.calls.singleWhere((c) => c.path == 'orders/create');
    expect(order.data, {
      'type': 1,
      'deviceTypeId': 8,
      'deviceId': '5',
      'storeId': '1',
      'deviceWashModelId': 3,
      'washTemperatureId': 1,
      'wp_detergentGearId': 2
    });
    expect(calls, isEmpty);
    expect(find.text('应付'), findsOneWidget);
    await tap(tester, '支付宝付款 ¥5.20');
    expect(calls.single.method, 'pay');
    expect(calls.single.arguments, 'fixture-order');
    expect(http.calls.last.path, 'orders/T-17/detail');
    expect(find.textContaining('先别重复付款'), findsOneWidget);
    expect(find.textContaining('支付宝付款'), findsNothing);
    http.status = 20;
    await tap(tester, '刷新状态');
    expect(find.text('可以启动了'), findsOneWidget);
    expect(find.text('启动洗衣'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭订单页'));
    await tester.pumpAndSettle();
    expect(find.text('可以启动了'), findsNothing);
    expect(find.text('扫码洗衣'), findsOneWidget);
    expect(model.history, isEmpty);
    expect(http.calls.where((c) => c.path.contains('control/')), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> openPaid(WidgetTester tester, {bool compact = false}) async {
    api.checkoutEnabled = true;
    FlutterSecureStorage.setMockInitialValues({'ujing_session_42': 'fixture'});
    http.status = 20;
    http.countdown = 451;
    http.payload = [
      {'status': 20, 'orderId': 'T-17', 'deviceNo': '01'}
    ];
    await open(tester, compact: compact);
    http.payload = null;
    // 主页按钮直达确认步骤，仍要再点一次才发指令。
    await tap(tester, '启动洗衣');
    expect(find.text('确认启动洗衣'), findsOneWidget);
    await tap(tester, '返回订单');
  }

  for (final item in [
    ('启动洗衣', 'control/start', 40, '洗衣中'),
    ('先筒自洁', 'control/selfClean', 30, '筒自洁中'),
    ('取消订单', 'cancel', 53, '已取消'),
  ]) {
    testWidgets('已付款订单${item.$1}先确认，复查后只发一次并核对结果', (tester) async {
      await openPaid(tester, compact: item.$3 == 30);
      expect(find.text('7:31 后自动取消'), findsWidgets);
      await tap(tester, item.$1);
      expect(http.calls.last.path, 'orders/T-17/detail');
      http.afterCommand = item.$3;
      if (item.$3 == 40) {
        http.running = [
          {'status': 40, 'orderId': 'T-17', 'deviceNo': '01', 'remainTime': 600}
        ];
      }
      http.pending = Completer<void>();
      final confirm = find
          .text(switch (item.$3) {
            40 => '确认启动洗衣',
            30 => '确认启动筒自洁',
            _ => '取消订单',
          })
          .last;
      final place = tester.getCenter(confirm);
      await tester.tapAt(place);
      await tester.tapAt(place);
      await tester.pump();
      http.pending!.complete();
      await tester.pumpAndSettle();
      final command =
          http.calls.singleWhere((c) => c.path == 'orders/T-17/${item.$2}');
      expect(command.method, item.$3 == 53 ? 'POST' : 'GET');
      if (item.$3 == 53) expect(command.data, {'orderId': 'T-17'});
      expect(http.calls.last.path,
          item.$3 == 30 ? 'orders/T-17/detail' : 'orders/running');
      expect(find.text(item.$4), findsWidgets);
      expect(find.text('可以启动了'), findsNothing);
      expect(find.text('确认启动洗衣'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('启动回执早于剩余时间，取得在洗时间即排程、共享并停止查询', (tester) async {
    final previous = ReminderNotificationClient.instance;
    final alarm = _Alarm()..allowed = true;
    ReminderNotificationClient.register(alarm);
    addTearDown(() => ReminderNotificationClient.register(previous));
    campus.places
        .add({'building_id': 8, 'floor': 1, 'position': 1, 'code': _code});
    await openPaid(tester);
    http.afterCommand = 21;
    http.running = [
      {'status': 21, 'orderId': 'T-17'}
    ];
    await tap(tester, '启动洗衣');
    await tap(tester, '确认启动洗衣');
    expect(alarm.scheduled, isEmpty);
    expect(campus.shares, isEmpty);
    http.idle.clear();
    http.running = [
      {'status': 40, 'orderId': 'T-17', 'deviceId': '5', 'remainTime': 420}
    ];
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(alarm.scheduled, hasLength(1));
    expect(campus.shares.single['code'], _code);
    final calls = http.calls.length;
    await tester.pump(const Duration(seconds: 10));
    expect(http.calls, hasLength(calls));
    expect(http.calls.where((c) => c.path.endsWith('/control/start')),
        hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('倒计时仅本地走秒，到期撤下启动确认，不发取消请求', (tester) async {
    await openPaid(tester);
    final launch = tester.getCenter(find.text('启动洗衣').last);
    await tap(tester, '启动洗衣');
    expect(tester.getRect(find.text('确认启动洗衣')).contains(launch), isFalse);
    final calls = http.calls.length;
    int seconds() {
      final text = tester
          .widget<Text>(find.textContaining('后自动取消').last)
          .data!
          .split(' ')
          .first
          .split(':');
      return int.parse(text[0]) * 60 + int.parse(text[1]);
    }

    final before = seconds();
    await tester.pump(const Duration(seconds: 2));
    expect(before - seconds(), 2);
    await tester.pump(const Duration(minutes: 8));
    expect(find.text('确认启动洗衣'), findsNothing);
    expect(find.textContaining('启动时限已到'), findsWidgets);
    expect(http.calls, hasLength(calls));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('已付款确认期间换机、倒计时到期或已启动都不会发控制指令', (tester) async {
    await openPaid(tester);
    await tap(tester, '启动洗衣');
    http.deviceId = 'changed';
    await tap(tester, '确认启动洗衣');
    expect(find.textContaining('设备或金额已变化'), findsOneWidget);
    http.deviceId = '5';
    http.countdown = 0;
    await tap(tester, '刷新状态');
    expect(find.textContaining('启动时限已到'), findsWidgets);
    expect(find.text('先筒自洁'), findsNothing);
    http.countdown = 60;
    http.allowClean = false;
    await tap(tester, '刷新状态');
    expect(find.text('可以启动了'), findsOneWidget);
    expect(find.text('先筒自洁'), findsNothing);
    await tap(tester, '取消订单');
    http.status = 40;
    await tap(tester, '取消订单');
    expect(find.text('洗衣中'), findsOneWidget);
    expect(
        http.calls.where(
            (c) => c.path.contains('/control/') || c.path.endsWith('/cancel')),
        isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('控制指令已发送但状态滞后时禁止重复操作，自洁完成可再启动洗衣', (tester) async {
    await openPaid(tester);
    await tap(tester, '先筒自洁');
    await tap(tester, '确认启动筒自洁');
    await tap(tester, '刷新状态');
    expect(find.text('等机器回应'), findsOneWidget);
    expect(find.text('先筒自洁'), findsNothing);
    http.status = 35;
    await tap(tester, '刷新状态');
    expect(find.text('可以启动了'), findsOneWidget);
    expect(find.text('先筒自洁'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('错误机号和改价均阻止付款，取消待支付订单需要二次确认', (tester) async {
    await prepareCheckout(tester, compact: true);
    await tap(tester, '核对订单');
    http.deviceId = 'other';
    await tap(tester, '确认下单');
    expect(find.textContaining('金额缺失或与选择不符'), findsOneWidget);
    expect(find.text('超强洗 · 常温'), findsNothing);
    expect(find.textContaining('支付宝付款'), findsNothing);
    http.deviceId = '5';
    await tap(tester, '刷新状态');
    http.amount = '6.00';
    await tap(tester, '支付宝付款 ¥4.00');
    expect(http.calls.any((c) => c.path == 'payment/arguments'), isFalse);
    http.amount = '4.00';
    await tap(tester, '刷新状态');
    await tap(tester, '取消订单');
    expect(find.text('取消这笔订单？'), findsOneWidget);
    await tap(tester, '先不取消');
    expect(http.calls.any((c) => c.path.endsWith('/cancel')), isFalse);
    await tap(tester, '取消订单');
    await tap(tester, '取消订单');
    expect(http.calls.where((c) => c.path.endsWith('/cancel')), hasLength(1));
    http.status = 51;
    await tap(tester, '刷新状态');
    expect(find.text('已取消'), findsOneWidget);
    expect(find.textContaining('支付宝付款'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('本人待付单可以复查，退出收银台后不标记已支付，换号时停止付款', (tester) async {
    api.checkoutEnabled = true;
    FlutterSecureStorage.setMockInitialValues({'ujing_session_42': 'fixture'});
    http.payload = [
      {'status': 10, 'orderId': 'T-17', 'deviceNo': '01'}
    ];
    await open(tester);
    http.payload = null;
    const channel = MethodChannel('shenliyuan/laundry_pay');
    final messenger = tester.binding.defaultBinaryMessenger;
    var payments = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      payments++;
      return '6001';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tap(tester, '去付款');
    await tap(tester, '支付宝付款 ¥4.00');
    expect(find.text('等待付款'), findsOneWidget);
    expect(payments, 1);
    http.pending = Completer<void>();
    await tester.tap(find.text('支付宝付款 ¥4.00'));
    await tester.pump();
    current = false;
    http.pending!.complete();
    await tester.pumpAndSettle();
    expect(payments, 1);
    expect(http.calls.where((c) => c.path == 'orders/create'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('下单结果未知时不自动重发也不唤起支付', (tester) async {
    await prepareCheckout(tester);
    await tap(tester, '核对订单');
    http.result = 500;
    await tap(tester, '确认下单');
    expect(find.textContaining('下单结果未确认'), findsOneWidget);
    expect(find.text('确认下单'), findsNothing);
    expect(http.calls.last.path, 'orders/create');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('手动试算和本机明细不依赖 U净，按账号隔离并可删除', (tester) async {
    await open(tester);
    await tap(tester, '费用试算');
    await tester.enterText(find.byType(TextField).first, '3.00');
    await tester.enterText(find.byType(TextField).at(1), '1.2');
    await tester.pumpAndSettle();
    expect(find.text('¥4.20'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(model.history, isEmpty);
    await tap(tester, '使用记录');
    expect(find.text('还没有记录'), findsOneWidget);
    await tap(tester, '记一笔');
    await tester.enterText(find.byType(TextField).last, '4.201');
    await tap(tester, '保存');
    expect(find.textContaining('最多两位小数'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '4.20');
    await tap(tester, '保存');
    expect(find.text('¥4.20'), findsNWidgets(2));
    for (final id in [42, 43]) {
      final other =
          LaundryController(id, () => true, repository: campus.repo(id));
      await other.init();
      expect(other.history.length, id == 42 ? 1 : 0);
      other.dispose();
    }
    await model.saveHistory([
      ...model.history,
      (at: DateTime(2020), program: '脱水', paidFen: 100),
    ]);
    await tester.pumpAndSettle();
    await tester.drag(find.text('脱水'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(model.history.single.paidFen, 420);
    expect(find.text('脱水'), findsNothing);
    await tap(tester, '清空');
    await tap(tester, '清空');
    expect(model.history, isEmpty);
    expect(http.calls, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('收不到短信时可查看官方入口，不转发表单或自动绑定，返回保留倒计时', (tester) async {
    final previous = ExternalNavigator.current();
    final external = _External();
    ExternalNavigator.register(external);
    addTearDown(() => ExternalNavigator.register(previous));
    await open(tester, compact: true);
    await tap(tester, '绑定账号');
    await tester.enterText(find.byType(TextField).first, '10000001234');
    await tap(tester, '获取验证码');
    expect(find.textContaining('尾号 1234'), findsOneWidget);
    await tap(tester, '收不到验证码？');
    expect(external.links, isEmpty);
    await tap(tester, '打开 U净 App');
    await tap(tester, '支付宝小程序 U净生活');
    await tap(tester, '联系 U净 客服');
    expect(external.links.map((link) => link.toString()), [
      'ujing://index',
      'alipays://platformapi/startapp?appId=2021002174638299&page=pages/home/home',
      'https://www.ujing.com.cn/12',
    ]);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining('秒后重发'), findsOneWidget);
    expect(model.connected, isFalse);
    expect(http.calls, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('绑定 U净 后收藏显示状态，可筛选空闲', (tester) async {
    await open(tester);
    await model.saveFavorites([_busy, _favorite]);
    await tester.pumpAndSettle();
    expect(http.calls, isEmpty);
    await tap(tester, '绑定账号');
    await tester.enterText(find.byType(TextField).first, '10000000000');
    http.result = 403;
    await tap(tester, '获取验证码');
    expect(find.textContaining('U净未允许'), findsOneWidget);
    http.result = 0;
    await tap(tester, '获取验证码');
    expect(find.textContaining('已请求发送'), findsOneWidget);
    final resend = find.widgetWithText(TextButton, '60 秒后重发');
    expect(tester.widget<TextButton>(resend).onPressed, isNull);
    await tester.pump(const Duration(seconds: 60));
    expect(find.text('重新发送'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '0000');
    await tap(tester, '绑定');
    expect(find.text('空闲'), findsOneWidget);
    expect(find.text('使用中'), findsOneWidget);
    expect(find.text('附近洗衣房'), findsNothing);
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
    expect(find.text('备注名'), findsOneWidget);
    auth.changeAccount(
        User(id: 43, studentId: '', nickname: '乙', createdAt: DateTime(2025)));
    await tester.pumpAndSettle();
    expect(find.text('备注名'), findsNothing);
    expect(find.text('靠窗'), findsNothing);
    await tap(tester, '绑定账号');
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

  const waterId = '000000000000801';
  const waterLink = 'https://i.hnkzy.com/q/1/$waterId';
  test('8 号楼慧生活屏幕码和官方落地页指向同一台饮水机', () {
    for (final value in [
      waterLink,
      'https://cloud.hnkzy.com/h5/?atype=1&id=$waterId#/pages/app/index'
    ]) {
      expect(recognizeDevice(value),
          (brand: DormBrand.life798, device: DormDevice.water, code: waterId));
    }
    for (final value in [
      waterId,
      '${waterLink}0',
      '$waterLink?from=1',
      waterLink.replaceFirst('.com/', '.com.evil.com/'),
      waterLink.replaceFirst('/1/', '/2/')
    ]) {
      expect(recognizeDevice(value), isNull);
    }
  });

  test('慧生活验证码与图形挑战关联，平台会话失效清除本机绑定', () async {
    final store = MemorySecretStore();
    final service = Life798(
        42, () => current, 'https://fixture.invalid/', 'fixture',
        adapter: http, storage: store);
    addTearDown(service.close);
    const phone = '10000000000';
    await expectLater(service.sendCode(phone), throwsA(isA<WaterFailure>()));
    expect(http.calls, isEmpty);
    http.payload = {};
    await service.captcha();
    final challenge = http.calls.single.queryParameters['s'];
    service.answer = '1234';
    await service.sendCode(phone);
    expect(http.calls.last.data,
        {'un': phone, 'authCode': '1234', 's': challenge});
    http.payload = {
      'al': {'token': 'fixture'}
    };
    await service.bind(phone, '1234');
    final water = WaterModel(service);
    addTearDown(water.dispose);
    await water.load();
    expect(water.account?.phoneTail, '0000');
    http.result = -99;
    await water.load();
    expect(water.account, isNull);
    expect(await store.read(Life798.key(42)), isNull);
  });

  test('接水请求跨重启保留，只有本机新结算账单才能结束，退出后不再访问设备', () async {
    final store = MemorySecretStore();
    Life798 create() =>
        Life798(42, () => current, 'https://fixture.invalid/', 'fixture',
            adapter: http, storage: store);
    final first = create();
    http.payload = {
      'al': {'token': 'test-token'}
    };
    await first.bind('10000000000', '1234');
    http.payload = {
      'aw': {'total': 12.34}
    };
    expect((await first.account())?.balanceFen, 1234);
    Map<String, dynamic> bill(String id,
            {String did = waterId, int status = 3}) =>
        {
          'type': 91,
          'status': status,
          'id': id,
          'cata': 6,
          'dev': {'id': did},
          'ctime': DateTime.now().millisecondsSinceEpoch,
          'payment': 0.12
        };
    http.payload = [bill('old')];
    await first.start(waterId);
    expect(http.calls.last.queryParameters['did'], waterId);
    expect(http.calls.last.headers['Authorization'], 'test-token');
    first.close();
    final next = create();
    addTearDown(next.close);
    await next.account();
    await expectLater(next.start(waterId), throwsA(isA<WaterFailure>()));
    await expectLater(next.unbind(), throwsA(isA<WaterFailure>()));
    expect(await next.stop(waterId), isNull);
    await expectLater(next.stop(waterId), throwsA(isA<WaterFailure>()));
    http.payload = [
      bill('old'),
      bill('wrong', did: 'other'),
      bill('running', status: 2)
    ];
    expect(await next.progress(waterId), isNull);
    http.payload = [bill('new')];
    expect((await next.progress(waterId))?.paidFen, 12);
    expect(http.calls.where((c) => c.path == 'dev/start'), hasLength(1));
    expect(http.calls.where((c) => c.path == 'dev/end'), hasLength(1));
    await next.unbind();
    expect(await store.read(Life798.key(42)), isNull);
    current = false;
    await expectLater(next.start(waterId), throwsA(isA<WaterFailure>()));
  });

  test('设备超时保留待核对状态，不重发指令，人工确认只清理本机', () async {
    final service = Life798(
        42, () => current, 'https://fixture.invalid/', 'fixture',
        adapter: http, storage: MemorySecretStore());
    addTearDown(service.close);
    http.payload = {
      'al': {'token': 'test-token'}
    };
    await service.bind('10000000000', '1234');
    http.payload = [];
    http.dropPath = 'dev/start';
    await expectLater(service.start(waterId), throwsA(isA<WaterUnconfirmed>()));
    await expectLater(service.start(waterId), throwsA(isA<WaterFailure>()));
    http.dropPath = 'dev/end';
    await expectLater(service.stop(waterId), throwsA(isA<WaterUnconfirmed>()));
    expect(service.stopping, isTrue);
    await service.confirmStopped();
    expect(service.device, isNull);
    await expectLater(service.start(waterId, present: () => false),
        throwsA(isA<WaterFailure>()));
    expect(service.device, isNull);
    expect(http.calls.where((r) => r.path.startsWith('dev/')), hasLength(2));
  });

  test('企鹅共享只接受已知格式的设备链接', () {
    expect(recognizeDevice(_penguin)?.code, _nqt);
    for (final raw in [
      '4GQECK000000',
      _nqt,
      _penguin.replaceFirst('https:', 'http:'),
      _penguin.replaceFirst('qiekj.com', 'qiekj.com.example.org'),
      _penguin.replaceFirst('h5.', 'other@h5.'),
      _penguin.replaceFirst('skip', 'pay'),
      _penguin.replaceFirst(_nqt, 'bad'),
      _penguin.replaceFirst('Company=qiekj', 'Company=other'),
      '$_penguin&NQT=$_nqt',
      '$_penguin&next=https://example.org',
      '$_penguin#other',
    ]) {
      expect(recognizeDevice(raw), isNull, reason: raw);
    }
  });

  const penguin = Barcode(rawValue: _penguin, format: BarcodeFormat.qrCode);

  testWidgets('演示收银台取消后继续同一单，延迟到账先查单再展示使用中', (tester) async {
    await tester.pumpWidget(demo.dryerDemoApp());
    await tester.pumpAndSettle();
    await tap(tester, '直接体验选机位');
    expect(find.text('请先选择机位'), findsOneWidget);
    await tap(tester, '右边2号');
    await tap(tester, '6 分钟 · ¥2.00');
    await tap(tester, '模拟下单并付款 ¥2.00');
    expect(find.text('右边2号 · 6 分钟'), findsOneWidget);
    await tap(tester, '取消付款');
    expect(find.text('等待付款'), findsOneWidget);
    final api = tester
        .element(find.byType(demo.DryerDemoHome, skipOffstage: false))
        .read<PenguinApi>();
    final order = api.pending!;
    await tester.tap(find.byTooltip('关闭吹风订单'));
    await tester.pumpAndSettle();
    await tap(tester, '直接体验选机位');
    await tap(tester, '继续模拟付款');
    await tap(tester, '模拟延迟到账');
    expect(api.pending, same(order));
    expect(find.text('继续模拟付款'), findsNothing);
    await tap(tester, '刷新订单');
    expect(find.text('使用中'), findsOneWidget);
    expect(api.pending, isNull);
    await tap(tester, '完成');
  });

  testWidgets('吹风扫码重读空设备、复核变价、只唤起一次支付并核对服务端订单', (tester) async {
    final service = demo.DryerDemo();
    var reads = 0, previews = 0, payments = 0;
    final load = Completer<void>();
    final session = PenguinApi(
        isCurrent: () => current,
        request: (call) async {
          final response = await service.request(call);
          if (call.path == '/goods/normal/skus' && reads++ == 0) {
            await load.future;
            response['data'] = [];
          }
          if (call.path == '/trade/preview/v4' && previews++ == 0) {
            response['data'] = {'realPrice': '0.80'};
          }
          return response;
        });
    const channel = MethodChannel('shenliyuan/laundry_pay');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pay');
      final expected =
          await service.request(const PenguinCall('/pay/unify/prePay', {}));
      expect(call.arguments, expected['data']['prepayParam']);
      payments++;
      return '9000';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(Provider<PenguinApi>.value(
        value: session, child: const GoldenTestApp(home: DormDevicesPage())));
    await tester.pumpAndSettle();
    await tap(tester, '吹风');
    await tap(tester, '扫码吹头发');
    _Camera.seen.add(const BarcodeCapture(barcodes: [penguin]));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('正在读取设备'), findsOneWidget);
    load.complete();
    await tester.pumpAndSettle();
    await tap(tester, '重新读取设备');
    await tap(tester, '右边2号');
    await tap(tester, '3 分钟 · ¥1.00');
    await tap(tester, '确认下单并用支付宝付 ¥0.80');
    expect(find.text('实付金额已变化，请确认新价格'), findsOneWidget);
    expect(service.serial, 0);
    final pay = find.text('确认下单并用支付宝付 ¥1.00');
    await tester.tap(pay);
    await tester.tap(pay);
    await tester.pumpAndSettle();
    expect(service.side, 'right');
    expect(service.serial, 1);
    expect(payments, 1);
    expect(find.text('正在确认付款'), findsOneWidget);
    service.status = 2;
    await tap(tester, '刷新订单');
    expect(find.text('使用中'), findsOneWidget);
  });

  test('下单回复丢失不重复创建，订单或支付单错配、账号切换不唤起付款', () async {
    for (final problem in [
      'timeout',
      'refused',
      'sku',
      'price',
      'duplicate',
      'account'
    ]) {
      current = true;
      final service = demo.DryerDemo();
      final session = PenguinApi(
          isCurrent: () => current,
          simulatePayment: () async => fail('不应打开付款'),
          request: (call) async {
            final path = call.path;
            if (path == '/trade/create' && problem == 'refused') {
              return {'code': 2128};
            }
            final response = await service.request(call);
            if (path == '/trade/create' && problem == 'timeout') {
              throw TimeoutException('offline');
            }
            if (path == '/order/detail' && problem == 'sku') {
              response['data']['skuId'] = 'right';
            }
            if (path == '/pay/unify/prePay') {
              final raw = response['data']['prepayParam'] as String;
              if (problem == 'price') {
                response['data']['prepayParam'] =
                    raw.replaceFirst('1.00', '2.00');
              }
              if (problem == 'duplicate') {
                response['data']['prepayParam'] = '$raw&sign=again';
              }
              if (problem == 'account') current = false;
            }
            return response;
          });
      final device = await session.scan(_nqt);
      final side = device.sides.first;
      final choice = (device: device, side: side, tier: side.tiers.first);
      if (problem == 'refused') {
        await expectLater(
            session.create(choice, 100), throwsA(isA<PenguinFailure>()));
        expect(session.pending, isNull);
        continue;
      }
      if (problem == 'timeout') {
        await expectLater(
            session.create(choice, 100), throwsA(isA<TimeoutException>()));
        await expectLater(
            session.create(choice, 100), throwsA(isA<PenguinFailure>()));
      } else {
        final order = await session.create(choice, 100);
        await expectLater(
            session.pay(order, () => true), throwsA(isA<PenguinFailure>()));
      }
      expect(service.serial, 1);
    }
  });

  test('胖乖签名与下单风险签名匹配 SuperXD 固定向量', () async {
    final wire = _PenguinWire((options) => {
          'code': 0,
          'data': {'ok': true}
        });
    final gateway = PenguinGateway(
      dio: Dio(BaseOptions(baseUrl: penguinApiBase))..httpClientAdapter = wire,
      clock: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );
    addTearDown(gateway.close);
    final reply = await gateway.post(
      '/trade/create',
      {'items': '[{"goodsId":"g"}]'},
      token: 'fixture-token',
      risk: (
        category: '03',
        imei: 'IMEI-001',
        latitude: '41.800000',
        longitude: '123.400000'
      ),
    );
    expect(reply, {
      'code': 0,
      'data': {'ok': true}
    });
    final request = wire.calls.single;
    expect(request.uri.toString(), '$penguinApiBase/trade/create');
    final headers = request.headers;
    expect(headers['Authorization'], 'fixture-token');
    expect(headers['Version'], penguinVersion);
    expect(headers['channel'], penguinChannel);
    expect(headers['phoneBrand'], penguinBrand);
    expect(headers['timestamp'], '1700000000000');
    expect(headers['sign'],
        'e268d2c015e304b469d2415d17a76e1035e4144ad3ed5b9eb7f8c922b1f6a73a');
    expect(headers['orderRiskTimestamp'], '1700000000000');
    expect(headers['orderRiskSign'],
        '531e61b0cf477ffc14ce64f7feb25728ccb29179cc1397db46c642fce006d380');
    expect(headers['imei'], 'IMEI-001');
    expect(headers['categoryCode'], '03');
    expect(headers['lat'], '41.800000');
    expect(headers['lng'], '123.400000');
    expect(
        headers['content-type'], contains('application/x-www-form-urlencoded'));
    expect(Uri(query: request.data as String).queryParameters, {
      'items': '[{"goodsId":"g"}]',
      'token': 'fixture-token',
    });
  });

  test('胖乖下单位置从系统 WGS-84 转为 GCJ-02', () {
    final point = wgs84ToGcj02(41.8, 123.45);
    expect(point.latitude, closeTo(41.802397, 0.000001));
    expect(point.longitude, closeTo(123.456101, 0.000001));
    expect(wgs84ToGcj02(51.5, -0.12), (latitude: 51.5, longitude: -0.12));
  });

  testWidgets('胖乖人机验证通过原生通道传递验证码场景与主题', (tester) async {
    const channel = MethodChannel('shenliyuan/pangguai_captcha');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call);
      return 'native-validate';
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    expect(await verifyPenguinCaptcha(dark: true), 'native-validate');
    expect(calls.single.method, 'verify');
    expect(calls.single.arguments, {
      'captchaId': penguinCaptchaId,
      'dark': true,
    });
  });

  test('胖乖短信登录经过人机验证，保存令牌并在下次启动恢复', () async {
    final secrets = MemorySecretStore();
    var captchaCalls = 0;
    final wire = _PenguinWire((options) {
      final form = Uri(query: options.data as String).queryParameters;
      switch (options.path) {
        case '/common/isNeedCaptcha':
          expect(form, {'phone': '13800138000'});
          expect(options.headers['Authorization'], '');
          return {'code': 0, 'data': true};
        case '/captcha/checkCaptcha':
          expect(form, {
            'suitScene': '3',
            'userPhone': '13800138000',
            'validate': 'captcha-ok',
          });
          return {'code': 0, 'data': null};
        case '/common/sms/sendCode':
          expect(form, {'phone': '13800138000', 'template': 'reg'});
          return {'code': 0, 'data': null};
        case '/user/reg':
          expect(form, {
            'channel': 'android_app',
            'phone': '13800138000',
            'verify': '123456',
          });
          return {
            'code': 0,
            'data': {'forcedBind': false, 'token': 'fixture-token'}
          };
        case '/user/info':
          expect(options.headers['Authorization'], 'fixture-token');
          expect(form, {'token': 'fixture-token'});
          return {
            'code': 0,
            'data': {'id': 1, 'userName': '小沈', 'balance': '0'}
          };
        default:
          throw StateError(options.path);
      }
    });
    PenguinGateway gateway() => PenguinGateway(
          dio: Dio(BaseOptions(baseUrl: penguinApiBase))
            ..httpClientAdapter = wire,
        );
    final session = PenguinSession(
      account: 42,
      isCurrent: () => current,
      gateway: gateway(),
      secrets: secrets,
      captcha: ({required bool dark}) async {
        captchaCalls++;
        expect(dark, isTrue);
        return 'captcha-ok';
      },
      locate: () async => null,
    );
    addTearDown(session.dispose);
    await session.init();
    expect(session.ready, isTrue);
    expect(session.signedIn, isFalse);
    await session.sendCode('13800138000', dark: true);
    expect(captchaCalls, 1);
    await session.signIn('13800138000', '123456', dark: true);
    expect(captchaCalls, 2);
    expect(session.signedIn, isTrue);
    expect(session.profile!.maskedPhone, '138****8000');
    expect(session.profile!.name, '小沈');
    final saved =
        jsonDecode((await secrets.read(PenguinSession.key(42)))!) as Map;
    expect(saved, {
      'token': 'fixture-token',
      'masked': '138****8000',
      'name': '小沈',
    });
    expect(wire.calls.map((request) => request.path), [
      '/common/isNeedCaptcha',
      '/captcha/checkCaptcha',
      '/common/sms/sendCode',
      '/common/isNeedCaptcha',
      '/captcha/checkCaptcha',
      '/user/reg',
      '/user/info',
    ]);

    final restoredWire =
        _PenguinWire((options) => throw StateError('恢复登录态不应请求网络'));
    final restored = PenguinSession(
      account: 42,
      isCurrent: () => current,
      gateway: PenguinGateway(
          dio: Dio(BaseOptions(baseUrl: penguinApiBase))
            ..httpClientAdapter = restoredWire),
      secrets: secrets,
      captcha: ({required bool dark}) async => null,
      locate: () async => null,
    );
    addTearDown(restored.dispose);
    await restored.init();
    expect(restored.signedIn, isTrue);
    expect(restored.profile!.maskedPhone, '138****8000');
    expect(restored.profile!.name, '小沈');
    expect(restoredWire.calls, isEmpty);
  });

  test('胖乖仅接受无需绑定且号码一致的会话，绑定状态不明时不保存', () async {
    for (final (forced, token, info, error) in [
      (true, null, <String, Object>{}, 'bindRequired'),
      (
        true,
        'pending',
        {'forcedBind': false, 'phone': '13800005678'},
        'bindRequired'
      ),
      (
        false,
        'pending',
        {'forcedBind': true, 'phone': '13800005678'},
        'bindRequired'
      ),
      (null, 'unknown', {'phone': '13800005678'}, 'bindUnknown'),
      (false, 'pending', {'phone': '13800000000'}, 'phoneMismatch'),
      (false, 'pending', {'phone': '138****0000'}, 'phoneMismatch'),
      (null, 'active', {'forcedBind': false, 'phone': '13800005678'}, null),
      (false, 'active', {'phone': '138****5678'}, null),
      (false, 'active', {'phone': '+86 138-0000-5678'}, null),
      (false, 'active', {'phone': 13800005678}, null),
    ]) {
      final secrets = MemorySecretStore();
      final wire = _PenguinWire((options) => {
            'code': 0,
            'data': switch (options.path) {
              '/common/isNeedCaptcha' => false,
              '/user/reg' => {
                  if (forced != null) 'forcedBind': forced,
                  'token': token
                },
              '/user/info' => info,
              _ => throw StateError(options.path),
            },
          });
      final session = PenguinSession(
          account: 42,
          isCurrent: () => current,
          secrets: secrets,
          gateway: PenguinGateway(
              dio: Dio(BaseOptions(baseUrl: penguinApiBase))
                ..httpClientAdapter = wire));
      addTearDown(session.dispose);
      await session.init();
      final result = session.signIn('13800005678', '0000', dark: false);
      final success = error == null;
      if (success) {
        await result;
      } else {
        await expectLater(
            result,
            throwsA(
                isA<PenguinFailure>().having((e) => e.code, 'code', error)));
      }
      expect(session.signedIn, success);
      expect(await secrets.read(PenguinSession.key(42)),
          success ? isNotNull : isNull);
      expect(wire.calls.map((r) => r.path), [
        '/common/isNeedCaptcha',
        '/user/reg',
        if (forced != true) '/user/info',
      ]);
    }
  });

  test('胖乖会话完成选机、报价、定位下单和支付宝付款', () async {
    final secrets = MemorySecretStore();
    await secrets.write(
      PenguinSession.key(42),
      jsonEncode(
          {'token': 'fixture-token', 'masked': '138****5678', 'name': '小沈'}),
    );
    var status = 0;
    var locationCalls = 0;
    Map<String, dynamic> ok(Object? data) => {'code': 0, 'data': data};
    final wire = _PenguinWire((options) {
      final form = Uri(query: options.data as String).queryParameters;
      expect(options.headers['Authorization'], 'fixture-token');
      switch (options.path) {
        case '/goods/scan/v2':
          expect(form, {'NQT': _nqt, 'token': 'fixture-token'});
          return ok({'id': 'g1'});
        case '/goods/normal/details':
          expect(form['goodsId'], 'g1');
          return ok({
            'goodsId': 'g1',
            'categoryCode': '03',
            'payment': 'before',
            'name': '风筒',
            'orgName': '甲楼',
            'orgId': '123',
            'imei': 'IMEI-001',
          });
        case '/goods/normal/skus':
          return ok([
            {
              'skuId': 'left',
              'name': '左边1号',
              'stockState': 1,
              'extAttr': jsonEncode({
                'perPrice': [
                  {'time': 3, 'price': '1.00', 'status': true}
                ]
              })
            }
          ]);
        case '/trade/preview/v4':
          expect(form['isAutoSelectPromotion'], '0');
          return ok({'realPrice': '1.00'});
        case '/trade/create':
          return ok({'orderId': 'o1'});
        case '/order/detail':
          return ok({
            'id': 'o1',
            'orderNo': 'PG-1',
            'payPrice': '1.00',
            'shopAutoId': '123',
            'machineName': '风筒',
            'machineFunctionName': '左边1号',
            'skuId': 'left',
            'goodsId': 'g1',
            'orderStatus': status,
            if (status == 2) 'payTime': '2026-12-27 12:00:00',
          });
        case '/payChannelRoute/againPay':
          expect(form['orderNo'], 'PG-1');
          expect(form['shopId'], '123');
          return ok([
            {'method': 13, 'useStatus': true}
          ]);
        case '/pay/unify/prePay':
          expect(form['orderNo'], 'PG-1');
          return ok({
            'prepayParam': Uri(queryParameters: {
              'method': 'alipay.trade.app.pay',
              'biz_content': jsonEncode({
                'total_amount': '1.00',
                'out_trade_no': 'different-trade-no',
                'product_code': 'QUICK_MSECURITY_PAY',
              }),
              'sign': 'fixture-sign',
            }).query
          });
        default:
          throw StateError(options.path);
      }
    });
    final session = PenguinSession(
      account: 42,
      isCurrent: () => current,
      gateway: PenguinGateway(
          dio: Dio(BaseOptions(baseUrl: penguinApiBase))
            ..httpClientAdapter = wire),
      secrets: secrets,
      captcha: ({required bool dark}) async => null,
      locate: () async {
        locationCalls++;
        return (latitude: 41.8, longitude: 123.45);
      },
    );
    addTearDown(session.dispose);
    await session.init();
    final api = session.api!;
    final device = await api.scan(_nqt);
    expect(device.imei, 'IMEI-001');
    final side = device.sides.single;
    final choice = (device: device, side: side, tier: side.tiers.single);
    expect(await api.quote(choice), 100);
    final order = await api.create(choice, 100);
    expect(order.id, 'o1');
    expect(locationCalls, 1);
    final create =
        wire.calls.singleWhere((request) => request.path == '/trade/create');
    expect(create.headers['imei'], 'IMEI-001');
    expect(create.headers['categoryCode'], '03');
    expect(create.headers['lat'], '41.800000');
    expect(create.headers['lng'], '123.450000');
    expect(
        jsonDecode(Uri(query: create.data as String).queryParameters['items']!)
            as List,
        [
          {
            'goodsId': 'g1',
            'skuId': 'left',
            'amount': '3',
            'soldType': '1',
            'num': '3'
          }
        ]);

    const paymentChannel = MethodChannel('shenliyuan/laundry_pay');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? launched;
    messenger.setMockMethodCallHandler(paymentChannel, (call) async {
      expect(call.method, 'pay');
      launched = call.arguments as String?;
      status = 2;
      return '9000';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(paymentChannel, null));
    expect(await api.pay(order, () => true), DryerState.running);
    expect(launched, isNotNull);
    expect(Uri(query: launched!).queryParameters['sign'], 'fixture-sign');
    expect(api.pending, isNull);
    expect(wire.calls.where((request) => request.path == '/trade/create'),
        hasLength(1));
  });

  test('胖乖会话失效清除令牌，切换校园账号后迟到登录不落盘', () async {
    final secrets = MemorySecretStore();
    await secrets.write(
      PenguinSession.key(42),
      jsonEncode({'token': 'old-token', 'masked': '138****5678', 'name': ''}),
    );
    var stale = true;
    final expired = PenguinSession(
      account: 42,
      isCurrent: () => current,
      gateway: PenguinGateway(
        dio: Dio(BaseOptions(baseUrl: penguinApiBase))
          ..httpClientAdapter = _PenguinWire((options) {
            if (stale) return {'code': 2, 'msg': '登录已过期'};
            switch (options.path) {
              case '/common/isNeedCaptcha':
                return {'code': 0, 'data': false};
              case '/user/reg':
                return {
                  'code': 0,
                  'data': {'forcedBind': false, 'token': 'new-token'}
                };
              case '/user/info':
                return {
                  'code': 0,
                  'data': {'id': 1, 'userName': '小沈'}
                };
            }
            throw StateError(options.path);
          }),
      ),
      secrets: secrets,
      captcha: ({required bool dark}) async => null,
      locate: () async => null,
    );
    addTearDown(expired.dispose);
    await expired.init();
    final device = (
      id: 'g1',
      name: '风筒',
      shop: '甲楼',
      org: '123',
      imei: 'IMEI-001',
      category: '03',
      sides: <DryerSide>[],
    );
    final side =
        (id: 'left', name: '左边1号', tiers: <DryerTier>[(minutes: 3, fen: 100)]);
    final order =
        DryerOrder((device: device, side: side, tier: side.tiers.single), 100)
          ..id = 'o1'
          ..number = 'PG-1';
    expired.api!.pending = order;
    await expectLater(
      expired.api!.check(order),
      throwsA(isA<PenguinFailure>().having(
          (error) => error.kind, 'kind', PenguinFailureKind.sessionExpired)),
    );
    expect(expired.signedIn, isFalse);
    expect(expired.api, isNull);
    expect(await secrets.read(PenguinSession.key(42)), isNull);
    stale = false;
    await expired.signIn('13800138000', '123456', dark: false);
    expect(expired.signedIn, isTrue);
    expect(expired.api!.pending, same(order));
    await secrets.delete(PenguinSession.key(42));

    final started = Completer<void>();
    final release = Completer<void>();
    final late = PenguinSession(
      account: 42,
      isCurrent: () => current,
      gateway: PenguinGateway(
        dio: Dio(BaseOptions(baseUrl: penguinApiBase))
          ..httpClientAdapter = _PenguinWire((options) async {
            if (options.path == '/common/isNeedCaptcha') {
              return {'code': 0, 'data': false};
            }
            if (options.path == '/user/reg') {
              started.complete();
              await release.future;
              return {
                'code': 0,
                'data': {'token': 'late-token'}
              };
            }
            throw StateError(options.path);
          }),
      ),
      secrets: secrets,
      captcha: ({required bool dark}) async => null,
      locate: () async => null,
    );
    addTearDown(late.dispose);
    await late.init();
    final login = late.signIn('13800138000', '123456', dark: false);
    await started.future;
    current = false;
    release.complete();
    await expectLater(
      login,
      throwsA(isA<PenguinFailure>().having(
          (error) => error.kind, 'kind', PenguinFailureKind.accountChanged)),
    );
    expect(await secrets.read(PenguinSession.key(42)), isNull);
    current = true;
  });

  test('退出校园账号清除胖乖令牌，补签协议期间保留', () async {
    FlutterSecureStorage.setMockInitialValues(
        {PenguinSession.key(42): 'saved-token'});
    final store = AppSecretStore.current();
    await LaundryController.clearConnection(42, keepSession: true);
    expect(await store.read(PenguinSession.key(42)), 'saved-token');
    await LaundryController.clearConnection(42);
    expect(await store.read(PenguinSession.key(42)), isNull);
  });

  testWidgets('账号与帮助登录胖乖后吹风页同步，取消退出保留登录，确认后两处都退出', (tester) async {
    final wire = _PenguinWire((options) => {
          'code': 0,
          'data': switch (options.path) {
            '/common/isNeedCaptcha' => false,
            '/common/sms/sendCode' => null,
            '/user/reg' => {'forcedBind': false, 'token': 'fixture-token'},
            '/user/info' => {'userName': '小沈'},
            _ => throw StateError(options.path),
          }
        });
    final session = PenguinSession(
        account: 42,
        isCurrent: () => current,
        gateway: PenguinGateway(
            dio: Dio(BaseOptions(baseUrl: penguinApiBase))
              ..httpClientAdapter = wire));
    addTearDown(session.dispose);
    await session.init();
    await open(tester, penguin: session);
    await tap(tester, '账号与帮助');
    expect(find.text('洗衣共享'), findsNothing);
    await tap(tester, '胖乖生活');
    expect(find.text('胖乖生活手机号登录'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '13800005678');
    expect(find.textContaining('仅支持已绑定微信或支付宝'), findsOneWidget);
    expect(find.textContaining('注册'), findsNothing);
    await tap(tester, '获取验证码');
    expect(wire.calls, isEmpty);
    await tap(tester, '我确认该号码已绑定，并同意以下协议');
    await tap(tester, '获取验证码');
    await tester.enterText(find.byType(TextField).last, '0000');
    await tap(tester, '登录');
    expect(find.text('吹风 · 138****5678'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, '吹风');
    expect(find.text('小沈 · 138****5678'), findsOneWidget);
    await tap(tester, '账号与帮助');
    await tap(tester, '退出');
    await tap(tester, '取消');
    expect(find.text('吹风 · 138****5678'), findsOneWidget);
    await tap(tester, '退出');
    await tap(tester, '退出账号');
    expect(find.text('登录'), findsOneWidget);
    expect(await AppSecretStore.current().read(PenguinSession.key(42)), isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('登录胖乖生活'), findsOneWidget);
  });

  testWidgets('胖乖安全存储暂时不可读时只允许重试，解锁后恢复原登录', (tester) async {
    final secrets = _Secrets()..locked = true;
    await secrets.write(PenguinSession.key(42),
        '{"token":"fixture","masked":"138****5678","name":""}');
    final session =
        PenguinSession(account: 42, isCurrent: () => current, secrets: secrets);
    addTearDown(session.dispose);
    await open(tester, penguin: session, compact: true);
    await tap(tester, '吹风');
    await tap(tester, '账号与帮助');
    expect(find.text('正在读取胖乖登录状态…'), findsOneWidget);
    await session.init();
    await tester.pumpAndSettle();
    expect(find.text('无法读取本机胖乖登录信息，请重试'), findsOneWidget);
    expect(find.text('登录'), findsNothing);
    secrets.locked = false;
    await tap(tester, '重试');
    expect(find.text('吹风 · 138****5678'), findsOneWidget);
  });

  testWidgets('覆盖更新后账号页恢复原胖乖会话，切号时关闭旧账号的退出确认', (tester) async {
    const record = '{"token":"fixture","masked":"138****5678","name":"小沈"}';
    FlutterSecureStorage.setMockInitialValues({'penguin_session_42': record});
    final auth = _Auth(campus);
    addTearDown(auth.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth, child: const GoldenTestApp(home: DormDevicesScreen())));
    await tester.pumpAndSettle();
    await tap(tester, '账号与帮助');
    expect(find.text('吹风 · 138****5678'), findsOneWidget);
    await tap(tester, '退出');
    expect(find.text('退出胖乖账号？'), findsOneWidget);
    auth.changeAccount(
        User(id: 43, studentId: '', nickname: '乙', createdAt: DateTime(2025)));
    await tester.pumpAndSettle();
    expect(find.text('退出胖乖账号？'), findsNothing);
    await tap(tester, '账号与帮助');
    expect(find.textContaining('138****5678'), findsNothing);
    expect(find.text('登录'), findsOneWidget);
  });

  testWidgets('iOS 账号页保留支付宝使用说明，不开放应用内胖乖登录', (tester) async {
    final platform = AppPlatforms.currentOverrides;
    AppPlatforms.currentOverrides = AppPlatform.ios;
    addTearDown(() => AppPlatforms.currentOverrides = platform);
    final auth = _Auth(campus);
    addTearDown(auth.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth, child: const GoldenTestApp(home: DormDevicesScreen())));
    await tester.pumpAndSettle();
    await tap(tester, '账号与帮助');
    expect(find.text('企鹅共享、维码器'), findsOneWidget);
    expect(find.text('胖乖生活'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, '吹风');
    await scanCode(tester, _penguin, via: '扫码吹头发');
    expect(find.text('打开支付宝小程序'), findsOneWidget);
    expect(find.text('胖乖生活手机号登录'), findsNothing);
  });

  testWidgets('吹风分段显示已连接的胖乖账号，退出后回到登录入口', (tester) async {
    final secrets = MemorySecretStore();
    await secrets.write(
      PenguinSession.key(42),
      jsonEncode(
          {'token': 'fixture-token', 'masked': '138****5678', 'name': '小沈'}),
    );
    final session = PenguinSession(
      account: 42,
      isCurrent: () => current,
      gateway: PenguinGateway(
        dio: Dio(BaseOptions(baseUrl: penguinApiBase))
          ..httpClientAdapter =
              _PenguinWire((options) => throw StateError('展示状态不应联网')),
      ),
      secrets: secrets,
      captcha: ({required bool dark}) async => null,
      locate: () async => null,
    );
    addTearDown(session.dispose);
    await session.init();
    await tester.pumpWidget(ChangeNotifierProvider<PenguinSession?>.value(
      value: session,
      child: const GoldenTestApp(
        home: Scaffold(body: SingleChildScrollView(child: DryerSection())),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('在这里选机位和时长\n核对金额后用支付宝付款'), findsOneWidget);
    expect(find.text('小沈 · 138****5678'), findsOneWidget);
    await tester.tap(find.text('退出账号'));
    await tester.pumpAndSettle();
    expect(find.text('退出胖乖账号？'), findsOneWidget);
    await tester.tap(find.text('退出账号').last);
    await tester.pumpAndSettle();
    expect(session.signedIn, isFalse);
    expect(find.text('登录胖乖生活'), findsOneWidget);
  });

  for (final mode in ['已绑定', '首次登录', '读取失败后重试']) {
    testWidgets('吹风扫码（$mode）直接在应用内核对原设备、机位、时长和报价', (tester) async {
      final previous = ExternalNavigator.current();
      final external = _External();
      ExternalNavigator.register(external);
      addTearDown(() => ExternalNavigator.register(previous));
      final secrets = _Secrets()..locked = mode == '读取失败后重试';
      if (mode != '首次登录') {
        await secrets.write(PenguinSession.key(42),
            '{"token":"fixture-token","masked":"138****5678","name":"小沈"}');
      }
      Map<String, dynamic> ok(Object? data) => {'code': 0, 'data': data};
      final wire = _PenguinWire((options) {
        switch (options.path) {
          case '/common/isNeedCaptcha':
            return ok(false);
          case '/common/sms/sendCode':
            return ok(null);
          case '/user/reg':
            return ok({'forcedBind': false, 'token': 'fixture-token'});
          case '/user/info':
            return ok({'id': 1, 'phone': '13800005678', 'userName': '小沈'});
          case '/goods/scan/v2':
            expect(Uri.splitQueryString(options.data as String)['NQT'], _nqt);
            return ok({'id': 'g1'});
          case '/goods/normal/details':
            return ok({
              'goodsId': 'g1',
              'categoryCode': '03',
              'payment': 'before',
              'name': '风筒',
              'orgName': '甲楼',
              'orgId': '123',
              'imei': 'IMEI-001',
            });
          case '/goods/normal/skus':
            return ok([
              for (final side in [('left', '左边1号'), ('right', '右边2号')])
                {
                  'skuId': side.$1,
                  'name': side.$2,
                  'stockState': 1,
                  'extAttr': jsonEncode({
                    'perPrice': [
                      {'time': 3, 'price': '1.00', 'status': true},
                      {'time': 6, 'price': '2.00', 'status': true}
                    ]
                  })
                }
            ]);
          case '/trade/preview/v4':
            return ok({'realPrice': '0.90'});
          default:
            throw StateError(options.path);
        }
      });
      final session = PenguinSession(
        account: 42,
        isCurrent: () => current,
        gateway: PenguinGateway(
            dio: Dio(BaseOptions(baseUrl: penguinApiBase))
              ..httpClientAdapter = wire),
        secrets: secrets,
        captcha: ({required bool dark}) async => null,
        locate: () async => null,
      );
      addTearDown(session.dispose);
      await session.init();
      await open(tester, penguin: session, compact: secrets.locked);
      await tap(tester, '吹风');
      await scanCode(tester, _penguin, via: '扫码吹头发');
      if (secrets.locked) {
        expect(find.text('无法读取本机胖乖登录信息，请重试'), findsNWidgets(2));
        expect(wire.calls, isEmpty);
        secrets.locked = false;
        await tap(tester, '重试读取登录状态');
      } else if (mode == '首次登录') {
        expect(find.text('胖乖生活手机号登录'), findsOneWidget);
        expect(find.text('打开支付宝小程序'), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(wire.calls, isEmpty);
        await scanCode(tester, _penguin, via: '扫码吹头发');
        await tester.enterText(find.byType(TextField).first, '13800005678');
        await tap(tester, '我确认该号码已绑定，并同意以下协议');
        await tap(tester, '获取验证码');
        await tester.enterText(find.byType(TextField).last, '0000');
        await tap(tester, '登录');
      }
      expect(find.text('选择吹风机'), findsOneWidget);
      expect(find.text('甲楼 · 风筒'), findsOneWidget);
      expect(find.text('左边1号'), findsOneWidget);
      expect(find.text('右边2号'), findsOneWidget);
      await tap(tester, '右边2号');
      expect(find.text('6 分钟 · ¥2.00'), findsOneWidget);
      await tap(tester, '3 分钟 · ¥1.00');
      expect(find.text('右边2号 · 3 分钟'), findsOneWidget);
      expect(find.text('确认下单并用支付宝付 ¥0.90'), findsOneWidget);
      expect(external.links, isEmpty);
      expect(
          wire.calls
              .map((request) => request.path)
              .skipWhile((path) => !path.startsWith('/goods/')),
          [
            '/goods/scan/v2',
            '/goods/normal/details',
            '/goods/normal/skus',
            '/trade/preview/v4',
          ]);
    });
  }

  testWidgets('胖乖要求绑定时留在登录页，不跳转，改用已绑定号码后继续原设备', (tester) async {
    final previous = ExternalNavigator.current();
    final external = _External();
    ExternalNavigator.register(external);
    addTearDown(() => ExternalNavigator.register(previous));
    final wire = _PenguinWire((options) {
      final form = Uri.splitQueryString(options.data as String);
      return {
        'code': 0,
        'data': switch (options.path) {
          '/common/isNeedCaptcha' => false,
          '/common/sms/sendCode' => null,
          '/user/reg' => form['phone'] == '13800005678'
              ? {'forcedBind': true}
              : {'forcedBind': false, 'token': 'verified'},
          '/user/info' => {'phone': '13800001234'},
          '/goods/scan/v2' => {'id': 'g1'},
          '/goods/normal/details' => {
              'deviceErrorCode': 'offline',
              'deviceErrorMsg': '设备维护中'
            },
          _ => throw StateError(options.path),
        }
      };
    });
    final session = PenguinSession(
        account: 42,
        isCurrent: () => current,
        gateway: PenguinGateway(
            dio: Dio(BaseOptions(baseUrl: penguinApiBase))
              ..httpClientAdapter = wire));
    addTearDown(session.dispose);
    await session.init();
    await open(tester, penguin: session);
    await tap(tester, '吹风');
    await scanCode(tester, _penguin, via: '扫码吹头发');
    await tester.enterText(find.byType(TextField).first, '13800005678');
    await tap(tester, '我确认该号码已绑定，并同意以下协议');
    await tap(tester, '获取验证码');
    await tester.enterText(find.byType(TextField).last, '0000');
    await tap(tester, '登录');
    expect(find.textContaining('请换用已绑定账号的手机号'), findsOneWidget);
    expect(find.text('胖乖生活手机号登录'), findsOneWidget);
    expect(find.textContaining('去绑定'), findsNothing);
    expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        isEmpty);
    expect(session.signedIn, isFalse);
    expect(external.links, isEmpty);
    await tap(tester, '登录');
    expect(wire.calls.where((r) => r.path == '/user/reg'), hasLength(1));
    await tester.pump(const Duration(seconds: 61));
    await tap(tester, '我确认该号码已绑定，并同意以下协议');
    await tester.enterText(find.byType(TextField).first, '13800001234');
    await tap(tester, '获取验证码');
    expect(wire.calls.where((r) => r.path == '/common/sms/sendCode'),
        hasLength(1));
    await tap(tester, '我确认该号码已绑定，并同意以下协议');
    await tap(tester, '获取验证码');
    await tester.enterText(find.byType(TextField).last, '1111');
    await tap(tester, '登录');
    expect(session.signedIn, isTrue);
    final scan = wire.calls.singleWhere((r) => r.path == '/goods/scan/v2');
    expect(Uri.splitQueryString(scan.data as String)['NQT'], _nqt);
    expect(find.text('设备维护中'), findsOneWidget);
  });

  testWidgets('吹风入口可识别洗衣机，多码须重扫，主动改用小程序并确认后才打开，失败可重试', (tester) async {
    final previous = ExternalNavigator.current();
    final external = _External();
    ExternalNavigator.register(external);
    addTearDown(() => ExternalNavigator.register(previous));
    final session = PenguinSession(account: 42, isCurrent: () => current);
    addTearDown(session.dispose);
    await session.init();
    await open(tester, localOnly: true, compact: true, penguin: session);
    await tap(tester, '吹风');
    final before = campus.calls.length;
    await tap(tester, '扫码吹头发');
    expect(find.byType(MobileScanner), findsOneWidget);
    expect(find.byTooltip('输入编号'), findsNothing);
    expect(find.byTooltip('相册'), findsOneWidget);
    frame(washerLink(_code).toString());
    await tester.pumpAndSettle();
    expect(find.text('设备尾号 0001'), findsOneWidget);
    expect(external.links, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, '扫码吹头发');
    final other = Barcode(
        rawValue: _penguin.replaceFirst('12345678', '87654321'),
        format: BarcodeFormat.qrCode);
    _Camera.seen.add(BarcodeCapture(barcodes: [penguin, other]));
    await tester.pumpAndSettle();
    expect(find.text('扫到了多个二维码'), findsOneWidget);
    await tap(tester, '继续扫码');
    const capture = BarcodeCapture(barcodes: [penguin]);
    _Camera.seen
      ..add(capture)
      ..add(capture);
    await tester.pumpAndSettle();
    expect(find.text('胖乖生活手机号登录'), findsOneWidget);
    expect(find.text('打开支付宝小程序'), findsNothing);
    await tap(tester, '改用支付宝小程序');
    expect(find.text('已识别企鹅共享设备'), findsOneWidget);
    expect(find.textContaining(_nqt), findsNothing);
    expect(external.links, isEmpty);
    await tap(tester, '打开支付宝小程序');
    expect(find.textContaining('未能打开支付宝'), findsOneWidget);
    await tap(tester, '重试');
    expect(find.textContaining('未能打开支付宝'), findsNothing);
    expect(external.links, hasLength(2));
    expect(external.links.first, external.links.last);
    final link = external.links.last;
    expect(link.toString().split('?').first, 'alipays://platformapi/startapp');
    expect(link.queryParameters, {
      'appId': '2018072460764274',
      'page': 'pages/skipNew/skipNew',
      'query': 'masterSwitch=0&keepUsing=1&NQT=$_nqt',
    });
    expect(campus.calls, hasLength(before));
    await tap(tester, '洗衣');
    await tap(tester, '打开 U净');
    expect(external.links.last.toString(), 'ujing://index');
    expect(http.calls, isEmpty);
  });

  testWidgets('吹风拒绝相机可选相册，从设置返回后恢复，取消不跳转', (tester) async {
    final camera = MobileScannerPlatform.instance as _Camera;
    camera.denied = true;
    addTearDown(() => camera.denied = false);
    final previous = ExternalNavigator.current();
    final external = _External();
    ExternalNavigator.register(external);
    addTearDown(() => ExternalNavigator.register(previous));
    await open(tester, localOnly: true);
    await tap(tester, '吹风');
    await tap(tester, '扫码吹头发');
    expect(find.text('去设置开启'), findsOneWidget);
    expect(find.byTooltip('相册'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    camera.denied = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('去设置开启'), findsNothing);
    _Camera.seen.add(const BarcodeCapture(barcodes: [penguin]));
    await tester.pumpAndSettle();
    await tap(tester, '取消');
    expect(external.links, isEmpty);
    expect(find.text('三步就好'), findsOneWidget);
  });

  testWidgets('通用扫码入口识别企鹅码也不查询或登记楼栋', (tester) async {
    await open(tester, localOnly: true);
    final before = campus.calls.length;
    await scanCode(tester, _penguin);
    expect(find.text('已识别企鹅共享设备'), findsOneWidget);
    expect(campus.calls, hasLength(before));
    await tap(tester, '取消');
  });

  test('换楼时丢弃旧响应，查找与登记只发送机身码及结构化位置', () async {
    await model.init();
    await pumpEventQueue();
    final delayed = campus.pending = Completer<void>();
    final first = model.reloadBuilding();
    await pumpEventQueue();
    campus.pending = null;
    await model.viewBuilding(120);
    delayed.complete();
    await first;
    expect(model.home!.selected, 120);
    expect(campus.selected, 8);
    expect(campus.calls.where((r) => r.path == '/laundry/building'), isEmpty);
    expect(
        campus.calls.every((r) =>
            r.extra['expectedAuthUserId'] == 42 &&
            r.extra['expectedAuthSessionEpoch'] == 0),
        isTrue);
  });

  testWidgets('窄屏大字楼栋随接口滚动，确认固定、换楼、解绑和停用过滤', (tester) async {
    campus.selected = null;
    await open(tester, localOnly: true, compact: true);
    expect(find.text('你住几号楼？'), findsOneWidget);
    expect(find.text('洗衣'), findsNothing);
    await tap(tester, '选择楼栋');
    expect(find.text('停用楼'), findsNothing);
    final before = tester.getTopLeft(find.text('选一栋楼'));
    await tap(tester, campus.dorms.last['name'] as String);
    expect(tester.getTopLeft(find.text('选 新苑')).dy, before.dy);
    await tap(tester, '选 新苑');
    expect(find.text('新苑'), findsOneWidget);
    expect(find.text('新苑还没有人登记洗衣机'), findsOneWidget);
    expect(find.text('扫第一台'), findsOneWidget);
    await tapTitle(tester);
    await tap(tester, '8');
    await tap(tester, '选 8 号楼');
    expect(campus.selected, 120);
    expect(find.text('8 号楼'), findsOneWidget);
    expect(find.text('设为我住的楼'), findsOneWidget);
    expect(campus.calls.where((r) => r.path == '/laundry/building').length, 1);
    await tapTitle(tester);
    await tap(tester, '清除');
    expect(campus.selected, isNull);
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
    campus.missingRoute = true;
    await tap(tester, '重试');
    expect(find.textContaining('校园楼栋服务暂未开放'), findsOneWidget);
    expect(find.text('旧收藏'), findsOneWidget);
    campus.missingRoute = false;
    await tap(tester, '重试');
    expect(
        campus.calls.every((e) => e.method == 'GET' && e.data == null), isTrue);
    await tap(tester, '旧收藏');
    await tap(tester, '登记位置');
    expect(campus.calls.last.data, {'code': _code});
    expect(find.text('这是第几台？'), findsOneWidget);
    for (var i = 1; i < 7; i++) {
      await tester.tap(find.byTooltip('高一层'));
      await tester.pump();
    }
    await tap(tester, '2');
    await tap(tester, '保存');
    expect(campus.places, isEmpty);
    expect(campus.pendingPlaces.single,
        {'code': _code, 'building_id': 8, 'floor': 7, 'position': 2});
    expect(find.text('审核中'), findsOneWidget);
    expect(find.text('七层'), findsOneWidget);
    await tap(tester, '2');
    expect(find.text('改位置'), findsNothing);
    expect(find.text('登记位置'), findsNothing);
  });

  test('登记进入本人和管理员待审列表，按申请 ID 审核后才可查询', () async {
    final repo = campus.repo();
    expect(await repo.place(_washer(_code, 2), correction: false), isTrue);
    expect(await repo.lookup(_code), isNull);
    addTearDown(repo.dispose);
    final mine = (await repo.registrations()).single;
    expect((await repo.registrations(admin: true)).single, mine);
    await repo.reviewRegistration(mine.id, approve: true);
    expect(await repo.lookup(_code), mine.washer);
  });

  testWidgets('扫码命中另一栋楼不换楼，位置冲突可查看已有登记', (tester) async {
    campus.populate();
    campus.selected = 1;
    campus.places.add({
      'building_id': 1,
      'floor': 2,
      'position': 1,
      'code': '21'.padLeft(18, '0')
    });
    await open(tester, localOnly: true, compact: true);
    await tap(tester, '登记机器');
    final before = campus.calls.length;
    frame(_penguin);
    await tester.pumpAndSettle();
    expect(find.byType(MobileScanner), findsOneWidget);
    expect(find.text('已识别企鹅共享设备'), findsNothing);
    expect(campus.calls.length, before);
    frame(campus.places.first['code']);
    await tester.pumpAndSettle();
    expect(find.text('你面前的是第 1 台'), findsOneWidget);
    expect(find.text('8 号楼一层'), findsOneWidget);
    expect(campus.selected, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await scanCode(tester, _code, via: '登记机器');
    await tap(tester, '2');
    campus.conflict = true;
    await tap(tester, '保存');
    expect(find.textContaining('设备码或位置已有登记'), findsOneWidget);
    expect(find.text('查看已有登记').hitTestable(), findsOneWidget);
    await tap(tester, '查看已有登记');
    expect(find.text('第 1 台'), findsOneWidget);
    expect(find.textContaining('你面前的是'), findsNothing);
    expect(campus.selected, 1);
  });

  testWidgets('分层、设为常用和纠错，关闭 U净 查询时不标空闲', (tester) async {
    campus.populate();
    await open(tester, localOnly: true);
    expect(find.text('三层'), findsOneWidget);
    expect(find.textContaining('空闲'), findsNothing);
    await tester.tap(find.text('2').first);
    await tester.pumpAndSettle();
    expect(find.text('第 2 台'), findsOneWidget);
    await tap(tester, '设为常用');
    expect(campus.calls.map((c) => c.path), ['/dorm', '/laundry/live']);
    expect(find.text('取消常用'), findsOneWidget);
    await tap(tester, '改位置');
    await tap(tester, '9');
    await tap(tester, '保存');
    expect(campus.calls.where((e) => e.method == 'PUT').single.data['position'],
        9);
    expect(find.text('9'), findsOneWidget);
    expect(http.calls, isEmpty);
  });

  testWidgets('本楼格子标空闲和剩余时间，使用中的可约一次提醒，不顶掉取衣提醒', (tester) async {
    final previous = ReminderNotificationClient.instance;
    final alarm = _Alarm()..allowed = true;
    ReminderNotificationClient.register(alarm);
    addTearDown(() => ReminderNotificationClient.register(previous));
    campus.populate();
    http.idle.add('12'.padLeft(18, '0'));
    http.remain['15'.padLeft(18, '0')] = 23 * 60 - 5;
    http.running = [
      {'orderId': 'A', 'deviceNo': '36', 'status': 40, 'remainTime': 1200}
    ];
    FlutterSecureStorage.setMockInitialValues({'ujing_session_42': 'fixture'});
    await open(tester);
    expect(find.text('空闲'), findsOneWidget);
    expect(find.text('1 台空闲'), findsOneWidget);
    final platform = AppPlatforms.currentOverrides;
    AppPlatforms.currentOverrides = AppPlatform.android;
    String? watching;
    const channel = MethodChannel('shenliyuan/washer_watch');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'start') {
        watching = (call.arguments as Map)['code'] as String;
        expect((call.arguments as Map)['token'], 'fixture');
      }
      if (call.method == 'stop') watching = null;
      return watching;
    });
    addTearDown(() {
      AppPlatforms.currentOverrides = platform;
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    await tap(tester, '23 分');
    expect(find.text('一层第 5 台运行中'), findsOneWidget);
    expect(find.textContaining('还要 23 分钟'), findsOneWidget);
    await tap(tester, '预约空闲');
    expect(alarm.scheduled, hasLength(2));
    await tap(tester, '23 分');
    await tap(tester, '取消预约');
    expect(alarm.scheduled.values.single, model.orders.single.finish);
    // 没有剩余时间：交给系统服务等，改约别台时替换。
    await tap(tester, '23 分');
    await tap(tester, '预约空闲');
    await tester.tap(find.text('使用中').first);
    await tester.pumpAndSettle();
    expect(find.text('知道了'), findsOneWidget);
    await tap(tester, '预约空闲');
    expect(watching, '11'.padLeft(18, '0'));
    expect(alarm.scheduled, hasLength(1));
    await tester.tap(find.text('使用中').first);
    await tester.pumpAndSettle();
    expect(find.text('取消预约'), findsOneWidget);
    await tap(tester, '知道了');
    await model.disconnect();
    await tester.pumpAndSettle();
    expect(alarm.scheduled, isEmpty);
    expect(watching, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('没绑 U净 也能看到同学共享的剩余时间，有人报空闲后不再显示', (tester) async {
    final code = '12'.padLeft(18, '0');
    String after(Duration d) =>
        DateTime.now().toUtc().add(d).toIso8601String();
    campus.populate();
    campus.shares.add({
      'id': 1,
      'code': code,
      'ends_at': after(const Duration(minutes: 23, seconds: -5))
    });
    await open(tester);
    expect(http.calls, isEmpty);
    await tap(tester, '约 23 分');
    expect(find.text('约 23 分钟'), findsOneWidget);
    Navigator.of(tester.element(find.text('约 23 分钟'))).pop();
    await tester.pumpAndSettle();
    campus.observations.add(
        {'code': code, 'free': true, 'observed_at': after(Duration.zero)});
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('报空闲'), findsOneWidget);
    expect(find.text('约 23 分'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('认出各平台的机身码，旧服务端没有平台字段时按 U净 洗衣机', () async {
    expect(
        recognizeDevice(washerLink(_code).toString())!.brand, DormBrand.ujing);
    expect(
        recognizeDevice(
            'https://www.weimaqi.net/index_.aspx?device_name=4GF03692'),
        (
          brand: DormBrand.weimaqi,
          device: DormDevice.washer,
          code: '4GF03692'
        ));
    expect(recognizeDevice('https://weimaqi.net.evil.cn/?device_name=4GF03692'),
        isNull);
    campus.populate();
    await model.init();
    await pumpEventQueue();
    expect(model.home!.brand(8, DormDevice.washer), DormBrand.ujing);
    expect(model.home!.brand(8, DormDevice.water), isNull);
  });

  testWidgets('换到维码器的楼直接显示它的平台，不查 U净，点一台交给支付宝付款', (tester) async {
    final previous = ExternalNavigator.current();
    final external = _External()..links.add(Uri());
    ExternalNavigator.register(external);
    addTearDown(() => ExternalNavigator.register(previous));
    for (final code in ['4GF03692', '4GF03693']) {
      campus.places.add({
        'building_id': 8,
        'floor': 1,
        'position': campus.places.length + 1,
        'code': code,
        'brand': 'weimaqi',
        'device': 'washer'
      });
    }
    FlutterSecureStorage.setMockInitialValues({'ujing_session_42': 'fixture'});
    http.running = [];
    await open(tester, compact: true);
    expect(find.text('维码器'), findsOneWidget);
    expect(find.textContaining('暂时查不到空闲'), findsOneWidget);
    expect(http.calls.map((c) => c.path), ['orders/running']);
    await tap(tester, '2');
    expect(find.text('8 号楼一层第 2 台'), findsOneWidget);
    await tap(tester, '去付款');
    expect(external.links.last.queryParameters['qrcode'],
        'https://www.weimaqi.net/index_.aspx?device_name=4GF03693');
    // 没登记过的先登记，登记完直接去付款。
    await scanCode(
        tester, 'https://www.weimaqi.net/index_.aspx?device_name=4GF09999');
    expect(find.text('这台还没登记'), findsOneWidget);
    await tap(tester, '3');
    await tap(tester, '登记并去付款');
    expect(campus.pendingPlaces.single['brand'], 'weimaqi');
    expect(external.links.last.toString(), contains('4GF09999'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('相机扫到不认识的码可发给管理员，同一个码不反复弹，认得的直接用', (tester) async {
    Future<void> see(String content) async {
      _Camera.seen.add(BarcodeCapture(barcodes: [
        Barcode(rawValue: content, format: BarcodeFormat.qrCode)
      ]));
      await tester.pumpAndSettle();
    }

    await open(tester, localOnly: true, compact: true);
    await tap(tester, '扫码洗衣');
    await see('https://new.example/m/1');
    expect(find.text('还不认识这个码'), findsOneWidget);
    expect(find.text('https://new.example/A/9'), findsOneWidget);
    expect(find.text('只发上面这段格式和楼号'), findsOneWidget);
    await tap(tester, '发给管理员');
    expect(campus.calls.last.path, '/feedback/tickets');
    expect(
        campus.calls.last.data['description'], 'https://new.example/A/9\n8 号楼');
    expect(campus.calls.last.data['description'], isNot(contains('/m/1')));
    await see('https://new.example/m/1');
    expect(find.text('还不认识这个码'), findsNothing);
    await see(washerLink(_code).toString());
    expect(find.text('设备尾号 0001'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
  });

  test('脱敏链接去掉原文编号，非链接不能上报', () {
    expect(maskedDeviceLink('https://a.example/pay?id=4GF03692'),
        'https://a.example/AAA?id=9AA99999');
    expect(maskedDeviceLink('WIFI:T:WPA;P:secret;;'), isNull);
    expect(maskedDeviceLink('https://pay.example/x'),
        isNot(contains('pay.example/x')));
    expect(maskedDeviceLink('https://a.example/?a=%E4'), isNull);
    expect(
        recognizeDevice('https://www.weimaqi.net/index_.aspx?a=%E4'), isNull);
  });

  testWidgets('非链接内容只提示不是机器码，没有上报按钮', (tester) async {
    Future<void> see(String content) async {
      _Camera.seen.add(BarcodeCapture(barcodes: [
        Barcode(rawValue: content, format: BarcodeFormat.qrCode)
      ]));
      await tester.pumpAndSettle();
    }

    await open(tester, localOnly: true, compact: true);
    await tap(tester, '扫码洗衣');
    await see('WIFI:T:WPA;S:dorm;P:secret;;');
    expect(find.text('这不是机器上的码'), findsOneWidget);
    expect(find.text('发给管理员'), findsNothing);
    await tap(tester, '继续扫码');
    await see('https://a.example/?a=%E4');
    expect(find.text('这不是机器上的码'), findsOneWidget);
    expect(find.text('发给管理员'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('慧生活现场扫码需确认，已发停止请求时等待真实结算', (tester) async {
    final service = Life798(
        42, () => current, 'https://fixture.invalid/', 'fixture',
        adapter: http, storage: MemorySecretStore());
    http.payload = {
      'al': {'token': 'test-token'}
    };
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(() => service.bind('10000000000', '1234'));
    http.payload = {
      'aw': {'total': 10}
    };
    model.dispose();
    model = LaundryController(42, () => current,
        repository: campus.repo(), api: api, water: service);
    await open(tester);
    await tap(tester, '热水');
    expect(find.text('充值'), findsNothing);
    await tap(tester, '扫码接水');
    expect(find.text('相册'), findsNothing);
    _Camera.seen.add(const BarcodeCapture(barcodes: [
      Barcode(rawValue: waterLink, format: BarcodeFormat.qrCode)
    ]));
    await tester.pumpAndSettle();
    expect(http.calls.where((r) => r.path == 'dev/start'), isEmpty);
    expect(find.text('开始接水'), findsOneWidget);
    http.payload = [];
    await tap(tester, '开始接水');
    expect(find.text('尾号 0801'), findsOneWidget);
    await tap(tester, '停止接水');
    expect(find.text('等待平台结算'), findsOneWidget);
    expect(find.text('接好了'), findsNothing);
    http.payload = [
      {
        'type': 91,
        'status': 3,
        'cata': 6,
        'id': 'test',
        'did': waterId,
        'payment': 0.18,
        'ctime': DateTime.now().millisecondsSinceEpoch
      }
    ];
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('¥0.18'), findsOneWidget);
    expect(find.text('再接一杯'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('热水仅在主动点击后打开作者发布页，失败可重试且不传账号或设备号', (tester) async {
    final previous = ExternalNavigator.current();
    final platform = AppPlatforms.currentOverrides;
    final external = _External();
    AppPlatforms.currentOverrides = AppPlatform.android;
    ExternalNavigator.register(external);
    addTearDown(() {
      ExternalNavigator.register(previous);
      AppPlatforms.currentOverrides = platform;
    });
    await open(tester, compact: true);
    await tap(tester, '热水');
    expect(model.water, isNull);
    expect(find.text('登记饮水机'), findsNothing);
    expect(find.text('扫码接水'), findsNothing);
    expect(external.links, isEmpty);
    await tap(tester, '下载 WaterWidget');
    expect(find.text('复制下载链接'), findsOneWidget);
    await tap(tester, '重新打开下载页');
    expect(find.text('复制下载链接'), findsNothing);
    final link =
        Uri.parse('https://github.com/nocookies111/life-798/releases/latest');
    expect(external.links, [link, link]);
    await tap(tester, '洗衣');
    await tap(tester, '扫码看看');
    _Camera.seen.add(const BarcodeCapture(barcodes: [
      Barcode(rawValue: waterLink, format: BarcodeFormat.qrCode),
      Barcode(
          rawValue: 'https://i.hnkzy.com/q/1/000000000000802',
          format: BarcodeFormat.qrCode)
    ]));
    await tester.pumpAndSettle();
    expect(find.text('扫到了多个二维码'), findsOneWidget);
    await tap(tester, '继续扫码');
    _Camera.seen.add(const BarcodeCapture(barcodes: [
      Barcode(rawValue: waterLink, format: BarcodeFormat.qrCode)
    ]));
    await tester.pumpAndSettle();
    expect(find.text('暂不支持这个二维码，请重新扫码'), findsOneWidget);
    expect(find.byType(MobileScanner), findsOneWidget);
    expect(find.text('下载 WaterWidget'), findsNothing);
    expect(find.text('开始接水'), findsNothing);
    expect(external.links, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('未选楼栋也能查看热水说明，iOS 不显示 APK 下载按钮', (tester) async {
    final platform = AppPlatforms.currentOverrides;
    AppPlatforms.currentOverrides = AppPlatform.ios;
    addTearDown(() => AppPlatforms.currentOverrides = platform);
    campus.selected = null;
    await open(tester);
    await tap(tester, '饮水机接水');
    expect(find.textContaining('仅支持 Android'), findsOneWidget);
    expect(find.text('下载 WaterWidget'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('显式注入热水测试服务后可绑定、接水、停不下时重试并结算', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    campus.places.add({
      'building_id': 8,
      'floor': 2,
      'position': 1,
      'code': 'W0217',
      'brand': 'life798',
      'device': 'water'
    });
    final water = _Water();
    final other = LaundryController(42, () => true,
        repository: campus.repo(), api: _TestUjing(_Api()), water: water);
    model.dispose();
    model = other;
    await open(tester, compact: true);
    await tap(tester, '热水');
    expect(find.text('先绑定慧生活798'), findsOneWidget);
    await tap(tester, '二层开水间');
    await tester.enterText(find.byType(TextField).first, '10000000000');
    await tap(tester, '获取验证码');
    await tester.enterText(find.byType(TextField).last, '0000');
    await tap(tester, '绑定');
    await tester.pump(const Duration(seconds: 60));
    await tap(tester, '开始接水');
    expect(water.log.last, 'start W0217');
    await tap(tester, '停止接水');
    expect(find.text('没有停下来，请重试'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('水还没停，要离开吗？'), findsOneWidget);
    await tap(tester, '取消');
    await tap(tester, '停止接水');
    expect(find.text('接好了'), findsOneWidget);
    expect(find.text('约 0.8 升 · 余额 ¥12.48'), findsOneWidget);
    await tap(tester, '再接一杯');
    water.finished = (paidFen: 9, milliliters: null, balanceFen: 1239);
    await tap(tester, '开始接水');
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('¥0.09'), findsOneWidget);
    await tap(tester, '好');
    expect(find.text('¥12.60'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('洗衣页移除楼层订阅和共享设置，账号页两个开关默认开启，独立保存', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ujing_session_42': 'fixture'});
    http.running = [];
    campus.subscriptionsEnabled = true;
    campus.populate();
    await open(tester);
    expect(model.live?.subscriptionsEnabled, isTrue);
    expect(find.text('有空闲时通知我'), findsNothing);
    expect(find.text('自动共享本楼查询结果'), findsNothing);
    expect(find.text('自动共享在洗倒计时'), findsNothing);
    await tap(tester, '账号与帮助');
    final switches = find.byType(SettingsSwitch);
    Iterable<bool> values() =>
        tester.widgetList<SettingsSwitch>(switches).map((s) => s.value);
    expect(values(), [true, true]);
    await tester.tap(switches.first);
    await tester.pumpAndSettle();
    expect(values(), [false, true]);
    final pending = campus.pending = Completer<void>();
    await tap(tester, '自动共享在洗倒计时');
    expect(values(), [false, false]);
    expect(tester.widget<SettingsSwitch>(switches.last).onChanged, isNull);
    pending.complete();
    await tester.pumpAndSettle();
    await tester.tap(switches.first);
    await tester.pumpAndSettle();
    expect(values(), [true, false]);
    await tester.pumpWidget(const SizedBox());
    model.dispose();
    model = LaundryController(42, () => current,
        repository: campus.repo(), api: _TestUjing(http));
    await open(tester, compact: true);
    await tap(tester, '账号与帮助');
    expect(values(), [true, false]);
  });

  testWidgets('断网关闭倒计时后可重试撤回，重试不会重新开启共享', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ujing_session_42': 'fixture'});
    http.running = [];
    campus.shares.add({
      'id': 1,
      'code': _code,
      'ends_at':
          DateTime.now().add(const Duration(minutes: 5)).toIso8601String()
    });
    await open(tester);
    await tap(tester, '账号与帮助');
    campus.offline = true;
    await tap(tester, '自动共享在洗倒计时');
    expect(find.text('无法连接洗衣服务，请检查网络后重试'), findsOneWidget);
    expect(model.sharingProgress, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    campus.offline = false;
    await tap(tester, '重试撤回');
    expect(campus.shares, isEmpty);
    expect(model.sharingProgress, isFalse);
  });

  testWidgets('升级撤下旧手动提醒，运行中的本人订单可直接开关通知', (tester) async {
    final old = ReminderNotificationClient.instance;
    final alarm = _Alarm()..allowed = true;
    ReminderNotificationClient.register(alarm);
    addTearDown(() => ReminderNotificationClient.register(old));
    AppPreferencesStore.setMockInitialValues({
      'laundry_alarm_42': DateTime.now().millisecondsSinceEpoch + 60000,
      'laundry_timer_42': ['45', '8 号楼一层，第 2 台']
    });
    alarm.scheduled[1500000011] = DateTime.now();
    FlutterSecureStorage.setMockInitialValues({'ujing_session_42': 'fixture'});
    http.payload = [
      {'orderId': 'A', 'deviceNo': '36', 'status': 40, 'remainTime': 1200}
    ];
    await open(tester);
    expect(alarm.scheduled, hasLength(1));
    expect(alarm.scheduled.containsKey(1500000011), isFalse);
    final toggle = find.byType(SettingsSwitch);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(alarm.scheduled, isEmpty);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(alarm.scheduled, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('管理入口按角色显示，可新增、改名、停用和删除设备', (tester) async {
    campus.populate();
    final auth = _Auth(campus);
    addTearDown(auth.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth, child: const GoldenTestApp(home: DormDevicesScreen())));
    await tester.pumpAndSettle();
    await tap(tester, '账号与帮助');
    expect(find.text('管理楼栋和设备'), findsNothing);
    campus.pendingPlaces.addAll([
      {'code': _code, 'building_id': 8, 'floor': 3, 'position': 5},
      for (var i = 6; i < 9; i++)
        {
          'code': '9$i'.padLeft(18, '0'),
          'building_id': 8,
          'floor': 3,
          'position': i
        }
    ]);
    auth.changeAccount(User(
        id: 11,
        studentId: '',
        nickname: '管',
        createdAt: DateTime(2025),
        role: 'admin'));
    await tester.pumpAndSettle();
    expect(find.text('4'), findsWidgets);
    await tap(tester, '账号与帮助');
    expect(find.text('4'), findsOneWidget);
    await tap(tester, '管理楼栋和设备');
    expect(find.text('待审核 · 4 台'), findsOneWidget);
    // 一台还在提交时，别的仍可点，处理完立即从列表消失。
    final hold = campus.reviewing = Completer<void>();
    await tester.tap(find.text('通过').at(0));
    await tester.pump();
    await tester.tap(find.text('通过').at(1));
    await tester.pump();
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('8 号楼三层第 5 台'), findsNothing);
    expect(find.text('8 号楼三层第 6 台'), findsNothing);
    expect(find.text('待审核 · 2 台'), findsOneWidget);
    await tap(tester, '全部通过');
    expect(campus.pendingPlaces, isEmpty);
    expect(find.text('没有待审核的登记'), findsOneWidget);
    await tester.tap(find.byTooltip('新增楼栋'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '新楼');
    await tester.pump();
    await tap(tester, '保存');
    await tester.scrollUntilVisible(find.text('新楼'), 400,
        scrollable: find.byType(Scrollable).last);
    await tap(tester, '新楼');
    await tester.tap(find.byTooltip('改名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '东楼');
    await tester.pump();
    await tap(tester, '保存');
    expect(find.text('东楼'), findsWidgets);
    await tester.tap(find.byType(SettingsSwitch));
    await tester.pumpAndSettle();
    expect(campus.dorms.last['active'], false);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('8 号楼'), -400,
        scrollable: find.byType(Scrollable).last);
    await tap(tester, '8 号楼');
    await tap(tester, '第 1 台');
    await tap(tester, '10');
    await tap(tester, '保存');
    expect(find.text('第 10 台'), findsOneWidget);
    await tester.ensureVisible(find.text('第 10 台'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('第 10 台'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await tap(tester, '删除');
    expect(find.text('第 10 台'), findsNothing);
    auth.changeAccount(null);
    await tester.pumpAndSettle();
    expect(find.text('管理楼栋和设备'), findsNothing);
  });

  testWidgets('换楼未完成时不显示旧楼机器，失败后标题和数据一致', (tester) async {
    campus.populate();
    await open(tester, localOnly: true);
    expect(find.text('一层'), findsOneWidget);
    expect(find.text('8 号楼'), findsWidgets);
    final hold = campus.pending = Completer<void>();
    await tester.tap(find.byTooltip('换楼'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('新苑'), 400,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('新苑'));
    await tester.pump();
    await tester.tap(find.text('选 新苑'));
    await tester.pump();
    expect(find.text('新苑'), findsWidgets);
    expect(find.text('一层'), findsNothing);
    expect(find.text('正在读取宿舍楼'), findsOneWidget);
    campus.offline = true;
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('新苑'), findsWidgets);
    expect(find.textContaining('无法连接洗衣服务'), findsOneWidget);
    expect(find.text('一层'), findsNothing);
    campus.offline = false;
    campus.pending = null;
    await tap(tester, '重试');
    expect(find.text('新苑'), findsWidgets);
    expect(find.text('一层'), findsNothing);
    expect(find.textContaining('还没有人登记洗衣机'), findsOneWidget);
  });

  testWidgets('同类多个平台时首页卡片右上角都显示', (tester) async {
    campus.populate();
    campus.places.add({
      'building_id': 8,
      'floor': 2,
      'position': 1,
      'code': '4GF03692',
      'brand': 'weimaqi',
      'device': 'washer'
    });
    await open(tester, localOnly: true);
    expect(find.text('U净'), findsWidgets);
    expect(find.text('维码器'), findsOneWidget);
  });

  testWidgets('待审列表按平台和编号区分，处理一台不会移走另一台', (tester) async {
    campus.pendingPlaces.addAll([
      {
        'code': '4GF03692',
        'building_id': 8,
        'floor': 1,
        'position': 1,
        'brand': 'weimaqi',
        'device': 'washer'
      },
      {'code': _code, 'building_id': 8, 'floor': 3, 'position': 5}
    ]);
    final auth = _Auth(campus)
      ..user = User(
          id: 11,
          studentId: '',
          nickname: '管',
          createdAt: DateTime(2025),
          role: 'admin');
    addTearDown(auth.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth, child: const GoldenTestApp(home: DormDevicesScreen())));
    await tester.pumpAndSettle();
    await tap(tester, '账号与帮助');
    await tap(tester, '管理楼栋和设备');
    expect(find.text('待审核 · 2 台'), findsOneWidget);
    expect(find.text('8 号楼一层第 1 台'), findsOneWidget);
    expect(find.text('8 号楼三层第 5 台'), findsOneWidget);
    Finder row(String title) => find
        .ancestor(of: find.text(title), matching: find.byType(Column))
        .first;
    final hold = campus.reviewing = Completer<void>();
    await tester.tap(
        find.descendant(of: row('8 号楼一层第 1 台'), matching: find.text('通过')));
    await tester.pump();
    expect(find.text('8 号楼三层第 5 台'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.descendant(
                of: row('8 号楼三层第 5 台'),
                matching: find.widgetWithText(FilledButton, '通过')))
            .onPressed,
        isNotNull);
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('8 号楼一层第 1 台'), findsNothing);
    expect(find.text('8 号楼三层第 5 台'), findsOneWidget);
    expect(find.text('待审核 · 1 台'), findsOneWidget);
  });

  testWidgets('查看其他楼时上报当前楼名', (tester) async {
    Future<void> see(String content) async {
      _Camera.seen.add(BarcodeCapture(barcodes: [
        Barcode(rawValue: content, format: BarcodeFormat.qrCode)
      ]));
      await tester.pumpAndSettle();
    }

    await open(tester, localOnly: true, compact: true);
    await tapTitle(tester);
    await tap(tester, '新苑');
    await tap(tester, '选 新苑');
    await tap(tester, '扫码洗衣');
    await see('https://new.example/m/2');
    expect(find.text('只发上面这段格式和楼号'), findsOneWidget);
    await tap(tester, '发给管理员');
    expect(
        campus.calls.last.data['description'], 'https://new.example/A/9\n新苑');
    await tester.pumpWidget(const SizedBox());
  });
}
