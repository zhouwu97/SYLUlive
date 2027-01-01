import 'package:shenliyuan/utils/app_feedback.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../theme/app_theme_tokens.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import '../../widgets/responsive_content.dart';
import '../../config/api_constants.dart';
import '../../app_bootstrap.dart';
import '../../models/exam_paper.dart';
import '../../services/exam_paper_service.dart';
import '../../widgets/cached_avatar.dart';
import 'exam_paper_preview_screen.dart';
import '../../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class ExamPaperDetailScreen extends StatefulWidget {
  final ExamPaper paper;
  final ExamPaperService service;

  const ExamPaperDetailScreen({
    super.key,
    required this.paper,
    required this.service,
  });

  @override
  State<ExamPaperDetailScreen> createState() => _ExamPaperDetailScreenState();
}

class _ExamPaperDetailScreenState extends State<ExamPaperDetailScreen> {
  bool _downloading = false;
  late int _downloadCount;

  @override
  void initState() {
    super.initState();
    _downloadCount = widget.paper.downloadCount;
  }

  Future<void> _preview() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ExamPaperPreviewScreen(
          paper: widget.paper,
          service: widget.service,
        ),
      ),
    );
  }

  Future<void> _download() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    File? file;
    try {
      file = await widget.service.downloadForShare(widget.paper);
      if (!mounted) return;
      final renderBox = context.findRenderObject() as RenderBox?;
      final shareOrigin = renderBox == null
          ? null
          : renderBox.localToGlobal(Offset.zero) & renderBox.size;
      await Share.shareXFiles(
        [
          XFile(file.path,
              mimeType: 'application/pdf', name: '${widget.paper.title}.pdf')
        ],
        text: widget.paper.title,
        subject: widget.paper.title,
        sharePositionOrigin: shareOrigin,
      );
      if (mounted) setState(() => _downloadCount += 1);
    } on ExamPaperApiException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('下载失败，请稍后重试');
    } finally {
      if (file != null) {
        await file.delete().catchError((_) => file!);
      }
      if (mounted) setState(() => _downloading = false);
    }
  }

  void _showMessage(String message) {
    AppFeedback.info(message, context: context);
  }

  @override
  Widget build(BuildContext context) {
    final paper = widget.paper;
    final theme = Theme.of(context);
    final publishedAt =
        paper.publishedAt?.toLocal() ?? paper.createdAt.toLocal();

    return GlobalBackgroundWrapper(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: FadingAppBar(child: AppBar(
          title: const Text('试卷详情'),
          backgroundColor: Colors.transparent,
          elevation: 0,
        )),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Center(
            heightFactor: 1,
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _preview,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppThemeTokens.of(context).card,
                      foregroundColor: theme.colorScheme.onSurface,
                      textStyle: theme.textTheme.labelLarge
                          ?.copyWith(fontWeight: FontWeight.w600),
                      minimumSize: const Size(44, 48),
                        visualDensity: VisualDensity.standard,
                    ),
                    icon: const Icon(AppIcons.eye),
                    label: const Text('应用内预览'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _downloading ? null : _download,
                    style: FilledButton.styleFrom(
                      disabledBackgroundColor:
                          theme.colorScheme.primaryContainer,
                      disabledForegroundColor:
                          theme.colorScheme.onPrimaryContainer,
                      textStyle: theme.textTheme.labelLarge
                          ?.copyWith(fontWeight: FontWeight.w600),
                      minimumSize: const Size(44, 48),
                        visualDensity: VisualDensity.standard,
                    ),
                    icon: _downloading
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          )
                        : const Icon(AppIcons.download),
                    label: Text(_downloading ? '下载中…' : '下载 / 分享'),
                  ),
                ),
              ],
            ),
          ),
        ),
        body: ResponsiveContent(
            child: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
                child: Text(
                  paper.courseName,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                  ),
                ),
              ),
              SettingsSection(
                children: [
                  for (final (label, value) in [
                    ('学年学期', '${paper.academicYear} ${paper.semesterLabel}'),
                    ('类型', paper.examTypeLabel),
                    ('大小', paper.fileSizeLabel),
                    (
                      '发布时间',
                      DateFormat('yyyy-MM-dd HH:mm').format(publishedAt)
                    ),
                    ('下载', '$_downloadCount 次'),
                  ])
                    SettingsTile(title: label, value: value),
                ],
              ),
              SettingsSection(
                children: [
                  SettingsTile(
                    customIcon: CachedAvatar(
                      imageUrl: paper.contributor.avatar.isEmpty
                          ? null
                          : ApiConstants.fullUrl(paper.contributor.avatar),
                      fallbackText: paper.contributor.nickname,
                      radius: 20,
                    ),
                    title: paper.contributor.nickname,
                    subtitle: '投稿人 · Lv.${paper.contributor.level}',
                  ),
                ],
              ),
            ],
          ),
        )),
      ),
    );
  }
}
