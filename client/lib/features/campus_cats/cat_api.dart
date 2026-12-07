import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../config/api_constants.dart';
import '../../providers/auth_provider.dart';

typedef CatJson = Map<String, dynamic>;
const _accountPath = '/campus-cats';
const catCoatOptions = <String>[
  '橘猫',
  '狸花',
  '三花',
  '奶牛',
  '玳瑁',
  '纯黑',
  '纯白',
  '蓝猫',
  '其他',
];

String catNeuteredLabel(String value) => switch (value) {
      'yes' => '已绝育',
      'no' => '未绝育',
      _ => '绝育未知',
    };

class CatPage<T> {
  const CatPage(this.items, this.after, this.afterSeen);
  final List<T> items;
  final int after;
  final String? afterSeen;

  factory CatPage.read(CatJson data, String key, T Function(CatJson) parse) =>
      CatPage(
        (data[key] as List).cast<CatJson>().map(parse).toList(),
        data['next_after_id'] as int? ?? 0,
        data['next_after_seen'] as String?,
      );
}

class CampusCat {
  CampusCat(CatJson json)
      : id = json['id'] as int,
        name = json['name'] as String,
        aliases = (json['aliases'] as String? ?? '').trim(),
        coat = (json['coat'] as String? ?? '').trim(),
        area = (json['area'] as String? ?? '').trim(),
        neutered = (json['neutered'] as String? ?? 'unknown').trim(),
        summary = (json['summary'] as String? ?? '').trim(),
        lastSeen = DateTime.parse(json['last_seen'] as String),
        sightings = json['sightings'] as int,
        photo = json['photo_url'] as String,
        thumb = json['thumbnail_url'] as String;

  final int id, sightings;
  final String name, aliases, coat, area, neutered, summary, photo, thumb;
  final DateTime lastSeen;

  List<String> get metaTags => [
        if (coat.isNotEmpty) coat,
        if (area.isNotEmpty) area,
        if (neutered == 'yes' || neutered == 'no') catNeuteredLabel(neutered),
      ];
}

class CatSighting {
  CatSighting(CatJson json)
      : latitudeE3 = json['lat_e3'] as int?,
        longitudeE3 = json['lon_e3'] as int?,
        catId = json['cat_id'] as int?,
        catName = json['cat_name'] as String? ?? '',
        observation = json['observation'] as String? ?? '',
        id = json['id'] as int,
        time = DateTime.parse(json['observed_at'] as String),
        photo = json['photo_url'] as String,
        thumb = json['thumbnail_url'] as String;
  final int id;
  final DateTime time;
  final int? catId, latitudeE3, longitudeE3;
  final String photo, thumb, catName, observation;
}

class CatOption {
  CatOption(CatJson json)
      : id = json['id'] as int,
        name = json['name'] as String,
        votes = json['votes'] as int,
        catId = json['cat_id'] as int?,
        thumb = json['thumbnail_url'] as String?,
        photo = json['photo_url'] as String?;
  final int id, votes;
  final int? catId;
  final String name;
  final String? thumb, photo;
}

class CatBallot {
  CatBallot(CatJson json)
      : id = json['id'] as int,
        deadline = DateTime.parse(json['expires_at'] as String),
        myVote = json['my_vote'] as int?,
        isOwn = json['is_own'] == true,
        options = (json['options'] as List)
            .cast<CatJson>()
            .map(CatOption.new)
            .toList();
  final int id;
  final int? myVote;
  final bool isOwn;
  final DateTime deadline;
  final List<CatOption> options;
}

class CatReceipt {
  CatReceipt(CatJson json)
      : id = json['id'] as int,
        catId = json['cat_id'] as int?,
        catName = (json['cat_name'] as String? ?? '').trim(),
        status = json['status'] as String,
        reason = json['review_reason'] as String?,
        thumb = json['thumbnail_url'] as String?,
        time = DateTime.parse(
            (json['observed_at'] ?? json['created_at']) as String),
        deadline = DateTime.tryParse(json['expires_at'] as String? ?? '');
  final int id;
  final int? catId;
  final String catName;
  final String status;
  final String? reason, thumb;
  final DateTime time;
  final DateTime? deadline;
}

