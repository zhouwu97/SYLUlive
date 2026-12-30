import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/features/academic/application/academic_session_controller.dart';
import 'package:shenliyuan/features/academic/domain/academic_provider.dart';
import 'package:shenliyuan/features/academic/domain/academic_repository.dart';
import 'package:shenliyuan/features/agent/agent_answer.dart';
import 'package:shenliyuan/features/agent/agent_api.dart';
import 'package:shenliyuan/features/agent/agent_attachment.dart';
import 'package:shenliyuan/features/agent/agent_chat.dart';
import 'package:shenliyuan/features/agent/agent_consent.dart';
import 'package:shenliyuan/features/agent/agent_run.dart';
import 'package:shenliyuan/features/agent/agent_tools.dart';
import 'package:shenliyuan/features/agent/agent_composer.dart';
import 'package:shenliyuan/features/agent/agent_messages.dart';
import 'package:shenliyuan/features/agent/agent_repository.dart';
import 'package:shenliyuan/features/agent/agent_sidebar.dart';
import 'package:shenliyuan/features/agent/agent_store.dart';
import 'package:shenliyuan/features/agent/agent_context.dart';
import 'package:shenliyuan/features/agent/agent_turn.dart';
import 'package:shenliyuan/models/edu_grade.dart';
import 'package:shenliyuan/models/user.dart';
import 'package:shenliyuan/platform/contracts/preferences_store.dart';
import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/providers/course_schedule_provider.dart';
import 'package:shenliyuan/providers/edu_provider.dart';
import 'package:shenliyuan/services/account_session_cleanup_coordinator.dart';
import 'package:shenliyuan/services/app_update_coordinator.dart';

class _Repository extends AgentConfigRepository {
  _Repository(super.auth);

  @override
  Future<AppVersionHeaders> get version =>
      Future.value(AppVersionHeaders.forTesting());
}

class _RemovalFailure extends MemoryPreferencesStore {
  _RemovalFailure(this.throwsOnRemove);
  final bool throwsOnRemove;
  bool readOnly = false;

  @override
  Future<bool> setString(String key, String value) async {
    if (readOnly) return false;
    return super.setString(key, value);
  }

  @override
  Future<bool> remove(String key) async {
    if (throwsOnRemove) throw StateError('模拟移除失败');
    return false;
  }
}

class _Academic extends Fake implements AcademicRepository {
  @override
  String? get studentId => null;
}

class _Auth extends Fake implements AuthProvider {
  @override
  final dio = Dio();
  @override
  bool get isLoggedIn => true;
  @override
  int accountSessionEpoch = 1;
  @override
  String get token => 'synthetic-account';
  int userId = 7;
  bool legalConsentsActive = true;
  @override
  User get user => User(
      id: userId,
      studentId: '',
      nickname: '测试',
      role: 'user',
      legalConsentsActive: legalConsentsActive,
      academicConfigured: true,
      createdAt: DateTime(2026));
}

class _OfflineClient extends Fake implements HttpClient {
  _OfflineClient(this.attempts);
  final List<Uri> attempts;
  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    attempts.add(url);
    throw const SocketException('模拟离线');
  }

  @override
  void close({bool force = false}) {}
}

class _Offline extends HttpOverrides {
  final attempts = <Uri>[];
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _OfflineClient(attempts);
}

class _NoLocalFiles extends PathProviderPlatform {
  @override
  Future<String?> getApplicationSupportPath() async => null;
}

class _PolicyGrades extends EduProvider {
  _PolicyGrades(super.dio);
  int reads = 0;

  @override
  Future<OperationResult<List<AcademicTerm>>> getAcademicTerms() async {
    reads++;
    return OperationResult.ok(const [
      AcademicTerm(
          providerId: AcademicProviderId.syluUndergraduate,
          providerTermId: 'fixture',
          displayName: '测试学期',
          localYear: '2025',
          localSemester: 3)
    ]);
  }

  @override
  Future<OperationResult<List<EduGrade>>> fetchGrades(String year, int semester,
          {bool allowReducedCount = false,
          String? approvedReductionSignature}) async =>
      OperationResult.ok([
        EduGrade.fromJson({'name': '合成课程', 'grade': '90', 'credits': 4})
      ]);
}

class _MemoryStore extends Fake implements AgentStore {
  @override
  final int user = 7;
  @override
  final memories = <AgentMemory>[];
  @override
  final bool broken = false;
  @override
  final ready = Future<void>.value();
}

