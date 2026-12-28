part of 'language.dart';

extension _Values on _Runtime {
  static final _entity = RegExp(
    r'&(gt|lt|amp|quot|apos|nbsp|#[0-9]+|#[xX][0-9a-fA-F]+);',
  );

  // 只解码一次，结果作为数据保留，不重新解释标签或表达式。
  String _decode(String text, int at) {
    if (!text.contains('&')) return text;
    tick(at, text.length);
    return text.replaceAllMapped(_entity, (m) {
      final key = m[1]!;
      const named = {
        'gt': '>',
        'lt': '<',
        'amp': '&',
        'quot': '"',
        'apos': "'",
        'nbsp': '\u00a0',
      };
      if (named.containsKey(key)) return named[key]!;
      final hex = key[1] == 'x' || key[1] == 'X';
      final rune = int.tryParse(
        key.substring(hex ? 2 : 1),
        radix: hex ? 16 : 10,
      );
      if (rune == null ||
          rune > 0x10ffff ||
          rune >= 0xd800 && rune <= 0xdfff ||
          rune == 0) {
        return '\uFFFD';
      }
      return String.fromCharCode(rune);
    });
  }

  /// 只允许数据跨越解释器边界。逐项计费，避免共享子树在复制时指数膨胀。
  Object? data(Object? value, int at, [int depth = 0]) {
    tick(at);
    if (depth > _maxDepth) fail(at, '数据嵌套深度超过 $_maxDepth');
    if (value == null || value is bool || value is num) return value;
    if (value is String) return checked(value, at);
    if (value is List) {
      tick(at, value.length);
      return List<Object?>.unmodifiable(
        value.map((v) => data(v, at, depth + 1)),
      );
    }
    if (value is Map) {
      tick(at, value.length);
      final result = <String, Object?>{};
      for (final key in value.keys) {
        if (key is! String) fail(at, '对象键必须为字符串');
        result[safeKey(key, at)] = data(value[key], at, depth + 1);
      }
      return Map<String, Object?>.unmodifiable(result);
    }
    fail(at, '属性和状态只能包含数据，不能传递函数或宿主对象');
  }

  String checked(String s, int at) {
    if (s.length > _maxString) fail(at, '字符串长度超过 $_maxString');
    return s;
  }

  void append(StringBuffer out, String part, int at) {
    if (out.length + part.length > _maxString) fail(at, '字符串长度超过 $_maxString');
    tick(at, part.length);
    out.write(part);
  }

  bool truth(Object? v) =>
      v != null && v != false && v != '' && !(v is num && (v == 0 || v.isNaN));

  double number(Object? v, int at) {
    if (v is num) return v.toDouble();
    if (v == null || v == false) return 0;
    if (v == true) return 1;
    final s = string(v, at).trim();
    tick(at, s.length);
    if (s.isEmpty) return 0;
    final radix = s.length < 2
        ? null
        : const {'0x': 16, '0o': 8, '0b': 2}[s.substring(0, 2).toLowerCase()];
    if (radix != null) {
      return BigInt.tryParse(s.substring(2), radix: radix)?.toDouble() ??
          double.nan;
    }
    return double.tryParse(s) ?? double.nan;
  }

  int integer(Object? v, int at) {
    final n = number(v, at);
    if (n.isNaN) return 0;
    return n.clamp(-9007199254740991, 9007199254740991).toInt();
  }

  String string(Object? v, int at, [int depth = 0]) {
    if (v is String) return checked(v, at);
    if (v is num) {
      if (v == 0) return '0';
      final s = v.toString();
      return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
    }
    if (v == null || v is bool) return '$v';
    if (v is Map) return '[object Object]';
    if (v is List) return join(v, ',', at, depth);
    fail(at, '不能把函数转换为字符串');
  }

  String join(List list, String sep, int at, [int depth = 0]) {
    if (depth >= _maxDepth) fail(at, '数组嵌套深度超过 $_maxDepth');
    tick(at, list.length);
    final out = StringBuffer();
    for (var i = 0; i < list.length; i++) {
      if (i != 0) append(out, sep, at);
      if (list[i] != null) append(out, string(list[i], at, depth + 1), at);
    }
    return out.toString();
  }

  String safeKey(Object? v, int at) {
    final key = string(v, at);
    if (_unsafeKeys.contains(key)) fail(at, '不支持原型访问 $key');
    return key;
  }

  Map<String, Object?> properties(Object? v, int at) {
    if (v is Map<String, Object?>) {
      tick(at, v.length);
      return v;
    }
    if (v is List || v is String) {
      final length = v is List ? v.length : (v as String).length;
      tick(at, length);
      return {
        for (var i = 0; i < length; i++)
          '$i': v is List ? v[i] : (v as String)[i],
      };
    }
    return const {};
  }

  Object? binary(String op, Object? a, Object? b, int at) {
    switch (op) {
      case '??':
      case '||':
      case '&&':
        return b;
      case '==':
      case '===':
        return a == b;
      case '!=':
      case '!==':
        return a != b;
      case '+':
        if (a is String ||
            b is String ||
            a is List ||
            b is List ||
            a is Map ||
            b is Map) {
          final result = checked(string(a, at) + string(b, at), at);
          tick(at, result.length);
          return result;
        }
    }
    if (a is String && b is String) {
      final c = a.compareTo(b);
      switch (op) {
        case '>':
          return c > 0;
        case '<':
          return c < 0;
        case '>=':
          return c >= 0;
        case '<=':
          return c <= 0;
      }
    }
    final x = number(a, at);
    final y = number(b, at);
    if (!_samplingCurve && (op == '/' || op == '%') && y == 0) {
      fail(at, '除数为零');
    }
    return switch (op) {
      '+' => x + y,
      '-' => x - y,
      '*' => x * y,
      '/' => x / y,
      '%' => x.remainder(y),
      '**' => math.pow(x, y),
      '>' => x > y,
      '<' => x < y,
      '>=' => x >= y,
      '<=' => x <= y,
      _ => fail(at, '不支持运算符 $op'),
    };
  }
}
