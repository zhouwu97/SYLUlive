import 'package:shenliyuan/widgets/app_dialog.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../widgets/app_page_background.dart';
import '../../config/market_contact_type.dart';
import '../../models/post.dart';
import '../../models/publish_image_item.dart';
import '../../providers/auth_provider.dart';
import '../../providers/theme_provider.dart';
import '../../features/academic/application/academic_session_controller.dart';
import '../../features/campus_cats/cat_sighting_map_screen.dart';
import '../../providers/post_provider.dart';
import '../../services/publish_session_scope.dart';
import '../../services/publish_image_upload_queue.dart';
import '../../utils/app_feedback.dart';
import 'market_publish_eligibility.dart';
import 'exposure_publish_form.dart';
import 'widgets/publish_bottom_bar.dart';
import 'widgets/publish_image_grid.dart';
import 'widgets/publish_image_picker.dart';
import 'widgets/publish_type_selector.dart';
import '../../widgets/app_card.dart';

/// Full-screen marketplace publish form (boardId == 2).
class MarketPublishForm extends StatefulWidget {
  final String? defaultPostType;
  final Post? editingPost;
  final List<String>? allowedPostTypes;

  const MarketPublishForm({
    super.key,
    this.defaultPostType,
    this.editingPost,
    this.allowedPostTypes,
  });

  @override
  State<MarketPublishForm> createState() => _MarketPublishFormState();
}

enum _PublishField { type, title, price, content, contact, image }

/// 用户已确认取消本次发布：进行中的提交在下一个异步边界停下，不再发写请求。
final class _PublishAbandoned implements Exception {
  const _PublishAbandoned();
}

