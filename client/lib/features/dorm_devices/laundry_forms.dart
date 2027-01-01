import 'dart:async';

import 'package:flutter/material.dart';

import '../../platform/contracts/external_navigator.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_art_icon.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import 'laundry_controller.dart';
import 'dorm_platform.dart';
import 'laundry_widgets.dart';
import 'penguin_api.dart';
import 'ujing_api.dart';
import 'water_service.dart';
import 'package:shenliyuan/theme/app_icons.dart';

final ujingSupport = Uri.https('www.ujing.com.cn', '/12');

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
        switch (link?.scheme) {
          'alipays' => '未能打开支付宝。请在支付宝搜索「U净生活」，点「扫一扫」。',
          _ when link == ujingSupport => '请在浏览器访问 www.ujing.com.cn/12 查看官方客服。',
          _ when link != null => '未能打开这个页面，请在官方 App 中查看。',
          _ => '未能打开 U净，请确认已安装官方 App。',
        },
        context: context);
  }
}

String favoriteName(FavoriteWasher item) =>
    item.name.isNotEmpty ? item.name : '设备尾号 ${deviceTail(item.code)}';

Future<void> connectUjing(BuildContext context, LaundryController model) =>
    laundryPanel<void>(
        context,
        Builder(
            builder: (context) => ConnectAccount(
                brand: 'U净',
                note: model.api.checkoutEnabled
                    ? '绑一次，以后洗衣不用再跳小程序'
                    : '绑一次，就能查空闲、价格和进度',
                send: model.verification.sendCode,
                bind: model.connect,
                active: () => model.active,
                help: ('收不到验证码？', () => showSmsHelp(context)),
                privacy: Uri.parse(
                    'https://wx.zhinengxiyifang.cn/static/user-agreement/app2.0/privacy_policy_20220311.html'))),
        name: 'connect');

void showSmsHelp(BuildContext context) => laundryPanel<void>(
    context,
    LaundryPanelBody('收不到验证码？', '先看手机的短信拦截记录，别反复重发', [
      SettingsSection(footer: '在官方那边登录只对官方有效，这里查空闲和下单仍要用短信绑定。', children: [
        SettingsTile(
            art: AppArt.launch,
            title: '打开 U净 App',
            subtitle: '可以试试微信或 QQ 登录',
            onTap: () => openUjing(context)),
        SettingsTile(
            art: AppArt.share,
            title: '支付宝小程序 U净生活',
            subtitle: '点「扫一扫」看单台机器',
            onTap: () => openUjing(context, link: washerMiniProgram())),
        SettingsTile(
            art: AppArt.support,
            title: '联系 U净 客服',
            subtitle: '说明请求时间、运营商和号码尾号，不要提供验证码',
            onTap: () => openUjing(context, link: ujingSupport)),
      ]),
    ]),
    name: 'sms-help');

/// 用手机号和短信验证码绑定一个平台账号。
class ConnectAccount extends StatefulWidget {
  const ConnectAccount(
      {super.key,
      required this.brand,
      required this.note,
      required this.send,
      required this.bind,
      this.active,
      this.help,
      this.loginAgreements,
      this.privacy});
  final String brand, note;
  final Future<void> Function(String phone) send;
  final Future<void> Function(String phone, String code) bind;
  final bool Function()? active;
  final (String, VoidCallback)? help;
  final ({Uri terms, Uri privacy})? loginAgreements;
  final Uri? privacy;

  @override
  State<ConnectAccount> createState() => _ConnectAccountState();
}

class _ConnectAccountState extends State<ConnectAccount> {
  final _phone = TextEditingController(), _code = TextEditingController();
  String? _progress;
  bool get _busy => _progress != null;
  bool _accepted = false;
  String? _error;
  String? _sentTo;
  Timer? _countdown;
  int _seconds = 0;

