import 'dart:convert';

import 'package:dio/dio.dart';

import 'penguin_api.dart' show PenguinFailure, PenguinFailureKind;
import 'penguin_protocol.dart';

/// 胖乖自己的接口只接收表单和签名请求头，不经过校园服务的 Dio 拦截器。
class PenguinGateway {
  PenguinGateway({Dio? dio, DateTime Function()? clock})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: penguinApiBase,
              connectTimeout: const Duration(seconds: 15),
              sendTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 15),
              followRedirects: false,
            )),
        _clock = clock ?? DateTime.now;

  final Dio _dio;
  final DateTime Function() _clock;

  Future<Map<String, dynamic>> post(
    String path,
    Map<String, String> fields, {
    String token = '',
    PenguinRisk? risk,
  }) async {
    final timestamp = '${_clock().millisecondsSinceEpoch}';
    final headers = <String, String>{
      'User-Agent': penguinUserAgent,
      'Authorization': token,
      'Version': penguinVersion,
      'channel': penguinChannel,
      'phoneBrand': penguinBrand,
      'timestamp': timestamp,
      'sign': penguinSign(path, token: token, timestamp: timestamp),
      if (risk != null) ...{
        'imei': risk.imei,
        'categoryCode': risk.category,
        'lat': risk.latitude,
        'lng': risk.longitude,
        'orderRiskTimestamp': timestamp,
        'orderRiskSign': penguinRiskSign(
          path,
          token: token,
          timestamp: timestamp,
          category: risk.category,
          imei: risk.imei,
          latitude: risk.latitude,
          longitude: risk.longitude,
        ),
      },
    };
    final body = Uri(queryParameters: {
      ...fields,
      if (token.isNotEmpty) 'token': token,
    }).query;
    final Response<Object?> response;
    try {
      response = await _dio.post<Object?>(
        path,
        data: body,
        options: Options(
          headers: headers,
          contentType: 'application/x-www-form-urlencoded; charset=utf-8',
          followRedirects: false,
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (error) {
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout) {
        throw const PenguinFailure('胖乖生活响应超时，请稍后重试',
            kind: PenguinFailureKind.timeout);
      }
      throw const PenguinFailure('连不上胖乖生活，请检查网络后重试',
          kind: PenguinFailureKind.network);
    }
    final status = response.statusCode;
    if (status != 200) {
      throw PenguinFailure('胖乖生活暂时不可用（HTTP ${status ?? '未知'}）',
          kind: PenguinFailureKind.network);
    }
    Object? raw = response.data;
    if (raw is String) {
      try {
        raw = jsonDecode(raw);
      } on FormatException {
        raw = null;
      }
    }
    if (raw is Map) return raw.cast<String, dynamic>();
    throw const PenguinFailure('胖乖生活返回的数据不完整',
        kind: PenguinFailureKind.invalidResponse);
  }

  void close() => _dio.close(force: true);
}