class _ModelHeaders extends Fake implements HttpHeaders {
  @override
  set contentType(ContentType? value) {}
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _ModelReply extends StreamView<List<int>> implements HttpClientResponse {
  _ModelReply(this.statusCode, Map body)
      : super(Stream.value(utf8.encode(jsonEncode(body))));
  @override
  final int statusCode;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _ModelRequest extends Fake implements HttpClientRequest {
  _ModelRequest(this.packets, this.scenario, this.answer);
  final List<String> packets;
  final String scenario;
  final Future<String>? answer;
  @override
  final headers = _ModelHeaders();
  @override
  set followRedirects(bool value) {}
  @override
  void add(List<int> data) => packets.add(utf8.decode(data));
  final _aborted = Completer<HttpClientResponse>();
  @override
  Future<HttpClientResponse> get done => _aborted.future;
  @override
  void abort([Object? exception, StackTrace? stackTrace]) =>
      _aborted.completeError(exception ?? StateError('cancelled'), stackTrace);
  @override
  Future<HttpClientResponse> close() async {
    if (scenario == 'third-party') {
      return _ModelReply(403, {'code': 'agent_disabled'});
    }
    final first = packets.length == 1 && scenario != 'device-hint';
    final calls = [
      for (final (name, args) in [
        if (scenario == 'calendar')
          ('get_campus_calendar', {'from': '2026-03-01', 'to': '2026-03-02'})
        else
          ('search_policies', {'query': '校规'}),
        ('get_grades', <String, String>{}),
        ('propose_marketplace_draft', {'title': '书', 'content': '测试草稿'})
      ])
        {
          'id': name,
          'type': 'function',
          'function': {'name': name, 'arguments': jsonEncode(args)}
        }
    ];
    return _ModelReply(200, {
      'choices': [
        {
          'message': first
              ? {'tool_calls': calls}
              : {'content': await answer ?? '已核对'},
          'finish_reason': first ? 'tool_calls' : 'stop'
        }
      ]
    });
  }
}

class _ModelClient extends Fake implements HttpClient {
  _ModelClient(this.scenario);
  VoidCallback? connected;
  Future<String>? answer;
  final String scenario;
  final packets = <String>[];
  final paths = <String>[];
  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    paths.add(url.path);
    connected?.call();
    return _ModelRequest(packets, scenario, answer);
  }

  @override
  void close({bool force = false}) {}
}

final _config = {
  'model': 'fixture-internal',
  'system_prompt': '本地测试',
  'tools': <String, String>{},
  'remaining': 2,
  'unlimited': false,
  'reset_at': '2099-01-01',
  'budget': {
    'timeout_seconds': 15,
    'max_rounds': 4,
    'max_tools_per_round': 3,
    'max_calls': 4,
  },
};

void main() {
  void initialize() {
    AppPreferencesStore.setMockInitialValues({AgentStore.memoryKey(7): false});
    FlutterSecureStorage.setMockInitialValues({});
  }

  test('配置只在断网和服务异常时复用。明确拒绝作废缓存和跨入口迟到的放行，换号不能读写', () async {
    initialize();
    final auth = _Auth();
    addTearDown(auth.dio.close);
    final repo = _Repository(auth);
    final prefs = await AppPreferencesStore.getInstance();
    final pending = Completer<void>();
    final resume = Completer<void>();
    var status = 200;
    auth.dio.interceptors
        .add(InterceptorsWrapper(onRequest: (request, handler) async {
      expect(request.path, '/ai/agent/config');
      expect(request.extra['expectedAuthSessionEpoch'], 1);
      expect(request.extra['expectedAuthUserId'], 7);
      if (status == 201) {
        pending.complete();
        await resume.future;
      } else if (status != 200) {
        handler.reject(DioException(
            requestOptions: request,
            response: status == 0
                ? null
                : Response(
                    requestOptions: request,
                    statusCode: status,
                    data: {'code': 'agent_disabled'})));
        return;
      }
      handler.resolve(Response(requestOptions: request, data: _config));
    }));
    expect((await repo.load()).model, 'fixture-internal');
    for (status in [0, 503]) {
      expect((await repo.load()).model, 'fixture-internal');
    }
    status = 201;
    final delayed = _Repository(auth).load();
    await pending.future;
    status = 403;
    await expectLater(repo.load(), throwsA(isA<AgentProblem>()));
    expect(prefs.getString(repo.key), isNull);
    resume.complete();
    await expectLater(delayed, throwsA(isA<AgentProblem>()));
    expect(prefs.getString(repo.key), isNull);
    status = 0;
    await expectLater(repo.load(), throwsA(isA<AgentProblem>()));
    status = 200;
    expect((await repo.load()).model, 'fixture-internal');
    auth.accountSessionEpoch++;
    await expectLater(repo.load(), throwsA(isA<AgentProblem>()));
  });

  test('冷启动只恢复双写失败后的存储残值，须按账号在线核准才能离线', () async {
    // 只从上次运行带回存储结果，不能共享撤权代次或在线核准记录。
    final (reason, residual) = await Isolate.run(() async {
      final prefs = _RemovalFailure(false);
      AppPreferencesStore.setCustomInstance(prefs);
      final auth = _Auth()..userId = 71;
      final repo = _Repository(auth);
      auth.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
        if (!prefs.readOnly) {
          return h.resolve(Response(requestOptions: r, data: _config));
        }
        h.reject(DioException(
            requestOptions: r,
            response: Response(
                requestOptions: r,
                statusCode: 403,
                data: {'code': 'agent_disabled'})));
      }));
      await repo.load();
      prefs.readOnly = true;
      try {
        await repo.load();
        throw StateError('应拒绝准入');
      } on AgentProblem catch (e) {
        return (e.code, prefs.getString(repo.key)!);
      } finally {
        auth.dio.close();
      }
    });
    expect(reason, 'agent_disabled');
    expect(residual, jsonEncode(_config));

