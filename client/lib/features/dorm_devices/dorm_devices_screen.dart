import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../screens/login_screen.dart';
import '../../services/publish_session_scope.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_action_sheet.dart';
import '../../widgets/app_page_background.dart';
import '../../widgets/motion/app_refresh_indicator.dart';
import '../../widgets/required_legal_consent_dialog.dart';
import '../../widgets/settings/campus_segmented_control.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import '../../widgets/state_placeholder.dart';
import 'dryer_section.dart';
import 'laundry_admin.dart';
import 'laundry_controller.dart';
import 'laundry_forms.dart';
import 'laundry_locations.dart';
import 'laundry_queries.dart';
import 'laundry_repository.dart';
import 'laundry_timer.dart';
import 'laundry_widgets.dart';
import 'ujing_api.dart';

class DormDevicesScreen extends StatelessWidget {
  const DormDevicesScreen({super.key});

  static int? _account(AuthProvider? auth) {
    final user = auth?.user;
    if (auth?.isLoggedIn != true ||
        user == null ||
        !user.legalConsentsActive ||
        user.legalConsentsRequired) {
      return null;
    }
    return user.id;
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider?>();
    final account = _account(auth);
    final epoch = auth?.accountSessionEpoch;
    return ChangeNotifierProvider<LaundryController?>(
      key: ValueKey((account, epoch)),
      create: (_) => account == null
          ? null
          : (LaundryController(
              account,
              () =>
                  auth.accountSessionEpoch == epoch &&
                  _account(auth) == account,
              repository: LaundryRepository(
                  auth!.dio,
                  PublishSessionScope(
                      accountId: account, accountSessionEpoch: epoch!)))
            ..init()),
      child: const DormDevicesPage(),
    );
  }
}

