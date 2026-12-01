import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../services/idempotency_key.dart';
import 'campus_cat_detail_screen.dart';
import 'campus_cats_ballot_screen.dart';
import 'campus_cats_client.dart';

class CampusCatsRecognitionScreen extends StatelessWidget {
  final CampusCatsClient atlas;

  const CampusCatsRecognitionScreen({super.key, required this.atlas});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    return Scaffold(
      appBar: AppBar(title: const Text('拍照识猫')),
      body: SafeArea(
        child: !auth.isLoggedIn || user == null
            ? Center(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pushNamed('/login'),
                  child: const Text('登录后识猫'),
                ),
              )
            : _RecognitionBody(
                key: ValueKey((user.id, auth.accountSessionEpoch)),
                atlas: atlas,
                auth: auth,
                userId: user.id,
                epoch: auth.accountSessionEpoch,
              ),
      ),
    );
  }
}

class _RecognitionBody extends StatefulWidget {
  final CampusCatsClient atlas;
  final AuthProvider auth;
  final int userId;
  final int epoch;

  const _RecognitionBody({
    super.key,
    required this.atlas,
    required this.auth,
    required this.userId,
    required this.epoch,
  });

  @override
  State<_RecognitionBody> createState() => _RecognitionBodyState();
}

class _RecognitionBodyState extends State<_RecognitionBody> {
  static const _route = '/campus-cats/recognitions';
  final _cancel = CancelToken();
  Uint8List? _photo;
  String? _requestId;
  String? _state;
  String? _error;
  VoidCallback? _retry;
  Map<String, dynamic>? _result;
  bool _accepted = false;
  bool _loginRequired = false;
  bool _busy = false;
  bool _everChecked = false;

  bool get _active =>
      mounted && widget.auth.accountSessionEpoch == widget.epoch;

  Options get _sessionOptions => Options(
        followRedirects: false,
        extra: {
          'expectedAuthSessionEpoch': widget.epoch,
          'expectedAuthUserId': widget.userId,
          // 识猫接口的 401 不应升级为整个 App 的会话失效。
          'skipAuthLogout': true,
        },
      );

