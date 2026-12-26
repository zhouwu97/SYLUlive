import 'package:dio/dio.dart';

import '../../services/idempotency_key.dart';
import '../../services/publish_session_scope.dart';
import 'dorm_platform.dart';

/// [brands] 是各类设备用的平台列表，服务端没给时为空。
typedef Dorm = ({
  int id,
  String name,
  bool active,
  Map<DormDevice, List<DormBrand>>? brands
});

/// 登记过的一台机器，洗衣机、吹风机和饮水机共用。
typedef Washer = ({
  int? id,
  String code,
  int building,
  int floor,
  int position,
  DormBrand brand,
  DormDevice device,
  bool pending,
  bool mine
});
typedef WasherRegistration = ({
  int id,
  Washer washer,
  DateTime createdAt,
  bool dorm
});
typedef LaundryHome = ({
  List<Dorm> buildings,
  int? selected,
  int? homeId,
  List<Washer> washers
});

extension DormHome on LaundryHome {
  List<Washer> machines(DormDevice device) => [
        for (final w in washers)
          if (w.device == device) w
      ];

  /// 这栋楼某类设备的平台。同类有多家时取登记到的第一家。
  DormBrand? brand(int? building, DormDevice device) =>
      brands(building, device).firstOrNull;

  List<DormBrand> brands(int? building, DormDevice device) {
    final listed =
        buildings.where((b) => b.id == building).firstOrNull?.brands?[device];
    if (listed != null) return listed;
    return [
      for (final w in washers)
        if (w.building == building && w.device == device) w.brand
    ];
  }
}

class LaundryFailure implements Exception {
  const LaundryFailure(this.message, {this.conflict});
  final String message;
  final Washer? conflict;
}

typedef WashShare = ({int id, String code, DateTime endsAt});
typedef WashSubscription = ({
  int building,
  int floor,
  String code,
  DateTime expiresAt
});
typedef LaundryLive = ({
  Map<String, DateTime> estimates,
  List<WashShare> own,
  WashSubscription? subscription,
  bool subscriptionsEnabled,
  Map<String, ({bool free, DateTime at})> observations
});

typedef _Json = Map<String, dynamic>;

class LaundryRepository {
  LaundryRepository(this._dio, this._session);
  final Dio _dio;
  final PublishSessionScope _session;
  final _cancel = CancelToken();
  void dispose() => _cancel.cancel();

  Washer _washer(_Json json) => (
        id: json['id'] as int?,
        code: json['code'] as String,
        building: json['building_id'] as int,
        floor: json['floor'] as int,
        position: json['position'] as int,
        brand: _brand(json['brand']) ?? DormBrand.ujing,
        device: _device(json['device']) ?? DormDevice.washer,
        pending: json['pending'] == true,
        mine: json['mine'] == true,
      );
  DormBrand? _brand(Object? name) =>
      DormBrand.values.where((b) => b.name == name).firstOrNull;
  DormDevice? _device(Object? name) =>
      DormDevice.values.where((d) => d.name == name).firstOrNull;
  Map<DormDevice, List<DormBrand>>? _brands(Object? json) => json is! _Json
      ? null
      : {
          for (final device in DormDevice.values)
            if (json[device.name] is List)
              device: [
                for (final name in json[device.name] as List)
                  if (_brand(name) case final brand?) brand
              ]
        };

  Future<T> _request<T>(String method, String path, T Function(_Json) read,
      {_Json? data, Map<String, dynamic>? headers}) async {
    try {
      final response = await _dio.request<_Json>(path,
          data: data,
          cancelToken: _cancel,
          options: Options(
              method: method, extra: _session.requestExtra, headers: headers));
      return read(response.data ?? <String, dynamic>{});
    } on DioException catch (e) {
      final body = e.response?.data;
      if (body is _Json && body['error'] is String) {
        final place = body['washer'] ?? body['device'];
        throw LaundryFailure(body['error'] as String,
            conflict: (body['code'] == 'washer_conflict') && place is _Json
                ? _washer(place)
                : null);
      }
      final status = e.response?.statusCode;
      if (status == 404 && (path == '/laundry' || path.startsWith('/dorm'))) {
        throw const LaundryFailure('校园楼栋服务暂未开放，仍可使用本机收藏');
      }
      if (status == 404) {
        throw const LaundryFailure('这个功能还没开放，请稍后再试');
      }
      if (status != null) {
        throw LaundryFailure('校园洗衣服务请求失败（$status），请稍后重试');
      }
      throw const LaundryFailure('无法连接洗衣服务，请检查网络后重试');
    } on TypeError {
      throw const LaundryFailure('洗衣服务返回的数据不完整，请刷新');
    }
  }

  DateTime _time(String raw) =>
      DateTime.tryParse(raw)?.toLocal() ??
      (throw const LaundryFailure('洗衣时间无效，请刷新'));
  WashShare _share(_Json row) => (
        id: row['id'] as int,
        code: row['code'] as String,
        endsAt: _time(row['ends_at'])
      );
  WashSubscription _subscription(_Json row) => (
        building: row['building_id'] as int,
        floor: row['floor'] as int,
        code: row['code'] as String,
        expiresAt: _time(row['expires_at'])
      );

