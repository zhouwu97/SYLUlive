import 'package:shenliyuan/utils/app_feedback.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../config/api_constants.dart';
import '../../features/competition/competition_repository.dart';
import '../../models/user.dart';
import '../../providers/auth_provider.dart';
import '../../services/profile_edit_service.dart';
import '../../services/publish_session_scope.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_page_background.dart';
import '../../widgets/cached_avatar.dart';
import '../../widgets/competition/competition_page_scaffold.dart';
import '../../widgets/profile_background_image.dart';
import '../../widgets/settings/campus_segmented_control.dart';
import '../../widgets/settings/settings_field.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import '../competition/competition_award_screen.dart';
import 'avatar_options.dart';
import '../../widgets/fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 编辑资料：头像、昵称、性别、主页背景图和竞赛经历。
class EditProfileScreen extends StatefulWidget {
  final User user;
  final Future<void> Function() onSaved;

  const EditProfileScreen({
    super.key,
    required this.user,
    required this.onSaved,
  });

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late TextEditingController _nicknameController;
  late String _selectedGender;
  bool _isSaving = false;
  late final PublishSessionScope _editingSession;

  @override
  void initState() {
    super.initState();
    _nicknameController = TextEditingController(text: widget.user.nickname);
    _editingSession = PublishSessionScope(
        accountId: widget.user.id,
        accountSessionEpoch: context.read<AuthProvider>().accountSessionEpoch);
    _selectedGender = switch (widget.user.gender) {
      'male' || 'female' => widget.user.gender,
      _ => '',
    };
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    super.dispose();
  }

  Future<void> _pickAndUploadBackground() async {
    final auth = context.read<AuthProvider>();
    if (!_canEdit(auth)) return;
    final session = _editingSession;
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null ||
        !mounted ||
        !session.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
      return;
    }

