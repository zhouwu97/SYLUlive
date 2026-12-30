part of 'language.dart';

const _precedence = {
  '??': 1,
  '||': 2,
  '&&': 3,
  '==': 4,
  '===': 4,
  '!=': 4,
  '!==': 4,
  '<': 5,
  '>': 5,
  '<=': 5,
  '>=': 5,
  '+': 6,
  '-': 6,
  '*': 7,
  '/': 7,
  '%': 7,
  '**': 8,
};

extension _Expressions on _Parser {
  // 仅试读参数名，未看到 => 就还原到分组表达式的开头。
  List<String>? _parameters() {
    final start = pos;
    final parens = eat('(');
    final args = <String>[];
    if (!parens || token != ')') {
      while (true) {
        if (_id.matchAsPrefix(token) == null) {
          pos = start;
          return null;
        }
        args.add(identifier());
        if (!parens || !eat(',') || token == ')') break;
      }
    }
    if ((!parens || eat(')')) && eat('=>')) return args;
    pos = start;
    return null;
  }

  void _pushParameters(List<String> args) {
    _scopes.add({});
    for (final name in args) {
      _declare(name, pos);
    }
  }

  _Expr _expression([int min = 0]) {
    if (++_exprDepth > 128) fail('表达式嵌套过深');
    final expr = _parseExpr(min);
    _exprDepth--;
    return expr;
  }

  _Expr _parseExpr(int min) {
    spaces();
    final start = pos;
    if (min == 0) {
      final args = _parameters();
      if (args != null) {
        _pushParameters(args);
        final outer = _functionScope;
        _functionScope = _scopes.length - 1;
        final body =
            eat('{') ? _Statements(start, _statements()) : _expression();
        _functionScope = outer;
        _scopes.removeLast();
        return _Arrow(start, args, body);
      }
    }
    final first = token;
    _Expr left;
    if (eat('!') || eat('-') || eat('+')) {
      left = _Unary(start, first, _expression(9));
    } else {
      left = _chain(_primary());
    }
    int count = 0;
    while (true) {
      final op = token;
      final rank = _precedence[op];
      if (rank == null || rank < min) break;
      if (++count > 128) fail('运算链过长');
      final at = pos;
      pos += op.length;
      final right = _expression(op == '**' ? rank : rank + 1);
      left = _Binary(at, op, left, right);
    }
    if (min == 0 && eat('?')) {
      final yes = _expression();
      // 中文输入法可能只把三元运算符的分隔符写成全角。
      if (!eat('：')) expect(':');
      return _Conditional(start, left, yes, _expression());
    }
    return left;
  }

  _Expr _primary() {
    final s = token;
    final at = pos;
    if (eat('(')) {
      final inner = _expression();
      expect(')');
      return inner;
    }
    if (eat('[')) return _Array(at, _items(']'));
    if (eat('{')) return _object(at);
    if (eat('`')) {
      final parts = <_Expr>[];
      while (true) {
        parts.add(_Literal(pos, segment('`')));
        if (take('`')) break;
        if (!take(r'${')) fail('模板字符串未闭合');
        parts.add(_expression());
        expect('}');
      }
      return _TemplateString(at, parts);
    }
    if (s == '"' || s == "'") return _Literal(at, quoted());
    if (eat('null')) return _Literal(at, null);
    if (eat('true')) return _Literal(at, true);
    if (eat('false')) return _Literal(at, false);
    if (_number.matchAsPrefix(s) != null) {
      pos += s.length;
      final prefix = s.length >= 2 ? s.substring(0, 2).toLowerCase() : '';
      final radix = const {'0x': 16, '0b': 2, '0o': 8}[prefix];
      final n = radix == null
          ? double.tryParse(s)
          : BigInt.tryParse(s.substring(2), radix: radix)?.toDouble();
      if (n == null) fail('无效数字', at);
      return _Literal(at, n);
    }
    if (s == '/') unsupported('正则字面量');
    if (_id.matchAsPrefix(s) == null) fail('需要表达式，无法识别 $s');
    final name = identifier();
    _resolve(name, at);
    return _Name(at, name);
  }

  List<_Expr> _items(String close) {
    final items = <_Expr>[];
    while (!eat(close)) {
      final at = pos;
      items.add(eat('...') ? _Unary(at, '...', _expression()) : _expression());
      if (!eat(',')) {
        expect(close);
        break;
      }
    }
    return items;
  }

  void _checkKey(_Expr key) {
    if (key is _Literal && _unsafeKeys.contains(key.value)) {
      unsupported('${key.value}', key.at);
    }
  }

  _Expr _object(int at) {
    final entries = <(_Expr?, _Expr)>[];
    while (!eat('}')) {
      final start = pos;
      if (eat('...')) {
        entries.add((null, _expression()));
      } else {
        _Expr key;
        String? shorthand;
        if (eat('[')) {
          key = _expression();
          expect(']');
        } else if (token == '"' || token == "'") {
          key = _Literal(start, quoted());
        } else if (_number.matchAsPrefix(token) != null) {
          key = _primary();
        } else {
          shorthand = identifier(property: true);
          key = _Literal(start, shorthand);
        }
        _checkKey(key);
        if (shorthand != null && token != ':') {
          _resolve(shorthand, start);
          entries.add((key, _Name(start, shorthand)));
        } else {
          expect(':');
          entries.add((key, _expression()));
        }
      }
      if (!eat(',')) {
        expect('}');
        break;
      }
    }
    return _Object(at, entries);
  }

  _Expr _chain(_Expr base) {
    final accesses = <_Access>[];
    while (true) {
      spaces();
      final at = pos;
      final optional = eat('?.');
      if (eat('(')) {
        accesses.add(_Access(at, optional, null, _items(')')));
      } else if (eat('[')) {
        final key = _expression();
        _checkKey(key);
        expect(']');
        accesses.add(_Access(at, optional, key, null));
      } else if (optional || eat('.')) {
        spaces();
        final key = _Literal(pos, identifier(property: true));
        accesses.add(_Access(at, optional, key, null));
      } else {
        break;
      }
    }
    if (accesses.isEmpty) return base;
    // 对可静态确定的接收者，在未执行的分支中也报告非法成员。
    // 对变量及计算属性，由求值器应用同一份白名单。
    final receiver = switch (base) {
      _Name() => _namespaces[base.name],
      _Array() => const <Object?>[],
      _Literal() => base.value,
      _TemplateString() => '',
      _ => null,
    };
    final key = accesses.first.key;
    if (receiver != null &&
        key is _Literal &&
        key.value is String &&
        !_hasMember(receiver, key.value as String)) {
      fail('不支持成员 ${key.value}', key.at);
    }
    return _Chain(base.at, base, accesses);
  }
}
