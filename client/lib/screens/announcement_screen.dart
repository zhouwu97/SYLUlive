import 'package:shenliyuan/utils/app_feedback.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:dio/dio.dart';
import '../platform/contracts/external_navigator.dart';

import '../config/api_constants.dart';
import '../models/announcement.dart' as model;
import '../providers/auth_provider.dart';
import '../services/announcement_reader.dart';
import '../providers/theme_provider.dart';
import '../theme/app_theme_tokens.dart';
import '../theme/app_motion.dart';
import '../widgets/campus/campus_theme.dart';
import '../widgets/global_background_wrapper.dart';
import '../widgets/grouped_list_row.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class AnnouncementScreen extends StatefulWidget {
  const AnnouncementScreen({super.key, this.onAnnouncementRead});

  final ValueChanged<int>? onAnnouncementRead;

  @override
  State<AnnouncementScreen> createState() => _AnnouncementScreenState();
}

class _AnnouncementScreenState extends State<AnnouncementScreen> {
  List<model.Announcement> _announcements = [];
  Set<int> _unreadAnnouncementIds = {};
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadAnnouncements();
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _loadAnnouncements() async {
    final authProvider = context.read<AuthProvider>();
    final sessionGeneration = authProvider.sessionGeneration;
    final unreadFuture = readUnreadAnnouncements(authProvider);
    try {
      final all = await readAnnouncements(authProvider.dio);
      final loadedUnread = await unreadFuture;
      final unread = authProvider.isLoggedIn &&
              authProvider.sessionGeneration == sessionGeneration
          ? loadedUnread
          : <model.Announcement>[];
      if (!mounted) return;
      setState(() {
        _announcements = all;
        _unreadAnnouncementIds = unread.map((item) => item.id).toSet();
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('加载公告失败: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _markAnnouncementRead(model.Announcement announcement) async {
    try {
      final dio = context.read<AuthProvider>().dio;
      try {
        await dio.post('${ApiConstants.noticesPath}/${announcement.id}/read');
      } on DioException catch (e) {
        if (e.response?.statusCode == 404) {
          await dio.post('/announcements/${announcement.id}/read');
        } else {
          rethrow;
        }
      }
      if (!mounted) return;
      setState(() {
        _unreadAnnouncementIds.remove(announcement.id);
      });
      widget.onAnnouncementRead?.call(announcement.id);
    } catch (e) {
      if (!mounted) return;
      AppFeedback.error('标记公告已读失败，请稍后重试', context: context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeProvider = context.watch<ThemeProvider>();
    final topInset = MediaQuery.paddingOf(context).top + kToolbarHeight + 12;
    final unread = _announcements
        .where((item) => _unreadAnnouncementIds.contains(item.id))
        .toList()
      ..sort(model.Announcement.compareForDisplay);
    final history = _announcements
        .where((item) => !_unreadAnnouncementIds.contains(item.id))
        .toList()
      ..sort(model.Announcement.compareForDisplay);
    final cleanLightMode = !isDark;
    final foregroundColor =
        cleanLightMode ? const Color(0xFF1F2937) : Colors.white;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (cleanLightMode
              ? SystemUiOverlayStyle.dark
              : SystemUiOverlayStyle.light)
          .copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          foregroundColor: foregroundColor,
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(
            '公告中心',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: foregroundColor,
            ),
          ),
          leading: const BackButton(),
        ),
        body: Stack(
          children: [
            const Positioned.fill(child: CustomBackgroundLayer()),
            _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _announcements.isEmpty
                    ? _buildEmptyState()
                    : AppRefreshIndicator(
                        onRefresh: _loadAnnouncements,
                        child: ListView(
                          // 卡片尺寸变化时仍从页面壁纸采样，避免子项缓存隔断模糊背景。
                          addRepaintBoundaries: !themeProvider.frostedGlass,
                          physics: const BouncingScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, topInset, 16, 100),
                          children: [
                            if (unread.isNotEmpty)
                              ..._buildGroup('未读公告', unread, unread: true),
                            if (history.isNotEmpty)
                              ..._buildGroup('历史公告', history),
                          ],
                        ),
                      ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildGroup(
    String title,
    List<model.Announcement> items, {
    bool unread = false,
  }) {
    final secondary = AppThemeTokens.of(context).textSecondary;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 7),
        child: Row(
          children: [
            Expanded(
              child: Text(title,
                  style: TextStyle(fontSize: 13, color: secondary)),
            ),
            Text('${items.length} 条',
                style: TextStyle(fontSize: 13, color: secondary)),
          ],
        ),
      ),
      for (var i = 0; i < items.length; i++)
        GroupedListRow(
          key: ValueKey(items[i].id),
          first: i == 0,
          last: i == items.length - 1,
          child: _AnnouncementRow(
            announcement: items[i],
            unread: unread,
            timeText: _formatTime(items[i].createdAt),
            onMarkRead: unread ? () => _markAnnouncementRead(items[i]) : null,
          ),
        ),
      const SizedBox(height: 14),
    ];
  }

  Widget _buildEmptyState() {
    final tokens = AppThemeTokens.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.horn, size: 44, color: tokens.textTertiary),
          const SizedBox(height: 10),
          Text('暂无公告',
              style: TextStyle(fontSize: 15, color: tokens.textSecondary)),
        ],
      ),
    );
  }

