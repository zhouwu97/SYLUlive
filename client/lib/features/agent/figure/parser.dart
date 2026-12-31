part of 'language.dart';

const _maxLiteral = 8000;
const _maxString = 32000;
const _maxDepth = 64;
const _maxSteps = 100000;
const _maxNodes = 600;
const _unsafeKeys = {'__proto__', 'prototype', 'constructor'};
const _globals = {'Math', 'Number', 'String', 'Array', 'Object', 'Date'};
const _reserved = {
  'new',
  'function',
  'class',
  'while',
  'for',
  'this',
  'eval',
  'return',
  'import',
  'export',
  'var',
  'let',
  'const',
  'delete',
  'typeof',
  'void',
  'switch',
  'do',
  'throw',
  'try',
  'await',
  'yield',
  'instanceof',
  'in',
  'window',
  'globalThis',
  'document',
  'global',
  'fetch',
  'process',
  'require',
  'Function',
  'RegExp',
  'Promise',
  'WebSocket',
  'XMLHttpRequest',
};

final _id = RegExp(r'[\p{L}_$][\p{L}\p{N}_$]*', unicode: true);
final _number = RegExp(
  r'0[xX][\da-fA-F]+|0[bB][01]+|0[oO][0-7]+|(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?',
);

/// 模板模式保留原文。表达式模式按需取词，字符串和反引号
/// 单独扫描，避免把字符串中的 } 误认为插值结束。
class _Lexer {
  final _Source source;
  String get code => source.code;
  int pos = 0;
  int end;
  _Lexer(String input)
      : source = _Source(input),
        end = input.length;

  static final _space = RegExp(r'\s+');
  static final _tag = RegExp(r'[a-zA-Z_][a-zA-Z_0-9:-]*');
  static final _symbol = RegExp(
    r'===|!==|\.\.\.|=>|==|!=|<=|>=|&&|\|\||\?\?|\?\.(?!\d)|\*\*|\+\+|--|.',
  );

  Never fail(String message, [int? at]) => source.fail(at ?? pos, message);
  Never unsupported(String token, [int? at]) =>
      fail(token == 'new' ? '不支持 new，请改用 Array.from' : '不支持 $token', at);

  bool starts(String s) => pos < end && code.startsWith(s, pos);
  bool take(String s) {
    if (!starts(s)) return false;
    pos += s.length;
    return true;
  }

  void spaces() {
    pos = _space.matchAsPrefix(code, pos)?.end ?? pos;
  }

  // 同一位置的语法试读共用一次词法匹配。只在本次解析内有效。
  int _tokenAt = -1;
  String _token = '';

  String get token {
    if (_tokenAt == pos) return _token;
    spaces();
    if (pos >= end) return '';
    final s = (_id.matchAsPrefix(code, pos) ??
        _number.matchAsPrefix(code, pos) ??
        _symbol.matchAsPrefix(code, pos))![0]!;
    if (s.length > _maxLiteral) fail('词元长度超过 $_maxLiteral');
    _tokenAt = pos;
    return _token = s;
  }

  bool eat(String s) {
    if (token != s) return false;
    pos += s.length;
    return true;
  }

  void expect(String s) {
    if (eat(s)) return;
    if (const {'=', '++', '--', '=>', ';', '&', '|', '^'}.contains(token)) {
      unsupported(token);
    }
    fail('需要 $s，实际为 ${token.isEmpty ? "输入结束" : token}');
  }

  String identifier({bool property = false}) {
    final s = token;
    if (_id.matchAsPrefix(s) == null) fail('需要标识符');
    if (_unsafeKeys.contains(s) || (!property && _reserved.contains(s))) {
      unsupported(s);
    }
    pos += s.length;
    return s;
  }

  String tagName() {
    final m = _tag.matchAsPrefix(code, pos);
    if (m == null) fail('需要标签或属性名');
    if (m.end - pos > _maxLiteral) fail('名称过长');
    pos = m.end;
    return m[0]!;
  }

  // 标签属性由下一个同类引号结束。反斜杠只在 JS 表达式里有转义含义。
  String attributeLiteral() {
    final start = pos + 1;
    final close = code.indexOf(code[pos], start);
    if (close < 0 || close >= end) fail('字符串未闭合', end);
    if (close - start > _maxLiteral) fail('字符串长度超过 $_maxLiteral');
    pos = close + 1;
    return code.substring(start, close);
  }

  String quoted() {
    final quote = code[pos++];
    final value = segment(quote);
    if (!take(quote)) fail('字符串未闭合');
    return value;
  }

