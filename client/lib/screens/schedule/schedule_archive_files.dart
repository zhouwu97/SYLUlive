part of '../course_schedule_screen.dart';

Future<AcademicArchiveExport> _writeArchiveExportFile(
    String name, String content) {
  final safeName = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final fileName = '沈理校园课表_$safeName.json';

  return AcademicArchiveExporter.save(
      fileName: fileName, content: content, folder: '课表存档');
}

extension _ScheduleArchiveFiles on _ScheduleArchiveSheetState {
  Future<void> _importFromFile() async {
    final shouldProceed = await showAppDialog<bool>(
      context: context,
      builder: (dialogCtx) => AppAlertDialog(
        title: const Text('从文件导入'),
        content: const Text(
          '请在接下来的文件选择器中选择你之前导出的课表 .json 文件。\n如果是通过微信/QQ等软件收发的，请前往对应软件的下载目录寻找。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('去选择文件'),
          ),
        ],
      ),
    );

    if (shouldProceed != true || !_current) return;

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (result != null && result.files.single.path != null) {
        final file = File(result.files.single.path!);
        final jsonStr = await file.readAsString();

        if (!_current) return;

        final fileName = result.files.single.name.replaceAll('.json', '');

        await sc.importArchiveFromJson(fileName, jsonStr);

        if (mounted && _current) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('已导入存档「$fileName」')));
        }
      }
    } catch (_) {
      if (mounted && _current) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('导入失败，请检查存档文件后重试')));
      }
    }
  }

  Future<void> _exportArchive(CourseArchive archive) async {
    final origin = sharePosition(context);
    final generation = widget.generation;
    final schedule = sc;
    try {
      final jsonStr = await sc.exportArchiveJson(archive.id);
      if (!_current) return;
      final file = await _writeArchiveExportFile(archive.name, jsonStr);

      if (mounted && _current) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('存档已保存至：${file.savedPath}'),
            duration: const Duration(seconds: 6),
            action: SnackBarAction(
              label: '分享',
              onPressed: () {
                if (schedule.contextGeneration != generation) return;
                unawaited(Share.shareXFiles([
                  XFile(file.shareFile.path),
                ],
                    text: '这是我的沈理校园课表存档，可以在App的"从文件导入"功能中恢复。',
                    sharePositionOrigin: origin));
              },
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted && _current) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('导出失败，请检查保存位置后重试')));
      }
    }
  }
}

class _SaveArchiveDialog extends StatefulWidget {
  final CourseScheduleProvider sc;

  final int generation;
  const _SaveArchiveDialog({required this.sc, required this.generation});

  @override
  State<_SaveArchiveDialog> createState() => _SaveArchiveDialogState();
}

class _SaveArchiveDialogState extends State<_SaveArchiveDialog> {
  late final TextEditingController nameCtrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    nameCtrl = TextEditingController(
      text: '课表 ${DateTime.now().month}/${DateTime.now().day}',
    );
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current =
        context.select<CourseScheduleProvider, int>((p) => p.contextGeneration);
    if (current != widget.generation) {
      final route = ModalRoute.of(context);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route != null && route.isActive) {
          route.navigator?.removeRoute(route);
        }
      });
      return const SizedBox.shrink();
    }

    return AppAlertDialog(
      title: const Text('保存为存档'),
      content: TextField(
        controller: nameCtrl,
        enabled: !_saving,
        maxLength: 20,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: '输入存档名称',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving
              ? null
              : () async {
                  if (widget.sc.contextGeneration != widget.generation) return;

                  final name = nameCtrl.text.trim();
                  if (name.isEmpty) return;
                  final scaffoldMessenger = ScaffoldMessenger.of(context);
                  setState(() => _saving = true);
                  try {
                    final archive = await widget.sc.saveCurrentAsArchive(name);

                    if (!mounted ||
                        widget.generation != widget.sc.contextGeneration) {
                      return;
                    }

                    AcademicArchiveExport? exported;
                    try {
                      final content =
                          await widget.sc.exportArchiveJson(archive.id);

                      if (!mounted ||
                          widget.generation != widget.sc.contextGeneration) {
                        return;
                      }
                      exported = await _writeArchiveExportFile(name, content);
                    } catch (_) {
                      // App 内存档已成功保存，公开导出失败时保留它供用户重试。
                    }
                    if (!mounted || !context.mounted) return;
                    Navigator.pop(context);

                    scaffoldMessenger.showSnackBar(
                      SnackBar(
                          content: Text(exported == null
                              ? 'App 内存档已保存，文件未导出。请点击存档右侧导出重试。'
                              : '存档已保存至：${exported.savedPath}')),
                    );
                  } catch (_) {
                    if (!mounted || !context.mounted) return;
                    scaffoldMessenger.showSnackBar(
                      const SnackBar(content: Text('保存失败，请重试')),
                    );
                  } finally {
                    if (mounted && context.mounted) {
                      setState(() => _saving = false);
                    }
                  }
                },
          child: Text(_saving ? '保存中…' : '保存'),
        ),
      ],
    );
  }
}
