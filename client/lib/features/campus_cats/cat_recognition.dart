import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../platform/app_platform.dart';
import '../../services/request_id.dart';
import '../../theme/app_theme_tokens.dart';
import 'cat_api.dart';
import 'cat_layout.dart';

const _maximumPhotoBytes = 6 << 20;
const _maxPollAttempts = 60;

DateTime? _parseExifDateTime(image.Image decoded) {
  final exif = decoded.exif;
  if (exif.isEmpty) return null;
  final raw = (exif.exifIfd['DateTimeOriginal'] ??
          exif.exifIfd['DateTimeDigitized'] ??
          exif.imageIfd['DateTime'])
      ?.toString()
      .trim();
  if (raw == null || raw.length < 19) return null;
  final match = RegExp(r'^(\d{4}):(\d{2}):(\d{2})[ T](\d{2}):(\d{2}):(\d{2})')
      .firstMatch(raw);
  if (match == null) return null;
  final parsed = DateTime(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
    int.parse(match.group(4)!),
    int.parse(match.group(5)!),
    int.parse(match.group(6)!),
  );
  final now = DateTime.now();
  if (parsed.isAfter(now) || parsed.year < 2015) return null;
  return parsed;
}

({Uint8List bytes, int width, int height, DateTime? takenAt}) _prepareCatPhoto(
    Uint8List original) {
  final decoder = image.findDecoderForData(original);
  if (decoder is! image.JpegDecoder &&
      decoder is! image.PngDecoder &&
      decoder is! image.WebPDecoder) {
    throw const FormatException('请选择 JPG、PNG 或 WebP 照片');
  }
  final info = decoder!.startDecode(original);
  if (info == null ||
      info.width < 32 ||
      info.height < 32 ||
      info.width * info.height > 20000000) {
    throw const FormatException('照片尺寸无效，请换一张');
  }
  final decoded = decoder.decodeFrame(0);
  if (decoded == null) throw const FormatException('照片无法打开，请换一张');
  final takenAt = _parseExifDateTime(decoded);
  var normalized = image.bakeOrientation(decoded);
  if (math.max(normalized.width, normalized.height) > 1280) {
    normalized = normalized.width >= normalized.height
        ? image.copyResize(normalized, width: 1280)
        : image.copyResize(normalized, height: 1280);
  }
  normalized.exif.clear();
  return (
    bytes: image.encodeJpg(normalized, quality: 86),
    width: normalized.width,
    height: normalized.height,
    takenAt: takenAt,
  );
}

class CatRecognition extends StatefulWidget {
  const CatRecognition({
    super.key,
    required this.account,
    required this.openCat,
    this.reference,
  });
  final CatAccount account;
  final CampusCat? reference;
  final Future<void> Function(BuildContext, int) openCat;

  @override
  State<CatRecognition> createState() => _CatRecognitionState();
}

class _CatRecognitionState extends State<CatRecognition> {
  CatAccount get _account => widget.account;
  final _cancel = CancelToken();
  final _picker = ImagePicker();
  Uint8List? _photo;
  Size? _photoSize;
  DateTime? _takenAt;
  String? _jobId;
  CatJob? _job;
  final _resumeCrops = <int, Future<Uint8List>>{};
  String? _error;
  bool _reading = false;
  bool _checkingLast = false;
  bool _sending = false;
  bool _cameraDenied = false;
  bool _expired = false;
  int _selected = 0;
  int _pollAttempts = 0;
  Timer? _poll;

  bool get _active => mounted && _account.active;
  bool get _canTakePhoto =>
      AppPlatforms.current.isAndroid ||
      AppPlatforms.current.isIOS ||
      AppPlatforms.current.isOhos;

  Future<void> _openCameraSettings() async {
    var opened = false;
    try {
      opened = AppPlatforms.current.isIOS
          ? await launchUrl(Uri.parse('app-settings:'))
          : await const MethodChannel('shenliyuan/app_permissions')
                  .invokeMethod<bool>('openSettings') ==
              true;
    } on PlatformException {
      opened = false;
    } on MissingPluginException {
      opened = false;
    }
    if (!opened && mounted && _account.active) {
      catMessage(context, '请在系统设置中开启沈理校园的相机权限');
    }
  }

