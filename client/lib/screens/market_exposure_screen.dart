import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/post_provider.dart';
import '../widgets/glass_container.dart';
import '../widgets/post_card.dart';
import '../widgets/global_background_wrapper.dart';
import 'post_detail_screen.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import 'package:shenliyuan/theme/app_icons.dart';

// 遗留曝光列表视图，目前无产品导航入口；当前曝光内容沿帖子与发布流程维护。
// 保留历史视图不代表当前曝光业务缺失，新增入口前应接入完整加载与恢复契约。
class MarketExposureScreen extends StatelessWidget {
  const MarketExposureScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const Text('曝光台'),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: Stack(
        children: [
          const Positioned.fill(child: CustomBackgroundLayer()),
          Consumer<PostProvider>(
            builder: (context, postProvider, child) {
              final exposurePosts = postProvider
                  .postsFor(2)
                  .where((post) => post.postType == 'exposure')
                  .toList();

              if (postProvider.isLoadingFor(2) && exposurePosts.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }

              if (exposurePosts.isEmpty) {
                return Center(
                  child: GlassContainer(
                    margin: const EdgeInsets.symmetric(horizontal: 24),
                    padding: const EdgeInsets.all(24),
                    borderRadius: 20,
                    blur: 12,
                    opacity: 0.18,
                    backgroundColor: isDark
                        ? const Color(0x99171B24)
                        : const Color(0xCCFFFFFF),
                    borderColor: isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.white.withValues(alpha: 0.72),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          AppIcons.shield,
                          size: 44,
                          color: isDark ? Colors.white38 : Colors.grey[500],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          '暂无曝光内容',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white70 : Colors.black87,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '有新的举报内容时会出现在这里',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark ? Colors.white38 : Colors.grey[600],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }

              return AppRefreshIndicator(
                onRefresh: () => postProvider.refresh(boardId: 2, sort: 'time'),
                child: ListView.builder(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                  itemCount: exposurePosts.length,
                  itemBuilder: (context, index) {
                    final post = exposurePosts[index];
                    return PostCard(
                      post: post,
                      showWarning: true,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PostDetailScreen(
                            postId: post.id,
                            isMarket: true,
                            initialPost: post,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
