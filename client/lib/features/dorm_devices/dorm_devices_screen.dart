import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../platform/app_platform.dart';
import '../../screens/login_screen.dart';
import '../../services/publish_session_scope.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_art_icon.dart';
import '../../widgets/required_legal_consent_dialog.dart';
import '../../widgets/settings/campus_segmented_control.dart';
import '../../widgets/settings/settings_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import 'dorm_building.dart';
import 'dorm_found.dart';
import 'dorm_platform.dart';
import 'dryer_section.dart';
import 'laundry_account.dart';
import 'laundry_controller.dart';
import 'laundry_estimate.dart';
import 'laundry_forms.dart';
import 'laundry_history.dart';
import 'laundry_locations.dart';
import 'laundry_orders.dart';
import 'laundry_repository.dart';
import 'laundry_widgets.dart';
import 'penguin_session.dart';
import 'water_section.dart';

class DormDevicesScreen extends StatelessWidget {
  const DormDevicesScreen({super.key, this.scanned});

  final (DormCode, int?)? scanned;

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
    return MultiProvider(
      key: ValueKey((account, epoch)),
      providers: [
        ChangeNotifierProvider<LaundryController?>(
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
        ),
        ChangeNotifierProvider<PenguinSession?>(
          lazy: false,
          create: (_) {
            final owner = account;
            if (owner == null || !AppPlatforms.current.isAndroid) return null;
            final session = PenguinSession(
              account: owner,
              isCurrent: () =>
                  auth!.accountSessionEpoch == epoch && _account(auth) == owner,
            );
            unawaited(session.init());
            return session;
          },
        ),
      ],
      child: DormDevicesPage(
          initialCode: scanned?.$2 == epoch ? scanned?.$1 : null),
    );
  }
}

