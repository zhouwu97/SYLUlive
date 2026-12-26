import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../platform/contracts/external_navigator.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/state_placeholder.dart';
import 'laundry_controller.dart';
import 'ujing_api.dart';
import 'laundry_widgets.dart';

Future<int?> laundrySheetTime(
    BuildContext context, DateTime? finish, bool current,
    {bool chooseOnly = false}) async {
  String input = '';
  String? error;
  return showAppModalBottomSheet<int>(
      context: context,
      routeSettings: const RouteSettings(name: 'dorm/alarm'),
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
          builder: (context, setState) => SafeArea(
              top: false,
              child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                      20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('取衣提醒',
                            style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: 10),
                        Text(
                            '${current ? "设置后将替换已有提醒。" : ""}按预计时间发送一次本机通知，暂停或提前结束不会自动调整。'),
                        const SizedBox(height: 18),
                        if (finish == null)
                          TextField(
                              autofocus: true,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(3)
                              ],
                              onChanged: (s) => input = s,
                              decoration: InputDecoration(
                                  labelText: '多少分钟后提醒', errorText: error)),
                        const SizedBox(height: 16),
                        FilledButton(
                            onPressed: () {
                              final minutes = int.tryParse(input) ?? 0;
                              if (finish == null &&
                                  (minutes < 1 || minutes > 180)) {
                                setState(() => error = '请输入 1 至 180 分钟');
                                return;
                              }
                              if (chooseOnly) {
                                Navigator.pop(context, minutes);
                                return;
                              }
                              final time = finish ??
                                  DateTime.now()
                                      .add(Duration(minutes: minutes));
                              Navigator.pop(
                                  context, time.millisecondsSinceEpoch);
                            },
                            child: Text(chooseOnly
                                ? '确定'
                                : finish == null
                                    ? '设置提醒'
                                    : '${clockTime(finish)} 提醒我')),
                        if (current)
                          TextButton(
                              onPressed: () => Navigator.pop(context, 0),
                              child: const Text('取消已有提醒')),
                      ])))));
}

Future<void> openUjing(BuildContext context, {Uri? link}) async {
  bool opened;
  try {
    opened = await ExternalNavigator.current()
        .open(link ?? Uri.parse('ujing://index'));
  } on Exception {
    opened = false;
  }
  if (!opened && context.mounted) {
    AppFeedback.info(
        link?.host == 'wx.zhinengxiyifang.cn'
            ? '未能打开隐私政策，请在 U净 中查看。'
            : '未能打开 U净，请用微信扫一扫机身二维码。',
        context: context);
  }
}

Future<T?> laundrySheet<T>(BuildContext context, Widget child) =>
    showAppModalBottomSheet<T>(
        context: context,
        showDragHandle: true,
        routeSettings: const RouteSettings(name: 'dorm/form'),
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                    20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
                child: child,
              ),
            ));

class ConnectUjing extends StatefulWidget {
  const ConnectUjing(this.controller, {super.key});
  final LaundryController controller;

  @override
  State<ConnectUjing> createState() => _ConnectUjingState();
}