  @override
  void initState() {
    super.initState();
    _account.auth.addListener(_sessionChanged);
  }

  @override
  void dispose() {
    _account.auth.removeListener(_sessionChanged);
    _poll?.cancel();
    _cancel.cancel();
    super.dispose();
  }

  void _sessionChanged() {
    if (_account.active) return;
    _poll?.cancel();
    _cancel.cancel();
    setState(() {
      _photo = null;
      _job = null;
    });
  }

  Future<void> _pick(ImageSource source) async {
    if (_reading || _sending || !_active) return;
    setState(() => _reading = true);
    try {
      final file = await _picker.pickImage(
          source: source,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 90,
          requestFullMetadata: false);
      if (file == null || !_active) return;
      if (await file.length() > _maximumPhotoBytes) {
        throw const FormatException('照片超过 6 MiB，请换一张');
      }
      final prepared =
          await compute(_prepareCatPhoto, await file.readAsBytes());
      if (!_active) return;
      _poll?.cancel();
      setState(() {
        _photo = prepared.bytes;
        _photoSize = Size(
          prepared.width.toDouble(),
          prepared.height.toDouble(),
        );
        _takenAt = prepared.takenAt;
        _job = null;
        _jobId = null;
        _resumeCrops.clear();
        _pollAttempts = 0;
        _selected = 0;
        _cameraDenied = _expired = false;
        _error = null;
      });
    } on PlatformException catch (error) {
      if (!_active) return;
      setState(() {
        _cameraDenied = source == ImageSource.camera &&
            (error.code.contains('access') ||
                error.code.contains('permission'));
        _error = _cameraDenied ? '相机权限未开启，可从相册选图。' : '无法打开照片，请从相册重试。';
      });
    } on FormatException catch (error) {
      if (_active) setState(() => _error = error.message);
    } catch (_) {
      if (_active) setState(() => _error = '照片无法打开，请换一张');
    } finally {
      if (_active) setState(() => _reading = false);
    }
  }