  String segment(String quote) {
    final out = StringBuffer();
    while (pos < end && !starts(quote) && !(quote == '`' && starts(r'${'))) {
      if (out.length >= _maxLiteral) fail('字符串长度超过 $_maxLiteral');
      final c = code[pos++];
      if (c != '\\') {
        if (quote != '`' && (c == '\n' || c == '\r')) fail('字符串未闭合', pos - 1);
        out.write(c);
        continue;
      }
      if (pos >= end) fail('转义未完成');
      final escaped = code[pos++];
      if (escaped == 'u' || escaped == 'x') {
        final size = escaped == 'u' ? 4 : 2;
        if (pos + size > end) fail('无效的字符转义');
        final hex = code.substring(pos, pos + size);
        if (!RegExp(r'^[\da-fA-F]+$').hasMatch(hex)) fail('无效的字符转义');
        out.writeCharCode(int.parse(hex, radix: 16));
        pos += size;
      } else {
        const escapes = {
          'n': '\n',
          'r': '\r',
          't': '\t',
          'b': '\b',
          'f': '\f',
          'v': '\v',
          '0': '\x00',
        };
        out.write(escapes[escaped] ?? escaped);
      }
    }
    return out.toString();
  }
}

enum _Kind { state, local, fixed }

/// 仅匹配元素正文里后接空白、数字、等号、插值或紧邻结束标签的字面量 <。
/// <x 仍由标签解析器检查，流式末尾单独的 < 仍须等待后续字符。
final figureTextLessThan = RegExp(r'<(?=[\s0-9=]|\{(?![#@:/])|</)');

class _Parser extends _Lexer {
  _Parser(super.input,
      {this.prefix = false, this.unresolved, this.declarations});
  final bool prefix;
  final Set<String>? unresolved, declarations;
  final _scopes = <Map<String, _Kind>>[{}];
  int _elementDepth = 0;
  int _functionScope = 0;
  int _statementDepth = 0;
  final _states = <String>{};
  int _exprDepth = 0;

  FigureTemplate parse() {
    if (end > 256 * 1024) fail('模板长度超过 262144');
    spaces();
    final body = _blocks();
    if (pos < end) fail('多余的闭合标签或控制块');
    return FigureTemplate._(source, body, Set.unmodifiable(_states));
  }

  void _declare(
    String name,
    int at, {
    bool state = false,
    bool mutable = false,
  }) {
    declarations?.add(name);
    if (_globals.contains(name) ||
        const {'true', 'false', 'null'}.contains(name)) {
      fail('不能声明 $name', at);
    }
    if (_scopes.last.containsKey(name) || (state && !_states.add(name))) {
      fail('重复声明 $name', at);
    }
    _scopes.last[name] = state
        ? _Kind.state
        : mutable
            ? _Kind.local
            : _Kind.fixed;
  }

  void _resolve(String name, int at, {bool state = false}) {
    for (final scope in _scopes.reversed) {
      if (scope.containsKey(name)) {
        if (state && scope[name] != _Kind.state) fail('$name 不是已声明的 state', at);
        return;
      }
    }
    if (state) fail('只能绑定或赋值给已声明的 state：$name', at);
    if (!_globals.contains(name)) {
      if (unresolved == null) fail('未声明的标识符 $name', at);
      unresolved!.add(name);
    }
  }

  List<_Block> _nested({List<String> names = const [], bool element = false}) {
    if (_scopes.length > _maxDepth) fail('模板嵌套深度超过 $_maxDepth');
    _scopes.add({});
    for (final name in names) {
      _declare(name, pos);
    }
    if (element) _elementDepth++;
    final body = _blocks();
    if (element) _elementDepth--;
    final locals = _scopes.removeLast();
    // 元素中的声明从出现处起可供后续兄弟使用。循环与分支是独立作用域。
    if (element) {
      for (final entry in locals.entries) {
        _scopes.last.putIfAbsent(entry.key, () => entry.value);
      }
    }
    return body;
  }

  bool get _startsTag =>
      starts('<') &&
      (_elementDepth == 0 ||
          figureTextLessThan.matchAsPrefix(code, pos) == null);

  List<_Block> _blocks() {
    final body = <_Block>[];
    try {
      if (_scopes.length == 1 && starts('@')) _readHeader(body);
      _readBlocks(body);
    } on FigureLangException {
      if (!prefix) rethrow;
      pos = end;
    }
    return body;
  }

  List<_Declaration> _readDeclarations() {
    final state = eat('state');
    if (!state) expect('const');
    final declarations = <_Declaration>[];
    do {
      spaces();
      final start = pos;
      final name = identifier();
      _declare(name, start, state: state);
      expect('=');
      declarations.add(_Declaration(start, state, name, _expression()));
    } while (eat(','));
    return declarations;
  }

  // 只在围栏起始处兼容一行一组的声明。使用原来的词法作用域、声明和
  // 表达式解析器，保留源位置。行尾截住表达式，避免把下一行的 < 当比较。
  void _readHeader(List<_Block> body) {
    while (take('@')) {
      final line = code.indexOf('\n', pos);
      if (line < 0) fail('声明后需要另起一行写组件');
      final limit = end;
      end = pos + code.substring(pos, line).trimRight().length;
      try {
        final declarations = _readDeclarations();
        eat(';');
        if (pos < end) fail('声明行含多余内容');
        body.addAll(declarations);
      } finally {
        end = limit;
      }
      pos = line + 1;
      spaces();
    }
    if (!starts('<') || _Lexer._tag.matchAsPrefix(code, pos + 1) == null) {
      fail('声明后需要组件');
    }
  }