class _ConnectUjingState extends State<ConnectUjing> {
  final _phone = TextEditingController(), _code = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _sentTo;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool send}) async {
    final phone = _phone.text;
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      setState(() => _error = '请输入 11 位手机号');
      return;
    }
    if (!send && (_sentTo != phone || _code.text.isEmpty)) {
      setState(() => _error = '请获取并填写此手机号的验证码');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (send) {
        await widget.controller.verification.sendCode(phone);
        _sentTo = phone;
        if (mounted) _code.clear();
      } else {
        await widget.controller.connect(phone, _code.text);
        if (mounted && widget.controller.active) Navigator.pop(context);
      }
    } on UjingFailure catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    InputDecoration field(String label, {Widget? suffix}) => InputDecoration(
        hintText: label,
        filled: true,
        fillColor: t.card,
        constraints: const BoxConstraints(minHeight: 50),
        visualDensity: VisualDensity.standard,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        suffixIcon: suffix);
    final send = TextButton(
        onPressed: _busy ? null : () => _submit(send: true),
        child: Text(_sentTo == null ? '获取验证码' : '重新发送'));
    final compact = compactLaundry(context);
    return PopScope(
        canPop: !_busy,
        child: LaundryPanelBody(
            '绑定 U净 账号',
            '手机号和验证码直发 U净，登录令牌只存在这台手机。绑定后可查询附近洗衣房、套餐、收藏设备空闲和本人洗衣进度。',
            [
              TextField(
                  controller: _phone,
                  enabled: !_busy,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(11)
                  ],
                  onChanged: (_) {
                    if (_sentTo != null) {
                      setState(() {
                        _sentTo = null;
                        _code.clear();
                      });
                    }
                  },
                  decoration: field('U净 手机号')),
              const SizedBox(height: 8),
              TextField(
                  controller: _code,
                  enabled: !_busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: field('短信验证码', suffix: compact ? null : send)),
              if (compact) Align(alignment: Alignment.centerRight, child: send),
              if (_error != null)
                Text(_error!, style: TextStyle(color: t.error)),
              if (_busy) const LinearProgressIndicator(),
              TextButton(
                  onPressed: _busy
                      ? null
                      : () => openUjing(context,
                          link: Uri.parse(
                              'https://wx.zhinengxiyifang.cn/static/user-agreement/app2.0/privacy_policy_20220311.html')),
                  child: const Text('查看 U净 隐私政策')),
            ],
            footer: LaundryButton(
                '绑定', _busy ? null : () => _submit(send: false))));
  }
}

String? _detect(BarcodeCapture? capture) => capture?.barcodes
    .where((code) => code.format == BarcodeFormat.qrCode)
    .map((code) => washerCode(code.rawValue ?? ''))
    .whereType<String>()
    .firstOrNull;

class _ScanWasher extends StatefulWidget {
  @override
  State<_ScanWasher> createState() => _ScanWasherState();
}

class _ScanWasherState extends State<_ScanWasher> {
  bool _done = false;
  bool _invalid = false;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('扫描 U净 洗衣机')),
        body: SafeArea(
            child: Column(children: [
          Expanded(
              child: MobileScanner(
            onDetect: (capture) {
              if (_done || ModalRoute.of(context)?.isCurrent != true) return;
              final code = _detect(capture);
              if (code != null) {
                _done = true;
                Navigator.pop(context, code);
              } else if (!_invalid) {
                setState(() => _invalid = true);
              }
            },
            errorBuilder: (context, error) => Center(
                child: SingleChildScrollView(
              child: StatePlaceholder(
                  icon: Icons.no_photography_outlined,
                  title:
                      error.errorCode == MobileScannerErrorCode.permissionDenied
                          ? '没有相机权限'
                          : '相机不可用',
                  subtitle: '返回后可从相册选择或粘贴设备链接',
                  actionLabel: '返回',
                  onAction: () => Navigator.pop(context)),
            )),
          )),
          Padding(
              padding: const EdgeInsets.all(18),
              child: Text(_invalid ? '未识别为 U净 设备，请对准洗衣机二维码' : '对准机身上的 U净 二维码')),
        ])),
      );
}

class EditWasher extends StatefulWidget {
  const EditWasher(this.controller,
      {super.key, this.initial, this.lookup = false});
  final bool lookup;
  final LaundryController controller;
  final FavoriteWasher? initial;
  @override
  State<EditWasher> createState() => _EditWasherState();
}

