part of 'language.dart';

class _Statements extends _Expr {
  const _Statements(super.at, this.body);
  final List<_Statement> body;
}

sealed class _Statement {
  const _Statement(this.at);
  final int at;
}

class _Local extends _Statement {
  const _Local(super.at, this.name, this.value, {this.assign = false});
  final String name;
  final _Expr value;
  final bool assign;
}

class _RunExpression extends _Statement {
  const _RunExpression(super.at, this.value, {this.returns = false});
  final _Expr value;
  final bool returns;
}

class _Branch extends _Statement {
  const _Branch(super.at, this.test, this.yes, this.no);
  final _Expr test;
  final List<_Statement> yes, no;
}

extension _StatementParser on _Parser {
  List<_Statement> _statements() {
    final body = <_Statement>[];
    while (!eat('}')) {
      if (token.isEmpty) fail('箭头函数块未闭合');
      if (!eat(';')) body.addAll(_statement());
    }
    return body;
  }

  List<_Statement> _branch() {
    if (++_statementDepth > _maxDepth) fail('条件嵌套过深');
    _scopes.add({});
    final body = eat('{') ? _statements() : _statement();
    _scopes.removeLast();
    _statementDepth--;
    return body;
  }

  bool _lineBreak() {
    var i = pos;
    while (i > 0 && code[i - 1].trim().isEmpty) {
      final c = code[--i];
      if (c == '\n' || c == '\r') return true;
    }
    return false;
  }

  List<_Statement> _statement() {
    spaces();
    final at = pos;
    if (eat('if')) {
      expect('(');
      final test = _expression();
      expect(')');
      final yes = _branch();
      return [_Branch(at, test, yes, eat('else') ? _branch() : const [])];
    }
    final result = <_Statement>[];
    final mutable = eat('let');
    if (mutable || eat('const')) {
      do {
        spaces();
        final start = pos;
        final name = identifier();
        _declare(name, start, mutable: mutable);
        final value =
            mutable && token != '=' ? _Literal(start, null) : _initializer();
        result.add(_Local(start, name, value));
      } while (eat(','));
    } else if (eat('return')) {
      spaces();
      final value = token == '}' || token == ';' || _lineBreak()
          ? _Literal(at, null)
          : _expression();
      result.add(_RunExpression(at, value, returns: true));
    } else {
      final expr = _expression();
      if (eat('=')) {
        if (expr is! _Name) fail('只能给本函数的 let 局部变量赋值', at);
        final index = _scopes.lastIndexWhere(
          (scope) => scope.containsKey(expr.name),
        );
        if (index < _functionScope ||
            _scopes[index][expr.name] != _Kind.local) {
          fail('只能给本函数的 let 局部变量赋值', at);
        }
        result.add(_Local(at, expr.name, _expression(), assign: true));
      } else {
        result.add(_RunExpression(at, expr));
      }
    }
    if (!eat(';') && token != '}' && !_lineBreak()) fail('语句之间需要分号或换行');
    return result;
  }

  _Expr _initializer() {
    expect('=');
    return _expression();
  }
}

extension _StatementRuntime on _Runtime {
  // 返回记录区分 return null 和正常落到块末尾。依赖沿用外层表达式的读取集合。
  ({Object? value})? _execute(List<_Statement> body, _Scope scope) {
    for (final s in body) {
      tick(s.at);
      switch (s) {
        case _Local():
          final value = eval(s.value, scope);
          var target = scope;
          if (s.assign) {
            while (!target.values.containsKey(s.name)) {
              tick(s.at);
              if (target.parent == null) fail(s.at, '局部变量未初始化');
              target = target.parent!;
            }
          }
          target.values[s.name] = _Binding(value);
        case _RunExpression():
          final value = eval(s.value, scope);
          if (s.returns) return (value: value);
        case _Branch():
          final branch = truth(eval(s.test, scope)) ? s.yes : s.no;
          if (++_level > 512) fail(s.at, '表达式求值嵌套过深');
          final result = _execute(branch, _Scope(scope));
          _level--;
          if (result != null) return result;
      }
    }
    return null;
  }
}
