part of 'theme_workshop_screen.dart';

extension on String {
  String takeRunes(int max) {
    final r = runes.toList();
    return r.length <= max ? this : String.fromCharCodes(r.take(max));
  }
}

/// 静态“主题制作指南”页面（制作细则第 1–5 节）。
class ThemeCreationGuideScreen extends StatelessWidget {
  const ThemeCreationGuideScreen({super.key});

  static const _sections = [
    (
      '1. 制作流程',
      '1) 选定种子色推导全套 Token，在明暗两套下分别检查首页与课表；\n'
          '2) 生成课程色板，确认相邻课程色相差距清晰；\n'
          '3) 按需配置全局及首页、课表、我的壁纸，调整焦点、亮度/对比度/饱和度、模糊与遮罩；\n'
          '4) 调整组件不透明度、毛玻璃、全局圆角及卡片描边与阴影；\n'
          '5) 为首页、校园、我选择标准/紧凑/沉浸页头模板与最多 5 张透明贴纸；\n'
          '6) 确认对比度面板全绿，并在 1.5 倍字号下检查各页面预览与异常状态后再导出。'
    ),
    (
      '2. 配色细则',
      '• 满足契约全部对比度阈值（正文 4.5:1，导航 3.0:1，课程块 0.45 合成后 4.5:1）；\n'
          '• background、surface、card 在 HCT 空间的色度不超过 16，避免大面积高饱和疲劳；\n'
          '• 浅色 background 色调建议 ≥90（推荐微暖白或微冷白），深色色调建议 ≤12；\n'
          '• 主色与危险色 #E54848 色相差至少 20°，避免普通按钮像警告删除操作。'
    ),
    (
      '3. 壁纸、页头背景与贴纸细则',
      '• 壁纸推荐竖屏 1080×2340，长边至多 4096；不能含文字、水印、二维码或联系方式；\n'
          '• 课表建议低对比画面并设置 blur 4–8、scrim ≥0.2；深色模式若共用浅色图，scrim 至少 0.35；\n'
          '• 页头背景与贴纸只出现在独立装饰区，PNG/WebP 贴纸保留透明边缘，不得画假按钮或假系统弹窗。'
    ),
    (
      '4. 图标与桌面图标细则',
      '• 底栏图标采用 192×192 透明画布（主体在中间 144×144），五个槽位要么全换、要么只换首页；常态与选中态必须有清晰区别；\n'
          '• 自定义桌面快捷方式图标推荐 1024×1024 不透明画布，主体放在中间 66% 安全圆内，不得模仿系统或其他 App 图标。'
    ),
    (
      '5. 字体细则',
      '• 仅接受 OFL-1.1、Apache-2.0、CC0-1.0 或作者本人拥有版权的字体；\n'
          '• 商城投稿要求可打印 ASCII 100% 覆盖、GB2312 一级汉字（3755 字）覆盖率 ≥99%，单文件 ≤24MB；\n'
          '• 正文 14sp 笔画清楚，1.5 倍字号下不出现溢出或截断。'
    ),
    (
      '6. 可选动态效果',
      '在背景中选择动态背景和作用页面。页头每处最多两张贴纸可同时播放，按住定位时贴纸静止。\n'
          '状态分镜使用 4 列 6 行、1024×744 的静态 PNG 或 WebP，最大 1 MiB。也可以从自有 GIF 或动态 WebP 在本机生成。\n'
          '动效默认关闭，可在界面设置中开启。导出可选择生成公开演示或另存静态副本。'
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: FadingAppBar(child: AppBar(title: const Text('主题制作指南'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: _sections.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final (title, body) = _sections[index];
              return AppCardSurface(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppThemeTokens.of(context).card,
                  borderRadius: BorderRadius.circular(AppShape.of(context).lg),
                  border:
                      Border.all(color: AppThemeTokens.of(context).cardBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(body, style: const TextStyle(height: 1.5)),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
