part of 'agent_tools.dart';

const _place = {
  'floor': {
    'type': 'integer',
    'minimum': 1,
    'maximum': 99,
    'description': '楼层，不是楼号'
  },
  'position': {
    'type': 'integer',
    'minimum': 1,
    'maximum': 99,
    'description': '楼层内的登记位置，不填设备码'
  }
};
const _deviceTools = {
  'get_laundry_status': (
    '查看洗衣机和洗衣进度',
    {
      ..._place,
      'view': {
        'type': 'string',
        'enum': ['status', 'devices', 'programs', 'orders'],
        'description':
            '默认 status 查本楼共享反馈；devices 列登记位置；programs 需同时指定楼层和位置；orders 只查本人进行中的订单，不支持位置筛选'
      }
    }
  ),
  'get_water_status': ('查看热水设备和使用说明', _place),
  'get_dryer_status': (
    '查看吹风机和价目',
    {
      'scan': {
        'type': 'boolean',
        'description': '本人要查面前的吹风机时填 true，仅显示本地扫码确认。不得索要或传递设备码'
      }
    }
  ),
};
const _dormPage = '校园 → 宿舍设备';
const _firstVisit = '若首页显示“你住几号楼？”，请先点“选择楼栋”';
const _bindWasher = '请到$_dormPage → 洗衣 → 账号与帮助 → 我的账号绑定 U净。$_firstVisit';
const _dryerPage = '$_dormPage → 吹风';

String get _waterGuide => AppPlatforms.current.isAndroid
    ? '$_dormPage → 热水可下载 WaterWidget。首次进入可点“饮水机接水”。请在 WaterWidget 登录慧生活798，扫饮水机屏幕码并核对机身费率。'
    : '$_dormPage → 热水仅提供说明。请按饮水机屏幕提示操作。';

Data _location(Washer machine) => {
      'floor': machine.floor,
      'position': machine.position,
      'platform': machine.brand.label,
    };

// 平台显示名、套餐名也来自外部。设备码、标识和联系方式不随名称进入模型与历史。
String _deviceText(String text, Iterable<String?> privateValues) {
  for (final value in privateValues) {
    if (value != null && (value.length >= 4 || value == text)) {
      text = text.replaceAll(
          RegExp(RegExp.escape(value), caseSensitive: false), '…');
    }
  }
  return text
      .replaceAll(
          RegExp(r'https?://\S+|[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}',
              caseSensitive: false),
          '…')
      .replaceAll(
          RegExp(r'(?:token|NQT|imei|Authorization)\s*[:=]\s*\S+',
              caseSensitive: false),
          '…')
      .replaceAll(_contact, '…')
      .characters
      .take(64)
      .join();
}

// 登录记录的更新和清理由宿舍设备页负责。助手只借用本机账号查询。
class _PenguinReadStore implements AppSecretStore {
  @override
  Future<String?> read(String key) => AppSecretStore.current().read(key);
  @override
  Future<void> delete(String key) async {}
  @override
  Future<void> write(String key, String value) =>
      throw UnsupportedError('助手不能更改胖乖登录信息');
}

class _DeviceReads {
  _DeviceReads(this.tools, this.budget);
  final AgentTools tools;
  final AgentBudget budget;
  bool _askedToScan = false;
  // 只在本次已授权会话内保留本楼已上线的目录。实时反馈、价格和订单不缓存。
  final _directoryAge = Stopwatch();
  List<Washer>? _machines;

  bool get _allowed => tools.deviceAccess?.call() == true;
  bool get _active => tools._canReadPersonal && budget.active && _allowed;
  void _check() {
    if (!_active) throw const AiEndpointException('账号、协议或会话已变更，请重新查询');
  }

  // 各平台使用独立网络客户端。停止任务会关闭本次查询，不能关闭校园共享 Dio。
  Future<Data> _during(
      void Function() close, Future<Data> Function() run) async {
    var closed = false;
    void release() {
      if (closed) return;
      closed = true;
      close();
    }

    unawaited(tools.cancel.whenCancel.then((_) => release()));
    try {
      return await run();
    } finally {
      release();
    }
  }

