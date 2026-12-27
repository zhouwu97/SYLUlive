import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:photo_manager/photo_manager.dart' show AssetEntity;

import '../../utils/app_feedback.dart';
import '../../widgets/app_dialog.dart';
import '../../theme/app_theme_tokens.dart';
import '../agent/agent_photo_picker.dart';
import 'dorm_found.dart';
import 'dorm_platform.dart';
import 'laundry_controller.dart';
import 'laundry_widgets.dart';

/// 吹风入口不依赖校园账号，也不向校园服务端查询或上报机身码。
Future<DormCode?> scanDevice(BuildContext context,
        {LaundryController? model,
        required String title,
        bool waterOnly = false,
        bool liveOnly = false}) =>
    Navigator.push<DormCode>(
        context,
        MaterialPageRoute(
            settings: const RouteSettings(name: 'dorm/scan'),
            builder: (_) => _ScanPage(model, title, waterOnly, liveOnly)));

Iterable<String> _contents(BarcodeCapture? capture) =>
    (capture?.barcodes ?? const [])
        .where((code) => code.format == BarcodeFormat.qrCode)
        .map((code) => code.rawValue ?? '')
        .where((text) => text.isNotEmpty);

class _ScanPage extends StatefulWidget {
  const _ScanPage(this.model, this.title, this.waterOnly, this.liveOnly);
  final bool waterOnly, liveOnly;
  final LaundryController? model;
  final String title;
  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> with WidgetsBindingObserver {
  bool get _dryerOnly => widget.model == null;
  static const _library = SystemPhotoLibrary();
  final _camera =
      MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  // 刚问过的码还在画面里时不再弹。
  String? _unknown;
  bool _done = false, _reading = false, _asking = false, _paused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 自带控制器时由页面恢复相机。权限弹窗本身也会切换生命周期。
    if (_done || _camera.value.isStarting) return;
    if (state == AppLifecycleState.paused) {
      _paused = true;
      if (_camera.value.isRunning) _camera.stop();
    } else if (state == AppLifecycleState.resumed && _paused) {
      _paused = false;
      _camera.start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _camera.dispose();
    super.dispose();
  }

  // 画面里有一个认得的就用它，都不认得才问要不要交给管理员。
  Future<void> _read(Iterable<String> contents) async {
    if (contents.isEmpty || _asking || _done) return;
    final matches = contents.map(recognizeDevice).whereType<DormCode>().where(
        (code) => widget.waterOnly
            ? code.brand == DormBrand.life798
            : !_dryerOnly || code.brand == DormBrand.penguin);
    final found = matches.firstOrNull;
    final ambiguous = matches.any((other) =>
        other != found &&
        (other.device == DormDevice.water ||
            found?.device == DormDevice.water ||
            (other.brand == DormBrand.penguin &&
                found?.brand == DormBrand.penguin)));
    if (found != null && !ambiguous) return _finish(found);
    if (contents.first == _unknown) return;
    _unknown = contents.first;
    _asking = true;
    if (_dryerOnly || widget.waterOnly || ambiguous) {
      await laundryPanel<void>(
          context,
          Builder(
              builder: (context) => LaundryPanelBody(
                      ambiguous
                          ? '扫到了多台设备'
                          : widget.waterOnly
                              ? '没认出慧生活798 饮水机'
                              : '没认出企鹅共享设备',
                      '请只对准要使用的那台设备的二维码',
                      [
                        LaundryButton('继续扫码', () => Navigator.pop(context)),
                      ])),
          name: 'dryer-unknown');
    } else {
      await showUnknownCode(context, widget.model!, contents.first);
    }
    _asking = false;
  }

  void _finish(DormCode code) {
    if (_done || !mounted || ModalRoute.of(context)?.isCurrent != true) return;
    _done = true;
    HapticFeedback.mediumImpact();
    Navigator.pop(context, code);
  }

  Future<void> _album() async {
    final pick = await showAgentPhotoPicker(context, _library, 1, single: true);
    if (pick == null || !mounted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() => _reading = true);
    var contents = const <String>[];
    try {
      final path = switch (pick) {
        PickedPhotos(:final items) =>
          (await (items.single.raw as AssetEntity).file)?.path,
        _ => (await ImagePicker().pickImage(source: ImageSource.gallery))?.path,
      };
      if (path == null || !mounted) return;
      contents = _contents(await _camera
              .analyzeImage(path, formats: const [BarcodeFormat.qrCode]))
          .toList();
    } on Exception {
      contents = const [];
    } finally {
      if (mounted) setState(() => _reading = false);
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    _unknown = null;
    if (contents.isNotEmpty) return _read(contents);
    final again = await showAppDialog<bool>(
        context: context,
        routeSettings: const RouteSettings(name: 'dorm/no-code'),
        builder: (context) => AppAlertDialog(
                title: const Text('这张照片里没找到二维码'),
                content: const Text('要拍到机身上完整的二维码，反光或太斜都会认不出'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('继续扫码')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('换一张')),
                ]));
    if (again == true && mounted) await _album();
  }

  Future<void> _type() async {
    final code = await laundryPanel<DormCode>(context, const _TypeCode(),
        name: 'type-code');
    if (code != null && mounted) {
      if (widget.waterOnly && code.device != DormDevice.water) {
        AppFeedback.info('请输入慧生活798 屏幕码链接', context: context);
        return;
      }
      _finish(code);
    }
  }

  Future<void> _light() async {
    if (_camera.value.torchState == TorchState.unavailable) {
      AppFeedback.info('这台手机没有手电筒', context: context);
      return;
    }
    await _camera.toggleTorch();
  }

  Widget _tool(IconData icon, String label, VoidCallback press,
          {bool on = false}) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
            tooltip: label,
            onPressed: _reading ? null : press,
            style: IconButton.styleFrom(
                fixedSize: const Size.square(52),
                foregroundColor: on ? Colors.black : Colors.white,
                backgroundColor: on ? Colors.white : Colors.white24),
            icon: Icon(icon, size: 24)),
        const SizedBox(height: 6),
        ExcludeSemantics(
            child: Text(label,
                style: const TextStyle(fontSize: 13, color: Colors.white)))
      ]);

  Widget _blocked(MobileScannerException error) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    return ColoredBox(
        color: Colors.black,
        child: Center(
            child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(32, 0, 32, 120),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(denied ? '还不能使用相机' : '相机打不开',
                      style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: Colors.white)),
                  const SizedBox(height: 6),
                  Text(
                      widget.liveOnly
                          ? '请开启相机权限后重新扫码'
                          : _dryerOnly
                              ? '也可以从相册选择二维码照片'
                              : '也可以从相册选一张照片，或输入机身编号',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 14, height: 1.5, color: Colors.white70)),
                  const SizedBox(height: 18),
                  if (denied)
                    LaundryButton('去设置开启', _library.openSettings)
                  else
                    LaundryButton(
                        '重试', _camera.value.isStarting ? null : _camera.start),
                ]))));
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(fit: StackFit.expand, children: [
            MobileScanner(
                controller: _camera,
                onDetect: (capture) {
                  if (_paused ||
                      _reading ||
                      ModalRoute.of(context)?.isCurrent != true) {
                    return;
                  }
                  _read(_contents(capture));
                },
                errorBuilder: (_, error) => _blocked(error)),
            ValueListenableBuilder(
                valueListenable: _camera,
                builder: (_, state, __) => state.error != null
                    ? const SizedBox.shrink()
                    : const IgnorePointer(
                        child: CustomPaint(painter: _FramePainter()))),
            SafeArea(
                child: Column(children: [
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: SizedBox(
                      height: 56,
                      child: Stack(alignment: Alignment.center, children: [
                        Align(
                            alignment: Alignment.centerLeft,
                            child: IconButton(
                                tooltip: '返回',
                                style: IconButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    backgroundColor: Colors.white24),
                                onPressed: () => Navigator.pop(context),
                                icon: const Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    size: 18))),
                        Text(widget.title,
                            style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: Colors.white))
                      ]))),
              const Spacer(),
              ValueListenableBuilder(
                  valueListenable: _camera,
                  builder: (_, state, __) => Column(children: [
                        if (_reading || state.error == null)
                          Semantics(
                              liveRegion: true,
                              child: Text(
                                  _reading
                                      ? '正在识别照片…'
                                      : state.isStarting
                                          ? '正在打开相机…'
                                          : widget.waterOnly
                                              ? '请对准饮水机屏幕上的二维码'
                                              : _dryerOnly
                                                  ? '对准企鹅共享吹风机的二维码'
                                                  : '洗衣机、吹风机、饮水机的码都能扫',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      fontSize: 15,
                                      height: 1.4,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white))),
                        const SizedBox(height: 28),
                        Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              if (!widget.liveOnly)
                                _tool(Icons.photo_outlined, '相册', _album),
                              if (state.error == null)
                                _tool(
                                    Icons.flashlight_on_rounded, '手电筒', _light,
                                    on: state.torchState == TorchState.on),
                              if (!_dryerOnly && !widget.liveOnly)
                                _tool(Icons.keyboard_outlined, '输入编号', _type),
                            ]),
                      ])),
              const SizedBox(height: 28),
            ])),
          ])));
}

