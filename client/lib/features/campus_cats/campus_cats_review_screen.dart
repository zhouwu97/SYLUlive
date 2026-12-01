import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';

class CampusCatsReviewScreen extends StatelessWidget {
  const CampusCatsReviewScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    return Scaffold(
      appBar: AppBar(title: const Text('目击审核')),
      body: SafeArea(
        child: user != null && user.isAdmin && auth.isLoggedIn
            ? _ReviewBody(
                key: ValueKey((user.id, auth.accountSessionEpoch)),
                auth: auth,
                userId: user.id,
                epoch: auth.accountSessionEpoch,
              )
            : const Center(child: Text('请使用管理员账号审核。')),
      ),
    );
  }
}

class _ReviewBody extends StatefulWidget {
  const _ReviewBody({
    super.key,
    required this.auth,
    required this.userId,
    required this.epoch,
  });

  final AuthProvider auth;
  final int userId;
  final int epoch;

  @override
  State<_ReviewBody> createState() => _ReviewBodyState();
}

class _ReviewBodyState extends State<_ReviewBody> {
  static const _route = '/campus-cats/reviews';
  final _cancel = CancelToken();
  List<dynamic>? _sightings;
  List<dynamic> _cats = [];
  String? _error;
  bool _saving = false;

  bool get _active =>
      mounted && widget.auth.accountSessionEpoch == widget.epoch;

  Options _options({ResponseType? responseType}) => Options(
        responseType: responseType,
        extra: {
          'expectedAuthSessionEpoch': widget.epoch,
          'expectedAuthUserId': widget.userId,
          'skipAuthLogout': true,
        },
      );

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _sightings = null;
    });
    try {
      final response = await widget.auth.dio.get<Map<String, dynamic>>(
        _route,
        options: _options(),
        cancelToken: _cancel,
      );
      if (!_active) return;
      setState(() {
        _sightings = response.data!['sightings'] as List<dynamic>;
        _cats = response.data!['cats'] as List<dynamic>;
      });
    } on DioException catch (error) {
      if (_active) {
        setState(() => _error = _message(error, '审核列表加载失败，请稍后重试。'));
      }
    }
  }

  String _message(DioException error, String fallback) {
    final data = error.response?.data;
    return data is Map && data['message'] is String
        ? data['message'] as String
        : fallback;
  }

  Future<void> _open(int id) async {
    final messenger = ScaffoldMessenger.of(context);
    final photo = widget.auth.dio.get<List<int>>(
      '$_route/$id/photo',
      options: _options(responseType: ResponseType.bytes),
      cancelToken: _cancel,
    );
    var reason = '';
    int? catId;
    final decision = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: widget.auth,
        builder: (context, _) {
          if (!_active || widget.auth.user?.isAdmin != true) {
            return AlertDialog(
              content: const Text('账号已切换，请重新打开审核。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('关闭'),
                ),
              ],
            );
          }
          return StatefulBuilder(
            builder: (context, update) => AlertDialog(
              title: Text('目击 #$id'),
              scrollable: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FutureBuilder<Response<List<int>>>(
                    future: photo,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) return const Text('照片暂不可用。');
                      final image = snapshot.data?.data;
                      if (image == null) return const LinearProgressIndicator();
                      return Image.memory(
                        Uint8List.fromList(image),
                        height: 180,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Text('照片暂不可用。'),
                      );
                    },
                  ),
                  DropdownButtonFormField<int>(
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '归入档案'),
                    items: [
                      for (final cat in _cats)
                        DropdownMenuItem(
                          value: cat['id'] as int,
                          child: Text(cat['name'] as String,
                              overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (value) => update(() => catId = value),
                  ),
                  TextField(
                    onChanged: (value) => update(() => reason = value),
                    maxLength: 800,
                    decoration: const InputDecoration(labelText: '审核理由'),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: reason.trim().isEmpty
                      ? null
                      : () => Navigator.of(context).pop({
                            'action': 'reject',
                            'reason': reason.trim(),
                          }),
                  child: const Text('驳回'),
                ),
                FilledButton(
                  onPressed: catId == null || reason.trim().isEmpty
                      ? null
                      : () => Navigator.of(context).pop({
                            'action': 'match',
                            'reason': reason.trim(),
                            'cat_id': catId,
                          }),
                  child: const Text('确认归入'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (decision == null || !_active) return;
    setState(() => _saving = true);
    try {
      await widget.auth.dio.post<void>(
        '$_route/$id',
        data: decision,
        options: _options(),
        cancelToken: _cancel,
      );
      if (_active) await _load();
    } on DioException catch (error) {
      if (!_active) return;
      messenger.showSnackBar(
        SnackBar(content: Text(_message(error, '审核失败，请稍后重试。'))),
      );
      if (error.response?.statusCode == 409) await _load();
    } finally {
      if (_active) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final sightings = _sightings;
    if (error != null) {
      return Center(
        child: TextButton(onPressed: _load, child: Text('$error 点击重试')),
      );
    }
    if (sightings == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (sightings.isEmpty) const ListTile(title: Text('暂无待审核目击。')),
          for (final row in sightings)
            ListTile(
              title: Text('目击 #${row['id']} · ${row['area']}'),
              subtitle: Text(row['observed_at'] as String),
              enabled: !_saving,
              onTap: () => _open(row['id'] as int),
            ),
        ],
      ),
    );
  }
}
