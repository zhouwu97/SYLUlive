part of 'language.dart';

const _arrayMethods = {
  'map',
  'filter',
  'reduce',
  'slice',
  'concat',
  'includes',
  'indexOf',
  'find',
  'findIndex',
  'some',
  'every',
  'join',
  'fill',
  'flat',
  'reverse',
  'sort',
};
const _stringMethods = {'padStart', 'split', 'trim', 'replace'};
const _constants = {
  'E': math.e,
  'LN2': math.ln2,
  'LN10': math.ln10,
  'LOG2E': math.log2e,
  'LOG10E': math.log10e,
  'PI': math.pi,
  'SQRT1_2': math.sqrt1_2,
  'SQRT2': math.sqrt2,
};
const _mathMethods = {
  'abs',
  'acos',
  'acosh',
  'asin',
  'asinh',
  'atan',
  'atanh',
  'atan2',
  'cbrt',
  'ceil',
  'clz32',
  'cos',
  'cosh',
  'exp',
  'expm1',
  'floor',
  'fround',
  'hypot',
  'imul',
  'log',
  'log1p',
  'log2',
  'log10',
  'max',
  'min',
  'pow',
  'random',
  'round',
  'sign',
  'sin',
  'sinh',
  'sqrt',
  'tan',
  'tanh',
  'trunc',
};

// Number 既能显式转换值，也提供不做类型转换的数值判断。
const _numberFunction = _Builtin(null, 'Number');
const _namespaces = {
  'Number': _numberFunction,
  'Array': _Namespace.array,
  'Object': _Namespace.object,
  'Math': _Namespace.math,
  'Date': _Namespace.date,
};

/// UTC 零点保证相邻日期的间隔不受本机夏令时影响。
DateTime? figureDate(Object? raw) {
  if (raw is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
    return null;
  }
  final date = DateTime.tryParse('${raw}T00:00:00Z');
  return date != null && date.toIso8601String().startsWith(raw) ? date : null;
}

bool _hasMember(Object? obj, String key) {
  if (obj is List || obj is String) {
    if (key == 'length' || int.tryParse(key)?.toString() == key) return true;
  }
  return switch (obj) {
    _numberFunction =>
      const {'isInteger', 'isSafeInteger', 'isFinite'}.contains(key),
    _Namespace.array => key == 'from',
    _Namespace.date => key == 'parse',
    _Namespace.object => const {'keys', 'values', 'entries'}.contains(key),
    _Namespace.math =>
      _mathMethods.contains(key) || _constants.containsKey(key),
    List() => _arrayMethods.contains(key),
    String() => _stringMethods.contains(key) || key == 'toString',
    num() => key == 'toFixed' || key == 'toString',
    _ => false,
  };
}

extension _Builtins on _Runtime {
  Object? member(Object? obj, String key, int at) {
    if (obj == null) fail(at, '不能读取 null 的 $key，请使用可选链');
    if (obj is Map) return obj[key];
    if (obj is List || obj is String) {
      final size = obj is List ? obj.length : (obj as String).length;
      if (key == 'length') return size;
      final i = int.tryParse(key);
      if (i != null && i.toString() == key) {
        if (i < 0 || i >= size) return null;
        return obj is List ? obj[i] : (obj as String)[i];
      }
    }
    if (obj == _Namespace.math && _constants.containsKey(key)) {
      return _constants[key];
    }
    if (!_hasMember(obj, key)) {
      fail(at, '不支持成员 $key');
    }
    return _Builtin(obj, key);
  }