/// 取景框以外压暗，四角画白色折角。
class _FramePainter extends CustomPainter {
  const _FramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final side = (size.shortestSide * .66).clamp(180.0, 320.0);
    final frame = RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: Offset(size.width / 2, size.height * .42),
            width: side,
            height: side),
        const Radius.circular(24));
    canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addRRect(frame),
        Paint()..color = Colors.black54);
    final line = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const arm = 22.0, r = 24.0;
    for (final (x, y, dx, dy) in [
      (frame.left, frame.top, 1, 1),
      (frame.right, frame.top, -1, 1),
      (frame.right, frame.bottom, -1, -1),
      (frame.left, frame.bottom, 1, -1),
    ]) {
      canvas.drawPath(
          Path()
            ..moveTo(x, y + dy * (r + arm))
            ..lineTo(x, y + dy * r)
            ..quadraticBezierTo(x, y, x + dx * r, y)
            ..lineTo(x + dx * (r + arm), y),
          line);
    }
  }

  @override
  bool shouldRepaint(_FramePainter old) => false;
}

class _TypeCode extends StatefulWidget {
  const _TypeCode();
  @override
  State<_TypeCode> createState() => _TypeCodeState();
}

class _TypeCodeState extends State<_TypeCode> {
  String _input = '';
  String? _error;

