import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';

/// 待辨认猫咪的用户投票页。服务端按 24 小时截止时的票数结算。
class CampusCatsBallotScreen extends StatelessWidget {
  const CampusCatsBallotScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    return Scaffold(
      appBar: AppBar(title: const Text('待辨认投票')),
      body: SafeArea(
        child: auth.isLoggedIn && user != null
            ? _BallotBody(
                key: ValueKey((user.id, auth.accountSessionEpoch)),
                auth: auth,
                epoch: auth.accountSessionEpoch,
                userId: user.id,
              )
            : Center(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pushNamed('/login'),
                  child: const Text('登录后投票'),
                ),
              ),
      ),
    );
  }
}

class _BallotBody extends StatefulWidget {
  const _BallotBody({
    super.key,
    required this.auth,
    required this.epoch,
    required this.userId,
  });

  final AuthProvider auth;
  final int epoch;
  final int userId;

  @override
  State<_BallotBody> createState() => _BallotBodyState();
}

class _BallotBodyState extends State<_BallotBody> {
  static const _route = '/campus-cats/ballots';

  List<Map<String, dynamic>>? _ballots;
  final Map<int, Uint8List?> _photos = {};
  final Map<int, int> _choices = {};
  String? _error;
  bool _loading = true;
  bool _expired = false;
  bool _voting = false;
  final _cancel = CancelToken();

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
    if (!_active) return;
    final auth = widget.auth;
    setState(() {
      _loading = true;
      _error = null;
      _expired = false;
    });
    try {
      final response = await auth.dio.get<Map<String, dynamic>>(
        _route,
        options: _options(),
        cancelToken: _cancel,
      );
      final ballots = ((response.data?['ballots'] as List?) ?? const [])
          .cast<Map<String, dynamic>>();
      if (!_active) return;
      setState(() {
        _ballots = ballots;
        for (final ballot in ballots) {
          final id = ballot['id'] as int;
          if (ballot['my_vote'] case final int vote) _choices[id] = vote;
        }
        _loading = false;
      });
      for (final ballot in ballots) {
        _loadPhoto(auth, ballot['id'] as int);
      }
    } on DioException catch (error) {
      if (!_active) return;
      setState(() {
        _expired = error.response?.statusCode == 401;
        _error = _expired ? null : _message(error, '投票列表加载失败，请稍后重试。');
        _loading = false;
      });
    }
  }

  Future<void> _login() async {
    await Navigator.of(context).pushNamed('/login');
    if (_active) await _load();
  }

  Future<void> _loadPhoto(AuthProvider auth, int id) async {
    try {
      final response = await auth.dio.get<List<int>>(
        '$_route/$id/photo',
        options: _options(responseType: ResponseType.bytes),
        cancelToken: _cancel,
      );
      final bytes = Uint8List.fromList(response.data ?? const []);
      if (_active) setState(() => _photos[id] = bytes);
    } on DioException {
      if (_active) setState(() => _photos[id] = null);
    }
  }

  Future<void> _vote(int ballotId) async {
    final option = _choices[ballotId];
    if (option == null || _voting) return;
    final auth = widget.auth;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _voting = true);
    try {
      await auth.dio.post<Map<String, dynamic>>(
        '$_route/$ballotId/vote',
        data: {'option_id': option},
        options: _options(),
        cancelToken: _cancel,
      );
      if (!_active) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('投票已提交，截止后按票数结算。')),
      );
      await _load();
    } on DioException catch (error) {
      if (!_active) return;
      if (error.response?.statusCode == 401) {
        setState(() {
          _expired = true;
          _error = null;
        });
        return;
      }
      messenger.showSnackBar(
        SnackBar(content: Text(_message(error, '投票失败，请稍后重试。'))),
      );
    } finally {
      if (_active) setState(() => _voting = false);
    }
  }

  String _message(DioException error, String fallback) {
    final data = error.response?.data;
    if (data is Map && data['message'] is String) {
      return data['message'] as String;
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_expired) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_clock_outlined, size: 48),
              const SizedBox(height: 12),
              const Text('登录状态已失效，请重新登录后参与投票。', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: _login, child: const Text('去登录')),
            ],
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded, size: 48),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: _load, child: const Text('重新加载')),
            ],
          ),
        ),
      );
    }
    final ballots = _ballots ?? const <Map<String, dynamic>>[];
    if (ballots.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [
            SizedBox(height: 160),
            Icon(Icons.how_to_vote_outlined, size: 52),
            SizedBox(height: 12),
            Center(child: Text('目前没有待辨认的猫咪。')),
            Center(child: Text('识别结果无法确定身份时，会在这里开放 24 小时投票。')),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        itemCount: ballots.length,
        itemBuilder: (context, index) => _ballotCard(context, ballots[index]),
      ),
    );
  }

  Widget _ballotCard(BuildContext context, Map<String, dynamic> ballot) {
    final id = ballot['id'] as int;
    final options = (ballot['options'] as List).cast<Map>();
    final voted = ballot['my_vote'] != null;
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            height: 180,
            child: _photo(context, id),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '待辨认猫咪 · ${ballot['area'] ?? '校园'}',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    _expiryBadge(context, ballot['expires_at']),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '目击时间 ${_date(ballot['observed_at'])}',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                Text(
                  voted ? '你已投票，截止前可以改选。' : '请选择最符合的一项：',
                  style: theme.textTheme.bodySmall,
                ),
                for (final option in options) _optionTile(context, id, option),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: _choices[id] == null || _voting
                        ? null
                        : () => _vote(id),
                    child: Text(_voting ? '提交中…' : '提交投票'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _optionTile(BuildContext context, int ballotId, Map option) {
    final optionId = option['id'] as int;
    final selected = _choices[ballotId] == optionId;
    final probability = (((option['probability'] as num?) ?? 0) * 100).round();
    final votes = option['votes'] ?? 0;
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap:
          _voting ? null : () => setState(() => _choices[ballotId] = optionId),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: selected ? scheme.primary : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(option['cat_id'] == null
                      ? '这是一只新猫，建立新档案'
                      : '归入「${option['name']}」'),
                  Text(
                    '模型置信度 $probability% · 当前 $votes 票',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _photo(BuildContext context, int id) {
    final bytes = _photos[id];
    if (bytes == null) {
      return ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: const Center(child: Icon(Icons.pets, size: 44)),
      );
    }
    return Image.memory(
      bytes,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.pets)),
    );
  }

  Widget _expiryBadge(BuildContext context, Object? expiresAt) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        _remaining(expiresAt),
        style: TextStyle(fontSize: 12, color: scheme.onSecondaryContainer),
      ),
    );
  }

  String _remaining(Object? expiresAt) {
    final expires = DateTime.tryParse(expiresAt is String ? expiresAt : '');
    if (expires == null) return '待结算';
    final left = expires.toLocal().difference(DateTime.now());
    if (left.isNegative) return '即将结算';
    final hours = left.inHours;
    return hours > 0 ? '剩余 $hours 小时' : '剩余 ${left.inMinutes} 分钟';
  }

  String _date(Object? value) {
    final text = value is String ? value : '';
    return text.length >= 10 ? text.substring(0, 10) : text;
  }
}
