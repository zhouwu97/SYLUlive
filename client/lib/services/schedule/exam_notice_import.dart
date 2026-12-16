import '../../models/exam_schedule.dart';
import 'package:dio/dio.dart';

import 'notice_import.dart';

class ExamNoticeImportService {
  const ExamNoticeImportService(this._dio);
  final Dio _dio;

  Future<NoticeImportPreview<ExamModel>> recognize(
      NoticeImportRequest input, String semester) async {
    final data = await requestNoticeImport(_dio, '/ai/exam-import', input);
    final classes = (data['classes'] as List).cast<String>();
    final exams = <ExamModel>[];
    for (final raw in data['exams'] as List) {
      final name = raw['name'] as String;
      final date = raw['date'] as String;
      final start = raw['start_time'] as String;
      final end = raw['end_time'] as String;
      final label = name.isEmpty ? '考试' : '「$name」';
      if (name.isEmpty || date.isEmpty || start.isEmpty || end.isEmpty) {
        throw NoticeImportException('请在文字中补充$label的科目、日期和起止时间后重试');
      }
      // 接口提供已校验的北京时间钟点；本地考试模型沿用设备本地墙上时间。
      exams.add(ExamModel(
        name: name,
        startTime: DateTime.parse('${date}T$start:00'),
        endTime: DateTime.parse('${date}T$end:00'),
        location: raw['location'] as String,
        semester: semester,
      ));
    }
    return (items: exams, classes: classes);
  }
}