  @override
  void dispose() {
    _countdown?.cancel();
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
    setState(() {
      _progress = send
          ? '正在请求验证码…'
          : widget.loginAgreements == null
              ? '绑定中…'
              : '正在登录…';
      _error = null;
    });
    try {
      if (send) {
        await widget.send(phone);
        if (!mounted) return;
        _sentTo = phone;
        _code.clear();
        _seconds = 60;
        _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
          setState(() => _seconds = (60 - timer.tick).clamp(0, 60));
          if (_seconds == 0) timer.cancel();
        });
      } else {
        await widget.bind(phone, _code.text);
        if (mounted && widget.active?.call() != false) Navigator.pop(context);
      }
    } on UjingFailure catch (e) {
      _error = e.message;
    } on WaterFailure catch (e) {
      _error = e.message;
    } on PenguinFailure catch (e) {
      if (!mounted || widget.active?.call() == false) return;
      if (e.kind == PenguinFailureKind.binding) {
        _code.clear();
        _sentTo = null;
        _accepted = false;
      }
      _error = e.message;
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final compact = compactLaundry(context);
    final login = widget.loginAgreements;
    final title =
        login == null ? '绑定 ${widget.brand} 账号' : '${widget.brand}手机号登录';
    final enabled = !_busy && (login == null || _accepted);
    final send = LaundryLink(
        _seconds > 0
            ? '$_seconds 秒后重发'
            : _sentTo == null
                ? '获取验证码'
                : '重新发送',
        !enabled || _seconds > 0 ? null : () => _submit(send: true));
    final message = _error ??
        (_sentTo == null ? null : '已请求发送，请看尾号 ${_sentTo!.substring(7)} 的短信');
    return PopScope(
        canPop: !_busy,
        child: LaundryPanelBody(title, widget.note, [
          SettingsSection(children: [
            LaundryField('手机号',
                controller: _phone,
                enabled: !_busy,
                digits: true,
                limit: 11,
                hint: '11 位手机号',
                onChanged: (_) => setState(() {
                      _error = null;
                      _accepted = false;
                      _sentTo = null;
                      _code.clear();
                    })),
            LaundryField('验证码',
                controller: _code,
                enabled: !_busy && (login == null || _sentTo != null),
                digits: true,
                obscure: true,
                hint: '短信里的数字',
                suffix: compact ? null : send,
                onChanged: (_) => setState(() => _error = null)),
            if (compact) Center(child: send),
          ]),
          if (login != null) ...[
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text('我确认该号码已绑定，并同意以下协议', style: laundryNote(context)),
              value: _accepted,
              onChanged:
                  _busy ? null : (value) => setState(() => _accepted = value!),
            ),
            Wrap(alignment: WrapAlignment.center, children: [
              LaundryLink('用户协议',
                  _busy ? null : () => openUjing(context, link: login.terms)),
              LaundryLink('个人信息保护政策',
                  _busy ? null : () => openUjing(context, link: login.privacy)),
            ]),
            const SizedBox(height: 8),
          ],
          if (message != null)
            Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 14),
                child: Row(children: [
                  Icon(
                      _error == null
                          ? AppIcons.check
                          : AppIcons.warn,
                      size: 18,
                      color: _error == null
                          ? AppColors.successText(t.isDark)
                          : t.error),
                  const SizedBox(width: 6),
                  Expanded(
                      child: Semantics(
                          liveRegion: true,
                          child: Text(message,
                              style: laundryNote(context).copyWith(
                                  color: _error == null ? null : t.error)))),
                ])),
          LaundryButton(
              _progress ?? (login == null ? '绑定' : '登录'),
              !enabled || _sentTo != _phone.text || _code.text.isEmpty
                  ? null
                  : () => _submit(send: false)),
          if (widget.help case (final label, final help))
            LaundryLink(
                label,
                _busy
                    ? null
                    : () {
                        FocusScope.of(context).unfocus();
                        help();
                      })
          else
            const SizedBox(height: 12),
          if (widget.privacy case final privacy?) ...[
            Text('手机号和验证码只发给 ${widget.brand}，登录凭据只存在这台手机。',
                textAlign: TextAlign.center,
                style: laundryNote(context, size: 13)),
            LaundryLink('${widget.brand} 隐私政策',
                _busy ? null : () => openUjing(context, link: privacy)),
          ],
        ]));
  }
}

/// 收藏一台机器或改备注。
Future<void> editFavorite(
        BuildContext context, LaundryController model, String code,
        {String room = '', String name = ''}) =>
    laundryPanel<void>(context, _EditFavorite(model, code, room, name),
        name: 'favorite');

class _EditFavorite extends StatefulWidget {
  const _EditFavorite(this.model, this.code, this.room, this.name);
  final LaundryController model;
  final String code, room, name;
  @override
  State<_EditFavorite> createState() => _EditFavoriteState();
}

class _EditFavoriteState extends State<_EditFavorite> {
  late final _saved =
      widget.model.favorites.where((w) => w.code == widget.code).firstOrNull;
  late String _name = _saved?.name ?? widget.name;
  late String _room = _saved?.room ?? widget.room;
  String? _error;
  bool _busy = false;

  Future<void> _save({bool remove = false}) async {
    final model = widget.model;
    final item = (code: widget.code, room: _room.trim(), name: _name.trim());
    setState(() => _busy = true);
    try {
      await model.saveFavorites([
        for (final w in model.favorites)
          if (w.code != widget.code) w else if (!remove) item,
        if (_saved == null) item
      ]);
      if (mounted && model.active) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '没有保存成功，请重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => LaundryPanelBody(
      _saved == null ? '收藏这台' : '修改备注',
      '备注只存在本机，只有你自己能看到',
      [
        SettingsSection(children: [
          LaundryField('备注名',
              initial: _name,
              hint: '例如 靠窗那台',
              limit: 32,
              enabled: !_busy,
              onChanged: (value) => _name = value),
          LaundryField('位置',
              initial: _room,
              hint: '例如 8 号楼一层',
              limit: 32,
              enabled: !_busy,
              onChanged: (value) => _room = value),
        ]),
        if (_error != null)
          Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text(_error!,
                  style: TextStyle(color: AppThemeTokens.of(context).error))),
      ],
      footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LaundryButton(
                _saved == null ? '收藏' : '保存', _busy ? null : () => _save()),
            if (_saved != null)
              LaundryLink('取消收藏', _busy ? null : () => _save(remove: true),
                  muted: true),
          ]));
}
