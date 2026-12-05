import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../platform/app_platform.dart';
import 'cat_api.dart';
import 'cat_layout.dart';

class CatSightingMapScreen extends StatefulWidget {
  const CatSightingMapScreen(
      {super.key, required this.api, required this.openCat});
  final CatApi api;
  final Future<void> Function(BuildContext, int) openCat;

  @override
  State<CatSightingMapScreen> createState() => _CatSightingMapScreenState();
}

class _CatSightingMapScreenState extends State<CatSightingMapScreen> {
  final _cursors = <({int after, String? seen})>[(after: 0, seen: null)];
  CancelToken? _request;
  CatPage<CatSighting>? _page;
  int _index = 0;
  int? _selected;
  bool _consent = false;
  String? _error;

  String get _key => CampusNativeMap.apiKey;
  @override
  void initState() {
    super.initState();
    _load(0);
  }

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  Future<void> _load(int index) async {
    _request?.cancel();
    final request = _request = CancelToken();
    final cursor = _cursors[index];
    setState(() {
      _index = index;
      _page = null;
      _selected = null;
      _error = null;
    });
    try {
      final result = await widget.api.feed(request,
          after: cursor.after, afterSeen: cursor.seen, located: true);
      if (mounted && identical(request, _request)) {
        setState(() => _page = result);
      }
    } catch (e) {
      if (mounted && identical(request, _request)) {
        setState(() => _error = catErrorText(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final groups = <({int lat, int lon}), List<CatSighting>>{};
    for (final row in page?.items ?? const <CatSighting>[]) {
      final lat = row.latitudeE3, lon = row.longitudeE3;
      if (lat != null && lon != null) {
        (groups[(lat: lat, lon: lon)] ??= []).add(row);
      }
    }
    final current =
        groups.values.where((rows) => rows.first.id == _selected).firstOrNull;
    final rows = current ??
        (page?.items ?? const <CatSighting>[])
            .where((s) => s.latitudeE3 != null && s.longitudeE3 != null)
            .toList();
    final mapPoints = [
      for (final g in groups.entries)
        {
          'id': g.value.first.id,
          'lat': g.key.lat,
          'lon': g.key.lon,
          'count': g.value.length
        }
    ];
    return CatScaffold(
        title: '目击地图',
        body: LayoutBuilder(
            builder: (context, bounds) => Column(children: [
                  if (page != null && _consent && _key.isNotEmpty)
                    SizedBox(
                        height:
                            (bounds.maxHeight * .43).clamp(0, 350).toDouble(),
                        child: CampusNativeMap(
                            key: ObjectKey(page),
                            points: mapPoints,
                            onPoint: (id) => setState(() => _selected = id))),
                  Expanded(
                      child: page == null
                          ? (_error == null
                              ? const Center(child: CircularProgressIndicator())
                              : CatStateView(
                                  title: _error!,
                                  icon: Icons.cloud_off_outlined,
                                  action: '重试',
                                  onAction: () => _load(_index)))
                          : ListView(padding: catPadding, children: [
                              if (!_consent || _key.isEmpty) ...[
                                const Text('公开目击仅显示约百米的地点，不代表猫咪实时位置。'),
                                if (_key.isEmpty)
                                  const Text('本构建未配置高德原生 Key，仍可浏览目击。')
                                else ...[
                                  const Text(
                                      '显示底图将启用北京高德图强科技有限公司的高德地图 SDK，处理公开近似地点、IP、网络及设备信息。本页不请求你的位置。'),
                                  Wrap(spacing: 8, children: [
                                    FilledButton.icon(
                                        onPressed: () =>
                                            setState(() => _consent = true),
                                        icon: const Icon(Icons.map_outlined),
                                        label: const Text('同意并显示高德地图')),
                                    TextButton(
                                        onPressed: () async {
                                          final ok = await launchUrl(
                                              Uri.parse(
                                                  'https://lbs.amap.com/pages/privacy/'),
                                              mode: LaunchMode
                                                  .externalApplication);
                                          if (!ok && context.mounted) {
                                            catMessage(context, '未能打开高德隐私政策');
                                          }
                                        },
                                        child: const Text('高德隐私政策'))
                                  ]),
                                ],
                                const Divider(),
                              ],
                              Row(children: [
                                Expanded(
                                    child: Text(
                                        current == null ? '最近目击' : '这个地点的目击',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium)),
                                if (current != null)
                                  TextButton(
                                      onPressed: () =>
                                          setState(() => _selected = null),
                                      child: const Text('查看本页全部'))
                              ]),
                              if (rows.isEmpty) const Text('暂无已公开地点的目击。'),
                              for (final s in rows)
                                ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: SizedBox.square(
                                        dimension: 52,
                                        child: CatPhoto(
                                            url: widget.api.publicUrl(s.thumb),
                                            radius: 8)),
                                    title: Text(s.catName),
                                    subtitle: Text([
                                      catTime(s.time, clock: true),
                                      '约 ${(s.latitudeE3! / 1000).toStringAsFixed(3)}°, ${(s.longitudeE3! / 1000).toStringAsFixed(3)}°',
                                      if (s.observation.isNotEmpty)
                                        s.observation
                                    ].join('\n')),
                                    onTap: s.catId == null
                                        ? null
                                        : () =>
                                            widget.openCat(context, s.catId!)),
                              Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  children: [
                                    if (_index > 0)
                                      TextButton(
                                          onPressed: () => _load(_index - 1),
                                          child: const Text('上一页')),
                                    if (page.after != 0)
                                      TextButton(
                                          onPressed: () {
                                            _cursors.removeRange(
                                                _index + 1, _cursors.length);
                                            _cursors.add((
                                              after: page.after,
                                              seen: page.afterSeen
                                            ));
                                            _load(_index + 1);
                                          },
                                          child: const Text('下一页'))
                                  ]),
                            ])),
                ])));
  }
}

class CampusNativeMap extends StatefulWidget {
  const CampusNativeMap(
      {super.key,
      required this.points,
      required this.onPoint});
  static String get apiKey => AppPlatforms.current.isAndroid
      ? const String.fromEnvironment('CAMPUS_CATS_AMAP_ANDROID_KEY')
      : AppPlatforms.current.isIOS
          ? const String.fromEnvironment('CAMPUS_CATS_AMAP_IOS_KEY')
          : '';
  final List<Map<String, Object>> points;
  final ValueChanged<int> onPoint;
  @override
  State<CampusNativeMap> createState() => _NativeMapState();
}

class _NativeMapState extends State<CampusNativeMap> {
  static const kind = 'sylulive/cats/native_map';
  static int _serial = 0;
  late String _events;
  late MethodChannel _channel;
  Timer? _timer;
  bool _ready = false, _failed = false;
  String _approval = '';
  bool _unsupportedAbi = false;
  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _events = '$kind/${++_serial}';
    _channel = MethodChannel(_events);
    _channel.setMethodCallHandler((call) async {
      if (!mounted || _failed) return;
      if (call.method == 'select') {
        widget.onPoint(call.arguments as int);
      } else if (call.method == 'ready') {
        _timer?.cancel();
        setState(() {
          _ready = true;
          _approval = call.arguments as String? ?? '';
        });
      } else if (call.method == 'failed') {
        _unsupportedAbi = call.arguments == 'abi';
        _timer?.cancel();
        setState(() => _failed = true);
      }
    });
    _timer = Timer(const Duration(seconds: 25), () {
      if (mounted && !_ready) setState(() => _failed = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      if (_unsupportedAbi) {
        return const CatStateView(
            title: '此设备需要 ARM 版高德底图',
            description: '请安装 ARM64 版应用；下方目击列表仍可使用。',
            icon: Icons.map_outlined);
      }
      return CatStateView(
          title: '高德底图未能加载',
          description: '下方目击列表仍可使用。',
          icon: Icons.map_outlined,
          action: '重试底图',
          onAction: () {
            _channel.setMethodCallHandler(null);
            setState(() {
              _ready = false;
              _failed = false;
              _approval = '';
              _start();
            });
          });
    }
    // 回调在创建原生视图前注册，避免离线缓存命中时遗漏首次加载事件。
    final args = {
      'key': CampusNativeMap.apiKey,
      'events': _events,
      'points': widget.points
    };
    final gestures = <Factory<OneSequenceGestureRecognizer>>{
      Factory<EagerGestureRecognizer>(() => EagerGestureRecognizer())
    };
    return Column(children: [
      Expanded(
          child: Stack(fit: StackFit.expand, children: [
        if (AppPlatforms.current.isAndroid)
          AndroidView(
              key: ValueKey(_events),
              viewType: kind,
              creationParams: args,
              creationParamsCodec: const StandardMessageCodec(),
              gestureRecognizers: gestures)
        else
          UiKitView(
              key: ValueKey(_events),
              viewType: kind,
              creationParams: args,
              creationParamsCodec: const StandardMessageCodec(),
              gestureRecognizers: gestures),
        if (!_ready)
          const Align(
              alignment: Alignment.topCenter, child: LinearProgressIndicator())
      ])),
      if (_approval.isNotEmpty)
        Align(
            alignment: Alignment.centerRight,
            child:
                Text(_approval, style: Theme.of(context).textTheme.labelSmall)),
    ]);
  }
}

Future<({String id, String name})?> selectCampusArea(
  BuildContext context,
  Dio dio,
) {
  return showDialog<({String id, String name})>(
    context: context,
    builder: (_) => _CampusAreaDialog(dio: dio),
  );
}

class _CampusAreaDialog extends StatefulWidget {
  const _CampusAreaDialog({required this.dio});
  final Dio dio;

  @override
  State<_CampusAreaDialog> createState() => _CampusAreaDialogState();
}

class _CampusAreaDialogState extends State<_CampusAreaDialog> {
  late Future<List<Map<String, dynamic>>> _areas = _load();
  bool _showMap = false;

  Future<List<Map<String, dynamic>>> _load() async {
    final result = await widget.dio.get<List<dynamic>>(
      CatApi(widget.dio).publicUrl('/cats/api/areas'),
    );
    return result.data!.cast<Map<String, dynamic>>();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('选择校内片区'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _areas,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('校内片区加载失败，可返回继续手动填写地点。'),
                  TextButton(
                    onPressed: () => setState(() => _areas = _load()),
                    child: const Text('重试'),
                  ),
                ],
              );
            }
            final areas = snapshot.data;
            if (areas == null) return const LinearProgressIndicator();
            void select(int index) => Navigator.pop(context, (
              id: areas[index]['id'] as String,
              name: areas[index]['name'] as String,
            ));
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_showMap)
                  SizedBox(
                    height: 240,
                    child: CampusNativeMap(
                      points: [
                        for (var i = 0; i < areas.length; i++)
                          {
                            'id': i,
                            'lat': areas[i]['lat'] as int,
                            'lon': areas[i]['lon'] as int,
                            'title': areas[i]['name'] as String,
                          },
                      ],
                      onPoint: select,
                    ),
                  )
                else if (CampusNativeMap.apiKey.isNotEmpty) ...[
                  const Text('显示底图将启用高德地图 SDK，处理地图视野、网络及设备信息。本页不请求设备位置。'),
                  TextButton(
                    onPressed: () => setState(() => _showMap = true),
                    child: const Text('同意并显示高德地图'),
                  ),
                ],
                for (var i = 0; i < areas.length; i++)
                  ListTile(
                    title: Text(areas[i]['name'] as String),
                    onTap: () => select(i),
                  ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
      ],
    );
  }
}