class CatSuggestion {
  CatSuggestion(CatJson json)
      : id = json['id'] as int,
        catId = json['cat_id'] as int,
        catName = (json['cat_name'] as String? ?? '').trim(),
        proposedName = (json['proposed_name'] as String? ?? '').trim(),
        proposedAliases = (json['proposed_aliases'] as String? ?? '').trim(),
        proposedCoat = (json['proposed_coat'] as String? ?? '').trim(),
        proposedArea = (json['proposed_area'] as String? ?? '').trim(),
        proposedNeutered = (json['proposed_neutered'] as String? ?? '').trim(),
        proposedSummary = (json['proposed_summary'] as String? ?? '').trim(),
        note = (json['note'] as String? ?? '').trim(),
        status = json['status'] as String,
        reason = (json['review_reason'] as String? ?? '').trim(),
        createdAt = DateTime.parse(json['created_at'] as String);

  final int id, catId;
  final String catName,
      proposedName,
      proposedAliases,
      proposedCoat,
      proposedArea,
      proposedNeutered,
      proposedSummary,
      note,
      status,
      reason;
  final DateTime createdAt;
}

class CatMatch {
  CatMatch(CatJson json)
      : id = json['id'] as int,
        name = json['name'] as String,
        thumb = json['thumbnail_url'] as String?;
  final int id;
  final String name;
  final String? thumb;
}

class CatRegion {
  CatRegion(CatJson json)
      : bounds = _bounds(json['box'] as List),
        matches = (json['candidates'] as List?)
                ?.cast<CatJson>()
                .map(CatMatch.new)
                .toList() ??
            [],
        canPublish = json['publishable'] == true,
        decision = json['decision'] as String?;
  final Rect bounds;
  final List<CatMatch> matches;
  final bool canPublish;
  final String? decision;

  static Rect _bounds(List values) => Rect.fromLTWH(
        (values[0] as num).toDouble(),
        (values[1] as num).toDouble(),
        (values[2] as num).toDouble(),
        (values[3] as num).toDouble(),
      );
}

class CatJob {
  CatJob(CatJson json)
      : id = json['id'] as String,
        state = json['state'] as String,
        code = json['code'] as String?,
        site = json['verified_site'] as CatJson?,
        published = json['published'] == true,
        regions = ((json['result'] as CatJson?)?['cats'] as List?)
                ?.cast<CatJson>()
                .map(CatRegion.new)
                .toList() ??
            [];
  final String id, state;
  final String? code;
  final CatJson? site;
  final List<CatRegion> regions;
  final bool published;

  bool get running => state == 'queued' || state == 'running';
}

class CatApi {
  const CatApi(this.dio);
  final Dio dio;

  String publicUrl(String path) {
    final url = ApiConstants.fullUrlForBase(path, dio.options.baseUrl);
    return kIsWeb && url.startsWith('/')
        ? Uri.base.resolve(url).toString()
        : url;
  }

  Future<({CatPage<CampusCat> page, int count, int active, int pending})> home({
    required String term,
    required bool recent,
    String? coat,
    List<int>? ids,
    int after = 0,
    String? afterSeen,
    CancelToken? cancel,
  }) async {
    final data = (await dio.get<CatJson>(
      publicUrl('/cats/api/home'),
      queryParameters: {
        if (term.isNotEmpty) 'q': term,
        if (coat != null && coat.isNotEmpty) 'coat': coat,
        if (recent) 'sort': 'recent',
        if (ids != null) 'ids': ids.join(','),
        if (after != 0) 'after_id': after,
        if (afterSeen != null) 'after_seen': afterSeen,
      },
      cancelToken: cancel,
    ))
        .data!;
    final stats = data['stats'] as CatJson;
    return (
      page: CatPage.read(data, 'cats', CampusCat.new),
      count: stats['cats'] as int,
      active: stats['active'] as int? ?? 0,
      pending: stats['pending'] as int
    );
  }

