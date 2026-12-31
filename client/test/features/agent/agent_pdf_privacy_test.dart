import 'dart:convert';
import 'dart:typed_data';

import 'package:agent_core/agent_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shenliyuan/features/agent/agent_attachment.dart';
import 'package:shenliyuan/features/agent/agent_context.dart';
import 'package:shenliyuan/features/agent/agent_pdf_reading.dart';
import 'package:shenliyuan/features/agent/agent_repository.dart';
import 'package:shenliyuan/features/agent/agent_run.dart';
import 'package:shenliyuan/features/agent/agent_turn.dart';
import 'package:shenliyuan/services/app_update_coordinator.dart';

const _material = [
  'HTTP Bearer Authentication 是什么',
  'bearer capability',
  'The bearer services in GSM',
  'Authorization: Bearer Authentication',
  'Authorization: Bearer EnglishWordsWithoutDigits',
  'Authorization: Bearer short9',
  'Bearer example-only',
  'token = lexer.next()',
  'password = input()',
  'token = current',
  'device_name = name',
  'NQT = 3',
  'device_name = config.label',
  '机器码 10110000',
  '123456789012345',
  '123456789012345678',
  '3.141592653589793',
  '凯撒密码：KHOOR',
  '默认密码是 root',
  '初始口令：admin',
  '设备码 0x1F20',
  'sk-learn-pipeline',
  'password = input() 这行是什么意思',
  'token = lexer.next() 为什么要循环',
  '机器码 10110000 怎么读',
  '为什么结果是 0.333333333333333',
  '口令是test-only',
  '设备码:DEMO12345',
  '设备码：123ABC',
  '设备码:ABC12345',
  '密码是123456',
  '查 123456789123456789',
  '机身码：TEST7890',
  'sk-example-not-real',
  'device_name=TEST0001',
  'device_name = "4GF03692"',
];

const _blocked = [
  'https://h5.qiekj.com/skip?NQT=fixture',
  'https://q.ujing.com.cn/fixture',
  'https://www.weimaqi.net/index_.aspx?device_name=ABCD',
  'https://i.hnkzy.com/fixture',
  'NQT = "aaaa1111-bbbb-cccc-dddd-eeeeffffffff"',
  'Authorization: Bearer sample0-only-value-43',
  'aUtHoRiZaTiOn: bEaReR example-long-value7',
  '{"Authorization":"Bearer 7fictional-long-value"}',
  'sk-' '0123456789abcdef0123456789abcdef0123456789abcdef',
  'sk-proj-' 'aaBB88_FF-991234567890abcdefgh991234567890',
];

Future<Data> _read(String note) => prepareAgentPdf(
    context: AgentContext(
        turn: AgentTurn('请梳理',
            file: AgentFile.pdf('练习.pdf', ['第一页', '第二页'],
                renderAll: (_) =>
                    Stream.fromIterable([Uint8List(1), Uint8List(1)]))),
        previous: const [],
        window: 4096,
        personalAllowed: false,
        availableMemories: const {},
        prompt: ''),
    schemas: const [],
    budget: AgentBudget(),
    byteLimit: 8 << 20,
    envelopeBytes: (messages, _) => utf8.encode(jsonEncode(messages)).length,
    checkAccess: () {},
    fileOverview: true,
    progress: (_) {},
    missing: (message) => fail(message),
    read: (messages, _) async {
      final page =
          jsonDecode(messages.last['content'].first['text'])['pages'].single;
      return Completion()
        ..finishReason = 'stop'
        ..text = jsonEncode({
          'pages': [
            {'page': page['page'], 'note': note, 'imageRead': true}
          ]
        });
    });

void main() {
  test('内置直发仍按文件边界带上原始代码和数值', () {
    final source = _material.join('\n');
    final file = AgentFile.pdf('讲义.pdf', [source]);
    final turn = AgentTurn('阅读', file: file);
    checkAgentInput(turn);
    final endpoint =
        AgentEndpoint('test-only', 'fixture', AppVersionHeaders.forTesting());
    final body = jsonDecode(endpoint.requestBody([turn.userMessage], [], null));
    expect(body['messages'].single['content'], endsWith(source));
  });

  test('学习文件的代码和数值可随正文、按需读取或整份 PDF 发送', () {
    for (final text in _material) {
      for (final file in [
        AgentFile('笔记.md', text),
        AgentFile.pdf('讲义.pdf', [text]),
        AgentFile.pdf('题库.pdf', ['目录', text], fullText: false),
        AgentFile.pdf('练习.pdf', [text], fullText: true),
      ]) {
        expect(
            () => checkAgentInput(AgentTurn('阅读', file: file)), returnsNormally,
            reason: text);
      }
    }
  });

  test('普通代码、笔记与小数可提问且进入下一轮历史，设备链接和明确密钥不重发', () {
    for (final value in [..._material, ..._blocked]) {
      final blocked = _blocked.contains(value);
      final first = AgentTurn(value)
        ..answer = '上次讲解标记'
        ..done = true;
      final turn = AgentTurn('只给提示');
      final ctx = AgentContext(
          turn: turn,
          previous: [first],
          window: 32768,
          personalAllowed: false,
          availableMemories: const {},
          prompt: '');
      final history = ctx.messages([turn.userMessage], []);
      expect(history.any((m) => m['role'] == 'user' && m['content'] == value),
          !blocked,
          reason: value);
      expect(
          history
              .any((m) => m['role'] == 'assistant' && m['content'] == '上次讲解标记'),
          !blocked,
          reason: value);
      if (blocked) {
        expect(
            () => checkAgentInput(first), throwsA(isA<AiEndpointException>()));
      } else {
        expect(() => checkAgentInput(first), returnsNormally, reason: value);
        expect(
            () => checkAgentInput(
                AgentTurn(value, file: AgentFile('例子.txt', value))),
            returnsNormally);
      }
    }
  });

  test('文件名和末页仍拦设备链接与明确凭据', () {
    for (final value in _blocked) {
      for (final file in [
        AgentFile.pdf('复习.pdf', ['开头', value], fullText: false),
        AgentFile.pdf('复习.pdf', [value], fullText: true),
        AgentFile('$value.txt', '普通材料'),
      ]) {
        expect(() => checkAgentInput(AgentTurn('阅读', file: file)),
            throwsA(isA<AiEndpointException>()));
      }
    }
  });

  test('分批阅读的摘要沿用附件检查', () async {
    for (final value in _material) {
      final result = await _read(value);
      expect(result['content'], contains(jsonEncode(value)), reason: value);
    }
    for (final value in _blocked) {
      await expectLater(_read(value), throwsA(isA<AiEndpointException>()));
    }
  });

  test('模型查询参数中的教学代码和精确数值与原文采用同一标准', () {
    for (final value in [..._material, ..._blocked]) {
      final args = jsonEncode({'query': value});
      expect(privateAgentInput.hasMatch(args), _blocked.contains(value),
          reason: value);
    }
  });
}