  void _submit() {
    final code = recognizeDevice(_input);
    if (code != null) {
      Navigator.pop(context, code);
    } else {
      setState(() => _error = '编号是二维码里的 18 位数字，也可以粘贴完整链接');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final digits = RegExp(r'^\d+$').hasMatch(_input.trim());
    return LaundryPanelBody(
        '输入编号',
        '二维码扫不出来时用，也可以粘贴链接',
        [
          LaundryCard([
            TextField(
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                style: TextStyle(
                    fontSize: 20,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: t.textPrimary),
                decoration: InputDecoration(
                    hintText: '18 位编号或链接',
                    hintStyle: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w400,
                        color: t.textTertiary),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none),
                onChanged: (value) => setState(() {
                      _input = value;
                      _error = null;
                    })),
          ], padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4)),
          Transform.translate(
              offset: const Offset(0, -10),
              child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Semantics(
                      liveRegion: true,
                      child: Text(
                          _error ??
                              (digits ? '${_input.trim().length} / 18 位' : ''),
                          textAlign: _error == null ? TextAlign.end : null,
                          style: laundryNote(context, size: 13).copyWith(
                              color: _error == null ? null : t.error))))),
        ],
        footer: LaundryButton('查这台', _input.trim().isEmpty ? null : _submit));
  }
}
