import '../widgets/settings/settings_section.dart';
import '../widgets/state_placeholder.dart';
import '../widgets/glass_capsule.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import '../providers/theme_provider.dart';
import '../widgets/app_tab_bar_surface.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../widgets/app_page_background.dart';
import '../models/browsing_history_item.dart';
import '../models/campus_article.dart';
import '../providers/auth_provider.dart';
import '../repositories/browsing_history_repository.dart';
import '../theme/app_theme_tokens.dart';
import 'campus_article_detail_screen.dart';
import 'post_detail_screen.dart';
import 'package:shenliyuan/widgets/motion/collapse_removal.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 浏览记录页面（BrowsingHistoryScreen）
class BrowsingHistoryScreen extends StatefulWidget {
  const BrowsingHistoryScreen({super.key});

  @override
  State<BrowsingHistoryScreen> createState() => _BrowsingHistoryScreenState();
}

class _BrowsingHistoryScreenState extends State<BrowsingHistoryScreen>
    with SingleTickerProviderStateMixin {
  final BrowsingHistoryRepository _repository = BrowsingHistoryRepository();
  late TabController _tabController;

  bool _isLoading = true;
  List<BrowsingHistoryItem> _allItems = [];
  int _observedAccountEpoch = -1;
  int _historyLoadSerial = 0;

  final List<({String label, BrowsingHistoryType? type})> _tabs = [
    (label: '全部', type: null),
    (label: '校园资讯', type: BrowsingHistoryType.campusNews),
    (label: '帖子', type: BrowsingHistoryType.post),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabs.length, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthProvider>();
    if (_observedAccountEpoch == auth.accountSessionEpoch) return;
    _observedAccountEpoch = auth.accountSessionEpoch;
    _allItems = [];
    _isLoading = true;
    final serial = ++_historyLoadSerial;
    final userId = auth.user?.id.toString();
    final epoch = auth.accountSessionEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadHistory(userId: userId, expectedEpoch: epoch, serial: serial);
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadHistory({
    String? userId,
    int? expectedEpoch,
    int? serial,
  }) async {
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    final capturedUserId = userId ?? auth.user?.id.toString();
    final capturedEpoch = expectedEpoch ?? auth.accountSessionEpoch;
    final requestSerial = serial ?? ++_historyLoadSerial;
    if (requestSerial != _historyLoadSerial) return;
    setState(() => _isLoading = true);
    final items = await _repository.getHistory(userId: capturedUserId);
    if (!mounted || requestSerial != _historyLoadSerial) return;
    final currentAuth = context.read<AuthProvider>();
    if (currentAuth.accountSessionEpoch != capturedEpoch ||
        currentAuth.user?.id.toString() != capturedUserId) {
      return;
    }
    setState(() {
      _allItems = items;
      _isLoading = false;
    });
  }

  List<BrowsingHistoryItem> get _filteredItems {
    final currentFilter = _tabs[_tabController.index].type;
    if (currentFilter == null) return _allItems;
    return _allItems.where((i) => i.type == currentFilter).toList();
  }

  Future<void> _collapseAndDelete(BrowsingHistoryItem item) async {
    setState(() => _removing.add(item.id));
    await Future<void>.delayed(CollapseRemoval.duration);
    if (mounted) await _deleteItem(item);
  }

  final _removing = <String>{};

  Future<void> _deleteItem(BrowsingHistoryItem item) async {
    final auth = context.read<AuthProvider>();
    final userId = auth.user?.id.toString();
    final epoch = auth.accountSessionEpoch;
    await _repository.removeItem(item.id, userId: userId);
    if (!mounted) return;
    final currentAuth = context.read<AuthProvider>();
    if (currentAuth.accountSessionEpoch != epoch ||
        currentAuth.user?.id.toString() != userId) {
      return;
    }
    await _loadHistory(userId: userId, expectedEpoch: epoch);
  }

  Future<void> _confirmClearAll() async {
    final auth = context.read<AuthProvider>();
    final userId = auth.user?.id.toString();
    final epoch = auth.accountSessionEpoch;
    final tokens = AppThemeTokens.of(context);
    final confirm = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: Text('清空浏览记录', style: TextStyle(color: tokens.textPrimary)),
        content: Text(
          '确定要清空所有浏览记录吗？此操作无法撤销。',
          style: TextStyle(color: tokens.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: tokens.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: tokens.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      final currentAuth = context.read<AuthProvider>();
      if (currentAuth.accountSessionEpoch != epoch ||
          currentAuth.user?.id.toString() != userId) {
        return;
      }
      await _repository.clearAll(userId: userId);
      await _loadHistory(userId: userId, expectedEpoch: epoch);
    }
  }

  void _openDetail(BrowsingHistoryItem item) {
    if (item.type == BrowsingHistoryType.campusNews) {
      final articleId = int.tryParse(item.targetId) ?? 0;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CampusArticleDetailScreen(
            summary: CampusArticleSummary(
              id: articleId,
              title: item.titleSnapshot,
              authorDepartment: item.authorSnapshot ?? '',
            ),
          ),
        ),
      ).then((_) => _loadHistory());
    } else {
      final postId = int.tryParse(item.targetId) ?? 0;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PostDetailScreen(postId: postId),
        ),
      ).then((_) => _loadHistory());
    }
  }

  String _formatDateHeader(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final itemDate = DateTime(date.year, date.month, date.day);

    final diffDays = today.difference(itemDate).inDays;
    if (diffDays == 0) return '今天';
    if (diffDays == 1) return '昨天';
    if (diffDays < 7) return '$diffDays天前';
    return DateFormat('yyyy年MM月dd日').format(date);
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final tokens = AppThemeTokens.of(context);

    return Scaffold(
      backgroundColor: AppPageBackground.color(context, tokens.background),
      appBar: FadingAppBar(child: AppBar(
        title: Text(
          '浏览记录',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        backgroundColor: AppPageBackground.color(context, tokens.background),
        elevation: 0,
        actions: [GlassCapsuleActions(children: [
          if (_allItems.isNotEmpty)
            IconButton(
              icon: Icon(AppIcons.trash,
                  color: tokens.textSecondary),
              tooltip: '清空记录',
              onPressed: _confirmClearAll,
            ),
        ])],
        bottom: AppTabBarSurface(
          child: TabBar(
            controller: _tabController,
            tabs: _tabs.map((t) => Tab(text: t.label)).toList(),
          ),
        ),
      )),
      body: _isLoading
          ? Center(child: CircularProgressIndicator(color: tokens.primary))
          : _buildList(tokens),
    );
  }

  Widget _buildList(AppThemeTokens tokens) {
    final items = _filteredItems;

    if (items.isEmpty) {
      return const StatePlaceholder(
        icon: AppIcons.history,
        title: '还没看过什么',
        subtitle: '看过的帖子和资讯会留在这里。',
      );
    }

    // 按日期分组
    final grouped = <String, List<BrowsingHistoryItem>>{};
    for (final item in items) {
      final header = _formatDateHeader(item.viewedAt);
      grouped.putIfAbsent(header, () => []).add(item);
    }

    return ListView.builder(
      addRepaintBoundaries:
          context.watch<ThemeProvider?>()?.frostedGlass != true,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: grouped.keys.length,
      itemBuilder: (context, groupIdx) {
        final dateHeader = grouped.keys.elementAt(groupIdx);
        final groupItems = grouped[dateHeader]!;

        return SettingsSection(
          title: dateHeader,
          children: [
            for (final item in groupItems) _buildItemTile(item, tokens),
          ],
        );
      },
    );
  }

  Widget _buildItemTile(BrowsingHistoryItem item, AppThemeTokens tokens) {
    final timeStr = DateFormat('HH:mm').format(item.viewedAt);

    return CollapseRemoval(
      key: ValueKey('history-row-${item.id}'),
      removing: _removing.contains(item.id),
      child: Dismissible(
      key: Key(item.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: tokens.error,
        child: const Icon(AppIcons.trash, color: Colors.white),
      ),
      onDismissed: (_) => _deleteItem(item),
      child: InkWell(
        onTap: () => _openDetail(item),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
          child: Row(
            children: [
              // 标题与附加信息
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.titleSnapshot,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: tokens.textPrimary,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        item.type.label,
                        if (item.authorSnapshot?.isNotEmpty ?? false)
                          item.authorSnapshot!,
                        timeStr,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(AppIcons.close,
                    size: 18, color: tokens.textDisabled),
                tooltip: '删除此条记录',
                onPressed: () => _collapseAndDelete(item),
              ),
            ],
          ),
        ),
      ),
    ),);
  }
}
