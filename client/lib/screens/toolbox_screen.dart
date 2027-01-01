import 'package:shenliyuan/utils/app_feedback.dart';
import '../theme/app_theme_tokens.dart';
import '../widgets/app_page_background.dart';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../platform/contracts/external_navigator.dart';
import '../providers/auth_provider.dart';
import '../providers/edu_provider.dart';
import '../widgets/glass_container.dart';
import '../services/physical_credential_store.dart';
import '../services/publish_session_scope.dart';
import 'erke_score_screen.dart';
import 'physical_test_screen.dart';
import 'lottery_screen.dart';
import 'exam_schedule_screen.dart';
import 'exam_papers/exam_paper_library_screen.dart';
import '../features/emoji/presentation/emoji_management_screen.dart';
import '../features/agent/study_entry.dart';
import '../widgets/app_card.dart';
import '../widgets/campus/campus_service_grid.dart';
import '../widgets/campus/campus_service_item.dart';
import '../widgets/settings/settings_page_scaffold.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_tile.dart';
import 'competition/competition_center_screen.dart';
import 'edu_grade_screen.dart';
import 'edu_screen.dart';
import 'poll/poll_center_screen.dart';
import '../widgets/app_art_icon.dart';
import '../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class ToolboxScreen extends StatefulWidget {
  static void openPhysicalTest(BuildContext context) {
    final auth = context.read<AuthProvider>();
    final academicStudentId =
        context.read<EduProvider?>()?.studentId.trim() ?? '';
    final username = academicStudentId.isNotEmpty
        ? academicStudentId
        : (auth.user?.studentId ?? '');
    final appUserId = auth.user?.id.toString() ?? '';
    if (username.isEmpty || appUserId.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先登录')));
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _PhysicalTestGate(
          appUserId: appUserId,
          username: username,
        ),
      ),
    );
  }

  const ToolboxScreen({super.key});

  @override
  State<ToolboxScreen> createState() => _ToolboxScreenState();
}

class _ToolboxScreenState extends State<ToolboxScreen> {
  static const List<_WebsiteDirectoryItem> _websiteDirectoryItems = [
    _WebsiteDirectoryItem(
      title: '省大创平台',
      subtitle: '创新创业训练计划',
      url: 'https://cxcy.upln.cn/',
    ),
    _WebsiteDirectoryItem(
      title: '教务处',
      subtitle: '教务通知与公告',
      url: 'https://jwc.sylu.edu.cn/',
    ),
    _WebsiteDirectoryItem(
      title: '创院',
      subtitle: '创新创业学院',
      url: 'https://cxcyxy.sylu.edu.cn/',
    ),
    _WebsiteDirectoryItem(
      title: '查二课',
      subtitle: 'WebVPN 入口',
      url: 'https://webvpn.sylu.edu.cn/',
    ),
    _WebsiteDirectoryItem(
      title: '图书馆',
      subtitle: '馆藏与资源服务',
      url: 'https://tsg.sylu.edu.cn/',
    ),
    _WebsiteDirectoryItem(
      title: '沈理就业网',
      subtitle: '招聘就业信息',
      url: 'https://job.sylu.edu.cn/',
    ),
    _WebsiteDirectoryItem(
      title: '蓝桥杯成绩',
      subtitle: '竞赛成绩快速查询',
      url: 'https://c16h22o4.github.io/',
    ),
    _WebsiteDirectoryItem(
      title: '四六级',
      subtitle: 'CET 报名与成绩查询',
      url: 'https://cet.neea.edu.cn/',
    ),
    _WebsiteDirectoryItem(
      title: '计算机等级考试',
      subtitle: 'NCRE 报名与证书查询',
      url: 'https://ncre.neea.edu.cn/',
    ),
    _WebsiteDirectoryItem(
      title: '教师资格证',
      subtitle: 'NTCE 报名与认定',
      url: 'https://ntce.neea.edu.cn/',
    ),
  ];

