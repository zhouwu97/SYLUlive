import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:image/image.dart' as image;

import '../../utils/image_header_size_parser.dart';

const scheduleImportImageLimit = 4 * 1024 * 1024;

typedef NoticeImportRequest = ({
  String text,
  Uint8List? imageBytes,
  String? classLabel,
  String referenceDate,
  int authEpoch,
  int userId,
  CancelToken cancelToken,
});

typedef NoticeImportPreview<T> = ({List<T> items, List<String> classes});

class NoticeImportException implements Exception {
  const NoticeImportException(this.message);
  final String message;
}

Future<Map<String, dynamic>> requestNoticeImport(
    Dio dio, String endpoint, NoticeImportRequest input) async {
  final response = await dio.post<Map<String, dynamic>>(
    endpoint,
    data: FormData.fromMap({
      'text': input.text,
      'reference_date': input.referenceDate,
      if (input.classLabel != null) 'class_label': input.classLabel,
      if (input.imageBytes != null)
        'image':
            MultipartFile.fromBytes(input.imageBytes!, filename: 'notice.jpg'),
    }),
    options: Options(
      receiveTimeout: const Duration(seconds: 52),
      extra: {
        'expectedAuthSessionEpoch': input.authEpoch,
        'expectedAuthUserId': input.userId,
      },
    ),
    cancelToken: input.cancelToken,
  );
  return response.data!;
}

Uint8List prepareNoticeImportImage(Uint8List source) {
  final size = ImageHeaderSizeParser.parseBytesSize(source);
  if (size == null || size.width * size.height > 24 * 1000 * 1000) {
    throw const FormatException('图片尺寸无效');
  }
  final decoded = image.decodeImage(source, frame: 0);
  if (decoded == null) throw const FormatException('图片无法读取');
  var normalized = image.bakeOrientation(decoded);
  if (normalized.width > 2400 || normalized.height > 2400) {
    normalized = image.copyResize(
      normalized,
      width: normalized.width >= normalized.height ? 2400 : null,
      height: normalized.height > normalized.width ? 2400 : null,
      interpolation: image.Interpolation.average,
    );
  }
  // 生成仅用于本次识别的副本，保留细小文字并去掉原图的拍摄元数据。
  normalized.exif = image.ExifData();
  final result = image.encodeJpg(normalized, quality: 92);
  if (result.length > scheduleImportImageLimit) {
    throw const FormatException('图片超过 4 MB');
  }
  return result;
}
