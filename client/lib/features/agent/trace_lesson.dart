import 'dart:convert';

part 'trace_core_v1.dart';

typedef TraceRead = ({TraceLesson? lesson, String? error});

/// 模型只描述有限的状态序列。渲染器不执行代码，也不根据标题猜学习意图。
class TraceLesson {
  const TraceLesson._(this.title, this.kind, this.parameter, this.cases);

  final String title, kind, parameter;
  final List<TraceCase> cases;

  static const guide = r'''
需要预测下一步、看状态变化或调参比较时，按用户的实际输入和规则生成互动推演。单独用 ```trace 围栏，末尾另起一行三个反引号，内部只放一个 JSON 对象。信息不足先询问。不要在正文、选项或问题里提前泄露预测结果。
需要通解时，把用户的样例代回最终公式或代码，展示关键中间值并与题面、推演核对。另用最小规模和边界情况独立检验，发现矛盾就修正。区分可行与最优，未证明的结论要说清局限。
顶层字段为 title、kind、cases，调参时加 parameter。kind 按内容选 array 序列、table 表格或 graph 图。cases 是数组，每项含 name、initial、steps。initial 直接写一维短文本数组，即使只有一格也要用数组。可选的等长 labels 与 initial、steps 同级。values 只在每步中出现。不得嵌套或添加未列出的字段。array 每帧 0~24 格，变长时省略 labels，空帧写 []，每组至少一帧非空。带 labels 的序列、表格和图各帧须与 initial 等长。table 加 cols（1~8 列，按行铺满，最多 64 格）。graph 用 labels 标明不同顶点（最多 10 个），edges 每项为 [起点下标,终点下标,边标签]，有向图加 directed:true。
steps 中每步含完整的新 values 和解释 why，active、links 分别为本步 values 和边的高亮下标数组，可省略。预测放在执行该动作的步骤。同一步先显示上一步状态（首步为 initial）和 ask，揭晓才显示该步 values、why。预测需给 ask、2~6 个不同的 choices 和验算过的正确下标 answer，并列可答任一项时用下标数组。所有下标从 0 起。调参至少给两组 cases，用 name 表示参数值。各组从初态独立推演，选关键的 2~8 步，禁止脚本和外链。
''';

  static const invalidMessage = '推演数据不完整或格式有误，请点「重新回答」重试。';
  static const precisionMessage = '推演中的数字超出显示精度，请让助手将这些数字写成带双引号的字符串后重试。';

  /// 旧记录不带版本号。宿主若尚不能画自环，整段回退到文字提示。
  static TraceLesson? parse(String source, {bool supportsSelfLoops = true}) =>
      read(source, supportsSelfLoops: supportsSelfLoops).lesson;

  static TraceRead read(String source, {bool supportsSelfLoops = true}) {
    const invalid = (lesson: null, error: invalidMessage);
    if (source.length > 32768) return invalid;
    // 仅用加引号的副本验证建议是否可行。下标等必须是整数，不能建议改成字符串。
    final checked = source.replaceAllMapped(_tokens, _quoteIfRounded);
    final lesson = _parseTrace(checked, supportsSelfLoops: supportsSelfLoops);
    if (lesson == null) return invalid;
    if (checked != source) {
      return (lesson: null, error: precisionMessage);
    }
    return (lesson: lesson, error: null);
  }
}

// 只分辨 JSON 字符串和数字。跳过整个字符串，包括转义的引号和反斜线。
final _tokens = RegExp(
  r'"(?:[^"\\]|\\[\s\S])*"?|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?',
);

String _quoteIfRounded(Match match) {
  final raw = match[0]!;
  if (raw.startsWith('"')) return raw;
  // 与内核的 jsonDecode 和 _cell 使用同一平台的实际显示值，保留原生 int。
  final value = jsonDecode(raw) as num;
  final displayed = value.toString();
  if (!value.isFinite ||
      raw != displayed && _decimal(raw) != _decimal(displayed)) {
    return '"$raw"';
  }
  return raw;
}

// 用有效数字和十进制位移比较 1.20e3 与 1200.0，避免再次舍入或展开大指数。
(String, int)? _decimal(String token) {
  final parts = token.toLowerCase().split('e');
  final mantissa = parts.first.split('.');
  final digits = mantissa.join().replaceFirst('-', '');
  var start = 0, end = digits.length;
  while (start < end && digits[start] == '0') {
    start++;
  }
  if (start == end) return ('0', 0);
  while (digits[end - 1] == '0') {
    end--;
  }
  final exponent = parts.length == 1 ? 0 : int.tryParse(parts.last);
  if (exponent == null) return null;
  final fraction = mantissa.length == 1 ? 0 : mantissa.last.length;
  final power = exponent - fraction + digits.length - end;
  final significant = digits.substring(start, end);
  return (token.startsWith('-') ? '-$significant' : significant, power);
}
