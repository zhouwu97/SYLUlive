import '../theme/app_theme_tokens.dart';
import '../widgets/grouped_list_row.dart';
import '../widgets/state_placeholder.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../widgets/app_page_background.dart';
import '../providers/theme_provider.dart';
import '../providers/auth_provider.dart';
import '../widgets/cached_avatar.dart';
import '../utils/app_time.dart';
import 'post_detail_screen.dart';
import 'user_home_screen.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class LikesReceivedScreen extends StatefulWidget {
  const LikesReceivedScreen({super.key});
  @override
  State<LikesReceivedScreen> createState() => _LikesReceivedScreenState();
}

class _LikesReceivedScreenState extends State<LikesReceivedScreen> {
  AuthProvider? _auth;
  int? _accountId;
  int _epoch = -1;
  int _generation = 0;
  List<Map<String, dynamic>> _items = [];
  bool _loading = false;
  bool _hasMore = false;
  String _cursor = '';
  String? _error;
  bool _retryMore = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.read<AuthProvider>();
    if (_auth != auth) {
      _auth?.removeListener(_syncAccount);
      _auth = auth;
      auth.addListener(_syncAccount);
    }
    _syncAccount();
  }

  void _syncAccount() {
    final auth = _auth!;
    if (_accountId == auth.user?.id && _epoch == auth.accountSessionEpoch) {
      return;
    }
    _accountId = auth.user?.id;
    _epoch = auth.accountSessionEpoch;
    _generation++;
    _items = [];
    _cursor = '';
    _hasMore = false;
    _error = null;
    _loading = false;
    if (mounted) setState(() {});
    if (auth.isLoggedIn) _load();
  }

  Future<void> _load({bool more = false}) async {
    final auth = _auth!;
    if (_loading || !auth.isLoggedIn) return;
    final generation = _generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response =
          await auth.dio.get('/user/likes/received', queryParameters: {
        'limit': 30,
        if (more && _cursor.isNotEmpty) 'cursor': _cursor,
      });
      if (!mounted || generation != _generation) return;
      if (response.statusCode != 200 || response.data is! Map) {
        throw StateError('invalid response');
      }
      final data = Map<String, dynamic>.from(response.data as Map);
      final items = (data['items'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      setState(() {
        _items = more ? [..._items, ...items] : items;
        _cursor = data['next_cursor'] as String? ?? '';
        _hasMore = data['has_more'] == true && _cursor.isNotEmpty;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _error = '收到的赞加载失败，请重试';
          _retryMore = more;
        });
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _auth?.removeListener(_syncAccount);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppPageBackground(builder: _buildPage);

  Widget _buildPage(BuildContext context) {
    return Scaffold(
      appBar: FadingAppBar(child: AppBar(title: const Text('收到的赞'))),
      body: !(_auth?.isLoggedIn ?? false)
            ? const StatePlaceholder(
                icon: AppIcons.heart, title: '请先登录后查看收到的赞')
            : _loading && _items.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : AppRefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      addRepaintBoundaries:
                          context.watch<ThemeProvider?>()?.frostedGlass != true,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      children: [
                        if (_error != null)
                          ListTile(
                            title: Text(_error!),
                            trailing: TextButton(
                                onPressed: () => _load(more: _retryMore),
                                child: const Text('重试')),
                          ),
                        if (_items.isEmpty && _error == null)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 80),
                            child: StatePlaceholder(
                              icon: AppIcons.heart,
                              title: '还没有收到赞',
                              subtitle: '发一条帖子，先让大家看到你。',
                            ),
                          ),
                        for (final (index, item) in _items.indexed)
                          GroupedListRow(
                            first: index == 0,
                            last: index == _items.length - 1,
                            indent: 72,
                            child: _buildItem(item),
                          ),
                        if (_loading)
                          const Center(child: CircularProgressIndicator()),
                        if (_hasMore && !_loading && _error == null)
                          TextButton(
                              onPressed: () => _load(more: true),
                              child: const Text('加载更多')),
                      ],
                    ),
                  ),
    );
  }

  Widget _buildItem(Map<String, dynamic> item) {
    final name = item['nickname'] as String? ?? '用户';
    final date = DateTime.tryParse(item['created_at']?.toString() ?? '');
    final time = date == null ? null : AppTime.toShanghai(date);
    final tokens = AppThemeTokens.of(context);
    final title = '${item['post_title'] ?? ''}'.trim();
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      horizontalTitleGap: 12,
      leading: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => UserHomeScreen(userId: item['user_id'] as int))),
        child: Tooltip(
          message: '查看$name的主页',
          child: CachedAvatar(
              imageUrl: item['avatar'] as String?, fallbackText: name),
        ),
      ),
      title: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: tokens.textPrimary,
        ),
      ),
      subtitle: Text(
        '赞了你的${item['target_type'] == 'reply' ? '评论' : '帖子'}'
        '${title.isEmpty ? '' : '「$title」'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
      ),
      trailing: time == null
          ? null
          : Text(
              _shortTime(time),
              style: TextStyle(fontSize: 12.5, color: tokens.textTertiary),
            ),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => PostDetailScreen(
                postId: item['post_id'] as int,
                targetReplyId: item['target_type'] == 'reply'
                    ? item['target_id'] as int
                    : null,
              ))),
    );
  }

  /// 当天只显示时刻，今年显示月日，更早的带年份。
  String _shortTime(DateTime time) {
    final now = AppTime.toShanghai(DateTime.now());
    String two(int value) => value.toString().padLeft(2, '0');
    if (DateUtils.isSameDay(now, time)) {
      return '${two(time.hour)}:${two(time.minute)}';
    }
    final day = '${time.month}/${time.day}';
    return time.year == now.year ? day : '${time.year}/$day';
  }
}
