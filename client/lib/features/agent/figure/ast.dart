part of 'language.dart';

class _Source {
  final String code;
  _Source(this.code);

  Never fail(int offset, String message) => throw error(offset, message);

  FigureLangException error(int offset, String message) {
    final before = code.substring(0, offset);
    final line = '\n'.allMatches(before).length + 1;
    return FigureLangException(
        line, offset - before.lastIndexOf('\n'), message);
  }
}

sealed class _Block {
  final int at;
  const _Block(this.at);
}

class _Declaration extends _Block {
  final bool state;
  final String name;
  final _Expr value;
  const _Declaration(super.at, this.state, this.name, this.value);
}

class _Each extends _Block {
  final _Expr list;
  final String item;
  final String? index;
  final List<_Block> body;
  const _Each(super.at, this.list, this.item, this.index, this.body);
}

class _If extends _Block {
  final List<(_Expr?, List<_Block>)> branches;
  const _If(super.at, this.branches);
}

class _Text extends _Block {
  final _Expr value;
  const _Text(super.at, this.value);
}

class _Event {
  final List<String> parameters;
  final List<(String, _Expr)> writes;
  const _Event(this.parameters, this.writes);
}

class _Element extends _Block {
  final String type;
  final Map<String, _Expr> props;
  final String? binding;
  final Map<String, _Event> events;
  final List<_Block> body;
  const _Element(
    super.at,
    this.type,
    this.props,
    this.binding,
    this.events,
    this.body,
  );
}

sealed class _Expr {
  final int at;
  const _Expr(this.at);
}

class _Literal extends _Expr {
  final Object? value;
  const _Literal(super.at, this.value);
}

class _Name extends _Expr {
  final String name;
  const _Name(super.at, this.name);
}

class _Unary extends _Expr {
  final String op;
  final _Expr value;
  const _Unary(super.at, this.op, this.value);
}

class _Binary extends _Expr {
  final String op;
  final _Expr left, right;
  const _Binary(super.at, this.op, this.left, this.right);
}

class _Conditional extends _Expr {
  final _Expr test, yes, no;
  const _Conditional(super.at, this.test, this.yes, this.no);
}

class _Arrow extends _Expr {
  final List<String> parameters;
  final _Expr body;
  const _Arrow(super.at, this.parameters, this.body);
}

class _Array extends _Expr {
  final List<_Expr> items;
  const _Array(super.at, this.items);
}

class _Object extends _Expr {
  // 空键代表对象展开。
  final List<(_Expr?, _Expr)> entries;
  const _Object(super.at, this.entries);
}

class _TemplateString extends _Expr {
  final List<_Expr> parts;
  const _TemplateString(super.at, this.parts);
}

/// 连续访问统一处理，可选链短路时不求值剩下的下标或实参。
class _Chain extends _Expr {
  final _Expr base;
  final List<_Access> accesses;
  const _Chain(super.at, this.base, this.accesses);
}

class _Access {
  final int at;
  final bool optional;
  final _Expr? key;
  final List<_Expr>? arguments;
  const _Access(this.at, this.optional, this.key, this.arguments);
}