  /// 当前平台的高德原生底图 Key，由服务端下发；未配置时为空串。
  Future<String> nativeMapKey({required bool android}) async {
    final data =
        (await dio.get<CatJson>(publicUrl('/cats/api/map-config'))).data;
    return (data?[android ? 'android_key' : 'ios_key'] as String? ?? '').trim();
  }

  Future<CatPage<CatSighting>> feed(CancelToken cancel,
          {int after = 0, String? afterSeen, bool located = false}) async =>
      CatPage.read(
          (await dio.get<CatJson>(publicUrl('/cats/api/feed'),
                  queryParameters: {
                    if (located) 'located': '1',
                    if (after != 0) 'after_id': after,
                    if (afterSeen != null) 'after_seen': afterSeen
                  },
                  cancelToken: cancel))
              .data!,
          'sightings',
          CatSighting.new);

  Future<({CampusCat cat, CatPage<CatSighting> page})> detail(
    int id, {
    int after = 0,
    String? afterSeen,
    CancelToken? cancel,
  }) async {
    final data = (await dio.get<CatJson>(
      publicUrl('/cats/api/cats/$id'),
      queryParameters: {
        'sort': 'recent',
        if (after != 0) 'after_id': after,
        if (afterSeen != null) 'after_seen': afterSeen,
      },
      cancelToken: cancel,
    ))
        .data!;
    return (
      cat: CampusCat(data['cat'] as CatJson),
      page: CatPage.read(data, 'sightings', CatSighting.new)
    );
  }
}

class CatAccount {
  CatAccount(this.api, this.auth)
      : epoch = auth.accountSessionEpoch,
        userId = auth.user!.id;
  final CatApi api;
  final AuthProvider auth;
  final int epoch, userId;

  bool get active =>
      auth.isLoggedIn &&
      auth.accountSessionEpoch == epoch &&
      auth.user?.id == userId;

  Options _options([ResponseType? type]) => Options(
        responseType: type,
        extra: {
          'expectedAuthSessionEpoch': epoch,
          'expectedAuthUserId': userId
        },
      );

  Future<CatPage<CatBallot>> ballots(CancelToken cancel,
          {int after = 0, int? id}) async =>
      CatPage.read(
          (await api.dio.get<CatJson>(
            '$_accountPath/ballots',
            queryParameters: {
              if (after != 0) 'after_id': after,
              if (id != null) 'id': id
            },
            options: _options(),
            cancelToken: cancel,
          ))
              .data!,
          'ballots',
          CatBallot.new);

  Future<Uint8List> ballotPhoto(int id, CancelToken cancel) =>
      _picture('$_accountPath/ballots/$id/photo', cancel);

  Future<void> vote(int id, CancelToken cancel, {int? option, int? catId}) =>
      api.dio.post<void>('$_accountPath/ballots/$id/vote',
          data: {
            if (option != null) 'option_id': option,
            if (catId != null) 'cat_id': catId,
          },
          options: _options(),
          cancelToken: cancel);

  Future<CatPage<CatReceipt>> receipts(CancelToken cancel,
          {required String status, int after = 0}) async =>
      CatPage.read(
          (await api.dio.get<CatJson>(
            '$_accountPath/sightings',
            queryParameters: {
              'sort': 'recent',
              if (status.isNotEmpty) 'status': status,
              if (after != 0) 'after_id': after
            },
            options: _options(),
            cancelToken: cancel,
          ))
              .data!,
          'sightings',
          CatReceipt.new);

  Future<Uint8List> sightingThumb(int id, CancelToken cancel) =>
      _picture('$_accountPath/sightings/$id/thumb', cancel);

  Future<void> withdraw(int id, CancelToken cancel) =>
      api.dio.delete<void>('$_accountPath/sightings/$id',
          options: _options(), cancelToken: cancel);

