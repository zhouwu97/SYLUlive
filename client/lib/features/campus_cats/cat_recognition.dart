import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';

import '../../platform/app_platform.dart';
import '../../platform/contracts/external_navigator.dart';
import '../../services/request_id.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_dialog.dart';
import 'cat_api.dart';
import 'cat_location.dart';
import 'cat_layout.dart';
import 'cat_community.dart' show CatReceipts;

const _maximumPhotoBytes = 20 << 20;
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

({
  Uint8List bytes,
  int width,
  int height,
  DateTime? takenAt,
  CatPoint? point,
  int? accuracy
}) _prepareCatPhoto(Uint8List original) {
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
  final point = photoSightingPoint(decoded.exif);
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
    point: point?.point,
    accuracy: point?.accuracy,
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
  CatPoint? _photoPoint;
  int? _siteAccuracy;
  DateTime? _capturedAt;
  CatJson? _cameraWindow;
  static const _androidPhotos = MethodChannel("shenliyuan/cat_photo");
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
  _PublicationDraft? _draft;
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
          ? await ExternalNavigator.current().open(Uri.parse('app-settings:'))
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
      _draft = null;
      _photo = null;
      _photoPoint = null;
      _cameraWindow = null;
      _capturedAt = null;
      _siteAccuracy = null;
      _takenAt = null;
      _job = null;
    });
  }

  Future<void> _pick(ImageSource source, {bool originalFile = false}) async {
    if (_reading || _sending || _checkingLast || !_active) return;
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      CatFix? before, after;
      DateTime? opened, returned;
      if (source == ImageSource.camera) {
        final useFix = await showAppDialog<bool>(
            context: context,
            builder: (dialog) => AppAlertDialog(
                    title: const Text('现场拍摄地点核验'),
                    content: const Text(
                        '可在打开相机前、拍摄返回后各取一次前台位置，将两次测量与本次拍摄绑定。请在同一地点于 90 秒内拍完并确认；不会在相册补传时追加定位。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialog),
                          child: const Text('取消')),
                      TextButton(
                          onPressed: () => Navigator.pop(dialog, false),
                          child: const Text('仅用照片自带 GPS')),
                      FilledButton(
                          onPressed: () => Navigator.pop(dialog, true),
                          child: const Text('定位并拍照'))
                    ]));
        if (!_active || useFix == null) return;
        if (useFix) {
          before = await currentSightingPoint();
          if (!_active) return;
          opened = DateTime.now().toUtc();
          if (opened.difference(before.sampledAt).inMilliseconds > 15000 ||
              before.sampledAt
                  .isAfter(opened.add(const Duration(seconds: 2)))) {
            throw const SightingLocationError('没有取得本次拍摄的新位置，请重新拍照。');
          }
        }
      }
      final Uint8List original;
      if (originalFile && AppPlatforms.current.isAndroid) {
        final bytes =
            await _androidPhotos.invokeMethod<Uint8List>('pickOriginal');
        if (!_active || bytes == null) return;
        original = bytes;
      } else if (source == ImageSource.gallery && AppPlatforms.current.isOhos) {
        final bytes = await const MethodChannel('shenliyuan/cat_location')
            .invokeMethod<Uint8List>('pickPhoto', _maximumPhotoBytes);
        if (!_active || bytes == null) return;
        original = bytes;
      } else {
        final file =
            await _picker.pickImage(source: source, requestFullMetadata: true);
        if (file == null) return;
        try {
          if (!_active) return;
          if (before != null) {
            returned = DateTime.now().toUtc();
            if (returned.difference(opened!) > const Duration(seconds: 90)) {
              throw const SightingLocationError('拍摄确认已超时，请在目击现场重新拍照。');
            }
            // 返回相机的第一步就是采样，不等照片解码，也不允许事后点击补绑。
            after = await currentSightingPoint();
            if (!_active) return;
            if (after.sampledAt
                    .isBefore(returned.subtract(const Duration(seconds: 2))) ||
                after.sampledAt
                    .isAfter(returned.add(const Duration(seconds: 20)))) {
              throw const SightingLocationError('没有取得拍摄返回时的新位置，请在现场重新拍照。');
            }
          }
          if (await file.length() > _maximumPhotoBytes) {
            throw const FormatException('原图超过 20 MiB，请换一张');
          }
          original = await file.readAsBytes();
        } finally {
          if (AppPlatforms.current.isAndroid) {
            await _androidPhotos.invokeMethod<void>(
                'releasePickerCopy', file.path);
          }
        }
      }
      final prepared = await compute(_prepareCatPhoto, original);
      if (!_active) return;
      _poll?.cancel();
      setState(() {
        _draft = null;
        _photo = prepared.bytes;
        _photoSize = Size(
          prepared.width.toDouble(),
          prepared.height.toDouble(),
        );
        _takenAt = prepared.takenAt;
        _photoPoint = prepared.point ?? after?.point;
        _siteAccuracy =
            prepared.point != null ? prepared.accuracy : after?.accuracy;
        _cameraWindow = null;
        _capturedAt = null;
        if (prepared.point == null && before != null && after != null) {
          final exifTime = prepared.takenAt?.toUtc();
          _capturedAt = (exifTime != null &&
                  !exifTime
                      .isBefore(opened!.subtract(const Duration(seconds: 1))) &&
                  !exifTime.isAfter(returned!))
              ? exifTime
              : returned;
          _cameraWindow = {
            'start_lat_e3': before.point.lat,
            'start_lon_e3': before.point.lon,
            'start_accuracy_m': before.accuracy,
            'start_fix_at': before.sampledAt.toIso8601String(),
            'opened_at': opened!.toIso8601String(),
            'returned_at': returned!.toIso8601String(),
            'end_fix_at': after.sampledAt.toIso8601String()
          };
        }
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
        _error = error.code == 'CACHE_CLEANUP'
            ? '未能清理本次临时照片，请重试。'
            : error.code == 'TOO_LARGE'
                ? '原图超过 20 MiB，请换一张'
                : _cameraDenied
                    ? '相机权限未开启，可从相册选图。'
                    : '无法打开照片，请从相册重试。';
      });
    } on SightingLocationError catch (error) {
      if (_active) setState(() => _error = error.message);
    } on FormatException catch (error) {
      if (_active) setState(() => _error = error.message);
    } catch (_) {
      if (_active) setState(() => _error = '照片无法打开，请换一张');
    } finally {
      if (_active) setState(() => _reading = false);
    }
  }

  Future<void> _recognize() async {
    final point = _photoPoint;
    if (!_active || _sending || _photo == null || point == null) return;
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
          await _account.recognize(id, _photo!, widget.reference?.id, _cancel, {
        'lat_e3': point.lat,
        'lon_e3': point.lon,
        'source': _cameraWindow == null ? 'photo' : 'camera',
        if (_cameraWindow != null) 'capture': _cameraWindow,
        if (_siteAccuracy != null) 'accuracy_m': _siteAccuracy,
        if (_cameraWindow != null)
          'captured_at': _capturedAt!.toUtc().toIso8601String()
      });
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
      if (_jobId != job.id) {
        _photo = null;
        _photoPoint = null;
        _takenAt = null;
        _draft = null;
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
    final job = _job!;
    final site = job.site;
    if (site == null) {
      catMessage(context, '该任务没有校内校验，请重新选图识别。');
      return;
    }
    if (_draft?.jobId != job.id) {
      final camera = site['source'] == 'camera';
      _draft = _PublicationDraft(
          job.id,
          camera
              ? DateTime.parse(site['captured_at'] as String).toLocal()
              : _takenAt ?? DateTime.now(),
          (lat: site['lat_e3'] as int, lon: site['lon_e3'] as int),
          !camera);
    }
    final draft = _draft!;
    final published = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (_) => _CatPublication(
        account: _account,
        job: job,
        photo: _photo,
        draft: draft,
      ),
    );
    if (published == true && mounted && _account.active) {
      final navigator = Navigator.of(context);
      final account = _account;
      final openCat = widget.openCat;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('已投稿，等待审核'),
        action: SnackBarAction(
            label: '查看投稿',
            onPressed: () {
              if (account.active && navigator.mounted) {
                navigator.push<void>(MaterialPageRoute(
                    builder: (_) =>
                        CatReceipts(account: account, onCat: openCat)));
              }
            }),
      ));
      navigator.pop(true);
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
              onPressed: _reading || _photoPoint == null ? null : _recognize,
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
          if (AppPlatforms.current.isAndroid)
            TextButton.icon(
                onPressed: _reading
                    ? null
                    : () => _pick(ImageSource.gallery, originalFile: true),
                icon: const Icon(Icons.folder_open),
                label: const Text('从文件选择原图')),
          const Text(
              '仅收录沈阳理工大学浑南校区的猫。继续识别即同意向本站提交约百米的拍摄地点以核验校界；坐标不发给 AI，默认不公开。'),
          if (photo != null && _photoPoint == null)
            const Text('此照片没有可核验的拍摄地点。请选带 GPS 的原图，或在校内现场重新拍照。')
          else if (photo != null)
            Text(
                '待核验：${_cameraWindow == null ? "照片拍摄地" : "现场位置"} · ${_photoPoint!.lat / 1000}°, ${_photoPoint!.lon / 1000}°'),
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
      resumePreview =
          _resumeCrops[_selected] ??= _account.crop(job.id, _selected, _cancel);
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