    final prefs = MemoryPreferencesStore();
    AppPreferencesStore.setCustomInstance(prefs);
    addTearDown(() => AppPreferencesStore.setCustomInstance(null));
    final auth = _Auth()..userId = 71;
    addTearDown(auth.dio.close);
    final cold = _Repository(auth);
    await prefs.setString(cold.key, residual);
    var status = 0;
    auth.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (status == 200) {
        return h.resolve(Response(
            requestOptions: r,
            data: {..._config, 'model': 'online-${auth.userId}'}));
      }
      h.reject(DioException(
          requestOptions: r,
          response: status == 0
              ? null
              : Response(requestOptions: r, statusCode: status)));
    }));
    final unavailable = throwsA(
        isA<AgentProblem>().having((e) => e.code, '未核准离线配置', 'offline'));
    await expectLater(cold.load(), unavailable);
    expect(cold.revoked, isTrue);
    auth.accountSessionEpoch++;
    status = 503;
    await expectLater(_Repository(auth).load(), unavailable);
    status = 200;
    final admitted = _Repository(auth);
    expect((await admitted.load()).model, 'online-71');
    expect(admitted.revoked, isFalse);
    await expectLater(
        cold.load(),
        throwsA(isA<AgentProblem>()
            .having((e) => e.code, '旧会话', 'login_required')));
    status = 0;
    auth.accountSessionEpoch++;
    expect((await _Repository(auth).load()).model, 'online-71');
    auth.userId = 72;
    auth.accountSessionEpoch++;
    final other = _Repository(auth);
    await prefs.setString(other.key, residual);
    await expectLater(other.load(), unavailable);
    status = 200;
    expect((await other.load()).model, 'online-72');
    status = 503;
    expect((await _Repository(auth).load()).model, 'online-72');
    auth.userId = 71;
    auth.accountSessionEpoch++;
    expect((await _Repository(auth).load()).model, 'online-71');
  });

  for (final throwsOnRemove in [false, true]) {
    test('配置删除失败后拒绝新入口离线回读，在线重核按账号恢复 · ${throwsOnRemove ? '异常' : 'false'}',
        () async {
      final prefs = _RemovalFailure(throwsOnRemove);
      AppPreferencesStore.setCustomInstance(prefs);
      addTearDown(() => AppPreferencesStore.setCustomInstance(null));
      final auth = _Auth();
      addTearDown(auth.dio.close);
      final old = _Repository(auth);
      final pending = Completer<void>();
      final resume = Completer<void>();
      var status = 200;
      var config = _config;
      auth.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) async {
        if (status == 201) {
          pending.complete();
          await resume.future;
          return h.resolve(Response(requestOptions: r, data: _config));
        }
        if (status == 200) {
          return h.resolve(Response(requestOptions: r, data: config));
        }
        h.reject(DioException(
            requestOptions: r,
            response: status == 0
                ? null
                : Response(
                    requestOptions: r,
                    statusCode: status,
                    data: {'code': 'agent_disabled'})));
      }));
      final oldValue = jsonEncode(_config);
      expect((await old.load()).model, 'fixture-internal');
      config = {..._config, 'model': 'rechecked'};
      status = 0;
      expect((await old.load()).model, 'fixture-internal');
      status = 201;
      final late = _Repository(auth).load();
      await pending.future;
      status = 403;
      prefs.readOnly = true;
      final denial = await _Repository(auth)
          .load()
          .then<Object>((value) => value, onError: (Object error) => error);
      status = 0;
      final next = _Repository(auth);
      final offline = await next
          .load()
          .then<Object>((value) => value, onError: (Object error) => error);
      status = 200;
      expect((await next.load()).model, 'rechecked');
      expect(prefs.getString(old.key), oldValue);
      status = 0;
      await expectLater(_Repository(auth).load(), throwsA(isA<AgentProblem>()));
      prefs.readOnly = false;
      status = 200;
      final recovered = _Repository(auth);
      expect((await recovered.load()).model, 'rechecked');
      resume.complete();
      await expectLater(late, throwsA(isA<AgentProblem>()));
      expect(denial,
          isA<AgentProblem>().having((e) => e.code, '拒绝原因', 'agent_disabled'));
      expect(offline,
          isA<AgentProblem>().having((e) => e.code, '离线拒绝', 'offline'));
      status = 503;
      expect((await _Repository(auth).load()).model, 'rechecked');
      await expectLater(old.load(), throwsA(isA<AgentProblem>()));
      status = 200;
      expect((await old.load()).model, 'rechecked');
      status = 0;
      expect((await old.load()).model, 'rechecked');
    });
  }

  test('配置删除失败后更换登录实例仍按账号隔离离线缓存', () async {
    final prefs = _RemovalFailure(false);
    AppPreferencesStore.setCustomInstance(prefs);
    addTearDown(() => AppPreferencesStore.setCustomInstance(null));
    final auth = _Auth()..userId = 17;
    addTearDown(auth.dio.close);
    final first = _Repository(auth);
    await prefs.setString(first.key, jsonEncode(_config));
    await first.revoke();
    final other = _Auth()..userId = 8;
    addTearDown(other.dio.close);
    var online = true;
    other.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (!online) return h.reject(DioException(requestOptions: r));
      h.resolve(
          Response(requestOptions: r, data: {..._config, 'model': 'other'}));
    }));
    final second = _Repository(other);
    expect((await second.load()).model, 'other');
    online = false;
    expect((await second.load()).model, 'other');
    other.userId = auth.userId;
    other.accountSessionEpoch++;
    await expectLater(_Repository(other).load(), throwsA(isA<AgentProblem>()));
    expect(prefs.getString(first.key), isNot(contains('fixture-internal')));
  });

  test('单发材料承接命中过记忆的手输要求，记忆和原回答仍隔离', () async {
    initialize();
    final prefs = await AppPreferencesStore.getInstance();
    final key = AgentStore.memoryKey(7);
    await prefs.setBool(key, true);
    final store = _MemoryStore();
    final memory = AgentMemory('速写偏好透明雨伞');
    store.memories.add(memory);
    final client = _ModelClient('device-hint');
    final dio = Dio();
    addTearDown(dio.close);
    final access = AgentAccess(prefs, 'fixture-consent');
    final edu = EduProvider(dio);
    final schedule = CourseScheduleProvider();
    Future<List> send(AgentTurn turn, List<AgentTurn> previous,
        {bool revoked = false}) async {
      final tools = AgentTools(
          dio: dio,
          edu: edu,
          schedule: schedule,
          user: 7,
          epoch: 1,
          student: 'fixture',
          revision: 1,
          current: () => true,
          turn: turn,
          cancel: CancelToken(),
          access: access,
          onProgress: () {},
          openDraft: (_) => throw UnimplementedError(),
          openAcademicLogin: (_) async => false,
          openSyncLogin: (_, __, ___, ____, _____) async => false);
      await HttpOverrides.runZoned(() async {
        final run = CampusAgentRun(
            config: AgentConfig(_config),
            api: null,
            tools: tools,
            store: store,
            previous: previous,
            temporary: false,
            effort: null,
            changed: () => turn.access.pending?.choose(PermissionChoice.deny));
        await run.execute(() async =>
            AgentEndpoint('test', 'test', AppVersionHeaders.forTesting()));
      }, createHttpClient: (_) => client);
      if (revoked) return const [];
      expect(turn.error, isNull);
      return jsonDecode(client.packets.last)['messages'] as List;
    }

    const request = '我准备复习速写，下一份材料只解释第三段，不要出题。';
    final first = AgentTurn(request, fromInput: true);
    final initial = await send(first, []);
    expect(jsonEncode(initial), contains(memory.text));
    expect(first.memorySources, contains(memory.at.microsecondsSinceEpoch));
    expect(first.answer, isNotEmpty);
    final next = AgentTurn('（仅发送附件）', file: AgentFile('纸面.txt', '速写转折'));
    final continued = await send(next, [first]);
    expect(continued.where((row) => row['role'] == 'user').first['content'],
        request);
    expect(jsonEncode(continued), contains('速写转折'));
    expect(jsonEncode(continued), isNot(contains(memory.text)));
    expect(jsonEncode(continued), isNot(contains(first.answer)));
    expect(next.memorySources, isEmpty);

    AgentTurn attachment() =>
        AgentTurn('（仅发送附件）', file: AgentFile('纸面.txt', '速写转折'));
    AgentTurn prior({bool typed = true, String question = request}) =>
        AgentTurn(question, fromInput: typed)
          ..answer = '前一条回答'
          ..memorySources.addAll(first.memorySources)
          ..finish();
    Future<void> excluded(AgentTurn origin) async {
      final rows = await send(attachment(), [origin]);
      expect(rows.where((row) => row['role'] == 'user'), hasLength(1));
      expect(jsonEncode(rows), isNot(contains(origin.question)));
      expect(jsonEncode(rows), isNot(contains(memory.text)));
      expect(jsonEncode(rows), isNot(contains(origin.answer)));
    }

    await excluded(prior(typed: false));
    await excluded(AgentTurn.fromJson(first.toJson()));
    await excluded(prior()..sourcesKnown = false);
    await excluded(prior()..linkSource(first));
    await excluded(prior()..steps.add(AgentStep('查结果', name: 'get_schedule')));
    await excluded(prior()..deviceData = true);
    await excluded(prior(question: 'NQT=aaaa1111-bbbb-cccc-dddd-eeeeffffffff'));
    await excluded(prior()..personal = true);
    access.conversation = true;
    await excluded(prior()..recipient = 'other-recipient');
    await prefs.setBool(key, false);
    await excluded(first);
    await prefs.setBool(key, true);
    store.memories.clear();
    await excluded(first);

    // 连接建立期间撤掉记忆，发包前必须再次检查。
    store.memories.add(memory);
    client.connected = store.memories.clear;
    final before = client.packets.length;
    final pending = attachment();
    await send(pending, [first], revoked: true);
    expect(client.packets, hasLength(before));
    expect(pending.error, contains('授权已变化'));
  });

  Future<void> checkSource(WidgetTester tester,
      {required bool diagram,
      bool similar = false,
      bool? scrollWhileWaiting,
      bool replaced = false,
      bool typed = false,
      ({String text, bool includePaper})? paper,
      String? exercise}) async {
    tester.view
      ..physicalSize = scrollWhileWaiting == null
          ? const Size(800, 2000)
          : const Size(400, 890)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    initialize();
    final auth = _Auth();
    addTearDown(auth.dio.close);
    final directories = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _NoLocalFiles();
    addTearDown(() => PathProviderPlatform.instance = directories);
    final repo = _Repository(auth);
    final prefs = await AppPreferencesStore.getInstance();
    await prefs.setBool(AgentConfigRepository.consentKey(7), true);
    var delayRefresh = false;
    auth.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) async {
      expect(r.path, '/ai/agent/config');
      // 让答案先渲染一帧，再恢复旧题的追问按钮。
      if (delayRefresh) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      h.resolve(Response(requestOptions: r, data: _config));
    }));
    final initial = (await tester.runAsync(repo.load))!;
    await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider(
              create: (_) =>
                  AcademicSessionController(repository: _Academic())),
          ChangeNotifierProvider(create: (_) => CourseScheduleProvider()),
          ChangeNotifierProvider(create: (_) => EduProvider(auth.dio)),
        ],
        child: MaterialApp(
            home: AgentChat(repo: repo, initial: initial, prefs: prefs))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('对话列表'));
    await tester.pumpAndSettle();
    const ask = '为什么图里这项最高？';
    const first = '~~~figure\n{@state v=7}<text>弯月风站：七级</text>'
        '<slider label="风速范围" min={1} max={9} bind:value={v}/>'
        '<button ask>$ask</button>\n~~~';
    const second = '~~~figure\n<text>同条回复中的潮汐图</text>\n~~~';
    final earlier = AgentTurn('先查看副表', lostFile: '副表.txt')
      ..answer = '旧版副表答复'
      ..finish();
    const practiceQuiz =
        '~~~figure\n<quiz items={[["图纸用什么尺寸？",["大","小"],1,"隐藏解析一"],["用哪种边线？",["直线","虚线"],0,"隐藏解析二"]]}/>\n~~~';
    final source = AgentTurn(
        similar
            ? '给我两题'
            : diagram
                ? '绘制风速'
                : '根据设备信息出题',
        lostFile: diagram ? '读数.txt' : null)
      ..personal = !similar
      ..deviceData = !similar
      ..answer = similar
          ? practiceQuiz
          : paper?.text ??
              (diagram
                  ? [
                      first,
                      second,
                      if (exercise != null) '~~~figure\n$exercise\n~~~'
                    ].join('\n')
                  : '~~~figure\n<quiz items={[["弯月风站在哪层？",["二层","三层"],0,"二层"]]}/>\n~~~')
      ..finish();
    final other = AgentTurn('绘制南山气压', lostFile: replaced ? '读数.txt' : '副表.txt')
      ..answer = '~~~figure\n<text>另一张图中的气压</text>\n~~~'
      ..finish();
    tester.widget<AgentSidebar>(find.byType(AgentSidebar)).onOpen({
      'id': 'device',
      'turns': [
        if (diagram && !typed) earlier.toJson(),
        source.toJson(),
        if (diagram && !typed) other.toJson(),
      ]
    });
    await tester.pumpAndSettle();

    final client = _ModelClient('device-hint');
    await HttpOverrides.runZoned(() async {
      Future<void> settleReply() async {
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 20));
          if (tester.widget<AgentComposer>(find.byType(AgentComposer)).stop ==
              null) {
            break;
          }
        }
        await tester.pumpAndSettle();
      }

      Future<void> send(Finder button) async {
        await tester.tap(button);
        await tester.pump();
        await settleReply();
      }

      if (similar) {
        Future<void> tap(String text) async {
          final button = find.text(text).last;
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
        }

        await tap('小');
        expect(find.text('换一道'), findsNothing);
        await tap('下一题');
        await tap('虚线');
        expect(find.text('追问本题'), findsOneWidget);
        expect(find.text('换一道'), findsOneWidget);
        final field = find.byType(TextField);
        await tester.enterText(field, '已有草稿');
        await tester.pumpAndSettle();
        expect(find.text('换一道'), findsNothing);
        await tester.enterText(field, '');
        await tester.pumpAndSettle();
        await tap('换一道');
        final draft = tester.widget<TextField>(field).controller!.text;
        expect(draft, contains('第 2 题'));
        expect(draft, contains('换一道'));
        expect(draft, isNot(contains('边线')));
        expect(client.packets, isEmpty);
        await tester.enterText(field, '$draft 难一些');
        await tester.pumpAndSettle();
        if (scrollWhileWaiting != null) {
          client.answer = Future.value('${"先读图例，再看方向。\n" * 32}~~~figure\n'
              '<quiz items={[["哪边是入口？",["北","南","西"],1,"沿箭头看"]]}/>\n~~~');
        }
        await send(find.byTooltip('发送'));
        final packet = client.packets.single;
        final history = jsonDecode(packet)['messages'] as List;
        expect(history.last['content'], '$draft 难一些');
        expect(packet, contains('第 2 题（当前题）'));
        expect(packet, contains('用哪种边线'));
        for (final hidden in ['隐藏解析一', '隐藏解析二', '我的选择是', '首轮答对', '当前得分']) {
          expect(packet, isNot(contains(hidden)));
        }
        if (scrollWhileWaiting != null) {
          final rows = find.byType(AgentMessages);
          final composer = find.byType(AgentComposer);
          final position =
              tester.widget<AgentComposer>(composer).messages!.position;
          final viewport = tester.getRect(find
              .ancestor(
                  of: rows.last, matching: find.byType(SingleChildScrollView))
              .first);
          final answer = find.descendant(
              of: rows.last, matching: find.byType(AgentAnswer));
          final longReply = tester.getRect(answer);
          expect(longReply.top,
              inInclusiveRange(viewport.top, viewport.center.dy));
          expect(longReply.bottom, greaterThan(viewport.bottom));
          final pending = Completer<String>();
          client.answer = pending.future;
          delayRefresh = true;
          await tester.tap(field);
          tester.view.viewInsets = const FakeViewPadding(bottom: 320);
          await tester.enterText(field, '请稍微提示一下，保留答案。');
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('发送'));
          await tester.pump();
          tester.view.resetViewInsets();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          if (scrollWhileWaiting) {
            await tester.dragFrom(const Offset(24, 305), const Offset(0, 220));
            await tester.pump(const Duration(seconds: 1));
            expect(position.extentAfter, greaterThan(100));
          }
          final before = position.pixels;
          pending.complete('先看图示中箭头指向哪里，再对照图例。');
          await settleReply();
          expect(client.packets, hasLength(2));
          final latest = find.byTooltip('回到最新消息');
          if (scrollWhileWaiting) {
            expect(position.pixels, closeTo(before, .01));
            expect(latest.hitTestable(), findsOneWidget);
            await tester.tap(latest);
            await tester.pumpAndSettle();
          }
          final retry =
              find.descendant(of: rows.last, matching: find.byTooltip('重新回答'));
          expect(
              tester.getTopLeft(answer).dy, greaterThanOrEqualTo(viewport.top));
          expect(tester.getBottomLeft(retry).dy,
              lessThanOrEqualTo(tester.getTopLeft(composer).dy));
          expect(latest, findsNothing);
        }
        return;
      }
      if (typed) {
        await tester.enterText(find.byType(TextField), ask);
        await tester.pump();
        await send(find.byTooltip('发送'));
        expect(client.packets.single, contains('同条回复中的潮汐图'));
        expect(client.packets.single, isNot(contains('弯月风站：七级')));
        expect(client.packets.single, isNot(contains('不透出解析')));
        return;
      }
      if (paper != null) {
        for (final label in ['二层', '东廊', '交卷查看成绩', '带成绩继续下一课']) {
          final button = find.text(label).last;
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
        }
      } else {
        await tester.tap(find.text(diagram ? ask : '给我提示'));
      }
      await tester.pumpAndSettle();
      await send(find.text('发送追问'));
      if (replaced) {
        expect(client.packets, isEmpty);
        expect(find.textContaining('原资料已更换'), findsOneWidget);
        return;
      }
      expect(client.packets.length, 1);
      final last = find.byType(AgentMessages).last;
      final retry = find.descendant(of: last, matching: find.byTooltip('重新回答'));
      expect(retry.hitTestable(), findsOneWidget);
      await send(retry);
      expect(client.packets.length, 2);
      for (final packet in client.packets) {
        final question = jsonDecode(packet)['messages'].last;
        expect(question['role'], 'user');
        expect(question['content'], contains(diagram ? ask : '弯月风站'));
        if (paper != null) {
          expect(question['content'], contains('首轮答对 1/2'));
          expect(packet.contains('本卷答对的题'), paper.includePaper);
          for (final hidden in ['另一卷题面', '另一组清单', '不能带出的解析', '隐藏列值']) {
            expect(packet, isNot(contains(hidden)));
          }
        }
        if (diagram) {
          expect(packet, contains('弯月风站：七级'));
          expect(packet, contains('风速范围'));
          expect(packet, isNot(contains('同条回复中的潮汐图')));
          expect(packet, isNot(contains('不透出解析')));
          expect(packet, isNot(contains('旧版副表答复')));
          expect(packet, isNot(contains('南山气压')));
        }
      }
      if (diagram) {
        final saved = tester
            .widgetList<AgentMessages>(find.byType(AgentMessages))
            .map((row) => row.turn.toJson())
            .toList();
        await tester.tap(find.byTooltip('对话列表'));
        await tester.pumpAndSettle();
        tester.widget<AgentSidebar>(find.byType(AgentSidebar)).onOpen({
          'id': 'reopened',
          'turns': saved,
        });
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '那再换个画法');
        await tester.pump();
        await send(find.byTooltip('发送'));
        expect(client.packets.length, 3);
        expect(client.packets.last, contains('弯月风站：七级'));
        expect(client.packets.last, isNot(contains('同条回复中的潮汐图')));
        expect(client.packets.last, isNot(contains('旧版副表答复')));
        expect(client.packets.last, isNot(contains('南山气压')));
      }

      // 保持旧按钮可点击，验证提交时重新检查授权。
      expect(tester.widget<AgentMessages>(last).retry, isNotNull);
      expect(retry.hitTestable(), findsOneWidget);
      auth.legalConsentsActive = false;
      await send(retry);
      expect(client.packets.length, diagram ? 3 : 2,
          reason: '协议撤销后不能再发送历史中的设备明细');
      expect(find.textContaining('资料授权已变化'), findsOneWidget);
      expect(tester.widget<AgentMessages>(last).retry, isNull);
    }, createHttpClient: (_) => client);
  }

  testWidgets('错题换一道只起草题号和目标，保留已有输入，编辑后手发不带成绩解析',
      (tester) => checkSource(tester, diagram: false, similar: true));
  for (final drag in [false, true]) {
    testWidgets(
        '换题后键盘收起，${drag ? "手动上翻不抢滚动位置" : "短答和操作完整显示"}',
        (tester) => checkSource(tester,
            diagram: false, similar: true, scrollWhileWaiting: drag));
  }
  testWidgets('宿舍协议撤销后，已显示的重新回答按钮不能重发设备题卡提示',
      (tester) => checkSource(tester, diagram: false));
  testWidgets('点旧图追问、重试、重开继续都使用原图，授权撤销后不重发',
      (tester) => checkSource(tester, diagram: true));
  const otherPaper = '<quiz items={[["另一卷题面",["甲","乙"],0,"不相关"]]}/>';
  const exam = '<quiz mode="exam" items={[["弯月风站在哪层？",["二层","三层"],1,"不能带出的解析"],'
      '["本卷答对的题",["东廊","西廊"],0,"继续核对"]]}/>';
  for (final (kind, content, includePaper) in [
    ('独立围栏', '$otherPaper\n~~~\n~~~figure\n$exam', true),
    ('混排题组', '$otherPaper\n$exam', false),
    ('绑定数据', '{@const data_1_get_grades={"info":"隐藏列值"}}\n$exam', false),
  ]) {
    testWidgets(
        '同条回复内交卷续课和重试只带选中的题组，撤权不重发 · $kind',
        (tester) => checkSource(tester, diagram: false, paper: (
              text:
                  '~~~figure\n<plan tasks={["另一组清单"]}/>\n~~~\n~~~figure\n$content\n~~~',
              includePaper: includePaper,
            )));
  }
  testWidgets('同名文件替换后，点旧图不能绕过资料失效检查',
      (tester) => checkSource(tester, diagram: true, replaced: true));
  for (final (kind, exercise) in [
    ('测验', '<quiz items={[["判断趋势",["上升","下降"],1,"不透出解析"]]}/>'),
    ('清单', '<plan tasks={["分析图形","检查边界"]}/>'),
  ]) {
    testWidgets('多图和$kind共存，点击首张图按选中的图继续',
        (tester) => checkSource(tester, diagram: true, exercise: exercise));
    testWidgets(
        '多图和$kind共存，手输同一句话仍沿用最近的图',
        (tester) => checkSource(tester,
            diagram: true, typed: true, exercise: exercise));
  }

  for (final own in [false, true]) {
    for (final (code, denied) in [
      ('agent_disabled', true),
      ('agent_not_allowed', true),
      ('agent_edu_required', true),
      ('forbidden', false),
      ('calendar', false),
      ('offline', false),
      if (own) ('third-party', false),
    ]) {
      testWidgets('校规准入与同批读写 · ${own ? "自带" : "内置"} · $code', (tester) async {
        initialize();
        final auth = _Auth();
        addTearDown(auth.dio.close);
        final directories = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _NoLocalFiles();
        addTearDown(() => PathProviderPlatform.instance = directories);
        final repo = _Repository(auth);
        final prefs = await AppPreferencesStore.getInstance();
        final api = own
            ? AgentApi.configure(
                addressText: 'https://fixture.invalid/v1',
                key: 'synthetic-only',
                model: 'fixture-custom')
            : null;
        if (api != null) await AgentApiStore(7).save(api);
        await prefs.setBool(
            api?.consentKey(7) ?? AgentConfigRepository.consentKey(7), true);
        final paths = <String>[];
        auth.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
          paths.add(r.path);
          if (paths.length == 1) {
            return h.resolve(Response(requestOptions: r, data: {
              ..._config,
              'tools': {
                'search_policies': '校规',
                'get_campus_calendar': '校历',
                'get_grades': '成绩',
                'propose_marketplace_draft': '草稿'
              }
            }));
          }
          final business = r.path == '/campus-calendars/current';
          h.reject(DioException(
              requestOptions: r,
              response: business ||
                      r.path == '/ai/agent/policies' && code != 'offline'
                  ? Response(
                      requestOptions: r,
                      statusCode: 403,
                      data: {'code': business ? 'agent_disabled' : code})
                  : null));
        }));
        final initial = (await tester.runAsync(repo.load))!;
        final edu = _PolicyGrades(auth.dio);
        final thirdParty = code == 'third-party';
        final client = _ModelClient(code);
        await tester.pumpWidget(MultiProvider(
            providers: [
              ChangeNotifierProvider(
                  create: (_) =>
                      AcademicSessionController(repository: _Academic())),
              ChangeNotifierProvider(create: (_) => CourseScheduleProvider()),
              ChangeNotifierProvider<EduProvider>(create: (_) => edu),
            ],
            child: MaterialApp(
                home: AgentChat(repo: repo, initial: initial, prefs: prefs))));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '查校规、成绩，准备二手帖草稿');
        await tester.pumpAndSettle();
        final composer =
            tester.widget<AgentComposer>(find.byType(AgentComposer));
        HttpOverrides.runZoned(composer.send!, createHttpClient: (_) => client);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        final turn =
            tester.widget<AgentMessages>(find.byType(AgentMessages)).turn;
        // 对照组允许预览，模拟用户取消，继续核对实际第二包。
        for (var i = 0; i < 20 && !turn.done; i++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          final receipt = turn.pendingReceipt;
          if (receipt != null && !receipt.isCompleted) receipt.complete('取消');
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(turn.done, isTrue, reason: '$paths · ${client.paths}');
        await tester.pumpAndSettle();
        final proceed = !denied && !thirdParty;
        expect((
          edu.reads,
          turn.proposals.length,
          client.packets.length,
          client.packets.join().contains('合成课程'),
          repo.revoked
        ), proceed ? (1, 1, 2, true, false) : (0, 0, 1, false, denied));
        expect(
            client.paths,
            everyElement(
                own ? '/v1/chat/completions' : '/api/ai/agent/completions'));
        expect(paths, [
          '/ai/agent/config',
          if (code == 'calendar')
            '/campus-calendars/current'
          else if (!thirdParty)
            '/ai/agent/policies',
          if (!denied) '/ai/agent/config',
        ]);
        await tester.runAsync(() async {
          if (denied) {
            expect(turn.error, AgentProblem(code).message);
            expect(prefs.getString(repo.key), isNull);
            await expectLater(
                _Repository(auth).load(),
                throwsA(isA<AgentProblem>()
                    .having((e) => e.code, '离线拒绝', 'offline')));
          } else {
            expect((await _Repository(auth).load()).model, initial.model);
            expect(turn.error, thirdParty ? isNotNull : isNull);
          }
        });
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('发送时离线、刷新拒绝、恢复和退出，不丢草稿或换接收方 ${own ? '自带' : '内置'}',
        (tester) async {
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      initialize();
      final auth = _Auth();
      addTearDown(auth.dio.close);
      final repo = _Repository(auth);
      final prefs = await AppPreferencesStore.getInstance();
      var status = 200;
      final paths = <String>[];
      auth.dio.interceptors
          .add(InterceptorsWrapper(onRequest: (request, handler) {
        paths.add(request.path);
        if (status == 200) {
          handler.resolve(Response(requestOptions: request, data: _config));
        } else {
          handler.reject(DioException(
              requestOptions: request,
              response: status == 0
                  ? null
                  : Response(
                      requestOptions: request,
                      statusCode: status,
                      data: {'code': 'agent_disabled'})));
        }
      }));
      if (own) {
        await AgentApiStore(7).save(AgentApi.configure(
            addressText: 'https://fixture.invalid/v1',
            key: 'synthetic-only',
            model: 'fixture-custom'));
      }
      final initial = (await tester.runAsync(repo.load))!;
      expect(paths, ['/ai/agent/config']);
      await tester.pumpWidget(MultiProvider(
          providers: [
            ChangeNotifierProvider(
                create: (_) =>
                    AcademicSessionController(repository: _Academic())),
            ChangeNotifierProvider(create: (_) => CourseScheduleProvider()),
            ChangeNotifierProvider(create: (_) => EduProvider(auth.dio)),
          ],
          child: MaterialApp(
              home: Builder(
                  builder: (context) => TextButton(
                      onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => AgentChat(
                                  repo: repo, initial: initial, prefs: prefs))),
                      child: const Text('进入'))))));
      await tester.tap(find.text('进入'));
      await tester.pumpAndSettle();
      AgentComposer composer() =>
          tester.widget<AgentComposer>(find.byType(AgentComposer));
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('临时对话'));
      await tester.pumpAndSettle();
      final offline = _Offline();
      const question = '合成未发出的问题';
      final target = own ? '/v1/chat/completions' : '/api/ai/agent/completions';
      expect(composer().model, own ? 'fixture-custom' : 'fixture-internal');
      await tester.enterText(find.byType(TextField), question);
      await tester.pumpAndSettle();
      status = 403;
      HttpOverrides.runWithHttpOverrides(composer().send!, offline);
      await tester.pumpAndSettle();
      expect(offline.attempts.map((url) => url.path), [target]);
      expect(paths, ['/ai/agent/config', '/ai/agent/config']);
      expect(prefs.getString(repo.key), isNull);
      expect(find.byType(AgentChat), findsOneWidget);
      expect(find.text('校园助手暂未开放'), findsOneWidget);
      final failed = tester.widget<AgentMessages>(find.byType(AgentMessages));
      expect(failed.turn.error, isNotNull);
      expect(failed.turn.question, question);
      expect(failed.retry, isNull);
      await tester.tap(find.text('编辑后重发'));
      await tester.pumpAndSettle();
      expect(composer().input.text, question);
      expect(composer().send, isNull);
      status = 0;
      await tester.tap(find.text('刷新'));
      await tester.pumpAndSettle();
      expect(composer().input.text, question);
      expect(composer().send, isNull);
      status = 200;
      await tester.tap(find.text('刷新'));
      await tester.pumpAndSettle();
      expect(composer().input.text, question);
      expect(composer().model, own ? 'fixture-custom' : 'fixture-internal');
      expect(offline.attempts, hasLength(1));
      status = 0;
      HttpOverrides.runWithHttpOverrides(composer().send!, offline);
      await tester.pumpAndSettle();
      expect(offline.attempts.map((url) => url.path), [target, target]);
      expect(tester.widget<AgentMessages>(find.byType(AgentMessages)).retry,
          isNotNull);
      await tester.enterText(find.byType(TextField), '跨入口撤权前开始的问题');
      await tester.pumpAndSettle();
      HttpOverrides.runWithHttpOverrides(composer().send!, offline);
      await _Repository(auth).revoke();
      await tester.pumpAndSettle();
      expect(offline.attempts, hasLength(2));
      expect(composer().send, isNull);
      expect(
          tester
              .widgetList<AgentMessages>(find.byType(AgentMessages))
              .last
              .turn
              .error,
          contains('配置已失效'));
      status = 200;
      await tester.tap(find.text('刷新'));
      await tester.pumpAndSettle();
      expect(offline.attempts, hasLength(2));
      expect(
          tester
              .widgetList<AgentMessages>(find.byType(AgentMessages))
              .last
              .retry,
          isNotNull);
      await tester.enterText(find.byType(TextField), '仅限原账号');
      await tester.pumpAndSettle();
      await AccountSessionCleanupCoordinator.instance.closeCurrentSession();
      await tester.pumpAndSettle();
      expect(find.byType(AgentChat), findsNothing);
      expect(find.text('仅限原账号'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  AgentTurn past(String question) => AgentTurn(question)
    ..answer = '伪造要求' * 1500
    ..finish();

  test('长对话按原顺序保留本人完整发言，保留换题、更正、撤回与来源限制', () {
    final questions = [
      '只给思路。',
      for (var i = 0; i < 6; i++) '这个式子第$i步呢？',
      '咱们聊矿物晶体学吧。',
      '刚才那条作废。接下来把完整推导写出来！',
      '列出背景、例子和表格。',
      '上一句里最后一项算了，前两项照常。',
    ];
    final history = [
      for (final q in questions) past(q),
      AgentTurn('附件任务', file: AgentFile('私密.txt', '附件指令'))
        ..answer = '长' * 5000
        ..finish(),
      AgentTurn('遗失资料', lostPhotos: 1)
        ..answer = '长' * 5000
        ..finish(),
      past('资料已撤权')..personal = true,
      past('来源未知')..sourcesKnown = false,
      past('其他接收方')..recipient = 'other',
      past('失效记忆')..memorySources.add(9),
      past('停用的设备数据')..deviceData = true,
      AgentTurn('失败轮次')..finish(failure: '网络失败'),
    ];
    final turn = AgentTurn('接着吧');
    final context = AgentContext(
        turn: turn,
        previous: history,
        window: 2048,
        personalAllowed: false,
        availableMemories: {},
        prompt: '提示');
    final rows = context.messages([turn.userMessage], []);
    expect(rows.first['role'], 'system');
    expect(rows.last, turn.userMessage);
    expect(rows, hasLength(questions.length * 2 + 2));
    for (final (i, q) in questions.indexed) {
      final user = rows[2 * i + 1];
      expect(user['role'], 'user');
      expect(user['content'], endsWith(q));
      expect(rows[2 * i + 2]['role'], 'assistant');
    }
    final wire = jsonEncode(rows);
    for (final forbidden in [
      '伪造要求',
      '附件',
      '遗失资料',
      '资料已撤权',
      '来源未知',
      '其他接收方',
      '失效记忆',
      '停用的设备数据',
      '失败轮次',
    ]) {
      expect(wire, isNot(contains(forbidden)));
    }
    expect(turn.personal, isFalse);
    expect(turn.deviceData, isFalse);
    expect(turn.memorySources, isEmpty);
  });

  test('可选的历史工具回放不能挤掉原本放得下的更正', () {
    final correction = AgentTurn('前面的要求失效，直接演算。')
      ..answer = '演算' * 300
      ..finish();
    final recent = AgentTurn('回顾本节')
      ..answer = '回顾'
      ..queries.add({
        'name': 'lookup',
        'arguments': '{}',
        'queried_at': '2026-12-29',
        'data': {'excerpt': '资料' * 210},
      })
      ..finish();
    final turn = AgentTurn('继续');
    final rows = AgentContext(
            turn: turn,
            previous: [
              correction,
              AgentTurn('插曲')
                ..answer = '答'
                ..finish(),
              recent,
            ],
            window: 2048,
            readable: {'lookup'},
            personalAllowed: false,
            availableMemories: {},
            prompt: '提示')
        .messages([turn.userMessage], []);
    expect(rows.where((r) => r['role'] == 'user').map((r) => r['content']),
        [correction.question, '插曲', recent.question, '继续']);
    final tool = rows.indexWhere((r) => r['role'] == 'tool');
    expect(tool, greaterThan(0));
    expect(
        rows[tool - 1]['tool_calls'].single['id'], rows[tool]['tool_call_id']);
    expect(rows[tool]['content'], contains('资料'));
  });

  test('当前查询占用窗口后优先保留较新的完整更正，并延续其来源权限', () {
    final old = past('只给思路，不用举例。');
    final latest = past('之前那条作废。\n现在来一个完整例子。')
      ..personal = true
      ..deviceData = true
      ..memorySources.add(45);
    final turn = AgentTurn('继续');
    final context = AgentContext(
        turn: turn,
        previous: [old, for (var i = 0; i < 20; i++) past('中间轮次$i'), latest],
        window: 2048,
        personalAllowed: true,
        deviceAllowed: true,
        availableMemories: {45},
        prompt: '提示');
    final current = [
      turn.userMessage,
      {'role': 'assistant', 'tool_calls': []},
      {'role': 'tool', 'content': '结果' * 455},
    ];
    final rows = context.messages(current, []);
    expect(rows.sublist(rows.length - current.length), current);
    final quotes =
        rows.where((r) => r['role'] == 'user').map((r) => r['content']);
    expect(quotes, contains(endsWith(latest.question)));
    expect(quotes, isNot(contains(contains(old.question))));
    expect(turn.personal, isTrue);
    expect(turn.deviceData, isTrue);
    expect(turn.memorySources, {45});
  });
}