  Future<Data> read(String name, Data args, AgentStep step) async {
    if (!_allowed) {
      _machines = null;
      return {
        'status': '请先登录沈理校园，再到$_dormPage → 洗衣 → 查看协议确认基础协议',
        'queried_at': DateTime.now().toIso8601String()
      };
    }
    final water = name == 'get_water_status';
    final dryer = name == 'get_dryer_status';
    Data result;
    try {
      _check();
      if (dryer) {
        result = await _dryer(args['scan'] == true, step);
      } else if (!water && args['view'] == 'orders') {
        result = args.containsKey('floor') || args.containsKey('position')
            ? {'error': '本人在洗订单无法按楼层或机位筛选。仅在本人要查询全部在洗进度时单独使用 orders'}
            : await _ujing();
      } else {
        final repo = LaundryRepository(tools.dio, tools._session);
        result =
            await _during(repo.dispose, () => _directory(repo, water, args));
      }
    } on LaundryFailure {
      // 实时接口也会报告拒绝，后续位置查询须向校园服务重新核实目录。
      _machines = null;
      result = {'error': '校园设备查询失败，请到$_dormPage核对登录、基础协议和楼栋后重试'};
    } on UjingFailure catch (e) {
      result = {
        'error': e.expired
            ? 'U净 登录已过期，$_bindWasher'
            : 'U净 查询失败，请到$_dormPage → 洗衣核对后重试'
      };
    } on PenguinFailure catch (e) {
      result = {
        'error': switch (e.kind) {
          PenguinFailureKind.sessionExpired =>
            '胖乖登录已过期，请到$_dryerPage重新登录胖乖生活。仍显示旧账号时请先点“退出账号”',
          PenguinFailureKind.busyOrder => '胖乖生活有待付订单，请本人先到胖乖生活核对。助手未创建或支付订单',
          PenguinFailureKind.binding => '请在胖乖生活绑定微信或支付宝，再到$_dryerPage登录',
          PenguinFailureKind.invalidResponse =>
            '胖乖生活返回的机位或价格信息不完整，请到$_dryerPage → 扫码吹头发核对',
          PenguinFailureKind.timeout ||
          PenguinFailureKind.network =>
            '无法连接胖乖生活，请检查网络后重试',
          _ => '未能核实设备状态，请到$_dryerPage重新扫描企鹅共享面板码或在胖乖生活核对'
        }
      };
    }
    _check();
    final now = DateTime.now();
    if (result['source'] case String source) {
      tools.turn.deviceData = true;
      tools.turn.sourceNotes[name] = switch (result) {
        {'latest_observed_at': String at} =>
          '洗衣机 · 同楼共享，最新反馈 ${_stamp(DateTime.parse(at))}',
        {'free_count': 0, 'count': 0} => '洗衣机 · 本楼近两分钟无共享反馈',
        _ => '$source · ${_stamp(now)}',
      };
    }
    return {
      ...result,
      if (water) 'action': '$_waterGuide 助手查不到实时水温、可用状态、余额或价格。',
      'queried_at': now.toIso8601String(),
    };
  }