class _MarketPublishFormState extends State<MarketPublishForm>
    with SingleTickerProviderStateMixin, PublishImagePickerMixin {
  static const _maxImages = 9;
  static const _maxDescriptionLength = 500;
  static const _marketAccent = Color(0xFFFF7A45);
  static const _marketPageBg = Color(0xFFFFFAF4);
  static const _marketMutedText = Color(0xFF747B82);
  static const _marketFormFontSize = 17.0;

  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _contentController = TextEditingController();
  final _priceController = TextEditingController();
  final _contactController = TextEditingController();
  final _durationController = TextEditingController(text: '168');
  final _placeController = TextEditingController();
  DateTime? _incidentAt;
  String _campusArea = '';
  String _chosenAreaName = '';
  String? _incidentError;
  late final AnimationController _shakeController;
  String _postType = '';
  String _contactType = '';
  bool _isLoading = false;
  bool _checkingEligibility = false;
  bool _isWritingPost = false;
  Set<_PublishField> _attentionFields = {};
  int _attentionPulse = 0;
  // C-2 统一图片列表（existing + local 混合，顺序即发布顺序）。
  final List<PublishImageItem> _images = [];
  int _localImageSeq = 0;

  String _nextLocalImageId() {
    _localImageSeq++;
    return 'local-${DateTime.now().millisecondsSinceEpoch}-$_localImageSeq';
  }

  final Set<String> _selectedMarketTags = {};

  bool _hasTriedSubmit = false;
  bool _skipDraftGuard = false;

  bool get _hasDraft {
    // 发布进行中**不能**按"没有草稿"处理：旧实现在这里返回 false，
    // 返回按钮于是无声离开页面，后台的旧流程还会继续提交。
    if (_skipDraftGuard) return false;

    final hasText = _titleController.text.trim().isNotEmpty ||
        _contentController.text.trim().isNotEmpty ||
        _priceController.text.trim().isNotEmpty ||
        _contactController.text.trim().isNotEmpty ||
        _contactType.isNotEmpty;

    final hasMediaOrTags =
        _images.any((e) => e.source == PublishImageSource.local) ||
            _selectedMarketTags.isNotEmpty ||
            _images.length != (widget.editingPost?.images.length ?? 0);

    if (!_isEditing) {
      return hasText || hasMediaOrTags || _incidentAt != null ||
          _placeController.text.trim().isNotEmpty ||
          (_postType == 'proxy' && _durationController.text != '168');
    }

    final p = widget.editingPost!;
    return _postType != p.postType ||
        _incidentAt != p.lostFoundAt ||
        _campusArea != p.lostFoundArea ||
        _placeController.text != p.lostFoundPlace ||
        _titleController.text != p.title ||
        _contentController.text != p.content ||
        _priceController.text != p.price.toString() ||
        _contactType != p.contactType ||
        _contactController.text != p.contact ||
        _images.any((e) => e.source == PublishImageSource.local) ||
        _images.length != p.images.length ||
        _selectedMarketTags.join('|') != p.marketTags.join('|');
  }

  /// 发布流程被打断的标志：用户确认取消后，进行中的提交在下一个异步边界停下。
  bool _publishAbandoned = false;

  Future<void> _maybePop() async {
    if (_isLoading || _checkingEligibility) {
      // 发布进行中，返回等于取消这次发布。必须让用户明确选择，
      // 不能因为 [_hasDraft] 被判成 false 就无声离开、让旧流程继续提交。
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (_) => AppAlertDialog(
          title: const Text('取消本次发布？'),
          content: const Text('发布正在进行中，返回会取消这次提交。已经上传的图片不会发布。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('继续发布'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('取消发布'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        _publishAbandoned = true;
        _skipDraftGuard = true;
        Navigator.of(context).pop();
      }
      return;
    }
    if (!_hasDraft) {
      Navigator.of(context).pop();
      return;
    }

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (_) => AppAlertDialog(
        title: const Text('放弃编辑？'),
        content: const Text('当前填写的内容还没有发布，返回后会丢失。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('放弃'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      _skipDraftGuard = true;
      Navigator.of(context).pop();
    }
  }

  /// 描述快捷标签 → 图标。新增标签时在此同步登记图标。
  static const Map<String, IconData> _marketTagIcons = {
    '自提': Icons.shopping_bag_outlined,
    '可送宿舍楼下': Icons.delivery_dining,
    '可小刀': Icons.local_offer_outlined,
    '急出': Icons.bolt_rounded,
    '可上门': Icons.directions_walk,
    '长期求': Icons.schedule,
    '急需': Icons.bolt_rounded,
    '可面交': Icons.place_outlined,
    '有酬谢': Icons.redeem,
    '急寻': Icons.bolt_rounded,
    '待认领': Icons.inventory_2_outlined,
    '已交宿管': Icons.home_work_outlined,
    '可跑腿': Icons.directions_run,
    '当日完成': Icons.today,
    '可议价': Icons.local_offer_outlined,
  };

  /// 按发布类型给出贴题的描述快捷标签。
  List<String> get _availableMarketTags {
    switch (_postType) {
      case 'sell':
        return ['自提', '可送宿舍楼下', '可小刀', '急出'];
      case 'buy':
        return ['自提', '可上门', '长期求', '急需'];
      case 'lost':
        return ['急寻', '有酬谢', '可面交'];
      case 'found':
        return ['待认领', '已交宿管', '可面交'];
      case 'proxy':
        return ['可跑腿', '当日完成', '可议价'];
      default:
        return const [];
    }
  }

  // ---------------------------------------------------------------------------
  // PublishImagePickerMixin abstract impl
  // ---------------------------------------------------------------------------

  @override
  void onImageAdded(XFile image) {
    if (!mounted || !canAddMoreImages) return;
    setState(() => _images.add(PublishImageItem.local(image, _nextLocalImageId())));
    _preuploadImages(retryId: _images.last.id);
  }

  // ---- 统一图片操作 ----

  void _removeImage(String id) {
    if (_isWritingPost) return;
    for (final item in _images.where((e) => e.id == id)) {
      _imageUploads?.remove(item);
    }
    setState(() => _images.removeWhere((e) => e.id == id));
  }

  void _moveImage(String draggedId, String targetId) {
    if (_isLoading) return;
    reorderImages(_images, draggedId, targetId);
    setState(() {});
  }

  PublishImageUploadQueue? _imageUploads;
  PublishSessionScope? _imageUploadScope;
  UploadImageResult? _lastUploadError;

  PublishImageUploadQueue _queueFor(AuthProvider auth, PublishSessionScope scope) {
    _imageUploadScope?.ensure(
      userId: auth.user?.id,
      sessionEpoch: auth.accountSessionEpoch,
    );
    _ensurePublishSession(auth, scope);
    _imageUploadScope ??= scope;
    return _imageUploads ??= PublishImageUploadQueue(
      isActive: (item) =>
          _ownsPublishSession(auth, scope) && _images.contains(item),
      upload: (item, cancelToken) async {
        _ensurePublishSession(auth, scope);
        final result = await context.read<PostProvider>().uploadImage(
          item.localFile!,
          session: scope,
          cancelToken: cancelToken,
          onProgress: (sent, total) {
            if (total > 0 && _ownsPublishSession(auth, scope) &&
                _images.contains(item)) {
              item.progress = sent / total;
              setState(() {});
            }
          },
        );
        _ensurePublishSession(auth, scope);
        return result;
      },
      onStateChanged: () {
        if (_ownsPublishSession(auth, scope)) setState(() {});
      },
    );
  }

  void _preuploadImages({String? retryId}) {
    final auth = context.read<AuthProvider>();
    final accountId = auth.user?.id;
    if (accountId == null || accountId <= 0) return;
    final scope = PublishSessionScope(
      accountId: accountId,
      accountSessionEpoch: auth.accountSessionEpoch,
    );
    try {
      final queue = _queueFor(auth, scope);
      for (final item in _images) {
        if (retryId == null || item.id == retryId) {
          queue.enqueue(item, retry: retryId != null);
        }
      }
    } on PublishSessionChanged {
      AppFeedback.error('登录状态已变化，请重新打开发布页', context: context);
    }
  }

  Future<bool> _uploadLocalImages({
    required AuthProvider auth,
    required PublishSessionScope scope,
  }) async {
    final success = await _queueFor(auth, scope).uploadAll(_images);
    _ensurePublishSession(auth, scope);
    _lastUploadError = null;
    for (final item in _images) {
      _lastUploadError ??= item.uploadError;
    }
    return success;
  }

  /// 本机是否已连接教务，云端教务配置仍由账号状态决定。
  ///
  /// 发布表单也可能在没有教务模块的宿主里打开，所以这里必须容错，
  /// 不能因为取不到控制器就把发布拦死。
  bool _hasLocalAcademicConnection() {
    try {
      return context.read<AcademicSessionController>().hasBoundIdentity;
    } on ProviderNotFoundException {
      return false;
    }
  }

  /// 本次发布是否仍属于发起它的那个账号会话。
  bool _ownsPublishSession(AuthProvider auth, PublishSessionScope scope) {
    return !_publishAbandoned &&
        mounted &&
        scope.owns(
          userId: auth.user?.id,
          sessionEpoch: auth.accountSessionEpoch,
        );
  }

  /// 确认可以继续发出写请求；否则中断本次发布。
  ///
  /// 离开页面（取消）和切换账号都会让旧流程停下：前者还没有提交任何帖子，
  /// 后者不能以新账号的身份上传图片或写入帖子。
  void _ensurePublishSession(AuthProvider auth, PublishSessionScope scope) {
    if (!_ownsPublishSession(auth, scope)) {
      throw _publishAbandoned || !mounted
          ? const _PublishAbandoned()
          : const PublishSessionChanged();
    }
  }

  /// 点击失败项立即重试，成功项继续复用。
  void _retryImage(String id) {
    if (_isLoading) return;
    _preuploadImages(retryId: id);
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  bool get _isEditing => widget.editingPost != null;

  int get _totalImageCount => _images.length;

  @override
  bool get canAddMoreImages =>
      !_isLoading && _totalImageCount < _maxImages;

  @override
  int get remainingImageSlots => _maxImages - _totalImageCount;

  bool get _showsPriceField => _postType != 'lost' && _postType != 'found';

  bool get _showsTitleField => _postType != 'exposure';

  bool get _isLostOrFound => _postType == 'lost' || _postType == 'found';

  bool get _requiresImage => _postType != 'exposure';

  bool get _showImageRequiredError =>
      _hasTriedSubmit && _requiresImage && _images.isEmpty;

  String get _imageSectionLabel {
    if (!_requiresImage) return '证据图片（选填）';
    return _isLostOrFound ? '物品图片（至少 1 张）' : '商品图片（至少 1 张）';
  }

  String get _pageTitle {
    if (_isEditing) return '编辑帖子';
    switch (_postType) {
      case 'sell':
        return '发布出售';
      case 'buy':
        return '发布求购';
      case 'lost':
        return '发布失物';
      case 'found':
        return '发布招领';
      case 'proxy':
        return '发布办事';
      case 'exposure':
        return '曝光骗子';
      default:
        return '发布商品';
    }
  }

  String get _bottomBarLabel {
    if (_isEditing) return '保存修改';
    switch (_postType) {
      case 'sell':
        return '发布出售';
      case 'buy':
        return '发布求购';
      case 'lost':
        return '发布失物';
      case 'found':
        return '发布招领';
      case 'proxy':
        return '发布办事';
      case 'exposure':
        return '提交曝光';
      default:
        return '发布';
    }
  }

  String get _titleLabel {
    if (_postType == 'proxy') return '办事标题';
    return _isLostOrFound ? '物品名称' : '商品名称';
  }

  String get _priceLabel {
    switch (_postType) {
      case 'sell':
        return '出售价格';
      case 'buy':
        return '求购预算';
      case 'proxy':
        return '办事预算';
      default:
        return '价格';
    }
  }

  String get _contentHint {
    switch (_postType) {
      case 'exposure':
        return '详细描述被骗经过，上传截图证据...';
      case 'lost':
        return '写明丢失时间、地点和物品特征，证件号码请遮盖。';
      case 'found':
        return '写明拾到的时间、地点和领取方式。留一个特征供认领时核对。';
      case 'proxy':
        return '描述要办的事情、时间地点、预算和具体要求...';
      default:
        return '描述物品成色、使用情况、瑕疵、配件和交易要求……';
    }
  }

  // ---------------------------------------------------------------------------
  // Price formatter
  // ---------------------------------------------------------------------------

  static final _priceFormatter = TextInputFormatter.withFunction(
    (oldValue, newValue) {
      final valid = RegExp(r'^\d{0,8}(\.\d{0,2})?$').hasMatch(newValue.text);
      return valid ? newValue : oldValue;
    },
  );

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    final post = widget.editingPost;
    if (post != null) {
      _titleController.text = post.title;
      _contentController.text = post.content;
      _priceController.text = post.price.toString();
      _contactType = post.contactType;
      _contactController.text = post.contact;
      _postType = post.postType;
      _incidentAt = post.lostFoundAt;
      _campusArea = post.lostFoundArea;
      _placeController.text = post.lostFoundPlace;
      _images.addAll(post.images.map(PublishImageItem.existing));
      _selectedMarketTags.addAll(post.marketTags);
    } else if (widget.defaultPostType != null) {
      _postType = widget.defaultPostType!;
    }
  }

  @override
  void dispose() {
    _imageUploads?.close();
    _shakeController.dispose();
    _titleController.dispose();
    _contentController.dispose();
    _priceController.dispose();
    _contactController.dispose();
    _durationController.dispose();
    _placeController.dispose();
    super.dispose();
  }

  void _onTypeChanged(String newType) {
    if (!mounted || _postType == newType) return;

    setState(() {
      _postType = newType;
      _attentionFields = {};
      _attentionPulse++;
      _selectedMarketTags
          .retainWhere((tag) => _availableMarketTags.contains(tag));
    });

    if (_hasTriedSubmit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _formKey.currentState?.validate();
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Validation (unchanged from previous round)
  // ---------------------------------------------------------------------------

  String? _validateTitle(String? value) {
    if (!_showsTitleField) return null;
    final v = (value ?? '').trim();
    if (v.isEmpty) {
      return '请输入$_titleLabel';
    }
    return null;
  }

  String? _validatePrice(String? value) {
    if (!_showsPriceField) return null;
    final v = (value ?? '').trim();
    if (v.isEmpty) {
      return _postType == 'exposure' ? null : '请输入价格';
    }
    final price = double.tryParse(v);
    if (price == null) return '请输入合法价格';
    if (price < 0) return '价格不能小于 0';
    return null;
  }

  String? _validateContent(String? value) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return '请输入详细描述';
    if (v.length > _maxDescriptionLength) {
      return '描述不能超过 $_maxDescriptionLength 字';
    }
    return null;
  }

  String? _validateContact(String? value) {
    final contact = (value ?? '').trim();
    if (_contactType.isEmpty && contact.isEmpty) return null;
    if (_contactType.isEmpty) return '请选择联系方式类型';
    if (contact.isEmpty) return marketContactInputHint(_contactType);
    if (contact.runes.length > 100) return '联系方式不能超过 100 个字符';
    if (_contactType == marketContactTypeOther &&
        (!_isEditing || contact != widget.editingPost!.contact)) {
      return '请重新选择微信、QQ或电话';
    }
    return null;
  }

  Set<_PublishField> _collectMissingRequiredFields() {
    final fields = <_PublishField>{};
    if (_postType.isEmpty) fields.add(_PublishField.type);
    if (_showsTitleField && _titleController.text.trim().isEmpty) {
      fields.add(_PublishField.title);
    }
    if (_showsPriceField &&
        _postType != 'exposure' &&
        _priceController.text.trim().isEmpty) {
      fields.add(_PublishField.price);
    }
    if (_contentController.text.trim().isEmpty) {
      fields.add(_PublishField.content);
    }
    if (_requiresImage && _images.isEmpty) {
      fields.add(_PublishField.image);
    }
    final hasContactType = _contactType.isNotEmpty;
    final hasContact = _contactController.text.trim().isNotEmpty;
    if (hasContactType != hasContact) fields.add(_PublishField.contact);
    return fields;
  }

  Future<void> _triggerRequiredHint(Set<_PublishField> fields) async {
    if (!mounted || fields.isEmpty) return;

    final pulse = ++_attentionPulse;
    setState(() => _attentionFields = fields);
    _shakeController.forward(from: 0);

    await Future.delayed(const Duration(milliseconds: 1100));
    if (mounted && pulse == _attentionPulse) {
      setState(() => _attentionFields = {});
    }
  }

  bool _validate() {
    _hasTriedSubmit = true;
    final missingFields = _collectMissingRequiredFields();
    if (missingFields.isNotEmpty) {
      _triggerRequiredHint(missingFields);
      _formKey.currentState!.validate();
      return false;
    }
    final valid = _formKey.currentState!.validate();
    if (_isLostOrFound &&
        (_incidentAt == null || _incidentAt!.isAfter(DateTime.now()))) {
      setState(() => _incidentError = '请选择不晚于现在的事发时间');
      return false;
    }
    return valid;
  }

  // ---------------------------------------------------------------------------
  // Submit (unchanged from previous round)
  // ---------------------------------------------------------------------------

  Future<void> _submit() async {
    if (_isLoading || _checkingEligibility) return;

    final auth = context.read<AuthProvider>();
    final accountId = auth.user?.id;
    if (accountId == null || accountId <= 0) {
      AppFeedback.error('请先登录后再发布', context: context);
      return;
    }

    // 本地资料可能早于另一设备完成的认证，拒绝前刷新一次服务端投影。
    // 刷新只更新当前会话；切号或离开页面后不得继续本次发布。
    if (auth.user?.academicConfigured != true) {
      final epoch = auth.accountSessionEpoch;
      setState(() => _checkingEligibility = true);
      try {
        await auth.refreshUser();
      } finally {
        if (mounted) setState(() => _checkingEligibility = false);
      }
      if (!mounted || _publishAbandoned || auth.user?.id != accountId ||
          auth.accountSessionEpoch != epoch) {
        return;
      }
    }

    // 缺少教务配置时明确引导到教务入口，不再展示独立的学生认证概念。
    if (auth.user?.academicConfigured != true) {
      final hasLocalAcademicConnection = _hasLocalAcademicConnection();
      if (mounted) {
        AppFeedback.error(
          marketPublishBlockedMessage(
            hasLocalAcademicConnection: hasLocalAcademicConnection,
          ),
          context: context,
        );
      }
      return;
    }

    if (!_validate()) return;

    // 点击提交的这一刻锁定账号与会话代次。图片压缩、上传、最终写入都属于它：
    // 期间离开页面或切换账号，本次发布整体取消，不能以新身份继续。
    final scope = PublishSessionScope(
      accountId: accountId,
      accountSessionEpoch: auth.accountSessionEpoch,
    );

    final title = _titleController.text.trim();
    final content = _contentController.text.trim();
    final priceText = _priceController.text.trim();
    final contact = _contactController.text.trim();
    final lostFound = _isLostOrFound
        ? (at: _incidentAt!, place: _placeController.text.trim(), area: _campusArea)
        : null;

    if (mounted) setState(() => _isLoading = true);

    try {
      final postProvider = context.read<PostProvider>();

      // 复用选图时的预上传任务；仅等待未完成项，失败项由图片上的重试恢复。
      if (!await _uploadLocalImages(auth: auth, scope: scope)) {
        if (mounted) {
          AppFeedback.error(
            _lastUploadError?.message ?? '图片上传失败，请点击图片重试',
            context: context,
          );
        }
        return;
      }

      if (_requiresImage && _images.isEmpty) {
        _validate();
        return;
      }

      // C-2：file_ids 严格等于 UI 图片顺序（existing + local 混合）。
      final fileIds = uploadedFileIdsInOrder(_images);
      if (fileIds == null) {
        if (mounted) {
          AppFeedback.error(
            '图片上传失败，请检查网络或图片是否过大',
            context: context,
          );
        }
        return;
      }

      _ensurePublishSession(auth, scope);
      setState(() => _isWritingPost = true);
      final result = _isEditing
          ? await postProvider.updatePost(
              postId: widget.editingPost!.id,
              boardId: 2,
              content: content,
              title: _showsTitleField ? title : null,
              postType: _postType,
              price: _showsPriceField ? double.tryParse(priceText) : null,
              contactType: _contactType,
              contact: contact,
              fileIds: fileIds,
              marketTags: _selectedMarketTags.toList(growable: false),
              lostFound: lostFound,
              session: scope,
            )
          : await postProvider.createPost(
              boardId: 2,
              content: content,
              title: _showsTitleField && title.isNotEmpty ? title : null,
              postType: _postType.isNotEmpty ? _postType : null,
              price: _showsPriceField ? double.tryParse(priceText) : null,
              contactType: _contactType.isNotEmpty ? _contactType : null,
              contact: contact.isNotEmpty ? contact : null,
              fileIds: fileIds.isNotEmpty ? fileIds : null,
              marketTags: _selectedMarketTags.toList(growable: false),
              lostFound: lostFound,
              marketDurationHours: _postType == 'proxy'
                  ? int.parse(_durationController.text)
                  : null,
              session: scope,
            );

      // 写请求已由认证拦截器绑定到 scope 的会话。这里只决定还要不要更新 UI：
      // 用户已离开或已切号时不再弹提示，也不在新账号下弹掉这个页面。
      if (!mounted || !_ownsPublishSession(auth, scope)) return;

      if (result.success) {
        _skipDraftGuard = true;
        Navigator.of(context).pop(true);
      } else {
        AppFeedback.error(
          marketPublishServerDeniedMessage(result.errorMessage),
          context: context,
        );
      }
    } on _PublishAbandoned {
      // 用户确认取消：没有发出写请求，页面也已经离开，不再提示。
    } on PublishSessionChanged {
      if (mounted) {
        AppFeedback.error(
          '登录状态已变化，本次发布已取消，请重新确认',
          context: context,
        );
      }
    } catch (e) {
      if (mounted) {
        AppFeedback.error('发布失败：$e', context: context);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isWritingPost = false;
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    return PopScope(
      canPop: !_hasDraft && !_isLoading && !_checkingEligibility,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _maybePop();
      },
      child: Scaffold(
        backgroundColor: AppPageBackground.color(context, isDark ? const Color(0xFF111315) : _marketPageBg),
        extendBodyBehindAppBar: true,
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          systemOverlayStyle:
              (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                  .copyWith(
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarDividerColor: Colors.transparent,
            systemNavigationBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          ),
          backgroundColor: AppPageBackground.color(context, Colors.transparent),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          forceMaterialTransparency: true,
          centerTitle: true,
          title: Text(_pageTitle),
          titleTextStyle: TextStyle(
            color: isDark ? Colors.white : const Color(0xFF1F2328),
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
          leading: BackButton(onPressed: _maybePop),
        ),
        bottomNavigationBar: PublishBottomBar(
          isLoading: _isLoading || _checkingEligibility,
          onPressed: _isLoading ? null : _submit,
          label: _bottomBarLabel,
          accent: _marketAccent,
        ),
        body: DecoratedBox(
          key: const ValueKey('market-publish-page-body'),
          decoration: BoxDecoration(
            color: AppPageBackground.color(
                context, isDark ? const Color(0xFF111315) : _marketPageBg),
          ),
          child: SafeArea(
            bottom: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildCampusHeader(isDark),
                    const SizedBox(height: 14),
                    _buildImageSection(colorScheme),
                    const SizedBox(height: 16),
                    if (_postType != 'exposure')
                      _buildMarketDetailsCard(isDark, colorScheme)
                    else ...[
                      _buildTypeSection(isDark),
                      const SizedBox(height: 14),
                      _buildExposureWarning(),
                      const SizedBox(height: 16),
                      _buildExposureAmountField(isDark),
                      const SizedBox(height: 14),
                      _buildDescriptionField(isDark, colorScheme),
                      const SizedBox(height: 14),
                      _buildContactField(isDark),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Section builders
  // ---------------------------------------------------------------------------

  Widget _buildCampusHeader(bool isDark) {
    final secondaryText =
        isDark ? Colors.white.withValues(alpha: 0.58) : _marketMutedText;

    return SizedBox(
      height: 72,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -30,
            top: -22,
            child: Opacity(
              opacity: isDark ? 0.18 : 0.16,
              child: SizedBox(
                width: 176,
                height: 96,
                child: CustomPaint(
                  painter: _CampusLineArtPainter(
                    color: isDark ? Colors.white : _marketAccent,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            bottom: 9,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '校园集市',
                  style: TextStyle(
                    color: _marketAccent,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: _marketAccent,
                    borderRadius: BorderRadius.circular(5),
                    boxShadow: [
                      BoxShadow(
                        color: _marketAccent.withValues(alpha: 0.14),
                        blurRadius: 8,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.verified_rounded,
                    color: Colors.white,
                    size: 12,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  '· 2 分钟发布闲置',
                  style: TextStyle(
                    color: secondaryText,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImageSection(ColorScheme colorScheme) {
    final needsAttention = _attentionFields.contains(_PublishField.image);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _ShakingAttention(
              active: needsAttention,
              controller: _shakeController,
              child: _buildSectionLabel(
                _imageSectionLabel,
                color: _showImageRequiredError
                    ? colorScheme.error
                    : colorScheme.onSurface,
              ),
            ),
            const Spacer(),
            Text(
              '${_totalImageCount.clamp(0, _maxImages)}/$_maxImages',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w500,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: _showImageRequiredError
                ? Border.all(
                    color: colorScheme.error.withValues(alpha: 0.72),
                  )
                : null,
          ),
          child: PublishImageGrid(
            images: _images,
            canAddMore: canAddMoreImages,
                  canRemove: !_isWritingPost,
            onAdd: showImageSourceDialog,
            onRemove: _removeImage,
            onReorder: _moveImage,
            onRetry: _retryImage,
            addLabel: '添加图片',
            compact: true,
            accent: _marketAccent,
          ),
        ),
        if (_showImageRequiredError)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _isLostOrFound ? '请至少上传 1 张物品图片' : '请至少上传 1 张商品图片',
                key: const ValueKey('market-image-required-error'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                    ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildMarketDetailsCard(bool isDark, ColorScheme colorScheme) {
    return AppCardSurface(
      key: const ValueKey('market-publish-details-surface'),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF171B24) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          if (!isDark)
            BoxShadow(
              color: const Color(0xFF2B3154).withValues(alpha: 0.045),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
        ],
      ),
      child: Column(
        children: [
          if (_showsTitleField)
            _buildLabeledTextFormField(
              key: ValueKey('market-title-$_postType'),
              field: _PublishField.title,
              label: _titleLabel,
              controller: _titleController,
              hint: '请输入$_titleLabel',
              validator: _validateTitle,
            ),
          if (_showsTitleField && _showsPriceField)
            _buildCardDivider(colorScheme),
          if (_showsPriceField)
            _buildLabeledTextFormField(
              field: _PublishField.price,
              label: _priceLabel,
              controller: _priceController,
              hint: '请输入价格',
              prefixText: '¥ ',
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [_priceFormatter],
              validator: _validatePrice,
            ),
          _buildCardDivider(colorScheme),
          _buildTypeRowInsideCard(colorScheme),
          if (_isLostOrFound) ...[
            _buildCardDivider(colorScheme),
            _buildLostFoundFields(),
          ],
          if (!_isEditing && _postType == 'proxy') ...[
            _buildCardDivider(colorScheme),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextFormField(
                controller: _durationController,
                key: const ValueKey('market-task-duration'),
                enabled: !_isLoading && !_checkingEligibility,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: '多久内完成',
                  suffixText: '小时',
                  helperText: '从发布时算起，最长 168 小时（7 天）',
                ),
                validator: (text) {
                  final hours = int.tryParse(text ?? '');
                  return hours == null || hours < 1 || hours > 168
                      ? '请输入 1 至 168 小时'
                      : null;
                },
              ),
            ),
          ],
          _buildCardDivider(colorScheme),
          _buildDescriptionInsideCard(isDark, colorScheme),
          _buildCardDivider(colorScheme),
          _buildContactInsideCard(isDark, colorScheme),
        ],
      ),
    );
  }

  Widget _buildLostFoundFields() {
    final at = _incidentAt?.toLocal();
    final locale = MaterialLocalizations.of(context);
    final enabled = !_isLoading && !_checkingEligibility;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            onPressed: enabled ? _selectIncidentTime : null,
            icon: const Icon(Icons.event_outlined),
            label: Text(at == null
                ? '选择事发时间'
                : '${locale.formatShortDate(at)} ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(at))}'),
          ),
          if (_incidentError != null)
            Text(_incidentError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          TextFormField(
            controller: _placeController,
            enabled: enabled,
            maxLength: 80,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            decoration: const InputDecoration(labelText: '校内地点', hintText: '例如 图书馆二楼'),
            validator: (value) => (value ?? '').trim().isEmpty ? '请填写校内地点' : null,
          ),
          TextButton.icon(
            onPressed: enabled ? _selectIncidentPlace : null,
            icon: const Icon(Icons.map_outlined),
            label: Text(_campusArea.isEmpty ? '在地图上选校内片区' : '更换校内片区'),
          ),
          if (_campusArea.isNotEmpty)
            TextButton(
              onPressed: enabled ? () => setState(() => _campusArea = '') : null,
              child: const Text('移除片区'),
            ),
        ],
      ),
    );
  }

  Future<void> _selectIncidentTime() async {
    final auth = context.read<AuthProvider>();
    final epoch = auth.accountSessionEpoch;
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _incidentAt?.toLocal() ?? now,
      firstDate: DateTime(2000),
      lastDate: now,
    );
    if (!mounted || auth.accountSessionEpoch != epoch || date == null) return;
    final clock = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_incidentAt?.toLocal() ?? now),
    );
    if (!mounted || auth.accountSessionEpoch != epoch || clock == null) return;
    setState(() {
      _incidentAt = DateTime(date.year, date.month, date.day, clock.hour, clock.minute);
      _incidentError = _incidentAt!.isAfter(DateTime.now()) ? '事发时间不能晚于现在' : null;
    });
  }

  Future<void> _selectIncidentPlace() async {
    final auth = context.read<AuthProvider>();
    final epoch = auth.accountSessionEpoch;
    final area = await selectCampusArea(context, auth.dio);
    if (!mounted || auth.accountSessionEpoch != epoch || area == null) return;
    setState(() {
      _campusArea = area.id;
      if (_placeController.text.trim().isEmpty ||
          _placeController.text == _chosenAreaName) {
        _placeController.text = area.name;
      }
      _chosenAreaName = area.name;
    });
  }

  Widget _buildCardDivider(ColorScheme colorScheme) {
    return const AppCardDivider(
      height: 1,
      indent: 16,
      endIndent: 16,
    );
  }

  Widget _buildLabeledTextFormField({
    Key? key,
    required _PublishField field,
    required String label,
    required TextEditingController controller,
    required String hint,
    String? prefixText,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
    String? Function(String?)? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildRequiredLabel(label, field),
          const SizedBox(height: 6),
          TextFormField(
            key: key,
            controller: controller,
            decoration: _inlineInputDecoration(
              hint: hint,
              prefixText: prefixText,
            ),
            keyboardType: keyboardType,
            inputFormatters: inputFormatters,
            validator: validator,
            style: const TextStyle(
              fontSize: _marketFormFontSize,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTypeRowInsideCard(ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: [
          Expanded(child: _buildRequiredLabel('类型', _PublishField.type)),
          PublishTypeSelector(
            currentType: _postType == 'exposure' ? '' : _postType,
            allowedTypes: widget.allowedPostTypes,
            onChanged: _onTypeChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildDescriptionInsideCard(bool isDark, ColorScheme colorScheme) {
    final needsAttention = _attentionFields.contains(_PublishField.content);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildRequiredLabel('描述', _PublishField.content),
          if (_availableMarketTags.isNotEmpty) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < _availableMarketTags.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      _buildDescriptionChip(
                        _availableMarketTags[i],
                        _marketTagIcons[_availableMarketTags[i]] ??
                            Icons.label_outline,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          TextFormField(
            controller: _contentController,
            decoration: InputDecoration(
              hintText: _contentHint,
              hintStyle: TextStyle(
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.54),
                fontSize: 14,
              ),
              filled: context.watch<ThemeProvider?>()?.frostedGlass != true,
              fillColor: isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : const Color(0xFFF8F7F5),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(13),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(13),
                borderSide: BorderSide(
                  color: needsAttention
                      ? colorScheme.error.withValues(alpha: 0.55)
                      : Colors.transparent,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(13),
                borderSide: BorderSide(
                  color: needsAttention
                      ? colorScheme.error.withValues(alpha: 0.75)
                      : _marketAccent.withValues(alpha: 0.45),
                ),
              ),
              contentPadding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              counterText:
                  '${_contentController.text.length}/$_maxDescriptionLength',
              counterStyle: TextStyle(
                fontSize: 13,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            onChanged: (_) => setState(() {}),
            inputFormatters: [
              LengthLimitingTextInputFormatter(_maxDescriptionLength),
            ],
            maxLength: _maxDescriptionLength,
            minLines: 4,
            maxLines: null,
            validator: _validateContent,
          ),
        ],
      ),
    );
  }

  Widget _buildDescriptionChip(String label, IconData icon) {
    final selected = _selectedMarketTags.contains(label);
    final textColor = selected ? _marketAccent : const Color(0xFF747B82);
    final iconColor = selected
        ? _marketAccent.withValues(alpha: 0.7)
        : const Color(0xFF9AA0AE);
    final bgColor = selected
        ? _marketAccent.withValues(alpha: 0.06)
        : const Color(0xFFF7F7F8);
    final borderColor = selected
        ? _marketAccent.withValues(alpha: 0.24)
        : const Color(0xFFE8E7E6);

    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () => _toggleMarketTag(label),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: textColor,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 3),
            Icon(icon, size: 13, color: iconColor),
          ],
        ),
      ),
    );
  }

  void _toggleMarketTag(String tag) {
    setState(() {
      if (!_selectedMarketTags.add(tag)) {
        _selectedMarketTags.remove(tag);
      }
    });
  }

  Widget _buildContactInsideCard(bool isDark, ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 11, 16, 11),
      child: _buildStructuredContactInput(isDark, colorScheme),
    );
  }

  Widget _buildTypeSection(bool isDark) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppCardSurface(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF171B24) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _attentionFields.contains(_PublishField.type)
                  ? colorScheme.error.withValues(alpha: 0.7)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Expanded(child: _buildRequiredLabel('发布类型', _PublishField.type)),
              PublishTypeSelector(
                currentType: _postType == 'exposure' ? '' : _postType,
                allowedTypes: widget.allowedPostTypes,
                onChanged: _onTypeChanged,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // exposure link
        GestureDetector(
          onTap: () => _onTypeChanged('exposure'),
          child: Row(
            children: [
              Icon(
                _postType == 'exposure'
                    ? Icons.chevron_right
                    : Icons.chevron_right,
                size: 16,
                color: _postType == 'exposure'
                    ? Colors.orange
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                _postType == 'exposure' ? '曝光举报（已选中）' : '发现违规或诈骗？前往曝光举报',
                style: TextStyle(
                  fontSize: 13,
                  color: _postType == 'exposure'
                      ? Colors.orange
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                  fontWeight: _postType == 'exposure'
                      ? FontWeight.w500
                      : FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildExposureWarning() {
    return const ExposurePublishForm();
  }

  Widget _buildExposureAmountField(bool isDark) {
    return AppCardSurface(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF171B24) : Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: TextFormField(
        controller: _priceController,
        decoration: _plainInputDecoration(hint: '预估损失金额', prefixText: '¥ '),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [_priceFormatter],
      ),
    );
  }

  Widget _buildDescriptionField(bool isDark, ColorScheme colorScheme) {
    final needsAttention = _attentionFields.contains(_PublishField.content);
    final quietBorderColor = colorScheme.outlineVariant.withValues(alpha: 0.2);
    final activeBorderColor = needsAttention
        ? colorScheme.error.withValues(alpha: 0.75)
        : _marketAccent.withValues(alpha: 0.38);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildRequiredLabel('商品描述', _PublishField.content),
        const SizedBox(height: 10),
        TextFormField(
          controller: _contentController,
          decoration: InputDecoration(
            hintText: _contentHint,
            hintStyle: TextStyle(
              color: Colors.grey.withValues(alpha: 0.6),
              fontSize: 14,
            ),
            filled: true,
            fillColor: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : const Color(0xFFF7F7FA),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: quietBorderColor),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(
                color: needsAttention
                    ? colorScheme.error.withValues(alpha: 0.55)
                    : quietBorderColor,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: activeBorderColor),
            ),
            contentPadding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            alignLabelWithHint: true,
            counterStyle: TextStyle(
              fontSize: 12,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          inputFormatters: [
            LengthLimitingTextInputFormatter(_maxDescriptionLength),
          ],
          maxLength: _maxDescriptionLength,
          minLines: 4,
          maxLines: null,
          validator: _validateContent,
        ),
      ],
    );
  }

  Widget _buildContactField(bool isDark) {
    return _buildStructuredContactInput(
      isDark,
      Theme.of(context).colorScheme,
    );
  }

  Widget _buildStructuredContactInput(
    bool isDark,
    ColorScheme colorScheme,
  ) {
    final needsAttention = _attentionFields.contains(_PublishField.contact);
    final dropdownItems = <DropdownMenuItem<String>>[
      const DropdownMenuItem(value: '', child: Text('未选择')),
      const DropdownMenuItem(
        value: marketContactTypeWeChat,
        child: Text('微信'),
      ),
      const DropdownMenuItem(value: marketContactTypeQQ, child: Text('QQ')),
      const DropdownMenuItem(
        value: marketContactTypePhone,
        child: Text('电话'),
      ),
      if (_contactType == marketContactTypeOther)
        const DropdownMenuItem(
          value: marketContactTypeOther,
          enabled: false,
          child: Text('其他方式'),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ShakingAttention(
          active: needsAttention,
          controller: _shakeController,
          child: const Text(
            '联系方式（选填）',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 104,
              child: DropdownButtonFormField<String>(
                key: const ValueKey('market-contact-type'),
                initialValue: _contactType,
                isExpanded: true,
                items: dropdownItems,
                onChanged: (value) {
                  setState(() => _contactType = value ?? '');
                  if (_hasTriedSubmit) _formKey.currentState?.validate();
                },
                decoration: _contactInputDecoration(
                  isDark: isDark,
                  colorScheme: colorScheme,
                  needsAttention: needsAttention,
                ),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextFormField(
                key: const ValueKey('market-contact-value'),
                controller: _contactController,
                keyboardType: marketContactKeyboardType(_contactType),
                textInputAction: TextInputAction.done,
                maxLength: 100,
                onChanged: (_) {
                  setState(() {});
                  if (_hasTriedSubmit) _formKey.currentState?.validate();
                },
                validator: _validateContact,
                decoration: _contactInputDecoration(
                  isDark: isDark,
                  colorScheme: colorScheme,
                  needsAttention: needsAttention,
                  hint: marketContactInputHint(_contactType),
                ).copyWith(counterText: ''),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          '详情页仅显示联系方式类型，点击后复制',
          style: TextStyle(
            fontSize: 12,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  InputDecoration _contactInputDecoration({
    required bool isDark,
    required ColorScheme colorScheme,
    required bool needsAttention,
    String? hint,
  }) {
    final borderColor = needsAttention
        ? colorScheme.error.withValues(alpha: 0.65)
        : colorScheme.outlineVariant.withValues(alpha: 0.55);
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(
        fontSize: 14,
        color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
      ),
      filled: context.watch<ThemeProvider?>()?.frostedGlass != true,
      fillColor: isDark
          ? Colors.white.withValues(alpha: 0.05)
          : const Color(0xFFF7F7FA),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: borderColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: borderColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: _marketAccent.withValues(alpha: 0.65)),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Shared plain input decoration (no border — used inside containers)
  // ---------------------------------------------------------------------------

  Widget _buildRequiredLabel(String text, _PublishField field) {
    final colorScheme = Theme.of(context).colorScheme;
    final active = _attentionFields.contains(field);

    return _ShakingAttention(
      active: active,
      controller: _shakeController,
      child: _buildSectionLabel(
        text,
        color: active ? colorScheme.error : colorScheme.onSurface,
      ),
    );
  }

  Widget _buildSectionLabel(String text, {Color? color}) {
    final colorScheme = Theme.of(context).colorScheme;

    return Text(
      text,
      style: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w800,
        color: color ?? colorScheme.onSurface,
      ),
    );
  }

  InputDecoration _inlineInputDecoration({
    required String hint,
    String? prefixText,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final isPricePrefix = prefixText == '¥ ';

    return InputDecoration(
      hintText: hint,
      prefixIcon: isPricePrefix
          ? const _PricePrefixSymbol(
              fontSize: _marketFormFontSize,
              leftPadding: 0,
            )
          : null,
      prefixIconConstraints: isPricePrefix
          ? const BoxConstraints(minWidth: 34, minHeight: 32)
          : null,
      prefixText: isPricePrefix ? null : prefixText,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      isDense: true,
      contentPadding:
          isPricePrefix ? const EdgeInsets.only(top: 3) : EdgeInsets.zero,
      hintStyle: TextStyle(
        fontSize: _marketFormFontSize,
        color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
      ),
      prefixStyle: TextStyle(
        fontSize: _marketFormFontSize,
        fontWeight: FontWeight.w800,
        color:
            prefixText == '¥ ' ? _marketAccent : colorScheme.onSurfaceVariant,
      ),
    );
  }

  InputDecoration _plainInputDecoration({
    required String hint,
    String? prefixText,
    IconData? suffixIcon,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final isPricePrefix = prefixText == '¥ ';

    return InputDecoration(
      hintText: hint,
      prefixIcon: isPricePrefix
          ? const _PricePrefixSymbol(fontSize: 22, leftPadding: 16)
          : null,
      prefixIconConstraints: isPricePrefix
          ? const BoxConstraints(minWidth: 50, minHeight: 48)
          : null,
      prefixText: isPricePrefix ? null : prefixText,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      hintStyle: TextStyle(
        fontSize: 15,
        color: colorScheme.onSurfaceVariant.withValues(alpha: 0.78),
        fontWeight: FontWeight.w500,
      ),
      prefixStyle: TextStyle(
        fontSize: prefixText == '¥ ' ? 22 : 15,
        color:
            prefixText == '¥ ' ? _marketAccent : colorScheme.onSurfaceVariant,
        fontWeight: FontWeight.w800,
      ),
      suffixIcon: suffixIcon == null
          ? null
          : Icon(
              suffixIcon,
              size: 26,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
    );
  }
}

class _ShakingAttention extends StatelessWidget {
  final bool active;
  final Animation<double> controller;
  final Widget child;

  const _ShakingAttention({
    required this.active,
    required this.controller,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!active) return child;

    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, child) {
        final progress = controller.value;
        final offset = math.sin(progress * math.pi * 8) * (1 - progress) * 7;
        return Transform.translate(
          offset: Offset(offset, 0),
          child: child,
        );
      },
    );
  }
}

class _PricePrefixSymbol extends StatelessWidget {
  final double fontSize;
  final double leftPadding;

  const _PricePrefixSymbol({
    required this.fontSize,
    required this.leftPadding,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: leftPadding, right: 8),
      child: Align(
        widthFactor: 1,
        alignment: Alignment.center,
        child: Transform.translate(
          offset: const Offset(0, -1.0),
          child: Text(
            '¥',
            style: TextStyle(
              color: _MarketPublishFormState._marketAccent,
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              height: 1.0,
            ),
          ),
        ),
      ),
    );
  }
}

class _CampusLineArtPainter extends CustomPainter {
  final Color color;

  const _CampusLineArtPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final w = size.width;
    final h = size.height;
    final baseY = h * 0.78;
    final centerX = w * 0.56;
    final towerW = w * 0.18;
    final wingW = w * 0.20;
    final bodyTop = h * 0.34;
    final roofTop = h * 0.13;

    canvas.drawLine(Offset(w * 0.04, baseY), Offset(w * 0.96, baseY), paint);

    final tower = RRect.fromRectAndRadius(
      Rect.fromLTWH(centerX - towerW / 2, bodyTop, towerW, baseY - bodyTop),
      const Radius.circular(3),
    );
    canvas.drawRRect(tower, paint);
    canvas.drawPath(
      Path()
        ..moveTo(centerX - towerW * 0.58, bodyTop)
        ..lineTo(centerX, roofTop)
        ..lineTo(centerX + towerW * 0.58, bodyTop),
      paint,
    );
    canvas.drawLine(Offset(centerX, roofTop), Offset(centerX, h * 0.04), paint);

    final leftWing = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        centerX - towerW / 2 - wingW,
        h * 0.46,
        wingW,
        baseY - h * 0.46,
      ),
      const Radius.circular(3),
    );
    final rightWing = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        centerX + towerW / 2,
        h * 0.46,
        wingW,
        baseY - h * 0.46,
      ),
      const Radius.circular(3),
    );
    canvas
      ..drawRRect(leftWing, paint)
      ..drawRRect(rightWing, paint);

    final clockPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9;
    canvas.drawCircle(Offset(centerX, h * 0.40), towerW * 0.17, clockPaint);

    for (final dx in [-0.13, 0.13]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(centerX + w * dx, h * 0.58),
            width: w * 0.045,
            height: h * 0.12,
          ),
          const Radius.circular(2),
        ),
        paint,
      );
    }
    for (final dx in [-0.27, -0.20, 0.20, 0.27]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(centerX + w * dx, h * 0.61),
            width: w * 0.035,
            height: h * 0.12,
          ),
          const Radius.circular(2),
        ),
        paint,
      );
    }

    final door = RRect.fromRectAndRadius(
      Rect.fromLTWH(centerX - towerW * 0.17, h * 0.63, towerW * 0.34, h * 0.15),
      const Radius.circular(5),
    );
    canvas.drawRRect(door, paint);
  }

  @override
  bool shouldRepaint(covariant _CampusLineArtPainter oldDelegate) {
    return color != oldDelegate.color;
  }
}
