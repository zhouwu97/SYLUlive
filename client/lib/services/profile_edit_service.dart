import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'publish_session_scope.dart';

/// 编辑资料的写请求；会话核对和界面状态由页面负责。
class ProfileEditService {
  const ProfileEditService(this._dio);
  final Dio _dio;

  /// 返回上传后的图片地址；服务端没有给出地址时返回 null。
  Future<String?> uploadBackground(
      Uint8List bytes, PublishSessionScope session) async {
    final response = await _dio.post(
      '/upload',
      data: FormData.fromMap({
        'file': MultipartFile.fromBytes(
          bytes,
          filename: 'background_${DateTime.now().millisecondsSinceEpoch}.jpg',
          contentType: DioMediaType('image', 'jpeg'),
        ),
      }),
      options: Options(extra: session.requestExtra),
    );
    return response.statusCode == 200 ? response.data['url'] as String? : null;
  }

  Future<Response<dynamic>> saveBackground(
          String url, PublishSessionScope session) =>
      _dio.put('/user/background',
          data: {'background': url},
          options: Options(extra: session.requestExtra));

  Future<Response<dynamic>> saveProfile({
    required String nickname,
    required Object? gender,
    required PublishSessionScope session,
  }) =>
      _dio.put('/user/profile',
          data: {'nickname': nickname, 'gender': gender},
          options: Options(extra: session.requestExtra));
}