  @override
  Widget build(BuildContext context) => SettingsPageScaffold(
        title: '工具箱',
        children: [
          _groupTitle('学习'),
          CampusServiceGroup([
            CampusServiceItem(
              title: '成绩',
              art: AppArt.grade,
              onTap: () => _push(
                context.read<EduProvider?>()?.isBound == true
                    ? const EduGradeScreen()
                    : const EduScreen(),
              ),
            ),
            CampusServiceItem(
              title: '考试',
              art: AppArt.exam,
              themeKey: 'exam',
              onTap: () => _push(const ExamScheduleScreen()),
            ),
            CampusServiceItem(
              title: '二课分',
              art: AppArt.erke,
              themeKey: 'erke',
              onTap: () => _openErke(context),
            ),
            CampusServiceItem(
              title: '体测',
              art: AppArt.fitness,
              themeKey: 'fitness',
              onTap: () => ToolboxScreen.openPhysicalTest(context),
            ),
            CampusServiceItem(
              title: '试卷库',
              art: AppArt.papers,
              themeKey: 'papers',
              onTap: () => _push(const ExamPaperLibraryScreen()),
            ),
            CampusServiceItem(
              title: '竞赛',
              art: AppArt.contest,
              onTap: () => _push(const CompetitionCenterScreen()),
            ),
            CampusServiceItem(
              title: 'AI 中转站',
              art: AppArt.hub,
              onTap: () =>
                  _openExternalLink(context, 'https://shenlijixie.online/'),
            ),
            CampusServiceItem(
              title: '融智云考',
              art: AppArt.quiz,
              onTap: () => _openExternalLink(
                  context, 'https://github.com/zhouwu97/yunkao/releases'),
            ),
          ]),
          const SizedBox(height: 10),
          SettingsSection(children: [
            if (!kIsWeb)
              SettingsTile(
                title: '复习',
                subtitle: '把材料发给校园助手，或直接提问',
                onTap: () => _push(const StudyEntry()),
              ),
          ]),
          const SizedBox(height: 14),
          _groupTitle('校园与娱乐'),
          CampusServiceGroup([
            CampusServiceItem(
              title: '抽奖',
              art: AppArt.lottery,
              themeKey: 'lottery',
              onTap: () => _openLottery(context),
            ),
            CampusServiceItem(
              title: '投票',
              art: AppArt.vote,
              onTap: () => _push(const PollCenterScreen()),
            ),
            CampusServiceItem(
              title: '云原神',
              art: AppArt.game,
              themeKey: 'cloudGame',
              onTap: () => _launchCloudGenshin(context),
            ),
            CampusServiceItem(
              title: '表情',
              art: AppArt.emoji,
              onTap: () => _push(const EmojiManagementScreen()),
            ),
          ]),
          const SizedBox(height: 14),
          SettingsSection(
            title: '常用网站',
            children: [
              for (final title in const ['教务处', '图书馆', '沈理就业网'])
                _websiteTile(
                    context,
                    _websiteDirectoryItems
                        .firstWhere((item) => item.title == title)),
              SettingsTile(
                title: '全部网站',
                value: '${_websiteDirectoryItems.length} 个',
                onTap: () => _push(const _WebsiteDirectoryScreen(
                    items: _websiteDirectoryItems)),
              ),
            ],
          ),
        ],
      );

  Widget _groupTitle(String title) => Padding(
        padding: const EdgeInsets.only(left: 16, top: 4, bottom: 7),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 13,
            color: appContentSecondaryColor(
                context, AppThemeTokens.of(context).textSecondary),
          ),
        ),
      );

  void _push(Widget page) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

  void _openErke(BuildContext context) {
    if (context.read<AuthProvider>().user == null) {
      AppFeedback.info('请先登录', context: context);
      return;
    }
    Navigator.push(
        context, MaterialPageRoute(builder: (_) => const ErkeScoreScreen()));
  }

  void _openLottery(BuildContext context) {
    if (context.read<AuthProvider>().user == null) {
      AppFeedback.info('请先登录', context: context);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LotteryScreen()),
    );
  }

  void _launchCloudGenshin(BuildContext context) async {
    String url;
    if (kIsWeb) {
      url = 'https://ys.mihoyo.com/cloud/';
    } else if (Platform.isAndroid) {
      url = 'https://ys.mihoyo.com/cloud/';
    } else if (Platform.isIOS) {
      url = 'https://apps.apple.com/cn/app/id1569029742';
    } else {
      url = 'https://ys.mihoyo.com/cloud/';
    }

    final uri = Uri.parse(url);
    final opened = await ExternalNavigator.current().open(uri);
    if (!opened) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法打开链接')));
      }
    }
  }

  Future<void> _openExternalLink(BuildContext context, String url) async {
    final opened = await ExternalNavigator.current().open(Uri.parse(url));
    if (!opened && context.mounted) {
      AppFeedback.info('无法打开链接', context: context);
    }
  }
}

class _WebsiteDirectoryScreen extends StatelessWidget {
  const _WebsiteDirectoryScreen({required this.items});

  final List<_WebsiteDirectoryItem> items;

  @override
  Widget build(BuildContext context) => SettingsPageScaffold(
        title: '网站大全',
        children: [
          SettingsSection(
            children: [for (final item in items) _websiteTile(context, item)],
          ),
        ],
      );
}

SettingsTile _websiteTile(BuildContext context, _WebsiteDirectoryItem item) =>
    SettingsTile(
      title: item.title,
      subtitle: item.subtitle,
      trailing: Icon(
        AppIcons.external,
        size: 18,
        color: AppThemeTokens.of(context).textTertiary,
      ),
      onTap: () async {
        final opened =
            await ExternalNavigator.current().open(Uri.parse(item.url));
        if (!opened && context.mounted) {
          AppFeedback.info('无法打开链接', context: context);
        }
      },
    );

class _WebsiteDirectoryItem {
  const _WebsiteDirectoryItem({
    required this.title,
    required this.subtitle,
    required this.url,
  });

  final String title;
  final String subtitle;
  final String url;
}