  Future<void> submitSuggestion(
    int catId, {
    required String name,
    required String aliases,
    required String coat,
    required String area,
    required String neutered,
    required String summary,
    required String note,
    required CancelToken cancel,
  }) =>
      api.dio.post<void>(
        '$_accountPath/cats/$catId/suggestions',
        data: {
          if (name.trim().isNotEmpty) 'name': name.trim(),
          if (aliases.trim().isNotEmpty) 'aliases': aliases.trim(),
          if (coat.trim().isNotEmpty) 'coat': coat.trim(),
          if (area.trim().isNotEmpty) 'area': area.trim(),
          if (neutered.trim().isNotEmpty) 'neutered': neutered.trim(),
          if (summary.trim().isNotEmpty) 'summary': summary.trim(),
          if (note.trim().isNotEmpty) 'note': note.trim(),
        },
        options: _options(),
        cancelToken: cancel,
      );

  Future<CatPage<CatSuggestion>> suggestions(CancelToken cancel,
          {int after = 0}) async =>
      CatPage.read(
          (await api.dio.get<CatJson>(
            '$_accountPath/suggestions',
            queryParameters: {if (after != 0) 'after_id': after},
            options: _options(),
            cancelToken: cancel,
          ))
              .data!,
          'suggestions',
          CatSuggestion.new);

  Future<CatJob> recognize(String id, Uint8List photo, int? reference,
          CancelToken cancel, CatJson site) async =>
      CatJob((await api.dio.put<CatJson>(
        '$_accountPath/recognitions/$id',
        data: {
          'site': site,
          'photo': base64Encode(photo),
          'cloud_photo': true,
          'stage_publication': true,
          if (reference != null) 'reference_cat_id': reference,
        },
        options: _options(),
        cancelToken: cancel,
      ))
          .data!);

  Future<CatJob> job(String id, CancelToken cancel) async =>
      CatJob((await api.dio.get<CatJson>(
        '$_accountPath/recognitions/$id',
        options: _options(),
        cancelToken: cancel,
      ))
          .data!);

  Future<CatJob?> latest(CancelToken cancel) async {
    try {
      return CatJob((await api.dio.get<CatJson>(
        '$_accountPath/recognitions/latest',
        options: _options(),
        cancelToken: cancel,
      ))
          .data!);
    } on DioException catch (error) {
      if (catErrorStatus(error) == 404) return null;
      rethrow;
    }
  }

  Future<Uint8List> crop(String id, int region, CancelToken cancel) =>
      _picture('$_accountPath/recognitions/$id/crops/$region', cancel);

  Future<CatJob> publish(
          String id, Set<int> regions, DateTime observedAt, CancelToken cancel,
          {String observation = '', bool shareLocation = false}) async =>
      CatJob((await api.dio.post<CatJson>(
        '$_accountPath/recognitions/$id/publish',
        data: {
          if (observation.isNotEmpty) 'observation': observation,
          'share_location': shareLocation,
          'regions': regions.toList()..sort(),
          'observed_at': observedAt.toUtc().toIso8601String(),
          'publish_photo': true,
        },
        options: _options(),
        cancelToken: cancel,
      ))
          .data!);

  Future<Uint8List> _picture(String path, CancelToken cancel) async {
    final response = await api.dio.get<List<int>>(path,
        options: _options(ResponseType.bytes), cancelToken: cancel);
    return Uint8List.fromList(response.data!);
  }
}

int? catErrorStatus(Object error) =>
    error is DioException ? error.response?.statusCode : null;

String catErrorText(Object error) {
  final body = error is DioException ? error.response?.data : null;
  if (body is Map && body['message'] is String) {
    return body['message'] as String;
  }
  return switch (catErrorStatus(error)) {
    401 => '请登录后继续',
    403 => '当前账号不能执行此操作',
    404 => '校园猫服务暂未开放或内容已失效',
    _ => '连接失败，请稍后重试',
  };
}
