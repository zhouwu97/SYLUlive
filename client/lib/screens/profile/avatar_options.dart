import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:shenliyuan/utils/app_feedback.dart';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../models/user.dart';
import '../../providers/auth_provider.dart';
import '../../providers/message_provider.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_dialog.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 换头像的底部菜单：相册、拍照，等级够时可选 GIF。「我」和编辑资料页共用。
void showAvatarOptions(BuildContext context) {
  final authProvider = context.read<AuthProvider>();
  final user = authProvider.user!;
  final epoch = authProvider.accountSessionEpoch;
  final minLevel = user.avatarAnimationMinLevel;
  final canUploadGif = minLevel > 0 && user.level >= minLevel;

  bool isCurrent() =>
      context.mounted && authProvider.accountSessionEpoch == epoch;

  Future<void> pickAndUpload(ImageSource source) async {
    Navigator.pop(context);
    final image = await ImagePicker().pickImage(source: source);
    if (image == null || !isCurrent()) return;

    final cropped = await ImageCropper().cropImage(
      sourcePath: image.path,
      aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
      maxWidth: 1024,
      maxHeight: 1024,
      compressQuality: 85,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: '裁剪头像',
          toolbarColor: Colors.black,
          toolbarWidgetColor: Colors.white,
          statusBarLight: false,
          backgroundColor: Colors.black,
          initAspectRatio: CropAspectRatioPreset.square,
          lockAspectRatio: true,
        ),
        IOSUiSettings(
          title: '裁剪头像',
          aspectRatioLockEnabled: true,
          resetButtonHidden: true,
        ),
      ],
    );

    if (cropped == null || !isCurrent()) return;

    final avatarBytes = await cropped.readAsBytes();
    if (avatarBytes.length > 10 * 1024 * 1024) {
      if (context.mounted) {
        AppFeedback.error('头像大小不能超过 10MB', context: context);
      }
      return;
    }

    if (!isCurrent()) return;
    final result = await authProvider.updateAvatar(avatarBytes);
    if (context.mounted && isCurrent()) _reportAvatarUpdate(context, result);
  }

  Future<void> pickGif() async {
    Navigator.pop(context);
    final Uint8List bytes;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['gif'],
        withData: kIsWeb,
      );
      if (result == null || !context.mounted || !isCurrent()) return;
      if (result.files.single.size > 3 * 1024 * 1024) {
        _reportAvatarUpdate(context, AuthResult.failure('GIF 头像不能超过 3 MiB'));
        return;
      }
      bytes = await result.xFiles.single.readAsBytes();
    } catch (_) {
      if (context.mounted && isCurrent()) {
        _reportAvatarUpdate(context, AuthResult.failure('读取 GIF 失败，请重新选择'));
      }
      return;
    }
    if (!context.mounted || !isCurrent()) return;
    if (!_canPreviewAvatarGif(bytes)) {
      _reportAvatarUpdate(context, AuthResult.failure('请选择最长边不超过 512 像素的 GIF'));
      return;
    }
    final saved = await showAppDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AnimatedAvatarPreview(
        bytes: bytes,
        save: () => isCurrent()
            ? authProvider.updateAvatar(bytes, animated: true)
            : Future.value(AuthResult.failure('账号已切换，请重新选择头像')),
      ),
    );
    if (saved == true && context.mounted && isCurrent()) {
      _reportAvatarUpdate(context, AuthResult.success());
    }
  }

  showAppModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (context) => AppCardSurface(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(AppIcons.image),
            title: const Text('从相册选择'),
            onTap: () => pickAndUpload(ImageSource.gallery),
          ),
          ListTile(
            leading: const Icon(AppIcons.camera),
            title: const Text('拍照'),
            onTap: () => pickAndUpload(ImageSource.camera),
          ),
          if (minLevel > 0)
            ListTile(
              leading: Icon(
                  canUploadGif ? AppIcons.gif : AppIcons.lock),
              title: const Text('动态头像'),
              subtitle: Text(canUploadGif
                  ? 'GIF · 3 MiB · 最长边 512 像素 · 最多 60 帧'
                  : 'Lv.$minLevel 解锁 · ${user.exp}/${User.userLevelThresholds[minLevel - 1]} 经验'),
              enabled: canUploadGif,
              onTap: canUploadGif ? pickGif : null,
            ),
        ],
      ),
    ),
  );
}

void _reportAvatarUpdate(BuildContext context, AuthResult result) {
  if (result.success) {
    context.read<MessageProvider>().loadConversations(silent: true);
  }
  (result.success ? AppFeedback.success : AppFeedback.error)(
        result.success ? '头像更新成功' : (result.errorMessage ?? '头像更新失败'), context: context);
}

bool _canPreviewAvatarGif(Uint8List bytes) {
  if (bytes.length < 10) return false;
  final signature = String.fromCharCodes(bytes.take(6));
  if (signature != 'GIF87a' && signature != 'GIF89a') return false;
  final width = bytes[6] | (bytes[7] << 8);
  final height = bytes[8] | (bytes[9] << 8);
  return width > 0 && width <= 512 && height > 0 && height <= 512;
}

class _AnimatedAvatarPreview extends StatefulWidget {
  const _AnimatedAvatarPreview({required this.bytes, required this.save});

  final Uint8List bytes;
  final Future<AuthResult> Function() save;

  @override
  State<_AnimatedAvatarPreview> createState() => _AnimatedAvatarPreviewState();
}

class _AnimatedAvatarPreviewState extends State<_AnimatedAvatarPreview> {
  bool _ready = false;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await widget.save();
    if (!mounted) return;
    if (result.success) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _saving = false;
      _error = result.errorMessage ?? '头像更新失败，请重试';
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: AppAlertDialog(
        title: const Text('预览动态头像'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipOval(
              child: Image.memory(
                widget.bytes,
                width: 112,
                height: 112,
                fit: BoxFit.cover,
                semanticLabel: '动态头像预览',
                errorBuilder: (_, __, ___) => const Text('GIF 无法预览，请重新选择'),
                frameBuilder: (_, child, frame, synchronous) {
                  if (frame == null && !synchronous) {
                    return const SizedBox.square(
                      dimension: 112,
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (!_ready) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && !_ready) setState(() => _ready = true);
                    });
                  }
                  return child;
                },
              ),
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(error,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _ready && !_saving ? _save : null,
            child: Text(_saving ? '保存中…' : '保存头像'),
          ),
        ],
      ),
    );
  }
}