    final cropped = await ImageCropper().cropImage(
      sourcePath: picked.path,
      maxWidth: 1920,
      maxHeight: 1920,
      compressQuality: 85,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: '调整背景图',
          toolbarColor: Colors.black,
          toolbarWidgetColor: Colors.white,
          statusBarLight: false,
          backgroundColor: Colors.black,
          lockAspectRatio: false,
        ),
        IOSUiSettings(
          title: '调整背景图',
          aspectRatioLockEnabled: false,
          resetAspectRatioEnabled: true,
        ),
      ],
    );

    if (cropped == null) return;

    if (!mounted ||
        !session.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
      return;
    }

    try {
      setState(() => _isSaving = true);
      final croppedBytes = await cropped.readAsBytes();
      session.ensure(
          userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);
      final service = ProfileEditService(auth.dio);
      final url = await service.uploadBackground(croppedBytes, session);
      session.ensure(
          userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);
      if (url != null) {
        final response = await service.saveBackground(url, session);
        session.ensure(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);

        await auth.applyProfileResponse(
          Map<String, dynamic>.from(response.data),
          request: response.requestOptions,
        );
        session.ensure(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);
        await widget.onSaved();
        if (mounted &&
            session.owns(
                userId: auth.user?.id,
                sessionEpoch: auth.accountSessionEpoch)) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('背景更换成功')));
        }
      } else {
        debugPrint('上传失败：响应中没有图片地址');
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(
            const SnackBar(content: Text('背景图上传失败，请稍后重试')),
          );
        }
      }
    } on DioException catch (e) {
      debugPrint(
        '背景上传 DioException: type=${e.type}, status=${e.response?.statusCode}',
      );
      if (mounted &&
          session.owns(
              userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(
          const SnackBar(content: Text('背景图上传失败，请稍后重试')),
        );
      }
    } catch (e) {
      debugPrint('背景上传异常: ${e.runtimeType}');
      if (mounted &&
          session.owns(
              userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(
          const SnackBar(content: Text('背景图上传失败，请稍后重试')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _saveProfile() async {
    final newNickname = _nicknameController.text.trim();
    if (newNickname.isEmpty) return;
    final auth = context.read<AuthProvider>();
    if (!_canEdit(auth)) return;
    final session = _editingSession;

    setState(() => _isSaving = true);
    try {
      final response = await ProfileEditService(auth.dio).saveProfile(
        nickname: newNickname,
        gender: _selectedGender,
        session: session,
      );
      session.ensure(
          userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);

      await auth.applyProfileResponse(
        Map<String, dynamic>.from(response.data),
        request: response.requestOptions,
      );
      session.ensure(
          userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);
      await widget.onSaved();
      if (mounted &&
          session.owns(
              userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
        Navigator.pop(context);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('资料已保存')));
      }
    } catch (e) {
      if (mounted &&
          session.owns(
              userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  bool _canEdit(AuthProvider auth) {
    if (auth.isLoggedIn &&
        _editingSession.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
      return true;
    }
    AppFeedback.info('登录状态已变化，请关闭后重新编辑资料', context: context);
    return false;
  }

  void _openCompetitionAwards() {
    final auth = context.read<AuthProvider>();
    final accountId = auth.user?.id;
    if (accountId == null || !_canEdit(auth)) return;
    final repository =
        CompetitionRepository(auth.dio, accessSession: _editingSession);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: competitionSessionBuilder(
          _editingSession,
          (_) => CompetitionAwardScreen(
              repository: repository, accountKey: accountId),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final current = context.watch<AuthProvider>().user;
    final user = current?.id == widget.user.id ? current! : widget.user;
    final pageColor = AppPageBackground.color(context, tokens.background);
    final fieldStyle = TextStyle(fontSize: 16, color: tokens.textPrimary);

    return Scaffold(
      key: const ValueKey('edit-profile-surface'),
      backgroundColor: pageColor,
      appBar: FadingAppBar(child: AppBar(
        title: const Text('编辑资料'),
        centerTitle: true,
        backgroundColor: pageColor,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
      )),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                    children: [
                      Center(
                        child: CachedAvatar(
                          radius: 48,
                          imageUrl: user.avatar.isEmpty
                              ? null
                              : ApiConstants.fullUrl(user.avatar),
                          animationUrl: user.avatarAnimationUrl,
                          fallbackText: user.nickname,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Center(
                        child: FilledButton(
                          onPressed: _isSaving
                              ? null
                              : () {
                                  if (_canEdit(context.read<AuthProvider>())) {
                                    showAvatarOptions(context);
                                  }
                                },
                          style: FilledButton.styleFrom(
                            backgroundColor: tokens.primaryContainer,
                            foregroundColor: tokens.onPrimaryContainer,
                            minimumSize: const Size(0, 36),
                            shape: const StadiumBorder(),
                          ),
                          child: const Text('换头像'),
                        ),
                      ),
                      const SizedBox(height: 20),
                      SettingsSection(
                        children: [
                          SettingsField(
                            label: '昵称',
                            child: TextField(
                              controller: _nicknameController,
                              style: fieldStyle,
                              decoration: SettingsField.inputDecoration,
                            ),
                          ),
                          SettingsField(
                            label: '性别',
                            child: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: CampusSegmentedControl<String>(
                                items: const [
                                  CampusSegmentItem(value: 'male', label: '男生'),
                                  CampusSegmentItem(
                                      value: 'female', label: '女生'),
                                  CampusSegmentItem(value: '', label: '保密'),
                                ],
                                selectedValue: _selectedGender,
                                onSelectionChanged: (value) =>
                                    setState(() => _selectedGender = value),
                              ),
                            ),
                          ),
                        ],
                      ),
                      _buildBackgroundEntry(context, user),
                      const SizedBox(height: 14),
                      // 竞赛经历是私有档案入口，不在公开主页直接展示。
                      SettingsSection(
                        children: [
                          SettingsTile(
                            key: const Key('profile-competition-award-entry'),
                            title: '竞赛经历',
                            onTap: _isSaving ? null : _openCompetitionAwards,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton(
                      onPressed: _isSaving ? null : _saveProfile,
                      style:
                          FilledButton.styleFrom(shape: const StadiumBorder()),
                      child: _isSaving
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('保存', style: TextStyle(fontSize: 16)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 直接展示当前背景图，点按更换。
  Widget _buildBackgroundEntry(BuildContext context, User user) {
    final radius = BorderRadius.circular(AppShape.of(context).lg);
    return Semantics(
      button: true,
      child: ClipRRect(
        borderRadius: radius,
        child: SizedBox(
          height: 130,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ProfileBackgroundImage(user: user),
              // theme: fixed — 照片上的固定遮罩和白字
              Material(
                color: const Color(0x59000000),
                child: InkWell(
                  onTap: _isSaving ? null : _pickAndUploadBackground,
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(AppIcons.imageAdd,
                          size: 20, color: Colors.white),
                      SizedBox(width: 6),
                      Text(
                        '更改主页背景图',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