class DormDevicesPage extends StatefulWidget {
  const DormDevicesPage({super.key, this.initialCode});
  final DormCode? initialCode;
  @override
  State<DormDevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DormDevicesPage>
    with WidgetsBindingObserver {
  late DormDevice _tab = widget.initialCode?.device ?? DormDevice.washer;
  late DormCode? _pendingCode = widget.initialCode;
  bool _switching = false;
  bool _onlyFree = false;
  bool _background = false;
  late NavigatorState _navigator;
  // 格子上的剩余分钟每分钟重算一次。
  late final _minute =
      Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _minute;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _navigator = Navigator.of(context);
    final admin = context.watch<AuthProvider?>()?.user?.isAdmin == true;
    context.read<LaundryController?>()?.watchReviews(admin);
    final code = _pendingCode;
    if (code == null) return;
    final model = context.watch<LaundryController?>();
    // 先恢复对应平台会话，避免把已绑定的设备当成访客扫码。
    if (code.device == DormDevice.dryer) {
      if (context.watch<PenguinSession?>()?.loading == true) return;
    } else if (model == null ||
        !model.ready ||
        model.cleanupFailed ||
        (code.brand == DormBrand.weimaqi && model.loadingDirectory)) {
      return;
    }
    _pendingCode = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          model?.active == false ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      openScannedDevice(context, model, code);
    });
  }

  @override
  void dispose() {
    _minute.cancel();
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
    final model = context.read<LaundryController?>();
    // 充值付款后回到 App 时，余额可能正被弹层盖着，照样刷新。
    model?.water?.load();
    if (_tab == DormDevice.washer &&
        ModalRoute.of(context)?.isCurrent == true &&
        model?.connected == true) {
      model!.refresh();
    }
  }

  Future<void> _pickHome(LaundryController model) async {
    final home = model.home!;
    final id =
        await pickBuilding(context, home, current: home.homeId, bind: true);
    if (id == null || id == (home.homeId ?? 0) || !mounted || !model.active) {
      return;
    }
    setState(() => _switching = true);
    try {
      await model.chooseBuilding(id == 0 ? null : id);
    } on LaundryFailure catch (e) {
      if (mounted) AppFeedback.error(e.message, context: context);
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _pickView(LaundryController model) async {
    final home = model.home!;
    if (home.homeId == null) return _pickHome(model);
    final id = await pickBuilding(context, home,
        current: model.viewing ?? home.selected, clearable: true);
    if (id == null || !mounted || !model.active) return;
    if (id != 0 && id == (model.viewing ?? home.selected)) return;
    setState(() => _switching = true);
    try {
      if (id == 0) {
        await model.chooseBuilding(null);
      } else {
        await model.viewBuilding(id);
      }
    } on LaundryFailure catch (e) {
      if (mounted) AppFeedback.error(e.message, context: context);
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _setHome(LaundryController model) async {
    final id = model.viewing ?? model.home?.selected;
    if (id == null) return;
    setState(() => _switching = true);
    try {
      await model.chooseBuilding(id);
    } on LaundryFailure catch (e) {
      if (mounted) AppFeedback.error(e.message, context: context);
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<LaundryController?>();
    final home = model?.home;
    final building = home?.buildings
        .where((b) => b.id == (model?.viewing ?? home.selected))
        .firstOrNull;
    final usable = model != null && model.ready && !model.cleanupFailed;
    final first = usable &&
        home != null &&
        home.homeId == null &&
        (model.viewing ?? home.selected) == null &&
        model.orders.isEmpty &&
        model.favorites.isEmpty;
    final download = _tab == DormDevice.water && model?.water == null;
    return SettingsPageScaffold(
        title: '宿舍设备',
        titleWidget: usable && home != null && !first && !download
            ? _title(model, building?.name ?? '选择楼栋')
            : null,
        onRefresh: !usable || first || download || _tab == DormDevice.dryer
            ? null
            : () async {
                await Future.wait([
                  model.reloadBuilding(),
                  if (_tab == DormDevice.water)
                    model.water?.load() ?? Future.value()
                  else if (model.connected)
                    model.refresh()
                ]);
              },
        children: [
          if (first && _tab == DormDevice.washer) ...[
            FirstVisit(_switching ? null : () => _pickHome(model),
                () => scanDorm(context, model)),
            LaundryLink('饮水机接水', () => setState(() => _tab = DormDevice.water)),
          ] else
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              CampusSegmentedControl<DormDevice>(
                  items: [
                    for (final device in DormDevice.values)
                      CampusSegmentItem(value: device, label: device.tab)
                  ],
                  selectedValue: _tab,
                  onSelectionChanged: (value) => setState(() => _tab = value)),
              const SizedBox(height: 14),
              if (!download &&
                  usable &&
                  home != null &&
                  home.homeId != (model.viewing ?? home.selected))
                LaundryLink(
                    '设为我住的楼', _switching ? null : () => _setHome(model)),
              if (download)
                const WaterWidgetDownload()
              else if (_tab == DormDevice.dryer) ...[
                DryerSection(
                    brands: home?.brands(model?.viewing ?? home.selected,
                            DormDevice.dryer) ??
                        const []),
                if (usable) _help(model, footer: '付款记录在支付宝账单里'),
              ] else if (!usable)
                _blocked(model)
              else if (_tab == DormDevice.washer)
                ..._washer(model)
              else
                ..._water(model, building),
            ])
        ]);
  }

  Widget _title(LaundryController model, String name) {
    final t = AppThemeTokens.of(context);
    return Tooltip(
        message: '换楼',
        child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: _switching ? null : () => _pickView(model),
            child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                      child: Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: t.textPrimary))),
                  const SizedBox(width: 4),
                  SizedBox.square(
                      dimension: 20,
                      child: _switching
                          ? const Padding(
                              padding: EdgeInsets.all(3),
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Icon(Icons.keyboard_arrow_down_rounded,
                              size: 20, color: t.textSecondary)),
                ]))));
  }

  Widget _help(LaundryController model, {String? footer}) =>
      SettingsSection(footer: footer, children: [
        SettingsTile(
            art: AppArt.support,
            title: '账号与帮助',
            badge: model.waiting?.length ?? 0,
            onTap: () => _account(model))
      ]);

  void _account(LaundryController model) => showLaundryAccount(context, model,
      admin: context.read<AuthProvider?>()?.user?.isAdmin == true);

  // 没登录、没确认协议或本机资料读不出来。
  Widget _blocked(LaundryController? model) {
    final auth = context.read<AuthProvider?>();
    if (model == null) {
      return auth?.isLoggedIn == true
          ? LaundryState(
              icon: Icons.privacy_tip_outlined,
              title: '请先确认最新协议',
              actionLabel: '查看协议',
              onAction: () => showRequiredLegalConsentDialog(context,
                  requiresEduDataConsent: auth?.user?.eduAuthorized ?? false))
          : LaundryState(
              icon: Icons.person_outline_rounded,
              title: '登录后使用宿舍设备',
              subtitle: '登录沈理校园后，选好几号楼，就能看本楼的机器和接收取衣提醒。',
              actionLabel: '登录沈理校园',
              onAction: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => const LoginScreen())));
    }
    return LaundryState(
        loading: model.loading,
        icon: Icons.lock_outline_rounded,
        title: model.error ?? '正在读取本机收藏',
        actionLabel: model.loading ? null : '重试',
        onAction: model.cleanupFailed ? model.disconnect : model.init);
  }

  List<Widget> _water(LaundryController model, Dorm? building) => [
        if (model.directoryError != null ||
            model.home == null ||
            !model.directoryCurrent)
          LaundryState(
              loading: model.directoryError == null,
              icon: Icons.cloud_off_outlined,
              title: model.directoryError ?? '正在读取宿舍楼',
              actionLabel: model.directoryError == null ? null : '重试',
              onAction: model.reloadBuilding)
        else if (building == null)
          LaundryState(
              icon: Icons.apartment_outlined,
              title: '先选你住的楼',
              actionLabel: '选择楼栋',
              onAction: () => _pickHome(model))
        else
          WaterSection(model, building),
        if (model.water case final water?)
          LaundryShortcuts([
            LaundryShortcuts.art(
                AppArt.history, '使用记录', () => showWaterRecords(context, water)),
            LaundryShortcuts.art(AppArt.support, '账号与帮助', () => _account(model),
                badge: model.waiting?.length ?? 0),
          ])
        else
          _help(model),
      ];

  List<Widget> _washer(LaundryController model) {
    final message = model.error ?? model.pickupError;
    return [
      if (model.api.enabled && message != null) _notice(model, message),
      if (model.orders.isEmpty)
        _start(model)
      else ...[
        LaundryOrders(model),
        _block(AppArt.scan, '扫码洗衣', () => scanDorm(context, model)),
      ],
      if (model.favorites.isNotEmpty) ..._favorites(model),
      LaundryDirectory(model),
      LaundryShortcuts([
        LaundryShortcuts.art(
            AppArt.history, '使用记录', () => showWashHistory(context, model)),
        LaundryShortcuts.art(
            AppArt.papers,
            '费用试算',
            () => laundryPanel<void>(context, WashEstimate(model),
                name: 'estimate')),
        LaundryShortcuts.art(AppArt.support, '账号与帮助', () => _account(model),
            badge: model.waiting?.length ?? 0),
      ]),
    ];
  }

  Widget _notice(LaundryController model, String message) {
    final t = AppThemeTokens.of(context);
    return SettingsSection(children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
          child: Row(children: [
            Icon(Icons.info_outline_rounded, size: 20, color: t.textSecondary),
            const SizedBox(width: 10),
            Expanded(
                child: Text(message,
                    style: TextStyle(
                        fontSize: 15, height: 1.4, color: t.textPrimary))),
            LaundryLink(
                model.connected ? '重试' : '重新绑定',
                model.loading
                    ? null
                    : model.connected
                        ? model.refresh
                        : () => connectUjing(context, model)),
          ]))
    ]);
  }

  // 没有订单时的首要操作。未绑定时先引导绑定。
  Widget _start(LaundryController model) {
    final home = model.home;
    final brands = model.directoryCurrent
        ? home!.brands(model.viewing ?? home.selected, DormDevice.washer)
        : const <DormBrand>[];
    if (brands.isNotEmpty && brands.every((b) => b != DormBrand.ujing)) {
      return LaundryHero(
          title: '扫机身码洗衣',
          note: '到机器旁扫一下，\n付款后按面板启动',
          brands: brands,
          children: [
            const SizedBox(height: 16),
            LaundryButton('扫码洗衣', () => scanDorm(context, model)),
          ]);
    }
    final bind = model.api.enabled && !model.connected;
    final String title, note;
    if (bind) {
      title = '先绑定 U净 账号';
      note =
          model.api.checkoutEnabled ? '绑一次，以后洗衣\n不用再跳小程序' : '绑一次，就能查空闲、\n价格和进度';
    } else {
      title = '扫机身码洗衣';
      note = model.api.checkoutEnabled
          ? '选程序、启动、取消，\n都在这里完成'
          : model.connected
              ? '先看状态和价格，\n再去 U净 付款启动'
              : '识别机器后去 U净 付款启动';
    }
    return LaundryHero(title: title, note: note, brands: brands, children: [
      const SizedBox(height: 16),
      LaundryButtons([
        if (bind) LaundryButton('绑定账号', () => connectUjing(context, model)),
        LaundryButton(bind ? '扫码看看' : '扫码洗衣', () => scanDorm(context, model),
            soft: bind),
        if (!bind && !model.connected)
          LaundryButton('打开 U净', () => openUjing(context), soft: true),
      ])
    ]);
  }

  Widget _block(AppArt art, String label, VoidCallback press) =>
      SettingsSection(children: [
        Material(
            color: Colors.transparent,
            child: InkWell(
                onTap: press,
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
                    child: Row(children: [
                      AppArtIcon(art),
                      const SizedBox(width: 12),
                      Expanded(
                          child: Text(label,
                              style: TextStyle(
                                  fontSize: 16,
                                  height: 1.35,
                                  fontWeight: FontWeight.w600,
                                  color:
                                      AppThemeTokens.of(context).textPrimary)))
                    ]))))
      ]);

  List<Widget> _favorites(LaundryController model) {
    final t = AppThemeTokens.of(context);
    final filter = model.connected && _onlyFree;
    final items = [
      for (final w in model.favorites)
        if (!filter || model.states[w.code]?.free == true) w
    ];
    return [
      LaundryTitle('常用', actions: [
        if (model.connected)
          LaundryLink(filter ? '看全部' : '只看空闲',
              () => setState(() => _onlyFree = !_onlyFree)),
      ]),
      SettingsSection(children: [
        if (items.isEmpty)
          Padding(
              padding: const EdgeInsets.all(16),
              child: Text('常用的都在用', style: laundryNote(context))),
        for (final item in items)
          SettingsTile(
              title: favoriteName(item),
              subtitle: [
                if (item.room.isNotEmpty) item.room,
                if (model.states[item.code]?.number.isNotEmpty == true)
                  '${model.states[item.code]!.number} 号机'
              ].join(' · '),
              value: washerStatus(model, item.code, long: true),
              valueColor: model.states[item.code]?.free == true
                  ? AppColors.successText(t.isDark)
                  : null,
              onTap: () => openWasher(context, model, item.code)),
      ]),
    ];
  }
}