  Object? builtin(_Builtin fn, List<Object?> args, int at) {
    final obj = fn.receiver;
    final key = fn.name;
    final first = args.firstOrNull;
    if (obj == null) {
      if (key == 'Number') return args.isEmpty ? 0 : number(first, at);
      return args.isEmpty ? '' : string(first, at);
    }
    if (obj == _numberFunction) {
      if (first is! num || !first.isFinite) return false;
      if (key == 'isFinite') return true;
      if (first != first.truncateToDouble()) return false;
      // JavaScript 能连续精确表示的整数范围，两端都按 2^53 − 1 校验。
      const limit = 9007199254740991;
      return key == 'isInteger' ||
          (key == 'isSafeInteger' && first >= -limit && first <= limit);
    }
    if (obj == _Namespace.math) return _math(key, args, at);
    if (obj == _Namespace.array) return _from(args, at);
    if (obj == _Namespace.date) {
      final date = figureDate(first);
      if (date == null) fail(at, 'Date.parse 只接受有效的 YYYY-MM-DD');
      return date.millisecondsSinceEpoch;
    }
    if (obj == _Namespace.object) {
      if (first == null) fail(at, 'Object.$key 不能读取 null');
      final map = properties(first, at);
      return switch (key) {
        'keys' => map.keys.toList(),
        'values' => map.values.toList(),
        _ => [
            for (final e in map.entries) [e.key, e.value],
          ],
      };
    }
    if (obj is List) return _array(obj, key, args, at);
    if (obj is num) {
      if (key == 'toFixed') {
        final digits = integer(first, at);
        if (digits < 0 || digits > 100) fail(at, 'toFixed 位数应在 0 到 100 之间');
        return _fixed(obj, digits, at);
      }
      if (args.isNotEmpty) {
        final base = integer(first, at);
        if (base < 2 || base > 36) fail(at, '进制应在 2 到 36 之间');
        if (base != 10 && obj.isFinite) {
          return _radixString(obj, base, at);
        }
      }
      return string(obj, at);
    }
    final s = obj as String;
    switch (key) {
      case 'trim':
        return s.trim();
      case 'split':
        if (args.isEmpty) return [s];
        final separator = string(first, at);
        tick(at, s.length);
        final pieces = s.split(separator);
        if (args.length < 2) return pieces;
        return pieces.take(integer(args[1], at).toUnsigned(32)).toList();
      case 'replace':
        if (first is! String || args.elementAtOrNull(1) is! String) {
          fail(at, 'replace 只支持字符串参数');
        }
        return _replace(s, first, args[1] as String, at);
      case 'padStart':
        final size = integer(first, at);
        if (size <= s.length) return s;
        if (size > _maxString) fail(at, '字符串长度超过 $_maxString');
        final pad = args.length > 1 ? string(args[1], at) : ' ';
        if (pad.isEmpty) return s;
        final count = size - s.length;
        tick(at, count);
        return (pad * ((count + pad.length - 1) ~/ pad.length)).substring(
              0,
              count,
            ) +
            s;
      default:
        return s;
    }
  }

  String _fixed(num value, int digits, int at) {
    tick(at, digits);
    final x = value.toDouble();
    if (!x.isFinite || x.abs() >= 1e21) return string(x, at);
    if (digits <= 20) return (x == 0 ? 0 : x).toStringAsFixed(digits);
    // Dart 的 toStringAsFixed 只支持 20 位。更长时按 IEEE 754 尾数
    // 和指数还原精确分数，在十进制末位做一次四舍五入。
    final bits = ByteData(8)..setFloat64(0, x.abs());
    final hi = bits.getUint32(0);
    final exponent = hi >> 20;
    final fraction =
        (BigInt.from(hi & 0xfffff) << 32) | BigInt.from(bits.getUint32(4));
    final mantissa = exponent == 0 ? fraction : (BigInt.one << 52) + fraction;
    final shift = exponent == 0 ? 1074 : 1075 - exponent;
    final scaled = mantissa * BigInt.from(10).pow(digits);
    final rounded = (scaled + (BigInt.one << (shift - 1))) >> shift;
    final s = rounded.toString().padLeft(digits + 1, '0');
    final point = s.length - digits;
    return "${x < 0 ? '-' : ''}${s.substring(0, point)}.${s.substring(point)}";
  }

  String _radixString(num value, int base, int at) {
    final x = value.abs().toDouble();
    final result = StringBuffer(value < 0 ? '-' : '')
      ..write(BigInt.from(x).toRadixString(base));
    var fraction = x - x.truncateToDouble();
    if (fraction > 0) result.write('.');
    // 非十进制循环小数最多保留一个双精度尾数的有效位。
    var precision = x * 1.1102230246251565e-16;
    while (fraction > precision && result.length < 1100) {
      tick(at);
      fraction *= base;
      precision *= base;
      final digit = fraction.truncate();
      result.write(digit.toRadixString(base));
      fraction -= digit;
    }
    return result.toString();
  }

