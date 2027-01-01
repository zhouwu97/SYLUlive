import 'package:shenliyuan/widgets/app_dialog.dart';
import 'package:flutter/material.dart';
import 'package:shenliyuan/widgets/app_tab_bar_surface.dart';
import 'package:provider/provider.dart';

import '../../widgets/app_page_background.dart';
import '../../models/post.dart';
import '../../providers/poll_provider.dart';
import '../../screens/poll/poll_composer_screen.dart';
import '../../widgets/community_post_card.dart';
import '../../widgets/poll/poll_post_card.dart';
import 'poll_detail_screen.dart';
import '../../widgets/app_card.dart';
import '../../widgets/state_placeholder.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class MyPollsScreen extends StatefulWidget {
  const MyPollsScreen({super.key});

  @override
  State<MyPollsScreen> createState() => _MyPollsScreenState();
}

class _MyPollsScreenState extends State<MyPollsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  String get _scope => _tabs.index == 0 ? 'created' : 'voted';

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) {
        setState(() {});
        _load();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool refresh = false}) =>
      context.read<PollProvider>().loadMine(_scope, refresh: refresh);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _edit(Post post) async {
    final updated = await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => PollComposerScreen(editingPost: post)));
    if (updated is Post && mounted) {
      context.read<PollProvider>().applyExternalPostUpdate(updated);
    }
  }

  Future<void> _delete(Post post) async {
    final pollId = post.pollMeta!.id;
    final ok = await showAppDialog<bool>(
            context: context,
            builder: (context) => AppAlertDialog(
                    title: const Text('删除投票？'),
                    content: const Text('删除后不可恢复。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('删除'))
                    ])) ??
        false;
    if (ok && mounted) {
      await context.read<PollProvider>().deletePoll(pollId);
    }
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final provider = context.watch<PollProvider>();
    final state = provider.mineState(_scope);
    return Scaffold(
      appBar: FadingAppBar(
          child: AppBar(
              title: const Text('我的投票'),
              bottom: AppTabBarSurface(
                  child: TabBar(
                      controller: _tabs,
                      tabs: const [Tab(text: '我发起的'), Tab(text: '我参与的')])))),
      body: AppRefreshIndicator(
        onRefresh: () => _load(refresh: true),
        child: state.isLoading && !state.hasLoaded
            ? const Center(child: CircularProgressIndicator())
            : state.items.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 240),
                        child: StatePlaceholder(
                          icon: state.error == null
                              ? AppIcons.views
                              : AppIcons.offline,
                          title: state.error ??
                              (_scope == 'created' ? '还没有发起投票' : '还没有参与投票'),
                          actionLabel: state.error == null ? null : '重新加载',
                          onAction: state.error == null
                              ? null
                              : () => _load(refresh: true),
                        ),
                      ),
                    ],
                  )
                : NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification.metrics.extentAfter < 400 &&
                          state.hasMore &&
                          !state.isLoadingMore) {
                        provider.loadMine(_scope);
                      }
                      return false;
                    },
                    child: ListView.builder(
                      key: PageStorageKey('my-polls-$_scope'),
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      itemCount:
                          state.items.length + (state.isLoadingMore ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index >= state.items.length) {
                          return const Center(
                              child: CircularProgressIndicator());
                        }

                        final post = state.items[index];
                        return Column(children: [
                          CommunityPostCard(
                              post: post,
                              pollVariant: PollCardVariant.centerFull,
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => PollDetailScreen(
                                          pollId: post.pollMeta!.id,
                                          initialPost: post)))),
                          if (_scope == 'created')
                            AppContentSurface.card(
                                child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                  TextButton.icon(
                                      onPressed: post.pollMeta!.isActive
                                          ? () => context
                                              .read<PollProvider>()
                                              .closePoll(post.pollMeta!.id)
                                          : null,
                                      icon: const Icon(
                                          AppIcons.stopCircle),
                                      label: const Text('结束')),
                                  TextButton.icon(
                                      onPressed: () => _edit(post),
                                      icon: const Icon(AppIcons.edit),
                                      label: const Text('编辑')),
                                  TextButton.icon(
                                      onPressed: () => _delete(post),
                                      icon: const Icon(AppIcons.trash),
                                      label: const Text('删除'))
                                ])),
                        ]);
                      },
                    ),
                  ),
      ),
    );
  }
}
