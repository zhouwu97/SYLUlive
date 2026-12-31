import 'dart:convert';
import 'dart:math' as math;

import 'package:agent_core/agent_core.dart';

const calculationName = 'calculate';
const _maxLength = 256;

ReadTool calculationTool() => ReadTool(
      toolSchema(
        calculationName,
        '在本机验算单个数值表达式，返回双精度 value，不对中间步骤舍入。'
        '可用十进制、科学记数、pi 或 π、e、括号、+ - * / ^、pow(x,y)、'
        'mod(x,y) 取非负余数、floor、ceil、abs、sqrt、exp、ln、log10、'
        'sin、cos、tan（三角函数用弧度）。'
        '显式写乘号，不传单位、变量或代码。最多 $_maxLength 个字符。',
        {
          'expression': {
            'type': 'string',
            'minLength': 1,
            'maxLength': _maxLength,
          }
        },
      ),
      '数值验算',
      (args) {
        final expression = args['expression'];
        if (args.length != 1 ||
            expression is! String ||
            expression.isEmpty ||
            expression.length > _maxLength) {
          return toolError('只传 expression，填写 1 至 $_maxLength 个字符的算式');
        }
        try {
          return jsonEncode({'value': _Calculation(expression).parse()});
        } on FormatException catch (e) {
          return toolError(e.message);
        }
      },
    );

/// 只处理数值词法和四则、幂及列出的纯函数，没有图解脚本的变量和语句作用域。
class _Calculation {
  _Calculation(this.source);
  final String source;
  int _at = 0, _terms = 0;
  String get _char => _at == source.length ? '' : source[_at];
  bool get _digit =>
      _at < source.length &&
      source.codeUnitAt(_at) >= 48 &&
      source.codeUnitAt(_at) <= 57;
  void _spaces() {
    while (_at < source.length && ' \t\r\n'.contains(_char)) {
      _at++;
    }
  }

  bool _eat(String token) {
    _spaces();
    if (!source.startsWith(token, _at)) return false;
    _at += token.length;
    return true;
  }

  double parse() {
    final value = _expression(0);
    _spaces();
    if (_at != source.length) {
      throw const FormatException('请检查括号和运算符，乘法请写 *，不要附加单位');
    }
    return value;
  }

  double _checked(num n, {bool nonZero = false}) {
    if (!n.isFinite) throw const FormatException('结果不是有限实数，请检查函数定义域和指数');
    if (n.abs() > 1e100 ||
        (n != 0 && n.abs() < 1e-100) ||
        (nonZero && n == 0)) {
      throw const FormatException('数值越界，非零数的绝对值须在 1e-100 到 1e100 之间');
    }
    return n.toDouble();
  }

  double _power(double x, double y) {
    if (x == 0 && y <= 0) throw const FormatException('零的指数须为正数');
    return _checked(math.pow(x, y), nonZero: x != 0);
  }

  double _expression(int depth, [int minimum = 1]) {
    if (depth > 24 || ++_terms > 96) {
      throw const FormatException('嵌套或运算过多，请分成更短的算式');
    }
    // 幂右结合且优先于前缀正负号。每个操作数只读取一次。
    final negative = _eat('-');
    var left = negative || _eat('+')
        ? _expression(depth + 1, 3) * (negative ? -1 : 1)
        : _atom(depth);
    while (true) {
      _spaces();
      final op = source.startsWith('**', _at) ? '**' : _char;
      final rank = switch (op) {
        '+' || '-' => 1,
        '*' || '/' => 2,
        '^' || '**' => 3,
        _ => 0,
      };
      if (rank < minimum) return left;
      _at += op.length;
      final right = _expression(depth + 1, rank == 3 ? rank : rank + 1);
      left = switch (op) {
        '+' => _checked(left + right),
        '-' => _checked(left - right),
        '*' => _checked(left * right),
        '/' when right == 0 => throw const FormatException('除数不能为零，请核对分母'),
        '/' => _checked(left / right),
        _ => _power(left, right),
      };
    }
  }

  double _atom(int depth) {
    if (_digit || _char == '.') return _number();
    final start = _at;
    while (_at < source.length &&
        'abcdefghijklmnopqrstuvwxyz0123456789π'.contains(_char)) {
      _at++;
    }
    final name = source.substring(start, _at);
    if (name == 'pi' || name == 'π') return math.pi;
    if (name == 'e') return math.e;
    if (!_eat('(')) {
      throw const FormatException('需要数字、常数或带括号的函数，请检查算式');
    }
    final x = _expression(depth + 1);
    if (name == 'pow' || name == 'mod') {
      if (!_eat(',')) throw FormatException('$name 需要两个参数');
      final y = _expression(depth + 1);
      if (!_eat(')')) throw const FormatException('请补齐右括号');
      if (name == 'pow') return _power(x, y);
      if (y == 0) throw const FormatException('取模除数不能为零');
      return _checked(x % y);
    }
    if (!_eat(')')) throw const FormatException('请检查函数参数个数和右括号');
    return switch (name) {
      '' => x,
      'floor' => x.floorToDouble(),
      'ceil' => x.ceilToDouble(),
      'abs' => x.abs(),
      'sqrt' => _checked(math.sqrt(x)),
      'exp' => _checked(math.exp(x), nonZero: true),
      'ln' => _checked(math.log(x)),
      'log10' => _checked(math.log(x) / math.ln10),
      'sin' => _checked(math.sin(x)),
      'cos' => _checked(math.cos(x)),
      'tan' when math.cos(x).abs() < 1e-15 =>
        throw const FormatException('正切在此处无定义或过于接近奇点，请检查弧度值'),
      'tan' => _checked(math.tan(x)),
      _ => throw const FormatException('不支持该函数，请只用工具说明中的函数'),
    };
  }

  double _number() {
    final start = _at;
    var nonZero = false;
    while (_digit || _char == '.') {
      if (_digit && _char != '0') nonZero = true;
      _at++;
    }
    if (_char == 'E' || _char == 'e') {
      _at++;
      if (_char == '+' || _char == '-') _at++;
      while (_digit) {
        _at++;
      }
    }
    final value = double.tryParse(source.substring(start, _at));
    if (value == null) throw const FormatException('数字格式不正确，请使用十进制或科学记数');
    return _checked(value, nonZero: nonZero);
  }
}