class _EditWasherState extends State<EditWasher> {
  late bool _lookup = widget.lookup;
  late final _code = TextEditingController(text: widget.initial?.code);
  late final _name = TextEditingController(text: widget.initial?.name);
  late final _room = TextEditingController(text: widget.initial?.room);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _room.dispose();
    super.dispose();
  }

  Future<void> _scan(bool gallery) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      String? code;
      if (gallery) {
        final file = await ImagePicker().pickImage(source: ImageSource.gallery);
        if (!mounted || file == null) return;
        final scanner = MobileScannerController(autoStart: false);
        try {
          code = _detect(await scanner
              .analyzeImage(file.path, formats: const [BarcodeFormat.qrCode]));
        } finally {
          await scanner.dispose();
        }
        if (code == null) _error = '照片中没有识别到 U净 洗衣机二维码';
      } else {
        code = await Navigator.push<String>(
            context,
            MaterialPageRoute(
                settings: const RouteSettings(name: 'dorm/scan'),
                builder: (_) => _ScanWasher()));
      }
      if (mounted && code != null) {
        if (_lookup) {
          Navigator.pop(context, code);
        } else {
          _code.text = code;
        }
      }
    } on Exception {
      _error = '识别失败，请粘贴 U净 设备链接';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save({bool remove = false}) async {
    final controller = widget.controller;
    final code = washerCode(_code.text);
    if (code == null) {
      setState(() => _error = '请填写机身二维码中的 18 位设备码或完整 U净 链接');
      return;
    }
    if (_lookup) {
      Navigator.pop(context, code);
      return;
    }
    final index = controller.favorites.indexWhere((item) => item.code == code);
    if (index >= 0 && widget.initial == null) {
      setState(() => _error = '该设备已收藏，请在列表中查看');
      return;
    }
    final next = [...controller.favorites];
    final item = (code: code, room: _room.text.trim(), name: _name.text.trim());
    if (remove) {
      next.removeAt(index);
    } else if (index >= 0) {
      next[index] = item;
    } else {
      next.add(item);
    }
    setState(() => _busy = true);
    try {
      await controller.saveFavorites(next);
      if (mounted && controller.active) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '本机收藏更新失败，请重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
          _lookup
              ? '扫码登记洗衣机'
              : widget.initial == null
                  ? '收藏洗衣机'
                  : '编辑收藏',
          style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 10),
      Text(_lookup
          ? '扫描、选照片或输入后，仅将设备码发给沈理校园查询。确认保存后才共享位置。'
          : widget.controller.api.enabled
              ? '机身码和备注仅保存到本机。连接 U净 后，会发送机身码查询状态。'
              : '机身码和备注仅保存到本机。打开机身链接时会将设备码交给 U净。'),
      if (widget.initial == null)
        Wrap(spacing: 12, children: [
          TextButton.icon(
              onPressed: _busy ? null : () => _scan(false),
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: const Text('相机扫码')),
          TextButton.icon(
              onPressed: _busy ? null : () => _scan(true),
              icon: const Icon(Icons.photo_outlined),
              label: const Text('从相册识别')),
        ]),
      TextField(
          controller: _code,
          enabled: !_busy && widget.initial == null,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(labelText: '设备码或 U净 链接')),
      if (_lookup) ...[
        if (_error != null)
          Text(_error!, style: TextStyle(color: tokens.error)),
        const SizedBox(height: 16),
        LaundryButton('查找洗衣机', _busy ? null : () => _save()),
        TextButton(
            onPressed: _busy ? null : () => setState(() => _lookup = false),
            child: const Text('仅收藏到本机')),
      ] else ...[
        const SizedBox(height: 12),
        TextField(
            controller: _room,
            enabled: !_busy,
            inputFormatters: [LengthLimitingTextInputFormatter(32)],
            decoration: const InputDecoration(labelText: '楼栋和楼层（选填）')),
        const SizedBox(height: 12),
        TextField(
            controller: _name,
            enabled: !_busy,
            inputFormatters: [LengthLimitingTextInputFormatter(32)],
            decoration: const InputDecoration(labelText: '机号或备注（选填）')),
        if (_error != null)
          Text(_error!, style: TextStyle(color: tokens.error)),
        const SizedBox(height: 20),
        FilledButton(
            onPressed: _busy ? null : () => _save(),
            child: const Text('保存到本机')),
        if (widget.initial != null)
          TextButton(
              onPressed: _busy ? null : () => _save(remove: true),
              child: Text('取消收藏', style: TextStyle(color: tokens.error))),
      ],
    ]);
  }
}