  Future<LaundryLive> live() => _request(
      'GET',
      '/laundry/live',
      (data) => (
            estimates: (data['estimates'] as _Json)
                .map((k, v) => MapEntry(k, _time(v))),
            own: [for (final item in data['own'] as List) _share(item)],
            subscription: data['subscription'] == null
                ? null
                : _subscription(data['subscription']),
            subscriptionsEnabled: data['subscriptions_enabled'] == true,
            observations: {
              for (final row in data['observations'] as List? ?? const [])
                row['code'] as String: (
                  free: row['free'] as bool,
                  at: _time(row['observed_at'])
                )
            }
          ));
  Future<void> report(List<Map<String, Object>> items) =>
      _request('PUT', '/laundry/observations', (_) {}, data: {'items': items});
  Future<WashShare> share(String code, DateTime endsAt, {int? id}) =>
      _request('PUT', '/laundry/share', _share, data: {
        if (id != null) 'id': id,
        'code': code,
        'ends_at': endsAt.toUtc().toIso8601String()
      });
  Future<void> stopSharing(int id) =>
      _request('DELETE', '/laundry/share', (_) {}, data: {'id': id});
  Future<WashSubscription> subscribe(int building,
          {int? floor, String? code}) =>
      _request('PUT', '/laundry/subscription', _subscription, data: {
        'building_id': building,
        if (floor != null) 'floor': floor,
        if (code != null) 'code': code
      });
  Future<void> unsubscribe() =>
      _request('DELETE', '/laundry/subscription', (_) {});

  Future<LaundryHome> home({int? buildingId}) => _request(
      'GET',
      buildingId == null ? '/dorm' : '/dorm?building_id=$buildingId',
      (json) => (
            buildings: [
              for (final item in json['buildings'] as List)
                (
                  id: item['id'] as int,
                  name: item['name'] as String,
                  active: item['active'] as bool,
                  brands: _brands(item['brands'])
                )
            ],
            selected: json['building_id'] as int?,
            homeId: json['home_id'] as int?,
            washers: [
              for (final item in json['devices'] as List) _washer(item)
            ],
          ));

  Future<void> bind(int? id) =>
      _request(id == null ? 'DELETE' : 'PUT', '/laundry/building', (_) {},
          data: id == null ? null : {'building_id': id});

  Future<Washer?> lookup(String code, {DormBrand brand = DormBrand.ujing}) =>
      brand == DormBrand.ujing
          ? _request('POST', '/laundry/lookup',
              (json) => json['washer'] == null ? null : _washer(json['washer']),
              data: {'code': code})
          : _request('POST', '/dorm/lookup',
              (json) => json['device'] == null ? null : _washer(json['device']),
              data: {'brand': brand.name, 'code': code});

  /// 把脱敏后的二维码格式交给反馈工单。
  Future<void> reportCode(String masked, String? building) => _request(
        'POST',
        '/feedback/tickets',
        (_) {},
        data: {
          'type': 'other',
          'title': '不认识的宿舍设备码',
          'description': building == null ? masked : '$masked\n$building',
          'image_ids': <int>[],
        },
        headers: {'Idempotency-Key': newIdempotencyKey('dorm-code')},
      );

  Future<bool> place(Washer w,
      {required bool correction, bool admin = false}) async {
    if (w.brand != DormBrand.ujing) {
      if (correction) {
        return _request(
            'PUT', '/dorm/devices/${w.id}', (json) => json['pending'] == true,
            data: {
              'building_id': w.building,
              'floor': w.floor,
              'position': w.position
            });
      }
      return _request(
          'POST', '/dorm/devices', (json) => json['pending'] == true,
          data: {
            'brand': w.brand.name,
            'code': w.code,
            'device': w.device.name,
            'building_id': w.building,
            'floor': w.floor,
            'position': w.position
          });
    }
    return _request(
        correction ? 'PUT' : 'POST',
        admin && correction ? '/admin/laundry/washers' : '/laundry/washers',
        (json) => json['pending'] as bool,
        data: {
          'code': w.code,
          'building_id': w.building,
          'floor': w.floor,
          'position': w.position
        });
  }

  Future<List<WasherRegistration>> registrations({bool admin = false}) async {
    final laundry = await _request(
        'GET',
        admin ? '/admin/laundry/registrations' : '/laundry/registrations',
        (json) => [
              for (final row in json['registrations'] as List)
                (
                  id: row['id'] as int,
                  washer: _washer({...row}..remove('id')),
                  createdAt: DateTime.tryParse(row['created_at'] as String)
                          ?.toLocal() ??
                      (throw const LaundryFailure('登记时间无效，请刷新')),
                  dorm: false
                )
            ]);
    if (!admin) return laundry;
    final extra = await _request(
        'GET',
        '/admin/dorm/pending',
        (json) => [
              for (final row in json['devices'] as List)
                (
                  id: row['id'] as int,
                  washer: _washer({...row, 'pending': true, 'mine': false}),
                  createdAt: DateTime.tryParse(row['created_at'] as String)
                          ?.toLocal() ??
                      (throw const LaundryFailure('登记时间无效，请刷新')),
                  dorm: true
                )
            ]);
    return [...laundry, ...extra];
  }

  Future<void> reviewRegistration(int id,
          {required bool approve, bool dorm = false}) =>
      _request(
          'POST',
          dorm
              ? '/admin/dorm/devices/$id/review'
              : '/admin/laundry/registrations/$id/review',
          (_) {},
          data: {'decision': approve ? 'approve' : 'reject'});

  Future<List<Washer>> buildingWashers(int id) =>
      home(buildingId: id).then((data) => [
            for (final w in data.washers)
              if (!w.pending) w
          ]);
  Future<void> remove(Washer washer) => washer.id == null
      ? _request('DELETE', '/admin/laundry/washers', (_) {},
          data: {'code': washer.code})
      : _request('DELETE', '/admin/dorm/devices/${washer.id}', (_) {});
  Future<void> saveBuilding({int? id, String? name, bool? active}) =>
      _request(
          id == null ? 'POST' : 'PATCH',
          id == null
              ? '/admin/laundry/buildings'
              : '/admin/laundry/buildings/$id',
          (_) {},
          data: {
            if (name != null) 'name': name,
            if (active != null) 'active': active
          });
}
