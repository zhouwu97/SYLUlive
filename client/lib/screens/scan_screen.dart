import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../features/academic_transfer/academic_transfer_payload.dart';
import '../features/agent/agent_photo_picker.dart' show SystemPhotoLibrary;
import '../features/dorm_devices/dorm_devices_screen.dart';
import '../features/dorm_devices/dorm_platform.dart';
import '../features/dorm_devices/laundry_widgets.dart';
import '../providers/auth_provider.dart';
import '../utils/app_feedback.dart';
import '../widgets/app_dialog.dart';
import 'academic_transfer/academic_transfer_screen.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 宿舍页复用已有设备会话，课表页复用原核对流程。其他入口按识别结果打开业务页。
class ScanScreen extends StatefulWidget {
  const ScanScreen({
    super.key,
    this.onDevice,
    this.onTransfer,
    this.onUnknown,
    this.deviceOnly,
    this.liveOnly = false,
    this.title = '扫一扫',
  });

  final ValueChanged<DormCode>? onDevice;
  final ValueChanged<AcademicTransferLink>? onTransfer;
  final Future<void> Function(BuildContext, String)? onUnknown;
  final DormDevice? deviceOnly;
  final bool liveOnly;
  final String title;

  static bool _active = false;

  static void open(NavigatorState navigator) {
    if (_active) return;
    navigator.push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'scan'),
      builder: (_) => const ScanScreen(),
    ));
  }

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  static const _library = SystemPhotoLibrary();
  final _camera = MobileScannerController(
      formats: const [BarcodeFormat.qrCode],
      // Android 先按内容去重再过滤取景框，不能丢掉从框外移入的同一张码。
      detectionSpeed: DetectionSpeed.normal);
  // 同一帧持续出现时只提示一次。多码移出后重新处理留下的码。
  (String, bool)? _unknown;
  bool _done = false, _reading = false, _busy = false, _paused = false;
  late final int? _epoch;

  @override
  void initState() {
    super.initState();
    ScanScreen._active = true;
    _epoch = context.read<AuthProvider?>()?.accountSessionEpoch;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 系统授权弹窗也会切换生命周期，不能重启正在等待授权的相机。
    if (_done || _busy || _camera.value.isStarting) return;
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
    ScanScreen._active = false;
    WidgetsBinding.instance.removeObserver(this);
    _camera.dispose();
    super.dispose();
  }

  bool get _current => !_done && ModalRoute.of(context)?.isCurrent == true;

  String get _hint => switch (widget.deviceOnly) {
        DormDevice.water => '请对准饮水机屏幕上的二维码',
        DormDevice.dryer => '对准企鹅共享吹风机的二维码',
        DormDevice.washer => '请对准要登记的洗衣机二维码',
        null => '支持洗衣机、吹风机和课表同步码',
      };

  Future<void> _read(BarcodeCapture capture) async {
    if (!mounted || !_current || _paused) return;
    final contents = capture.barcodes
        .where((code) => code.format == BarcodeFormat.qrCode)
        .map((code) => code.rawValue?.trim() ?? '')
        .where((text) => text.isNotEmpty)
        .toSet();
    if (contents.isEmpty) return;

    final raw = contents.first;
    final multiple = contents.length > 1;
    final unhandled = (raw, multiple);
    if (unhandled == _unknown) return;
    if (multiple) {
      _unknown = unhandled;
      await showAppDialog<void>(
          context: context,
          builder: (context) => AppAlertDialog(
                title: const Text('扫到了多个二维码'),
                content: const Text('请只对准要使用的二维码'),
                actions: [
                  FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('继续扫码'))
                ],
              ));
      return;
    }
    final link = AcademicTransferLink.tryParse(raw);
    if (link != null && widget.deviceOnly == null) {
      return _finish(transfer: link);
    }
    final device = recognizeDevice(raw);
    if (device != null &&
        (widget.deviceOnly == null
            ? device.device != DormDevice.water
            : device.device == widget.deviceOnly)) {
      return _finish(device: device);
    }
    _unknown = unhandled;
    // 同步码（含已损坏的网页链接）不能进入机身码反馈。
    if (device == null &&
        link == null &&
        widget.onUnknown != null &&
        Uri.tryParse(raw)?.path != '/web/app-scan') {
      await widget.onUnknown!(context, raw);
      return;
    }
    AppFeedback.info(widget.deviceOnly == null ? '暂不支持这个二维码，请重新扫码' : _hint,
        context: context);
  }

  void _finish({DormCode? device, AcademicTransferLink? transfer}) {
    if (!mounted || !_current) return;
    final auth = context.read<AuthProvider?>();
    _done = true;
    if (_epoch != auth?.accountSessionEpoch) {
      AppFeedback.info('账号已切换，请重新扫码', context: context);
      Navigator.of(context).maybePop();
      return;
    }
    HapticFeedback.mediumImpact();
    if (device != null) {
      if (widget.onDevice != null) return widget.onDevice!(device);
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
          builder: (_) => DormDevicesScreen(scanned: (device, _epoch))));
      return;
    }
    if (auth == null || !auth.isLoggedIn) {
      AppFeedback.info('请用网页上的账号登录后重新扫码', context: context);
      Navigator.of(context).pushReplacementNamed('/login');
      return;
    }
    if (widget.onTransfer != null) return widget.onTransfer!(transfer!);
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => AcademicTransferScreen(
            dio: auth.dio, initialLink: transfer, scanEpoch: _epoch)));
  }

  Future<void> _album() async {
    if (_busy) return;
    _busy = true;
    final running = _camera.value.isRunning;
    try {
      if (running) await _camera.stop();
      if (!mounted || !_current) return;
      final image = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (image == null || !mounted || !_current) return;
      setState(() => _reading = true);
      final capture = await _camera
          .analyzeImage(image.path, formats: const [BarcodeFormat.qrCode]);
      if (!mounted || !_current) return;
      if (capture == null || capture.barcodes.isEmpty) {
        AppFeedback.info('图片里没有识别到二维码，请换一张', context: context);
        return;
      }
      _unknown = null;
      await _read(capture);
    } on Exception {
      if (mounted && _current) {
        AppFeedback.info('无法识别这张照片，请重新选择', context: context);
      }
    } finally {
      _busy = false;
      if (mounted) setState(() => _reading = false);
      if (mounted && _current && running) _camera.start();
    }
  }

  Future<void> _pasteLink() async {
    if (_busy) return;
    _busy = true;
    final running = _camera.value.isRunning;
    try {
      if (running) await _camera.stop();
      if (!mounted || !_current) return;
      String input = '';
      String? error;
      final link = await showAppDialog<AcademicTransferLink>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(builder: (context, update) {
          void submit() {
            final parsed = AcademicTransferLink.tryParse(input);
            if (parsed == null) {
              update(() => error = '请粘贴网页「手机 App 扫码同步」中复制的完整链接。');
            } else {
              Navigator.of(dialogContext).pop(parsed);
            }
          }

          return AppAlertDialog(
            title: const Text('粘贴同步链接'),
            content: TextField(
              autofocus: true,
              maxLines: 3,
              minLines: 2,
              onChanged: (value) => input = value,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                  labelText: '网页同步链接', errorText: error, errorMaxLines: 3),
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('取消')),
              FilledButton(onPressed: submit, child: const Text('核对同步资料')),
            ],
          );
        }),
      );
      if (link != null) _finish(transfer: link);
    } finally {
      _busy = false;
      if (mounted && _current && running) _camera.start();
    }
  }

  Future<void> _light() async {
    if (_camera.value.torchState == TorchState.unavailable) {
      AppFeedback.info('这台手机没有手电筒', context: context);
      return;
    }
    try {
      await _camera.toggleTorch();
    } on Exception {
      if (mounted) AppFeedback.info('手电筒切换失败，请重试', context: context);
    }
  }

  Widget _tool(IconData icon, String label, VoidCallback press,
          {bool on = false}) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
            tooltip: label,
            onPressed: _busy ? null : press,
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
                padding: const EdgeInsets.fromLTRB(32, 60, 32, 128),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(denied ? '没有相机权限' : '相机打不开',
                      style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: Colors.white)),
                  const SizedBox(height: 6),
                  Text(
                      widget.liveOnly
                          ? '请开启相机权限后重新扫码'
                          : widget.onTransfer != null
                              ? '也可以从相册选择二维码，或点右上角粘贴同步链接'
                              : '也可以从相册选择二维码照片',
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
          resizeToAvoidBottomInset: false,
          body: LayoutBuilder(builder: (context, constraints) {
            final size = constraints.biggest;
            final side = (size.shortestSide * .66).clamp(160.0, 320.0);
            final window = Rect.fromCenter(
                center: Offset(size.width / 2, size.height * .42),
                width: side,
                height: side);
            return Stack(fit: StackFit.expand, children: [
              MobileScanner(
                  controller: _camera,
                  scanWindow: window,
                  onDetect: (capture) {
                    if (!_busy) _read(capture);
                  },
                  errorBuilder: (_, error) => _blocked(error)),
              ValueListenableBuilder(
                  valueListenable: _camera,
                  builder: (_, state, __) => state.error != null
                      ? const SizedBox.shrink()
                      : IgnorePointer(
                          child: CustomPaint(painter: _FramePainter(window)))),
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
                                      AppIcons.back,
                                      size: 18))),
                          if (widget.onTransfer != null)
                            Align(
                                alignment: Alignment.centerRight,
                                child: IconButton(
                                    tooltip: '粘贴同步链接',
                                    color: Colors.white,
                                    onPressed: _pasteLink,
                                    icon: const Icon(AppIcons.link))),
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
                                            : _hint,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 15,
                                        height: 1.4,
                                        fontWeight: FontWeight.w500,
                                        color: Colors.white))),
                          const SizedBox(height: 28),
                          Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (!widget.liveOnly)
                                  _tool(AppIcons.image, '相册', _album),
                                if (!widget.liveOnly && state.error == null)
                                  const SizedBox(width: 64),
                                if (state.error == null)
                                  _tool(AppIcons.bolt, '手电筒',
                                      _light,
                                      on: state.torchState == TorchState.on),
                              ]),
                        ])),
                const SizedBox(height: 28),
              ])),
            ]);
          })));
}

/// 取景框以外压暗，四角画白色折角。
class _FramePainter extends CustomPainter {
  const _FramePainter(this.window);
  final Rect window;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = RRect.fromRectAndRadius(window, const Radius.circular(24));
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
  bool shouldRepaint(_FramePainter old) => old.window != window;
}