  Future<Data> _directory(LaundryRepository repo, bool water, Data args) async {
    _check();
    if (_machines == null ||
        !tools.access.allowed ||
        _directoryAge.elapsed >= const Duration(seconds: 15)) {
      _machines = null;
      final home = await repo.home();
      _check();
      final id = home.homeId;
      if (id == null) {
        return {'status': '请到$_dormPage点“选择楼栋”设置住处。已在浏览楼栋时点“设为我住的楼”'};
      }
      if (!home.buildings.any((b) => b.id == id && b.active)) {
        return {'status': '该楼栋暂停服务，请到$_dormPage核对'};
      }
      _machines = [
        for (final w in home.washers)
          if (w.building == id &&
              !w.pending &&
              (w.device == DormDevice.washer || w.device == DormDevice.water))
            w
      ];
      _directoryAge
        ..reset()
        ..start();
    }
    final kind = water ? DormDevice.water : DormDevice.washer;
    final machines = _machines!
        .where((w) =>
            w.device == kind &&
            (args['floor'] == null || args['floor'] == w.floor) &&
            (args['position'] == null || args['position'] == w.position))
        .toList();
    if (machines.isEmpty) {
      return {
        'status': '本楼未查到符合条件的已上线${kind.label}',
        if (!water) 'action': '请到$_dormPage → 洗衣核对楼层和位置，未登记的机器可扫码查询'
      };
    }
    final view = args['view'] ?? 'status';
    final places = {
      'source': '校园宿舍设备 · 本楼已上线的${kind.label}',
      'count': machines.length,
      'items': [for (final w in machines.take(32)) _location(w)],
      if (machines.length > 32) 'scope': '只列出前 32 个位置，指定楼层可缩小范围'
    };
    if (water || view == 'devices') return places;
    if (view == 'programs') {
      if (args['floor'] == null || args['position'] == null) {
        return {...places, 'status': '请从登记位置中指定楼层和机位再查套餐，不要发送设备码'};
      }
      if (machines.length != 1) {
        return {'status': '同一位置登记了多台机器，请到$_dormPage扫码核对套餐'};
      }
      if (machines.single.brand == DormBrand.ujing) {
        return _ujing(machine: machines.single);
      }
    }
    final washers = machines.where((w) => w.brand == DormBrand.ujing);
    if (washers.isEmpty) {
      return {...places, 'status': '维码器只提供位置，请到$_dormPage → 洗衣扫码核对状态和费用'};
    }
    final live = await repo.live();
    _check();
    // 与宿舍页的“报空闲”同一时效，响应返回时已满两分钟的不再采用。
    final now = DateTime.now();
    final cutoff = now.subtract(const Duration(minutes: 2));
    final observations = [
      for (final w in washers)
        if (live.observations[w.code] case final observation?
            when observation.at.isAfter(cutoff) && !observation.at.isAfter(now))
          (washer: w, free: observation.free, at: observation.at)
    ];
    final free = observations.where((o) => o.free);
    final ordered = free.followedBy(observations.where((o) => !o.free));
    return {
      'source': '本楼同学近两分钟的 U净 洗衣机共享反馈，未经平台核验，以现场为准',
      'unknown_count': machines.length - observations.length,
      if (machines.length != washers.length)
        'note': '另有 ${machines.length - washers.length} 台维码器仅有位置，已计入未知状态',
      'free_count': free.length,
      'count': observations.length,
      if (observations.isEmpty) ...{
        'status': '本楼所查位置暂无近期反馈，无法判断是否空闲',
        'action': '可到$_dormPage → 洗衣绑定 U净 后核对指定机器，或到现场查看'
      } else
        'latest_observed_at': observations
            .map((o) => o.at)
            .reduce((a, b) => a.isAfter(b) ? a : b)
            .toIso8601String(),
      if (observations.length > 32) 'scope': '仅展示前 32 台，空闲优先，可指定楼层',
      'items': [
        for (final o in ordered.take(32))
          {
            ..._location(o.washer),
            'free': o.free,
            'observed_at': o.at.toIso8601String()
          }
      ],
    };
  }

  Future<Data> _ujing({Washer? machine}) async {
    // LaundryController.init 会同步通知和整楼共享，助手只读同一账号的既有连接。
    final String? credential;
    try {
      credential =
          await AppSecretStore.current().read('ujing_session_${tools.user}');
    } catch (_) {
      return {'error': '无法读取本机 U净 登录信息，请解锁设备后重试'};
    }
    _check();
    if (credential == null || credential.isEmpty) {
      return {'status': _bindWasher};
    }
    final token = credential;
    final api = UjingApi(adapter: tools.deviceAdapter);
    return _during(api.close, () async {
      if (machine == null) {
        final orders = await api.running(token);
        return {
          'source': 'U净 · 本人进行中的订单',
          'count': orders.length,
          if (orders.isEmpty) ...{
            'status': '本人当前没有进行中的 U净 洗衣订单',
            'action': '仅查询本机已绑定的 U净 账号，其他账号或历史订单请到 U净 核对'
          },
          'items': [
            for (final order in orders.take(8))
              {
                'phase': _deviceText(order.phase,
                    [token, order.orderId, order.deviceId, order.storeId]),
                if (order.program.isNotEmpty)
                  'program': _deviceText(order.program,
                      [token, order.orderId, order.deviceId, order.storeId]),
                if (order.finish != null)
                  'estimated_finish': order.finish!.toIso8601String(),
              }
          ],
        };
      }
      final state = await api.washer(token, machine.code);
      _check();
      final summary = {
        ..._location(machine),
        'source': 'U净 · 指定机位',
        'free': state.free,
        if (state.freeAt != null)
          'estimated_free': state.freeAt!.toIso8601String(),
      };
      if (!state.free) {
        return {
          ...summary,
          'state': state.reason == '使用中' ? '使用中' : '暂不可用',
          'scope': '未查询套餐，请在空闲后重试'
        };
      }
      final programs = await api.programs(token, state);
      final identifiers = [token, machine.code, state.deviceId, state.storeId];
      return {
        ...summary,
        'scope': '套餐基础价格，单位为分。投放液等额外费用和实付金额在洗衣页核对',
        'count': programs.length,
        if (programs.isEmpty) 'status': 'U净 未返回可选套餐，请到$_dormPage → 洗衣核对',
        'items': [
          for (final program in programs.take(16))
            {
              'name': _deviceText(program.name, identifiers),
              'fen': program.priceFen,
              if (program.minutes != null) 'minutes': program.minutes
            }
        ],
      };
    });
  }