/// 体测密码输入门控 — 独立的 StatefulWidget，避免 controller 生命周期问题
class _PhysicalTestGate extends StatefulWidget {
  final String appUserId;
  final String username;
  const _PhysicalTestGate({required this.appUserId, required this.username});

  @override
  State<_PhysicalTestGate> createState() => _PhysicalTestGateState();
}

class _PhysicalTestGateState extends State<_PhysicalTestGate> {
  final _pwdCtrl = TextEditingController();
  bool _obscurePwd = true;
  bool _restoringPassword = true;
  bool _querying = false;
  late final PublishSessionScope _session;
  final PhysicalCredentialStore _credentialStore = PhysicalCredentialStore();

  @override
  void initState() {
    super.initState();
    final auth = context.read<AuthProvider>();
    _session = PublishSessionScope(
        accountId: auth.user!.id,
        accountSessionEpoch: auth.accountSessionEpoch);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSavedPassword());
  }

  @override
  void dispose() {
    _pwdCtrl.dispose();
    super.dispose();
  }

  bool get _isCurrent {
    if (!mounted) return false;
    final auth = context.read<AuthProvider>();
    final studentId = context.read<EduProvider?>()?.studentId.trim() ?? '';
    return auth.isLoggedIn &&
        auth.user?.id.toString() == widget.appUserId &&
        _session.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch) &&
        (studentId.isEmpty ? auth.user?.studentId : studentId) ==
            widget.username;
  }

  Future<void> _loadSavedPassword() async {
    try {
      final pwd = await _credentialStore.read(widget.username);
      if (!_isCurrent) return;
      setState(() => _restoringPassword = false);
      if (pwd != null && pwd.isNotEmpty) {
        _pwdCtrl.text = pwd;
        await _queryManual();
      }
    } catch (_) {
      if (!mounted || !_isCurrent) return;
      setState(() => _restoringPassword = false);
      AppFeedback.info('本机保存的密码暂时无法读取，请手动输入后重试', context: context);
    }
  }

  Future<void> _queryManual() async {
    if (_restoringPassword || _querying || !_isCurrent) return;
    final pwd = _pwdCtrl.text;
    if (pwd.isEmpty) {
      AppFeedback.info('请输入体测密码', context: context);
      return;
    }
    setState(() => _querying = true);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PhysicalTestPage(
          appUserId: widget.appUserId,
          username: widget.username,
          password: pwd,
        ),
      ),
    );
    if (mounted) setState(() => _querying = false);
  }

  @override
  Widget build(BuildContext context) {
    return AppPageBackground(
        builder: (context) => Scaffold(
              backgroundColor: AppPageBackground.color(
                  context, AppThemeTokens.of(context).background),
              appBar: FadingAppBar(
                  child: AppBar(
                title: const Text('体测成绩查询'),
                backgroundColor: Colors.transparent,
                elevation: 0,
              )),
              body: SafeArea(
                child: SingleChildScrollView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  child: Column(
                    children: [
                      GlassContainer(
                        padding: const EdgeInsets.all(16),
                        borderRadius: 16,
                        child: Row(
                          children: [
                            const Icon(
                              AppIcons.info,
                              color: Colors.blue, // theme: fixed 体测工具识别色
                              size: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                '学号 ${widget.username} 已自动识别，请输入体测密码查询',
                                style: TextStyle(
                                  fontSize: 13,
                                  color:
                                      AppThemeTokens.of(context).textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      GlassContainer(
                        padding: const EdgeInsets.all(20),
                        borderRadius: 20,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  AppIcons.dumbbell,
                                  color: Colors.blue, // theme: fixed 体测工具识别色
                                  size: 22,
                                ),
                                const SizedBox(width: 10),
                                const Text(
                                  '体测密码',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  '初始密码默认为111111',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color:
                                        AppThemeTokens.of(context).textTertiary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            TextField(
                              controller: _pwdCtrl,
                              enabled: !_restoringPassword && !_querying,
                              obscureText: _obscurePwd,
                              style: const TextStyle(fontSize: 14),
                              decoration: InputDecoration(
                                hintText: '输入体测系统密码',
                                prefixIcon:
                                    const Icon(AppIcons.lock, size: 18),
                                suffixIcon: IconButton(
                                  icon: Icon(
                                    _obscurePwd
                                        ? AppIcons.eyeOff
                                        : AppIcons.eye,
                                    size: 18,
                                  ),
                                  onPressed: () => setState(
                                      () => _obscurePwd = !_obscurePwd),
                                ),
                                filled: true,
                                fillColor: AppThemeTokens.of(context).inputFill,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: ElevatedButton(
                          onPressed: _restoringPassword || _querying
                              ? null
                              : _queryManual,
                          style: ElevatedButton.styleFrom(
                            backgroundColor:
                                AppThemeTokens.of(context).primaryFill,
                            foregroundColor:
                                AppThemeTokens.of(context).onPrimaryFill,
                            elevation: 0,
                          ),
                          child: Text(
                            _restoringPassword ? '正在读取已保存密码…' : '开始查询',
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ));
  }
}