// 草稿只跟随当前账号的这一次识别，收起面板不丢选择，不写入本地存储。
class _PublicationDraft {
  _PublicationDraft(this.jobId, this.time, this.point, this.fromPhoto);
  final bool fromPhoto;
  CatPoint? point;
  bool sharePoint = false;
  final String jobId;
  DateTime time;
  String observation = '';
  final selected = <int>{};
}

class _CatPublication extends StatefulWidget {
  const _CatPublication({
    required this.account,
    required this.job,
    required this.draft,
    required this.photo,
  });
  final CatAccount account;
  final CatJob job;
  final _PublicationDraft draft;
  final Uint8List? photo;

  @override
  State<_CatPublication> createState() => _CatPublicationState();
}

class _CatPublicationState extends State<_CatPublication> {
  CatAccount get _account => widget.account;
  final _cancel = CancelToken();
  Set<int> get _selected => widget.draft.selected;
  late final _note = TextEditingController(text: widget.draft.observation);
  final _crops = <int, Future<Uint8List>>{};
  DateTime get _time => widget.draft.time;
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
    _note.dispose();
    super.dispose();
  }

  void _sessionChanged() {
    if (_account.active) return;
    _cancel.cancel();
    setState(() {
      widget.draft.observation = '';
      widget.draft.point = null;
      widget.draft.sharePoint = false;
      _note.clear();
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
    setState(() => widget.draft.time = time);
  }

  Future<void> _submit() async {
    if (_saving || _selected.isEmpty || !_active) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _account.publish(widget.job.id, _selected, _time, _cancel,
          observation: _note.text.trim(),
          shareLocation: widget.draft.sharePoint);
      if (!mounted || !_account.active) return;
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
    final tokens = AppThemeTokens.of(context);
    if (!_account.active) {
      return Material(
          child: SafeArea(
              child: CatStateView(
                  title: '登录状态已变化',
                  icon: Icons.lock_outline,
                  action: '关闭',
                  onAction: () => Navigator.pop(context))));
    }
    final theme = Theme.of(context);
    return PopScope(
        canPop: !_saving,
        child: Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: LayoutBuilder(builder: (context, bounds) {
            // 面板由正文撑高；空间不足时只滚动正文，投稿按钮始终贴底。
            return Column(children: [
              Expanded(child: LayoutBuilder(builder: (context, header) {
                if (widget.photo == null || header.maxHeight < 1) {
                  return const SizedBox.shrink();
                }
                return ExcludeSemantics(
                    child: Stack(fit: StackFit.expand, children: [
                  Image.memory(widget.photo!,
                      fit: BoxFit.cover, alignment: const Alignment(0, .35)),
                  const ColoredBox(color: Colors.black54),
                  if (header.maxHeight >= 48)
                    const Positioned(
                        left: 20,
                        top: 16,
                        child: Text('识猫结果',
                            style: TextStyle(color: Colors.white))),
                ]));
              })),
              ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: bounds.maxHeight),
                  child: Material(
                      color: tokens.card,
                      clipBehavior: Clip.antiAlias,
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(24)),
                      child: SafeArea(
                          top: false,
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            const SizedBox(height: 10),
                            Container(
                                width: 30,
                                height: 4,
                                decoration: BoxDecoration(
                                    color: tokens.divider,
                                    borderRadius: BorderRadius.circular(2))),
                            SizedBox(
                                height: 48,
                                child: NavigationToolbar(
                                  leading: IconButton(
                                      tooltip: '收起编辑页',
                                      icon: const Icon(Icons.close, size: 20),
                                      onPressed: _saving
                                          ? null
                                          : () => Navigator.pop(context)),
                                  middle: Text('写一条目击',
                                      style: theme.appBarTheme.titleTextStyle),
                                )),
                            Flexible(
                                child: ListView(
                                    shrinkWrap: true,
                                    primary: false,
                                    padding: const EdgeInsets.fromLTRB(
                                        20, 12, 20, 16),
                                    keyboardDismissBehavior:
                                        ScrollViewKeyboardDismissBehavior
                                            .onDrag,
                                    children: [
                                  TextField(
                                      controller: _note,
                                      enabled: !_saving,
                                      maxLength: 120,
                                      minLines: 2,
                                      maxLines: 4,
                                      style: theme.textTheme.bodyMedium,
                                      onChanged: (value) =>
                                          widget.draft.observation = value,
                                      decoration:
                                          const InputDecoration.collapsed(
                                                  hintText: '刚刚遇到了什么？（选填）')
                                              .copyWith(counterText: '')),
                                  if (widget.draft.point case final point?)
                                    SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: Text(widget.draft.fromPhoto
                                          ? '附上照片拍摄地'
                                          : '附上本次取得的当前位置'),
                                      subtitle: Text(
                                          '约 ${point.lat / 1000}°, ${point.lon / 1000}°；开启后，归档时在地图公开。'),
                                      value: widget.draft.sharePoint,
                                      onChanged: _saving
                                          ? null
                                          : (v) => setState(() =>
                                              widget.draft.sharePoint = v),
                                    ),
                                  const SizedBox(height: 18),
                                  Row(children: [
                                    Icon(Icons.photo_library_outlined,
                                        size: 18, color: tokens.textSecondary),
                                    const SizedBox(width: 8),
                                    Text('投稿照片',
                                        style: theme.textTheme.titleSmall)
                                  ]),
                                  const SizedBox(height: 10),
                                  _photos(),
                                  const SizedBox(height: 12),
                                  const Divider(height: 1),
                                  ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      onTap: _saving || !widget.draft.fromPhoto
                                          ? null
                                          : _changeTime,
                                      leading: const Icon(
                                          Icons.schedule_rounded,
                                          size: 19),
                                      minLeadingWidth: 20,
                                      title: const Text('目击时间'),
                                      trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(catTime(_time, clock: true),
                                                style:
                                                    theme.textTheme.bodySmall),
                                            const Icon(Icons.chevron_right,
                                                size: 18),
                                          ])),
                                ])),
                            Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(20, 8, 20, 16),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (_error != null)
                                        Semantics(
                                            liveRegion: true,
                                            child: Text(_error!,
                                                style: TextStyle(
                                                    color: tokens.error))),
                                      Text('审核后照片可用于辨认投票，归档后照片与观察公开。',
                                          textAlign: TextAlign.center,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                  color: tokens.textSecondary)),
                                      const SizedBox(height: 8),
                                      SizedBox(
                                          height: 48,
                                          child: FilledButton(
                                              onPressed:
                                                  _selected.isEmpty || _saving
                                                      ? null
                                                      : _submit,
                                              child: Text(_saving
                                                  ? '正在提交…'
                                                  : _selected.isEmpty
                                                      ? '投稿'
                                                      : '${_error == null ? "投稿" : "重试投稿"} · ${_selected.length} 张'))),
                                    ])),
                          ])))),
            ]);
          }),
        ));
  }

  Widget _photos() {
    final entries = _crops.entries.toList();
    return LayoutBuilder(builder: (context, bounds) {
      final height = (bounds.maxWidth * .47).clamp(120.0, 210.0);
      return Column(children: [
        for (var i = 0; i < entries.length; i += 2)
          Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 10, child: _tile(entries[i], height)),
                if (i + 1 < entries.length) ...[
                  const SizedBox(width: 9),
                  Expanded(flex: 12, child: _tile(entries[i + 1], height))
                ],
              ])),
      ]);
    });
  }

  Widget _tile(MapEntry<int, Future<Uint8List>> entry, double height) {
    final index = entry.key;
    final name = '猫咪 ${index + 1}';
    final selected = _selected.contains(index);
    final tokens = AppThemeTokens.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
          height: height,
          child: FutureBuilder<Uint8List>(
              future: entry.value,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                      child: TextButton(
                          onPressed: () =>
                              setState(() => _crops[index] = _loadCrop(index)),
                          child: const Text('重试加载裁剪图')));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                return Stack(fit: StackFit.expand, children: [
                  CatPhoto(
                      bytes: snapshot.data,
                      label: '放大$name',
                      radius: 12,
                      onTap: () => viewCatPhoto(context,
                          bytes: snapshot.data, account: _account)),
                  Positioned(
                      top: 0,
                      right: 0,
                      child: Semantics(
                          checked: selected,
                          child: IconButton(
                              tooltip: '选择$name投稿',
                              onPressed: _saving
                                  ? null
                                  : () => setState(() {
                                        if (!_selected.remove(index)) {
                                          _selected.add(index);
                                        }
                                      }),
                              icon: Container(
                                  width: 23,
                                  height: 23,
                                  decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: selected
                                          ? tokens.primary
                                          : tokens.card,
                                      border: Border.all(
                                          color: selected
                                              ? tokens.onPrimary
                                              : tokens.textSecondary,
                                          width: 1.5)),
                                  child: selected
                                      ? Icon(Icons.check,
                                          size: 16, color: tokens.onPrimary)
                                      : null)))),
                ]);
              })),
      const SizedBox(height: 6),
      Text(name, style: Theme.of(context).textTheme.bodySmall),
    ]);
  }
}
