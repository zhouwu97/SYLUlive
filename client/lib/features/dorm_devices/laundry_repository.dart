import 'package:dio/dio.dart';

import '../../services/publish_session_scope.dart';

typedef Dorm = ({int id, String name, bool active});
typedef Washer = ({String code, int building, int floor, int position});
typedef LaundryHome = ({
  List<Dorm> buildings,
  int? selected,
  List<Washer> washers
});

class LaundryFailure implements Exception {
  const LaundryFailure(this.message, {this.conflict});
  final String message;
  final Washer? conflict;
}

typedef _Json = Map<String, dynamic>;

class LaundryRepository {
  LaundryRepository(this._dio, this._session);
  final Dio _dio;
  final PublishSessionScope _session;
  final _cancel = CancelToken();
  void dispose() => _cancel.cancel();

  Washer _washer(_Json json) => (
        code: json['code'] as String,
        building: json['building_id'] as int,
        floor: json['floor'] as int,
        position: json['position'] as int,
      );

  Future<T> _request<T>(String method, String path, T Function(_Json) read,
      {_Json? data}) async {
    try {
      final response = await _dio.request<_Json>(path,
          data: data,
          cancelToken: _cancel,
          options: Options(method: method, extra: _session.requestExtra));
      return read(response.data!);
    } on DioException catch (e) {
      final body = e.response?.data;
      if (body is _Json && body['error'] is String) {
        final place = body['washer'];
        throw LaundryFailure(body['error'] as String,
            conflict: body['code'] == 'washer_conflict' && place is _Json
                ? _washer(place)
                : null);
      }
      throw const LaundryFailure('无法连接洗衣服务，请检查网络后重试');
    } on TypeError {
      throw const LaundryFailure('洗衣服务返回的数据不完整，请刷新');
    }
  }

  Future<LaundryHome> home() => _request(
      'GET',
      '/laundry',
      (json) => (
            buildings: [
              for (final item in json['buildings'] as List)
                (
                  id: item['id'] as int,
                  name: item['name'] as String,
                  active: item['active'] as bool
                )
            ],
            selected: json['building_id'] as int?,
            washers: [
              for (final item in json['washers'] as List) _washer(item)
            ],
          ));

  Future<void> bind(int? id) =>
      _request(id == null ? 'DELETE' : 'PUT', '/laundry/building', (_) {},
          data: id == null ? null : {'building_id': id});

  Future<Washer?> lookup(String code) => _request('POST', '/laundry/lookup',
      (json) => json['washer'] == null ? null : _washer(json['washer']),
      data: {'code': code});

  Future<bool> place(Washer w,
          {required bool correction, bool admin = false}) =>
      _request(
          correction ? 'PUT' : 'POST',
          admin ? '/admin/laundry/washers' : '/laundry/washers',
          (json) => json['pending'] as bool,
          data: {
            'code': w.code,
            'building_id': w.building,
            'floor': w.floor,
            'position': w.position
          });

  Future<List<Washer>> buildingWashers(int id) => _request(
      'GET',
      '/admin/laundry/washers?building_id=$id',
      (json) => [for (final item in json['washers'] as List) _washer(item)]);
  Future<void> remove(String code) =>
      _request('DELETE', '/admin/laundry/washers', (_) {},
          data: {'code': code});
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