class DormDevicesPage extends StatefulWidget {
  const DormDevicesPage({super.key});
  @override
  State<DormDevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DormDevicesPage>
    with WidgetsBindingObserver {
  bool _dryer = false;
  bool _onlyFree = false;
  bool _background = false;
  late NavigatorState _navigator;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _navigator = Navigator.of(context);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // 会话代次变化时，关闭旧账号的表单和查询页，不影响其他路由。
    final navigator = _navigator;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (navigator.mounted) {
        navigator.popUntil(
            (route) => route.settings.name?.startsWith('dorm/') != true);
      }
    });
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _background = true;
    if (state != AppLifecycleState.resumed || !_background) return;
    _background = false;
    if (!_dryer && ModalRoute.of(context)?.isCurrent == true) {
      final model = context.read<LaundryController?>();
      if (model != null && model.connected) model.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<LaundryController?>();
    final tokens = AppThemeTokens.of(context);

    final auth = context.read<AuthProvider?>();
    final children = <Widget>[
      Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: SizedBox(
              height: 64,
              child: Stack(alignment: Alignment.center, children: [
                Align(
                    alignment: Alignment.centerLeft,
                    child: IconButton.filled(
                        tooltip: '返回',
                        style: IconButton.styleFrom(
                            backgroundColor: tokens.card,
                            foregroundColor: tokens.textPrimary,
                            fixedSize: const Size.square(44)),
                        icon: const Icon(Icons.arrow_back_ios_new_rounded,
                            size: 18),
                        onPressed: () => Navigator.maybePop(context))),
                Text('洗衣吹风',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 17,
                        fontWeight: FontWeight.w700)),
              ]))),
      CampusSegmentedControl<bool>(
          items: const [
            CampusSegmentItem(value: false, label: '洗衣机'),
            CampusSegmentItem(value: true, label: '吹风机')
          ],
          selectedValue: _dryer,
          onSelectionChanged: (value) => setState(() => _dryer = value)),
      const SizedBox(height: 16),
      if (_dryer)
        const DryerSection()
      else ...[
        if (model == null && auth?.isLoggedIn == true)
          StatePlaceholder(
              icon: Icons.privacy_tip_outlined,
              title: '请先确认最新协议',
              actionLabel: '查看协议',
              onAction: () => showRequiredLegalConsentDialog(context,
                  requiresEduDataConsent: auth?.user?.eduAuthorized ?? false))
        else if (model == null)
          StatePlaceholder(
              icon: Icons.person_outline_rounded,
              title: '登录后使用洗衣服务',
              subtitle: '登录沈理校园后，选择宿舍楼、查看洗衣机和设置取衣提醒。',
              actionLabel: '登录沈理校园',
              onAction: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const LoginScreen())))
        else if (!model.ready || model.cleanupFailed)
          StatePlaceholder(
              loading: model.loading,
              icon: Icons.lock_outline_rounded,
              title: model.error ?? '正在读取本机收藏',
              actionLabel: model.loading ? null : '重试',
              onAction: model.cleanupFailed ? model.disconnect : model.init)
        else ...[
          LaundryTimer(model),
          LaundryDirectory(model),
        ],
        const SizedBox(height: 16),
        LaundryCard([
          LaundryRow('打开 U净',
              note: '选程序、付款和启动', press: () => openUjing(context)),
          if (auth?.user?.isAdmin == true && model?.home != null)
            LaundryRow('管理楼栋和洗衣机',
                divider: true,
                press: () => laundryPanel<void>(context, LaundryAdmin(model!),
                    name: 'admin')),
          if (model != null && model.api.enabled && model.ready)
            LaundryRow(model.connected ? '解绑 U净 账号' : '绑定 U净 账号',
                divider: true,
                press: model.loading ? null : () => _manage(model)),
        ]),
        if (model != null && model.ready) ..._personal(model, tokens),
      ],
    ];
    return AppPageBackground(builder: (context) {
      Widget page = SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children));
      if (!_dryer && model != null && model.ready) {
        page = AppRefreshIndicator(
            color: tokens.primary,
            onRefresh: () async {
              await Future.wait([
                model.reloadBuilding(),
                if (model.connected) model.refresh()
              ]);
            },
            child: page);
      }
      return Scaffold(
          backgroundColor: AppPageBackground.color(context, tokens.background),
          body: SafeArea(
              child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: page))));
    });
  }

  Future<void> _manage(LaundryController model) async {
    if (!model.connected) {
      await laundryPanel<void>(context, ConnectUjing(model), name: 'connect');
      return;
    }
    final confirmed = await AppFeedback.confirmDanger(context,
        title: '断开 U净 连接？',
        message: '清除本机登录凭据和取衣提醒，保留收藏。U净 中的订单不受影响。',
        confirmText: '断开');
    if (confirmed && mounted && model.active) await model.disconnect();
  }

  List<Widget> _personal(LaundryController model, AppThemeTokens tokens) {
    final displayed = model.home?.washers.map((w) => w.code).toSet() ?? {};
    final items = model.favorites
        .where((w) => model.api.enabled || !displayed.contains(w.code))
        .toList();
    final free =
        items.where((w) => model.states[w.code]?.free == true).toList();
    final filter = model.connected && _onlyFree;
    return [
      if (model.api.enabled && model.error != null)
        SettingsSection(children: [
          SettingsTile(
              title: model.error!,
              danger: true,
              trailing: Text(model.connected ? '重试' : '重新连接'),
              showChevron: false,
              enabled: !model.loading,
              onTap: model.connected ? model.refresh : () => _manage(model))
        ]),
      if (model.connected) ...[
        if (model.loading) const LinearProgressIndicator(),
        if (model.orders.isNotEmpty) ...[
          const LaundryTitle('我的洗衣'),
          SettingsSection(children: [
            for (final order in model.orders) _order(model, order)
          ]),
        ],
        const SizedBox(height: 16),
        LaundryCard([
          LaundryRow('附近洗衣房',
              note: '按校区查空闲和套餐', press: () => showLaundryRooms(context, model))
        ]),
      ],
      if (items.isNotEmpty ||
          model.api.enabled ||
          model.directoryError != null) ...[
        LaundryTitle('本机收藏', actions: [
          IconButton(
              tooltip: '收藏洗衣机',
              onPressed: model.loading
                  ? null
                  : () => laundrySheet(context, EditWasher(model)),
              icon: const Icon(Icons.add_rounded)),
        ]),
        if (model.connected && items.isNotEmpty)
          Row(children: [
            Expanded(child: Text('${free.length} 台空闲')),
            TextButton.icon(
                onPressed: () => setState(() => _onlyFree = !_onlyFree),
                icon: Icon(filter
                    ? Icons.check_circle_rounded
                    : Icons.circle_outlined),
                label: const Text('只看空闲'))
          ]),
        if (items.isNotEmpty)
          SettingsSection(children: [
            if (filter && free.isEmpty)
              const Padding(
                  padding: EdgeInsets.all(16), child: Text('未查到空闲设备')),
            for (final item in filter ? free : items) _tile(tokens, model, item)
          ]),
      ]
    ];
  }

  Widget _tile(
      AppThemeTokens tokens, LaundryController model, FavoriteWasher item) {
    final state = model.states[item.code];
    final name =
        item.name.isNotEmpty ? item.name : '设备尾号 ${item.code.substring(14)}';
    final text = model.api.enabled
        ? state?.reason ?? (model.loading ? '查询中' : '未查询')
        : null;
    final color = state?.free == true ? tokens.success : tokens.textSecondary;
    final subtitle = [
      if (item.room.isNotEmpty) item.room,
      if (state != null && state.label.isNotEmpty) state.label
    ].join(' · ');
    return SettingsTile(
      title: name,
      subtitle: subtitle,
      customIcon: CircleAvatar(
          radius: 20,
          backgroundColor: color.withValues(alpha: .10),
          child: Icon(Icons.local_laundry_service_outlined, color: color)),
      value: text,
      valueColor: color,
      onTap: () async {
        final action = await showAppActionSheet<String>(
            context: context,
            routeSettings: const RouteSettings(name: 'dorm/actions'),
            title: name,
            actions: [
              if (model.home != null && model.directoryError == null)
                const AppSheetAction('register', '查找或登记共享位置',
                    subtitle: '仅向校园服务发送设备码，确认保存后共享'),
              if (state != null)
                AppSheetAction('program', '查看洗衣套餐', subtitle: text),
              if (model.api.enabled && !model.connected)
                const AppSheetAction('login', '连接 U净 查询状态和套餐'),
              const AppSheetAction('open', '打开 U净 首页',
                  subtitle: '请在现场核对机号，使用 U净 扫码下单'),
              const AppSheetAction('link', '打开机身链接', subtitle: '通过系统浏览器访问 U净'),
              if (!model.loading) const AppSheetAction('edit', '编辑或移除收藏'),
            ]);
        if (!mounted || !model.active || action == null) return;
        switch (action) {
          case 'register':
            await lookupWasher(context, model, item.code);
          case 'program':
            showPrograms(context, model, name: name, deviceId: state!.deviceId);
          case 'login':
            await _manage(model);
          case 'open':
            await openUjing(context);
          case 'link':
            await openUjing(context, link: washerLink(item.code));
          case 'edit':
            await laundrySheet(context, EditWasher(model, initial: item));
        }
      },
    );
  }

  // 只重绘可见的计时行。手动提醒仅到点更新一次，不每秒刷新列表。
  Widget _until(DateTime? end, Widget Function(Duration?) build,
      {bool countdown = false}) {
    if (end == null) return build(null);
    return Builder(builder: (context) {
      final left = end.difference(DateTime.now());
      if (left <= Duration.zero) return build(null);
      return StreamBuilder<int>(
          stream: Stream.periodic(
                  countdown ? const Duration(seconds: 1) : left, (i) => i)
              .takeWhile((_) => end.isAfter(DateTime.now())),
          builder: (context, _) {
            final remaining = end.difference(DateTime.now());
            return build(remaining > Duration.zero ? remaining : null);
          });
    });
  }

  Widget _order(LaundryController model, WashProgress order) =>
      _until(order.finish, (remaining) {
        final end = order.finish;
        final String? subtitle;
        if (remaining != null) {
          final seconds =
              remaining.inSeconds.remainder(60).toString().padLeft(2, '0');
          subtitle =
              '剩余 ${remaining.inMinutes}:$seconds · 预计 ${clockTime(end!)} 洗完';
        } else if (end != null) {
          subtitle = '预计时间已到，请刷新';
        } else {
          subtitle = order.label.isEmpty ? null : order.phase;
        }
        return SettingsTile(
            title: order.label.isEmpty ? order.phase : order.label,
            subtitle: subtitle,
            maxSubtitleLines: 4,
            enabled: !model.changingAlarm,
            value: remaining == null ? '刷新' : '提醒我',
            onTap: remaining == null
                ? model.refresh
                : () => chooseLaundryAlarm(context, model, finish: end));
      }, countdown: true);
}