  // JS 字符串替换的四种特殊片段。逐段检查长度，避免先构造巨型结果。
  String _replace(String input, String pattern, String replacement, int at) {
    final index = input.indexOf(pattern);
    if (index == -1) return input;
    tick(at, input.length + replacement.length);
    final prefix = input.substring(0, index);
    final suffix = input.substring(index + pattern.length);
    final out = StringBuffer(prefix);
    for (var i = 0; i < replacement.length; i++) {
      final c = replacement[i];
      if (c == r'$' && i + 1 < replacement.length) {
        final part = switch (replacement[i + 1]) {
          r'$' => r'$',
          '&' => pattern,
          '\x60' => prefix,
          "'" => suffix,
          _ => null,
        };
        if (part != null) {
          append(out, part, at);
          i++;
          continue;
        }
      }
      append(out, c, at);
    }
    append(out, suffix, at);
    return out.toString();
  }

  void _callback(Object? fn, int at) {
    if (fn is! _Closure && fn is! _Builtin) fail(at, '需要箭头函数或内置函数');
  }

  List<Object?> _from(List<Object?> args, int at) {
    final input = args.firstOrNull;
    if (input == null) fail(at, 'Array.from 需要数组、字符串或含 length 的对象');
    if (args.length > 1) _callback(args[1], at);
    final src =
        input is String ? input.runes.map(String.fromCharCode).toList() : input;
    final n = src is List
        ? src.length
        : src is Map
            ? math.max(0, integer(src['length'], at))
            : 0;
    tick(at, n);
    return List<Object?>.generate(n, (i) {
      final item = src is List ? src[i] : (src as Map)['$i'];
      return args.length < 2 ? item : call(args[1], [item, i], at);
    });
  }

  Object? _array(List src, String key, List<Object?> args, int at) {
    final n = src.length;
    final first = args.firstOrNull;
    int index(int arg, int fallback) {
      if (args.length <= arg) return fallback;
      final i = integer(args[arg], at);
      return i < 0 ? math.max(n + i, 0) : math.min(i, n);
    }

    switch (key) {
      case 'slice':
        final start = index(0, 0);
        final end = math.max(start, index(1, n));
        tick(at, end - start);
        return src.sublist(start, end);
      case 'concat':
        final result = <Object?>[];
        for (final item in [src, ...args]) {
          if (item is List) {
            tick(at, item.length);
            result.addAll(item);
          } else {
            tick(at);
            result.add(item);
          }
        }
        return result;
      case 'includes':
      case 'indexOf':
        for (var i = index(1, 0); i < n; i++) {
          tick(at);
          final v = src[i];
          if (v == first ||
              key == 'includes' &&
                  v is num &&
                  v.isNaN &&
                  first is num &&
                  first.isNaN) {
            return key == 'includes' ? true : i;
          }
        }
        return key == 'includes' ? false : -1;
      case 'join':
        return join(src, args.isEmpty ? ',' : string(first, at), at);
      case 'fill':
        tick(at, n);
        final copy = List<Object?>.of(src);
        final start = index(1, 0);
        copy.fillRange(start, math.max(start, index(2, n)), first);
        return copy;
      case 'flat':
        final result = <Object?>[];
        void flatten(List items, int depth, int remaining) {
          if (depth > _maxDepth) fail(at, '数组嵌套深度超过 $_maxDepth');
          tick(at, items.length);
          for (final item in items) {
            if (item is List && remaining > 0) {
              flatten(item, depth + 1, remaining - 1);
            } else {
              result.add(item);
            }
          }
        }
        flatten(src, 0, args.isEmpty ? 1 : integer(first, at));
        return result;
      case 'reverse':
        tick(at, n);
        return src.reversed.toList();
      case 'sort':
        tick(at, n);
        if (args.isNotEmpty) _callback(first, at);
        final order = List.generate(n, (i) => i);
        order.sort((i, j) {
          tick(at);
          final a = src[i], b = src[j];
          if (args.isEmpty) {
            final diff = string(a, at).compareTo(string(b, at));
            if (diff != 0) return diff;
          } else {
            final diff = number(call(first, [a, b], at), at);
            if (diff < 0) return -1;
            if (diff > 0) return 1;
          }
          return i.compareTo(j);
        });
        return [for (final i in order) src[i]];
    }

    _callback(first, at);
    final result = <Object?>[];
    Object? acc = args.elementAtOrNull(1);
    var start = 0;
    if (key == 'reduce' && args.length < 2) {
      if (src.isEmpty) fail(at, '空数组 reduce 需要初值');
      acc = src.first;
      start = 1;
    }
    for (var i = start; i < n; i++) {
      final v = src[i];
      final value = call(first, [if (key == 'reduce') acc, v, i, src], at);
      switch (key) {
        case 'map':
          result.add(value);
        case 'filter':
          if (truth(value)) result.add(v);
        case 'reduce':
          acc = value;
        case 'some':
          if (truth(value)) return true;
        case 'every':
          if (!truth(value)) return false;
        case 'find':
          if (truth(value)) return v;
        case 'findIndex':
          if (truth(value)) return i;
      }
    }
    return switch (key) {
      'some' => false,
      'every' => true,
      'find' => null,
      'findIndex' => -1,
      'reduce' => acc,
      _ => result,
    };
  }