  Future<void> _recognize() async {
    if (!_active || _sending || _photo == null) return;
    if (_job?.state == 'failed') {
      _jobId = null;
      _job = null;
    }
    final id = _jobId ??= 'cats-${RequestId.newId().replaceAll('-', '')}';
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final job =
          await _account.recognize(id, _photo!, widget.reference?.id, _cancel);
      _applyJob(job);
    } catch (error) {
      if (_active) setState(() => _error = catErrorText(error));
    } finally {
      if (_active) setState(() => _sending = false);
    }
  }

  Future<void> _resume() async {
    if (!_active || _checkingLast) return;
    setState(() => _checkingLast = true);
    try {
      final job = await _account.latest(_cancel);
      if (!mounted || !_account.active) return;
      if (job == null || job.published) {
        catMessage(context, '暂无可继续的识别任务');
        return;
      }
      _jobId = job.id;
      _resumeCrops.clear();
      _selected = 0;
      _pollAttempts = 0;
      _applyJob(job);
    } catch (error) {
      if (mounted && _account.active) catMessage(context, catErrorText(error));
    } finally {
      if (_active) setState(() => _checkingLast = false);
    }
  }

  void _applyJob(CatJob job) {
    if (!_active) return;
    _poll?.cancel();
    setState(() {
      _job = job;
      if (_selected >= job.regions.length) _selected = 0;
      _error = job.state != 'failed'
          ? null
          : switch (job.code) {
              'campus_cat_invalid_photo' => '照片无法识别，请换一张',
              'campus_cat_preview_busy' => '识别服务繁忙，请稍后再试',
              'campus_cat_account_unavailable' => '当前账号不能执行识猫',
              _ => '识别失败，请重试',
            };
    });
    if (job.running) {
      if (_pollAttempts >= _maxPollAttempts) {
        setState(() => _error = '识别耗时较长，请点击重试继续查看结果');
        return;
      }
      _pollAttempts++;
      _poll = Timer(const Duration(seconds: 2), _checkJob);
    }
  }

  Future<void> _checkJob() async {
    if (!_active || _jobId == null) return;
    try {
      _applyJob(await _account.job(_jobId!, _cancel));
    } catch (error) {
      if (!_active) return;
      setState(() {
        _expired = catErrorStatus(error) == 404;
        _error = _expired ? '识别任务已过期，请重新选图。' : catErrorText(error);
      });
    }
  }

  Future<void> _publish() async {
    final published = await showCatPage<bool>(
      context,
      _CatPublication(
        account: _account,
        job: _job!,
        initialTime: _takenAt,
      ),
    );
    if (published == true && mounted && _account.active) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_account.active) {
      return const CatScaffold(
          title: '拍照识猫',
          body: CatStateView(title: '登录状态已变化', icon: Icons.lock_outline));
    }
    if (_job?.running == true || _sending || _expired) {
      final progress = _job?.state == 'queued' ? '照片已提交，正在排队' : '正在识别照片';
      return CatScaffold(
        title: '拍照识猫',
        body: _error == null
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(_sending ? '正在发送照片' : progress),
              ]))
            : CatStateView(
                title: _error!,
                icon: Icons.cloud_off_outlined,
                action: _expired ? '从相册选图' : '重试',
                onAction: _expired
                    ? () => _pick(ImageSource.gallery)
                    : () {
                        _pollAttempts = 0;
                        setState(() => _error = null);
                        _checkJob();
                      },
              ),
        footer: _expired && _canTakePhoto
            ? OutlinedButton.icon(
                onPressed: _reading ? null : () => _pick(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('重新拍照'),
              )
            : null,
      );
    }
    if (_job?.state == 'done') return _result();
    return _input();
  }

  Widget _input() {
    final tokens = AppThemeTokens.of(context);
    final reference = widget.reference;
    final photo = _photo;
    return CatScaffold(
      title: reference != null ? '补一条目击' : '拍照识猫',
      footer: photo == null
          ? null
          : FilledButton(
              onPressed: _reading ? null : _recognize,
              child: Text(_job?.state == 'failed' ? '重新识别' : '同意并识别'),
            ),
      body: ListView(
        padding: catPadding,
        children: [
          Text(photo == null ? '拍照或从相册选图' : '确认识别照片',
              style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 14),
          if (photo != null)
            AspectRatio(
              aspectRatio: 1.5,
              child: CatPhoto(
                  bytes: photo,
                  fit: BoxFit.contain,
                  onTap: () =>
                      viewCatPhoto(context, bytes: photo, account: _account)),
            )
          else
            CatCard(
              padding: const EdgeInsets.symmetric(vertical: 37),
              child: Icon(Icons.add_a_photo_outlined,
                  size: 42, color: tokens.primary),
            ),
          const SizedBox(height: 12),
          Row(children: [
            if (_canTakePhoto) ...[
              Expanded(
                  child: OutlinedButton.icon(
                onPressed: _reading ? null : () => _pick(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(photo == null ? '拍照' : '重新拍照'),
              )),
              const SizedBox(width: 10),
            ],
            Expanded(
                child: OutlinedButton.icon(
              onPressed: _reading ? null : () => _pick(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(photo == null ? '从相册选图' : '从相册换图'),
            )),
          ]),
          if (_reading || _checkingLast) const LinearProgressIndicator(),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: tokens.error)),
            if (_cameraDenied)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _openCameraSettings,
                  child: const Text('打开设置'),
                ),
              ),
          ],
          if (reference != null) ...[
            const SizedBox(height: 16),
            CatCard(
              child: ListTile(
                leading: SizedBox.square(
                    dimension: 46,
                    child: CatPhoto(
                        url: _account.api.publicUrl(reference.thumb),
                        radius: 8)),
                title: const Text('比对参考'),
                subtitle: Text(reference.name),
              ),
            ),
          ],
          if (photo != null) ...[
            const SizedBox(height: 16),
            const CatCard(
              selected: true,
              child: ListTile(
                leading: Icon(Icons.lock_outline),
                title: Text('本次识别仅自己可见'),
                subtitle: Text('继续即同意将这张照片发送至沈理校园的统一 AI 服务。'),
              ),
            ),
          ] else if (reference == null)
            TextButton(
              onPressed: _checkingLast || _reading ? null : _resume,
              child: const Text('继续上次识猫'),
            ),
        ],
      ),
    );
  }

  Widget _result() {
    final job = _job!;
    if (job.regions.isEmpty) {
      return CatScaffold(
        title: '识猫结果',
        body: CatStateView(
          title: '未找到猫咪',
          icon: Icons.pets_rounded,
          description: '换一张主体更清晰的猫咪照片。',
          action: '从相册换图',
          onAction: _reading ? null : () => _pick(ImageSource.gallery),
        ),
        footer: _canTakePhoto
            ? OutlinedButton.icon(
                onPressed: _reading ? null : () => _pick(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('重新拍照'),
              )
            : null,
      );
    }
    final tokens = AppThemeTokens.of(context);
    final regions = job.regions;
    final currentRegion = regions[_selected];
    final matches = currentRegion.matches;
    Future<Uint8List>? resumePreview;
    if (_photo == null && currentRegion.canPublish) {
      resumePreview = _resumeCrops[_selected] ??=
          _account.crop(job.id, _selected, _cancel);
    }
    return CatScaffold(
      title: '识猫结果',
      body: ListView(
        padding: catPadding,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text('找到 ${regions.length} 只猫',
                  style: Theme.of(context).textTheme.headlineSmall),
              const Chip(
                  avatar: Icon(Icons.lock_outline, size: 17),
                  label: Text('仅自己可见')),
            ],
          ),
          if (_photo case final photo?) ...[
            const SizedBox(height: 12),
            _RegionsPhoto(
              bytes: photo,
              imageSize: _photoSize,
              regions: regions,
              selected: _selected,
              onSelected: (index) => setState(() => _selected = index),
            ),
          ] else if (resumePreview != null) ...[
            const SizedBox(height: 12),
            AspectRatio(
              aspectRatio: 1.35,
              child: FutureBuilder<Uint8List>(
                key: ValueKey('${job.id}-$_selected'),
                future: resumePreview,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return CatCard(
                      child: Center(
                        child: TextButton.icon(
                          onPressed: () => setState(() {
                            _resumeCrops[_selected] =
                                _account.crop(job.id, _selected, _cancel);
                          }),
                          icon: const Icon(Icons.refresh),
                          label: const Text('重试加载裁剪预览'),
                        ),
                      ),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const CatCard(
                        child: Center(child: CircularProgressIndicator()));
                  }
                  final bytes = snapshot.data!;
                  return CatPhoto(
                    bytes: bytes,
                    fit: BoxFit.contain,
                    label: '猫咪 ${_selected + 1} 裁剪预览',
                    onTap: () =>
                        viewCatPhoto(context, bytes: bytes, account: _account),
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (var i = 0; i < regions.length; i++)
                ChoiceChip(
                  label: Text('猫咪 ${i + 1}'),
                  selected: _selected == i,
                  onSelected: (_) => setState(() => _selected = i),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Text('猫咪 ${_selected + 1} 的相似档案',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (matches.isEmpty)
            Text('没有找到相似档案', style: TextStyle(color: tokens.textSecondary)),
          for (final match in matches)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: CatCard(
                onTap: () => widget.openCat(context, match.id),
                child: ListTile(
                  leading: SizedBox.square(
                    dimension: 48,
                    child: CatPhoto(
                      url: match.thumb == null
                          ? null
                          : _account.api.publicUrl(match.thumb!),
                      radius: 8,
                    ),
                  ),
                  title: Text(match.name),
                  subtitle: const Text('可能是同一只猫'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                ),
              ),
            ),
          if (!regions[_selected].canPublish)
            Text('这只猫暂无可公开的裁剪图', style: TextStyle(color: tokens.textSecondary)),
        ],
      ),
      footer: Row(
        children: [
          if (regions.any((region) => region.canPublish)) ...[
            OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('完成')),
            const SizedBox(width: 12),
            Expanded(
                child: FilledButton(
                    onPressed: _publish, child: const Text('预览投稿'))),
          ] else
            Expanded(
                child: FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('完成'))),
        ],
      ),
    );
  }
}

class _RegionsPhoto extends StatelessWidget {
  const _RegionsPhoto({
    required this.bytes,
    required this.imageSize,
    required this.regions,
    required this.selected,
    required this.onSelected,
  });

  final Uint8List bytes;
  final Size? imageSize;
  final List<CatRegion> regions;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final size = imageSize ??
        (() {
          final info = image.JpegDecoder().startDecode(bytes);
          return info == null
              ? const Size(4, 3)
              : Size(info.width.toDouble(), info.height.toDouble());
        })();
    return AspectRatio(
      aspectRatio: size.width / size.height < 1 ? 1 : size.width / size.height,
      child: LayoutBuilder(builder: (context, constraints) {
        final frame = constraints.biggest;
        final fitted = applyBoxFit(BoxFit.contain, size, frame);
        final rect =
            Alignment.center.inscribe(fitted.destination, Offset.zero & frame);
        return Stack(
          fit: StackFit.expand,
          children: [
            CatPhoto(bytes: bytes, fit: BoxFit.contain),
            for (var i = 0; i < regions.length; i++)
              Positioned.fromRect(
                rect: Rect.fromLTWH(
                  rect.left + regions[i].bounds.left * rect.width,
                  rect.top + regions[i].bounds.top * rect.height,
                  regions[i].bounds.width * rect.width,
                  regions[i].bounds.height * rect.height,
                ),
                child: GestureDetector(
                  onTap: () => onSelected(i),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                          color: selected == i ? tokens.primary : Colors.white,
                          width: 2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: CircleAvatar(
                        radius: 10,
                        backgroundColor: tokens.primary,
                        foregroundColor: tokens.onPrimary,
                        child: Text('${i + 1}',
                            style: const TextStyle(fontSize: 11)),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      }),
    );
  }
}

class _CatPublication extends StatefulWidget {
  const _CatPublication({
    required this.account,
    required this.job,
    this.initialTime,
  });
  final CatAccount account;
  final CatJob job;
  final DateTime? initialTime;

  @override
  State<_CatPublication> createState() => _CatPublicationState();
}

class _CatPublicationState extends State<_CatPublication> {
  CatAccount get _account => widget.account;
  final _cancel = CancelToken();
  final _selected = <int>{};
  final _crops = <int, Future<Uint8List>>{};
  late DateTime _time = widget.initialTime ?? DateTime.now();
  bool _saving = false;
  String? _error;

  bool get _active => mounted && _account.active;

  @override
  void initState() {
    super.initState();
    _account.auth.addListener(_sessionChanged);
    for (var i = 0; i < widget.job.regions.length; i++) {
      if (widget.job.regions[i].canPublish) _crops[i] = _loadCrop(i);
    }
  }

  Future<Uint8List> _loadCrop(int index) =>
      _account.crop(widget.job.id, index, _cancel);

  @override
  void dispose() {
    _account.auth.removeListener(_sessionChanged);
    _cancel.cancel();
    super.dispose();
  }

  void _sessionChanged() {
    if (_account.active) return;
    _cancel.cancel();
    setState(() {
      _crops.clear();
      _selected.clear();
    });
  }

  Future<void> _changeTime() async {
    final now = DateTime.now();
    final day = await showDatePicker(
        context: context,
        initialDate: _time,
        firstDate: DateTime(1970),
        lastDate: now);
    if (day == null || !mounted || !_account.active) return;
    final clock = await showTimePicker(
        context: context, initialTime: TimeOfDay.fromDateTime(_time));
    if (clock == null || !mounted || !_account.active) return;
    final time =
        DateTime(day.year, day.month, day.day, clock.hour, clock.minute);
    if (time.isAfter(DateTime.now())) {
      catMessage(context, '目击时间不能晚于现在');
      return;
    }
    setState(() => _time = time);
  }

  Future<void> _submit() async {
    if (_saving || _selected.isEmpty || !_active) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _account.publish(widget.job.id, _selected, _time, _cancel);
      if (!mounted || !_account.active) return;
      catMessage(context, '投稿已提交，等待管理员审核');
      Navigator.pop(context, true);
    } catch (error) {
      if (!_active) return;
      setState(() {
        _error = catErrorStatus(error) == 404
            ? '识别已过期，请返回重新识猫。'
            : catErrorText(error);
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_account.active) {
      return const CatScaffold(
          title: '公开预览',
          body: CatStateView(title: '登录状态已变化', icon: Icons.lock_outline));
    }
    final tokens = AppThemeTokens.of(context);
    return CatScaffold(
      title: '公开预览',
      body: ListView(
        padding: catPadding,
        children: [
          Text('选择要投稿的猫', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 6),
          Text('点按图像可查看完整裁剪图', style: TextStyle(color: tokens.textSecondary)),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (context, constraints) {
            final width = (constraints.maxWidth - 12) / 2;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final entry in _crops.entries)
                  SizedBox(width: width, child: _tile(entry.key, entry.value)),
              ],
            );
          }),
          const SizedBox(height: 14),
          CatCard(
            onTap: _saving ? null : _changeTime,
            child: ListTile(
              leading: const Icon(Icons.schedule_rounded),
              title: const Text('目击时间'),
              subtitle: Text(catTime(_time, clock: true)),
              trailing: const Text('修改'),
            ),
          ),
          const SizedBox(height: 14),
          CatCard(
            selected: true,
            child: ListTile(
              leading: const Icon(Icons.visibility_outlined),
              title: Text('本次将提交 ${_selected.length} 张裁剪图'),
              subtitle: const Text('管理员审核通过后，裁剪图和目击时间会用于图鉴或待辨认投票。'),
            ),
          ),
          const SizedBox(height: 10),
          Text('提交后可在「我的投稿」撤回', style: TextStyle(color: tokens.textSecondary)),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: tokens.error)),
          ],
        ],
      ),
      footer: FilledButton(
        onPressed: _selected.isEmpty || _saving ? null : _submit,
        child: Text(_saving
            ? '正在提交…'
            : _error != null
                ? '重试提交'
                : '确认公开投稿'),
      ),
    );
  }

  Widget _tile(int index, Future<Uint8List> crop) => CatCard(
        selected: _selected.contains(index),
        padding: const EdgeInsets.all(6),
        child: FutureBuilder<Uint8List>(
          future: crop,
          builder: (context, snapshot) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                  aspectRatio: 1,
                  child: snapshot.hasError
                      ? TextButton(
                          onPressed: () =>
                              setState(() => _crops[index] = _loadCrop(index)),
                          child: const Text('重试加载裁剪图'))
                      : snapshot.hasData
                          ? CatPhoto(
                              bytes: snapshot.data,
                              radius: 10,
                              fit: BoxFit.contain,
                              onTap: () => viewCatPhoto(context,
                                  bytes: snapshot.data, account: _account))
                          : const Center(child: CircularProgressIndicator())),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text('猫咪 ${index + 1}'),
                value: _selected.contains(index),
                onChanged: !snapshot.hasData || _saving
                    ? null
                    : (value) => setState(() {
                          if (value == true) {
                            _selected.add(index);
                          } else {
                            _selected.remove(index);
                          }
                        }),
              ),
            ],
          ),
        ),
      );
}
