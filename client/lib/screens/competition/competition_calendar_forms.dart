part of 'competition_center_screen.dart';

class _CalendarEditor {
  final CompetitionRepository repository;
  final Map<String, dynamic>? item;
  final _titleController = TextEditingController();
  final _summaryController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _organizerController = TextEditingController();
  final _competitionLevelController = TextEditingController();
  final _registrationEndController = TextEditingController();
  final _registrationTextController = TextEditingController();
  final _eventStartController = TextEditingController();
  final _eventTextController = TextEditingController();
  final _locationController = TextEditingController();
  final _officialUrlController = TextEditingController();
  final _noticeUrlController = TextEditingController();

  int? _categoryId;
  String _recognition = 'pending';
  String _recommendation = 'A';
  bool _isOnline = false;
  bool _saving = false;

  bool get _isEditing => item != null;

  _CalendarEditor(
      this.repository, this.item, List<CompetitionCategory> categories) {
    _categoryId = _intValue(item?['category_id']);
    if (_categoryId == null || _categoryId == 0) {
      _categoryId = categories.first.id;
    }
    _titleController.text = '${item?['title'] ?? ''}';
    _summaryController.text = '${item?['summary'] ?? ''}';
    _descriptionController.text = '${item?['description'] ?? ''}';
    _organizerController.text = '${item?['organizer'] ?? ''}';
    _competitionLevelController.text = '${item?['competition_level'] ?? ''}';
    _registrationEndController.text = _dateOnly(item?['registration_end']);
    _registrationTextController.text =
        '${item?['registration_time_text'] ?? ''}';
    _eventStartController.text = _dateOnly(item?['event_start']);
    _eventTextController.text = '${item?['event_time_text'] ?? ''}';
    _locationController.text = '${item?['location'] ?? ''}';
    _officialUrlController.text = '${item?['official_url'] ?? ''}';
    _noticeUrlController.text = '${item?['notice_url'] ?? ''}';
    _recognition = '${item?['school_recognition_status'] ?? 'pending'}';
    if (_recognition.isEmpty) _recognition = 'pending';
    _recommendation = '${item?['recommendation_level'] ?? 'A'}';
    if (_recommendation.isEmpty) _recommendation = 'A';
    _isOnline = item?['is_online'] == true;
  }

  void dispose() {
    _titleController.dispose();
    _summaryController.dispose();
    _descriptionController.dispose();
    _organizerController.dispose();
    _competitionLevelController.dispose();
    _registrationEndController.dispose();
    _registrationTextController.dispose();
    _eventStartController.dispose();
    _eventTextController.dispose();
    _locationController.dispose();
    _officialUrlController.dispose();
    _noticeUrlController.dispose();
  }

  Future<void> save() async {
    final title = _titleController.text.trim();
    final data = {
      'title': title,
      'summary': _summaryController.text.trim(),
      'description': _descriptionController.text.trim(),
      'primary_category_id': _categoryId,
      'competition_level': _competitionLevelController.text.trim(),
      'school_recognition_status': _recognition,
      'recommendation_level': _recommendation,
      'organizer': _organizerController.text.trim(),
      'registration_end': _registrationEndController.text.trim(),
      'registration_time_text': _registrationTextController.text.trim(),
      'event_start': _eventStartController.text.trim(),
      'event_time_text': _eventTextController.text.trim(),
      'location': _locationController.text.trim(),
      'is_online': _isOnline,
      'official_url': _officialUrlController.text.trim(),
      'notice_url': _noticeUrlController.text.trim(),
      'source_channel': 'user_submitted',
      'status': 'draft',
      'tags': <String>[],
      'attachment_urls': <String>[],
    };
    if (_isEditing) {
      await repository.updateItem(item!['id'], data);
    } else {
      await repository.createItem(data);
    }
  }

  int? _intValue(dynamic value) {
    if (value is num) return value.toInt();
    return int.tryParse('$value');
  }

  String _dateOnly(dynamic value) {
    final raw = '${value ?? ''}'.trim();
    if (raw.isEmpty || raw == 'null') return '';
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    return '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
  }
}

class _CalendarImport extends ChangeNotifier {
  final CompetitionRepository repository;
  _CalendarImport(this.repository);
  _ImportMode _mode = _ImportMode.shareCode;

  final _controller = TextEditingController();
  Map<String, dynamic>? _preview;
  bool _readingJsonFile = false;
  String? _jsonFileName;
  Map<String, dynamic>? _jsonPayload;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _controller.dispose();
    super.dispose();
  }

  void switchMode(_ImportMode mode) {
    _mode = mode;
    _preview = null;
    notifyListeners();
  }

  Future<void> previewShare() async {
    final resp = await repository.previewShare(_controller.text);
    if (_disposed) return;
    _preview = Map<String, dynamic>.from(resp.data);
    notifyListeners();
  }

  Future<({String message, bool isError})?> previewFile(
    Future<FilePickerResult?> Function() pick,
  ) async {
    _readingJsonFile = true;
    notifyListeners();
    try {
      final result = await pick();
      if (result == null || result.files.isEmpty) return null;

      final file = result.files.single;

      String? text;
      if (file.bytes != null) {
        text = utf8.decode(file.bytes!).trim();
      } else if (file.readStream != null) {
        text = await file.readStream!.transform(utf8.decoder).join();
        text = text.trim();
      }

      if (text == null || text.isEmpty) {
        return (message: '读取文件失败，请重新选择 JSON 文件', isError: true);
      }
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic> || decoded['events'] is! List) {
        return (message: 'JSON 顶层必须是 {"events": [...]}', isError: true);
      }
      if (_disposed) return null;
      final resp = await repository.previewJson(decoded);
      if (_disposed) return null;
      _jsonFileName = file.name;
      _jsonPayload = decoded;
      _preview = Map<String, dynamic>.from(resp.data['preview']);
      return (message: '已读取 ${file.name}', isError: false);
    } on FormatException {
      return (message: 'JSON 格式不正确，请检查逗号、引号和括号', isError: true);
    } on DioException catch (e) {
      return (
        message: AppFeedback.dioErrorMessage(e, fallback: '读取 JSON 文件或预览失败'),
        isError: true
      );
    } catch (e) {
      return (message: '读取 JSON 文件或预览失败：$e', isError: true);
    } finally {
      _readingJsonFile = false;
      if (!_disposed) notifyListeners();
    }
  }
}