  void _readBlocks(List<_Block> body) {
    while (pos < end &&
        !starts('</') &&
        !starts('{/if}') &&
        !starts('{/each}') &&
        !starts('{:')) {
      final at = pos;
      if (_startsTag) {
        pos++;
        body.add(_element(at));
      } else if (take('{')) {
        if (take('@')) {
          final declarations = _readDeclarations();
          expect('}');
          body.addAll(declarations);
        } else if (take('#')) {
          if (eat('each')) {
            final list = _expression();
            expect('as');
            final item = identifier();
            final index = eat(',') ? identifier() : null;
            expect('}');
            final children = _nested(names: [item, if (index != null) index]);
            if (!take('{/each}')) fail('需要 {/each}');
            body.add(_Each(at, list, item, index, children));
          } else {
            expect('if');
            final branches = <(_Expr?, List<_Block>)>[];
            while (true) {
              final test = _expression();
              expect('}');
              branches.add((test, _nested()));
              if (!take('{:')) break;
              expect('else');
              if (!eat('if')) {
                expect('}');
                branches.add((null, _nested()));
                break;
              }
            }
            if (!take('{/if}')) fail('需要 {/if}');
            body.add(_If(at, branches));
          }
        } else {
          final expr = _expression();
          expect('}');
          body.add(_Text(at, expr));
        }
      } else {
        while (pos < end && !_startsTag && !starts('{')) {
          pos++;
        }
        final value = code.substring(at, pos);
        if (value.trim().isNotEmpty ||
            !value.contains('\n') && body.lastOrNull is _Text) {
          if (value.length > _maxLiteral) fail('字符串长度超过 $_maxLiteral', at);
          body.add(_Text(at, _Literal(at, value)));
        }
      }
    }
  }

  _Element _element(int at) {
    final tag = tagName();
    final name =
        switch (tag) { 'matrix' => 'tiles', 'tree' => 'network', _ => tag };
    if (!figureComponentProperties.containsKey(name)) fail('未知组件 <$name>', at);
    final props = <String, _Expr>{if (name != tag) tag: _Literal(at, true)};
    final events = <String, _Event>{};
    String? binding;
    var selfClosing = false;
    while (true) {
      spaces();
      if (take('/>')) {
        selfClosing = true;
        break;
      }
      if (take('>')) break;
      final start = pos;
      final raw = tagName();
      final key = _svgAttributeAliases[raw] ?? raw;
      if (props.containsKey(key) ||
          events.containsKey(key) ||
          (binding != null && (key == 'value' || key == 'bind:value')) ||
          (key == 'bind:value' && props.containsKey('value'))) {
        fail('重复属性 $key', start);
      }
      if (!eat('=')) {
        if (key.startsWith('bind:') || RegExp(r'^on[A-Z]').hasMatch(key)) {
          fail('$key 需要表达式', start);
        }
        props[key] = _Literal(start, true);
      } else if (key == 'bind:value') {
        expect('{');
        spaces();
        final id = pos;
        binding = identifier();
        _resolve(binding, id, state: true);
        expect('}');
      } else if (key == 'onClick' || key == 'onChange') {
        expect('{');
        final args = _parameters();
        if (args == null) fail('事件需要箭头函数');
        _pushParameters(args);
        final grouped = eat('(');
        final writes = <(String, _Expr)>[];
        do {
          spaces();
          final id = pos;
          final target = identifier();
          _resolve(target, id, state: true);
          expect('=');
          writes.add((target, _expression()));
        } while (grouped && eat(','));
        if (grouped) expect(')');
        events[key] = _Event(args, writes);
        _scopes.removeLast();
        expect('}');
      } else if (key.startsWith('bind:') || RegExp(r'^on[A-Z]').hasMatch(key)) {
        unsupported(key, start);
      } else {
        spaces();
        if (starts('"') || starts("'")) {
          props[key] = _Literal(pos, attributeLiteral());
        } else {
          expect('{');
          props[key] = _expression();
          expect('}');
        }
      }
      if (!figureComponentProperties[name]!.contains(key)) {
        fail('未知属性 $key', start);
      }
    }
    if (selfClosing) {
      return _Element(at, name, props, binding, events, const []);
    }
    final children = _nested(element: true);
    if (prefix &&
        end - pos < tag.length + 3 &&
        '</$tag>'.startsWith(code.substring(pos))) {
      pos = end;
      return _Element(at, name, props, binding, events, children);
    }
    final close = pos;
    if (!take('</') || tagName() != tag) fail('需要 </$tag>', close);
    expect('>');
    return _Element(at, name, props, binding, events, children);
  }
}