  num _math(String key, List<Object?> args, int at) {
    double arg(int i) => i < args.length ? number(args[i], at) : double.nan;
    final x = arg(0);
    if (key == 'max' || key == 'min' || key == 'hypot') {
      tick(at, args.length);
      var v = key == 'max'
          ? double.negativeInfinity
          : key == 'min'
              ? double.infinity
              : 0.0;
      for (var i = 0; i < args.length; i++) {
        final a = arg(i);
        if (key == 'max') {
          v = math.max(v, a);
        } else if (key == 'min') {
          v = math.min(v, a);
        } else {
          final scale = math.max(v, a.abs());
          v = scale == 0 || scale.isInfinite
              ? scale
              : scale *
                  math.sqrt(math.pow(v / scale, 2) + math.pow(a / scale, 2));
        }
      }
      return v;
    }
    return switch (key) {
      'abs' => x.abs(),
      'acos' => math.acos(x),
      'asin' => math.asin(x),
      'atan' => math.atan(x),
      'atan2' => math.atan2(x, arg(1)),
      'cos' => math.cos(x),
      'sin' => math.sin(x),
      'tan' => math.tan(x),
      'exp' => math.exp(x),
      'expm1' => math.exp(x) - 1,
      'log' => math.log(x),
      'log2' => math.log(x) / math.ln2,
      'log10' => math.log(x) / math.ln10,
      'log1p' => math.log(1 + x),
      'sqrt' => math.sqrt(x),
      'pow' => math.pow(x, arg(1)),
      'cbrt' => x.sign * math.pow(x.abs(), 1 / 3),
      'sign' => x.sign,
      'ceil' => x.ceilToDouble(),
      'floor' => x.floorToDouble(),
      'trunc' => x.truncateToDouble(),
      'round' =>
        x - x.floorToDouble() >= 0.5 ? x.ceilToDouble() : x.floorToDouble(),
      'sinh' => (math.exp(x) - math.exp(-x)) / 2,
      'cosh' => (math.exp(x) + math.exp(-x)) / 2,
      'tanh' => x.sign * (1 - 2 / (math.exp(2 * x.abs()) + 1)),
      'acosh' => math.log(x + math.sqrt(x * x - 1)),
      'asinh' => x.sign * math.log(x.abs() + math.sqrt(x * x + 1)),
      'atanh' => math.log((1 + x) / (1 - x)) / 2,
      'fround' => (Float32List(1)..[0] = x)[0],
      'imul' => (integer(x, at) * integer(arg(1), at)).toSigned(32),
      'clz32' => 32 - integer(x, at).toUnsigned(32).bitLength,
      'random' => _draw(),
      _ => fail(at, '不支持 Math.$key'),
    };
  }
}