  Future<Data> _dryer(bool scan, AgentStep step) async {
    if (!AppPlatforms.current.isAndroid) {
      return {
        'status': 'iOS 请到$_dryerPage → 扫码吹头发，在支付宝小程序核对位置、机位和费用。首次进入也可点“直接扫码”'
      };
    }
    final adapter = tools.deviceAdapter;
    final session = PenguinSession(
        account: tools.user,
        secrets: _PenguinReadStore(),
        isCurrent: () => _active,
        gateway: adapter == null
            ? null
            : PenguinGateway(dio: Dio()..httpClientAdapter = adapter));
    return _during(session.dispose, () async {
      await session.init();
      _check();
      if (session.loadError != null) {
        return {'error': '无法读取本机胖乖登录信息，请到$_dryerPage重试读取登录状态'};
      }
      if (!session.signedIn) {
        return {
          'status':
              '请到$_dryerPage → 登录胖乖生活，用已绑定微信或支付宝的胖乖生活账号登录，再扫企鹅共享面板码。$_firstVisit'
        };
      }
      final open = tools.scanDryer;
      if (!scan || open == null || _askedToScan) {
        return {
          'status': '吹风机没有全楼登记列表。请本人确认后扫码查询，或到$_dryerPage → 扫码吹头发，不要发送设备码'
        };
      }
      _askedToScan = true;
      step.detail = '等待确认扫码';
      tools.onProgress();
      step.watch.stop();
      tools.turn.watch.stop();
      final String? nqt;
      try {
        nqt = await budget.userWait(open());
      } finally {
        if (_active) {
          step.watch.start();
          tools.turn.watch.start();
        }
      }
      _check();
      if (nqt == null) return {'status': '已取消扫码，未查询设备，请勿重复发起'};
      step.detail = '正在向胖乖生活查询机位和价目';
      tools.onProgress();
      final device = await session.api!.scan(nqt);
      if (device.sides.isEmpty) {
        return {'status': '胖乖生活未返回机位信息，无法判断是否空闲或查询价目。请到$_dryerPage → 扫码吹头发核对'};
      }
      final identifiers = [
        nqt,
        session.profile?.maskedPhone,
        session.profile?.name,
        device.imei,
        device.id,
        device.org,
        for (final s in device.sides) s.id
      ];
      final available =
          device.sides.where((side) => side.tiers.isNotEmpty).length;
      return {
        'source': '胖乖生活 · 本次扫码',
        'scope': '可选机位按平台当前提供的时长判断，标价单位为分，实际状态和金额请到吹风页核对',
        'device':
            _deviceText(session.redactCredential(device.name), identifiers),
        if (device.shop.isNotEmpty)
          'shop':
              _deviceText(session.redactCredential(device.shop), identifiers),
        'available_count': available,
        'count': device.sides.length,
        'sides': [
          for (final side in device.sides.take(8))
            {
              'name':
                  _deviceText(session.redactCredential(side.name), identifiers),
              'available': side.tiers.isNotEmpty,
              'tiers': [
                for (final tier in side.tiers.take(16))
                  {'minutes': tier.minutes, 'fen': tier.fen}
              ]
            }
        ],
      };
    });
  }
}
