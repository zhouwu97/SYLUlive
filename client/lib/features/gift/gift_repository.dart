import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../config/api_constants.dart';
import '../../services/idempotency_key.dart';
import '../../services/publish_session_scope.dart';
import '../lottery/lottery_repository.dart';
import 'gift_models.dart';

class GiftRepository {
  GiftRepository(this._dio, this._session);

  final Dio _dio;
  final PublishSessionScope _session;
  final _joinKeys = <int, String>{};
  Options get _options => Options(extra: _session.requestExtra);

  Future<GiftState> fetch() async {
    final response =
        await _dio.get<Map<String, dynamic>>('/gift', options: _options);
    return GiftState.fromJson(response.data!);
  }

  Future<GiftEntry> _post(
      int id, String action, Map<String, dynamic> data) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/gift/$id/$action',
      data: data,
      options: _options,
    );
    final entry = GiftEntry.fromJson(response.data!['entry']);
    if (action == 'draw' && entry.result == null) {
      throw const FormatException('未收到开奖结果，请重试');
    }
    return entry;
  }

  Future<GiftEntry> open(int id) => _post(id, 'open', const {});

  Future<GiftEntry> reply(
    int id, {
    required int? score,
    required List<String> topics,
    required String text,
  }) =>
      _post(id, 'reply', {'score': score, 'topics': topics, 'text': text});

  Future<GiftEntry> draw(int id, {String? prize}) =>
      _post(id, 'draw', {if (prize != null) 'prize': prize});

  Future<void> join(int lotteryId) async {
    final key = _joinKeys.putIfAbsent(
        lotteryId, () => newIdempotencyKey('lottery-join'));
    await LotteryRepository(_dio).join(lotteryId, _session, key);
    _joinKeys.remove(lotteryId);
  }

  // 皮肤和奖品是公开资源，URL 随版本变化。缓存请求不携带账号凭证。
  Future<Uint8List> media(String url) async {
    final file =
        await DefaultCacheManager().getSingleFile(ApiConstants.fullUrl(url));
    return file.readAsBytes();
  }

  static const _skinFiles = [
    'closed.webp',
    'r.webp',
    'bare.webp',
    'l.webp',
    'back.webp',
    'env.webp',
    'frames.json',
    'gift-mask.webp',
    'day.webp',
    'dusk.webp',
    'night.webp',
    'lit.webp',
  ];

  Future<Map<String, Uint8List>> loadSkin(GiftSkin skin) async {
    final parts = await Future.wait(_skinFiles.map((name) async {
      final path = skin.files[name];
      if (path == null || path.isEmpty) throw const FormatException('礼盒皮肤不完整');
      final data = await media(path);
      try {
        if (name == 'frames.json') {
          final frames = jsonDecode(utf8.decode(data));
          if (frames is! Map || frames['r'] is! List || frames['l'] is! List) {
            throw const FormatException('礼盒动画数据有误');
          }
        } else {
          // 只读取图像头，解码交给各阶段，避免在首页同时展开两张图集。
          final buffer = await ui.ImmutableBuffer.fromUint8List(data);
          try {
            (await ui.ImageDescriptor.encoded(buffer)).dispose();
          } finally {
            buffer.dispose();
          }
        }
      } catch (_) {
        await DefaultCacheManager().removeFile(ApiConstants.fullUrl(path));
        rethrow;
      }
      return MapEntry(name, data);
    }));
    return Map.fromEntries(parts);
  }
}