  String _formatTime(DateTime dateTime) {
    final now = DateTime.now();
    final diff = now.difference(dateTime);

    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24) return '${diff.inHours}小时前';
    if (diff.inDays < 7) return '${diff.inDays}天前';

    final day = '${dateTime.month} 月 ${dateTime.day} 日';
    return dateTime.year == now.year ? day : '${dateTime.year} 年 $day';
  }
}

class _AnnouncementRow extends StatefulWidget {
  final model.Announcement announcement;
  final bool unread;
  final String timeText;
  final VoidCallback? onMarkRead;

  const _AnnouncementRow({
    required this.announcement,
    required this.unread,
    required this.timeText,
    this.onMarkRead,
  });

  @override
  State<_AnnouncementRow> createState() => _AnnouncementRowState();
}

class _AnnouncementRowState extends State<_AnnouncementRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final duration = AppMotion.duration(context, AppMotion.fast);
    final announcement = widget.announcement;
    final creator = announcement.creator?['nickname']?.toString() ?? '';
    final meta = [
      if (_isExpired()) '已过期',
      if (_isScheduled()) '即将发布',
      widget.timeText,
      if (creator.isNotEmpty) creator,
    ].join(' · ');

    // 不对毛玻璃整体做 Opacity：离屏透明层会隔断背景采样。
    return InkWell(
      onTap: () => setState(() => _expanded = !_expanded),
      child: AnimatedSize(
        duration: duration,
        reverseDuration: duration,
        curve: AppMotion.standard,
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 12, 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.unread)
                    Padding(
                      padding: const EdgeInsets.only(top: 8, right: 8),
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: CampusTheme.red,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      announcement.title,
                      maxLines: _expanded ? null : 1,
                      overflow: _expanded ? null : TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: duration,
                    curve: AppMotion.standard,
                    child: Icon(AppIcons.down,
                        size: 22, color: tokens.textTertiary),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if (_expanded)
                _buildRichContent(announcement.content)
              else
                Text(
                  announcement.content,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: tokens.textSecondary,
                  ),
                ),
              const SizedBox(height: 6),
              Text.rich(
                TextSpan(children: [
                  for (final (label, color) in _labels(tokens))
                    TextSpan(
                      text: '$label  ',
                      style:
                          TextStyle(color: color, fontWeight: FontWeight.w600),
                    ),
                  TextSpan(text: meta),
                ]),
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
              if (_expanded && widget.onMarkRead != null) ...[
                const SizedBox(height: 10),
                FilledButton.tonal(
                  style: AppThemeTokens.of(context).tonalButton,
                  onPressed: widget.onMarkRead,
                  child: const Text('标为已读'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<(String, Color)> _labels(AppThemeTokens tokens) => [
        if (widget.announcement.isPinned) ('置顶', tokens.primary),
        if (widget.announcement.priority == 'urgent') ('紧急', CampusTheme.red),
        if (widget.announcement.priority == 'important')
          ('重要', CampusTheme.orange),
      ];

  bool _isExpired() {
    final e = widget.announcement.expiresAt;
    return e != null && e.isBefore(DateTime.now());
  }

  bool _isScheduled() {
    final p = widget.announcement.publishAt;
    return p != null && p.isAfter(DateTime.now());
  }

  /// 将文字中的 URL 渲染为可点击链接
  Widget _buildRichContent(String text) {
    final tokens = AppThemeTokens.of(context);
    final style =
        TextStyle(fontSize: 15, height: 1.6, color: tokens.textPrimary);
    final matches = RegExp(r'(https?://[^\s]+)').allMatches(text);
    if (matches.isEmpty) return Text(text, style: style);

    final spans = <TextSpan>[];
    var lastEnd = 0;
    for (final match in matches) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(text: text.substring(lastEnd, match.start)));
      }
      final url = match.group(1)!;
      spans.add(
        TextSpan(
          text: url,
          style: TextStyle(color: tokens.primary),
          recognizer: TapGestureRecognizer()..onTap = () => _openUrl(url),
        ),
      );
      lastEnd = match.end;
    }
    if (lastEnd < text.length) {
      spans.add(TextSpan(text: text.substring(lastEnd)));
    }

    return Text.rich(TextSpan(children: spans), style: style);
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri != null) {
      await ExternalNavigator.current().open(uri);
    }
  }
}