  @override
  void initState() {
    super.initState();
    _resume();
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _retry = null;
    });
    try {
      final photo = await ImagePicker().pickImage(
        source: source,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 85,
      );
      if (!_active || photo == null) return;
      if (await photo.length() > 6 * 1024 * 1024) {
        if (_active) setState(() => _error = '照片超过 6 MiB，请换一张较小的照片。');
        return;
      }
      final bytes = await photo.readAsBytes();
      if (!_active) return;
      setState(() {
        _photo = bytes;
        _requestId = newIdempotencyKey('cats');
        _accepted = false;
        _state = null;
        _result = null;
      });
    } catch (_) {
      if (_active) setState(() => _error = '无法打开相机或相册，请检查权限后再试。');
    } finally {
      if (_active) setState(() => _busy = false);
    }
  }

  Future<void> _resume() => _run(restore: true);

  Future<void> _run({bool restore = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _retry = null;
      if (!restore && !_accepted) _state = 'uploading';
    });
    try {
      final dio = widget.auth.dio;
      Map<String, dynamic>? task;
      if (restore) {
        task = (await dio.get<Map<String, dynamic>>(
          '$_route/latest',
          cancelToken: _cancel,
          options: _sessionOptions,
        ))
            .data;
      } else if (_accepted) {
        task = await _readTask(dio, _requestId!);
      } else {
        final bytes = _photo!;
        final photo = bytes.length < 256 * 1024
            ? base64Encode(bytes)
            : await compute(base64Encode, bytes);
        if (!_active) return;
        task = (await dio.put<Map<String, dynamic>>(
          '$_route/$_requestId',
          data: {'photo': photo, 'cloud_photo': true},
          cancelToken: _cancel,
          options: _sessionOptions,
        ))
            .data;
      }
      while (_active && task != null) {
        final current = task;
        setState(() {
          _accepted = true;
          _requestId = current['id'] as String;
          _state = current['state'] as String;
          _result = current['result'] as Map<String, dynamic>?;
        });
        if (_state != 'queued' && _state != 'running') break;
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!_active) return;
        task = await _readTask(dio, _requestId!);
      }
    } on DioException catch (error) {
      if (!_active) return;
      if (error.response?.statusCode == 401) {
        setState(() => _loginRequired = true);
        return;
      }
      if (error.response?.statusCode == 404 && restore && !_accepted) return;
      final data = error.response?.data;
      final detail = data is Map ? data['message'] : null;
      setState(() {
        if (error.response?.statusCode == 404 && _accepted) {
          _accepted = false;
          _state = null;
          _result = null;
          _requestId = _photo == null ? null : newIdempotencyKey('cats');
          _error = _photo == null ? '这次识别已过期，请重新选图。' : '这次识别已过期。你可以重新提交照片。';
        } else {
          _error = error.response?.statusCode == 404
              ? '识别服务暂未开放，请稍后再试。'
              : detail is String
                  ? detail
                  : '连接中断，请重试。';
          _retry = _accepted ? () => _run() : (restore ? _resume : null);
        }
      });
    } catch (_) {
      if (_active) {
        setState(() {
          _error = '无法处理这次识别，请重试。';
          _retry = _accepted ? () => _run() : (restore ? _resume : null);
        });
      }
    } finally {
      if (_active) {
        setState(() {
          _busy = false;
          _everChecked = true;
        });
      }
    }
  }

  Future<Map<String, dynamic>?> _readTask(Dio dio, String id) async =>
      (await dio.get<Map<String, dynamic>>(
        '$_route/$id',
        cancelToken: _cancel,
        options: _sessionOptions,
      ))
          .data;

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final photo = _photo;
    if (_loginRequired) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('登录状态已失效，请重新登录后识猫。'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.of(context).pushNamed('/login'),
              child: const Text('去登录'),
            ),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          '拍摄猫的脸和身体，合照尽量让每只猫清楚可见。',
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _pick(ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined),
              label: const Text('拍照'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _pick(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('从相册选图'),
            ),
          ],
        ),
        if (photo != null) ...[
          const SizedBox(height: 12),
          Image.memory(
            photo,
            height: 210,
            fit: BoxFit.contain,
            semanticLabel: '本次选择的照片',
            errorBuilder: (_, __, ___) => const Text('无法预览这张照片。'),
          ),
        ],
        const SizedBox(height: 14),
        if (photo != null && !_accepted) ...[
          const Text(
              '提交后，照片将用于本次识别；识别到的猫咪会按规则自动归入已有档案、自动新建公开档案，或发布 24 小时用户投票。启用云端模型时，照片内容也会交给模型服务分析。'),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : () => _run(),
            child: const Text('同意并开始识别'),
          ),
        ],
        if (_busy || _state == 'done' || _state == 'failed')
          Semantics(
            liveRegion: true,
            child: Text(switch (_state) {
              'uploading' => '正在上传照片…',
              'queued' => '正在排队，可以返回图鉴后再看。',
              'running' => '正在识别，可以稍后回来查看。',
              'done' => '识别结果',
              'failed' => result?['message'] as String? ?? '识别未完成，请重新选图提交。',
              _ => _everChecked ? '正在处理…' : '正在查询最近的识别…',
            }),
          ),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) ...[
          Text(_error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (_retry != null)
            TextButton(
              onPressed: _busy ? null : _retry,
              child: const Text('重新查询'),
            ),
        ],
        if (_state == 'done' && result != null)
          ..._resultWidgets(context, result),
      ],
    );
  }

  List<Widget> _resultWidgets(
      BuildContext context, Map<String, dynamic> result) {
    if (result['scene_reason'] == 'uniform_image') {
      return const [Text('照片是纯色，画面中没有可辨认的猫。')];
    }
    if (result['scene_reason'] == 'low_contrast') {
      return const [Text('画面对比度太低，无法判断是否有猫。请换一张主体更清楚的照片。')];
    }
    if (result['scene_status'] == 'unavailable') {
      return const [Text('识别服务暂不可用，本次照片未分析。请稍后再试。')];
    }
    final detected = (result['cats'] as List).cast<Map<String, dynamic>>();
    return [
      if (result['cloud_enabled'] == false ||
          result['cloud_status'] == 'disabled')
        const Text('云端模型暂不可用。以下仅为本地初筛。')
      else if (result['cloud_status'] == 'unavailable')
        const Text('本次云端复核暂不可用，猫咪身份尚未确认。')
      else if (result['cloud_status'] == 'partial')
        const Text('本次仅完成部分云端复核，请查看每只猫的识别结果。'),
      if (detected.isEmpty)
        Text(result['scene_status'] == 'no_cat'
            ? '没有检测到猫。'
            : '暂未确认照片里有猫，可以换一张更清楚的照片。'),
      for (final (index, cat) in detected.indexed)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  cat['status'] == 'possible_match'
                      ? '第 ${index + 1} 只 · 可能是 ${cat['cat_name']}'
                      : '第 ${index + 1} 只 · 暂未确认身份',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (cat['box'] case [num x, num y, num w, num h]
                    when detected.length > 1)
                  Text(_boxLocation(x + w / 2, y + h / 2)),
                if (cat['breed_hint'] case final String breed
                    when breed.isNotEmpty)
                  Text('品种推测 · $breed'),
                if ((cat['candidates'] as List).isNotEmpty)
                  const Text('外观相似的档案，可点开对照'),
                for (final candidate in (cat['candidates'] as List).cast<Map>())
                  _candidate(context, candidate),
              ],
            ),
          ),
        ),
      if (result['archive'] case final Map archive)
        if (archive['state'] == 'archived')
          _archiveCard(context, archive)
        else if (archive['state'] == 'error')
          const Text('识别已完成，但档案暂未写入。请重新选图后再提交。')
        else if (archive['state'] == 'duplicate')
          const Text('这张照片已提交过，图鉴没有新增目击。'),
    ];
  }

  Widget _archiveCard(BuildContext context, Map archive) {
    final items = (archive['items'] as List).cast<Map>();
    if (items.isEmpty) return const SizedBox.shrink();
    final hasBallot = items.any((item) => item['decision'] == 'ballot');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('本次归档', style: Theme.of(context).textTheme.titleMedium),
            for (final (index, item) in items.indexed)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(switch (item['decision']) {
                  'attach' => '第 ${index + 1} 只 · 已归入「${item['cat_name']}」',
                  'new' => '第 ${index + 1} 只 · 已自动新建档案「${item['cat_name']}」',
                  'ballot' => '第 ${index + 1} 只 · 已发布 24 小时投票，等待大家辨认',
                  _ => '第 ${index + 1} 只 · 已记录',
                }),
              ),
            if (hasBallot)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          ChangeNotifierProvider<AuthProvider>.value(
                        value: widget.auth,
                        child: const CampusCatsBallotScreen(),
                      ),
                    ),
                  ),
                  child: const Text('去投票'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _boxLocation(num x, num y) {
    final column = x < 1 / 3
        ? 0
        : x < 2 / 3
            ? 1
            : 2;
    final row = y < 1 / 3
        ? 0
        : y < 2 / 3
            ? 1
            : 2;
    const positions = [
      ['左上', '上方', '右上'],
      ['左侧', '中央', '右侧'],
      ['左下', '下方', '右下'],
    ];
    return '画面${positions[row][column]}';
  }

  Widget _candidate(BuildContext context, Map candidate) {
    final id = candidate['id'] as int;
    final image = CampusCatsClient.resolveMediaUrl(
      (candidate['thumbnail_url'] ?? candidate['photo_url'] ?? '') as String,
      baseUrl: widget.atlas.baseUrl,
    );
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: image.isEmpty
          ? const Icon(Icons.pets)
          : Image.network(
              image,
              width: 42,
              height: 42,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const Icon(Icons.pets),
            ),
      title: Text(candidate['name'] as String),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CampusCatDetailScreen(catId: id, client: widget.atlas),
      )),
    );
  }
}
