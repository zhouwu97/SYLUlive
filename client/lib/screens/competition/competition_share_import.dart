part of 'competition_center_screen.dart';

enum _ImportMode { shareCode, jsonFile }

class CompetitionShareImportScreen extends StatefulWidget {
  const CompetitionShareImportScreen({super.key});

  @override
  State<CompetitionShareImportScreen> createState() =>
      _CompetitionShareImportScreenState();
}

class _CompetitionShareImportScreenState
    extends State<CompetitionShareImportScreen> {
  late final _CalendarImport _form;
  @override
  void initState() {
    super.initState();
    _form = _CalendarImport(_repository(context))..addListener(_refresh);
  }

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  void _refresh() => setState(() {});

  Future<void> _commitShare(String strategy) async {
    await _form.repository.commitShare(_form._controller.text, strategy);
    if (!mounted) return;
    AppFeedback.showSnackBar(context, '导入完成');
    Navigator.pop(context);
  }

  Future<void> _pickJsonFile() async {
    final result = await _form.previewFile(() => FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['json'],
          withData: true,
          withReadStream: true,
        ));
    if (!mounted || result == null) return;
    AppFeedback.showSnackBar(context, result.message, isError: result.isError);
  }

  Future<void> _commitJson(String strategy) async {
    if (_form._jsonPayload == null) return;
    try {
      await _form.repository
          .commitJson(_form._jsonPayload!['events'], strategy);
      if (!mounted) return;
      AppFeedback.showSnackBar(context, '导入完成');
      Navigator.pop(context);
    } on DioException catch (e) {
      if (!mounted) return;
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(e, fallback: '导入失败'),
        isError: true,
      );
    } catch (e) {
      if (!mounted) return;
      AppFeedback.showSnackBar(context, '导入失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final items = (_form._preview?['items'] as List?) ?? [];
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(title: const Text('导入计划')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<_ImportMode>(
            segments: const [
              ButtonSegment(value: _ImportMode.shareCode, label: Text('分享码导入')),
              ButtonSegment(
                value: _ImportMode.jsonFile,
                label: Text('JSON 文件导入'),
              ),
            ],
            selected: {_form._mode},
            onSelectionChanged: (Set<_ImportMode> newSelection) {
              _form.switchMode(newSelection.first);
            },
          ),
          const SizedBox(height: 24),
          if (_form._mode == _ImportMode.shareCode) ...[
            TextField(
              controller: _form._controller,
              decoration: const InputDecoration(labelText: '分享码'),
            ),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: _form.previewShare, child: const Text('预览')),
          ] else ...[
            AppCardSurface(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: CompetitionUiTokens.cardBg(isDark),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: CompetitionUiTokens.borderColor(isDark),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _form._jsonFileName == null
                        ? '未选择文件'
                        : '已选择: ${_form._jsonFileName}',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: CompetitionUiTokens.titleColor(isDark),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _form._readingJsonFile ? null : _pickJsonFile,
                    icon: const Icon(Icons.upload_file_rounded, size: 18),
                    label:
                        Text(_form._readingJsonFile ? '读取中...' : '选择 JSON 文件'),
                  ),
                ],
              ),
            ),
          ],
          if (_form._preview != null) ...[
            const SizedBox(height: 16),
            Text(
              '预览 ${items.length} 个比赛',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            ...items.map((e) => ListTile(title: Text(e['title'] ?? ''))),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _form._mode == _ImportMode.shareCode
                        ? _commitShare('merge')
                        : _commitJson('merge'),
                    child: const Text('合并'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () => _form._mode == _ImportMode.shareCode
                        ? _commitShare('replace')
                        : _commitJson('replace'),
                    child: const Text('覆盖'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
