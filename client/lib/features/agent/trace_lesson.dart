import 'dart:convert';

part 'trace_core_v1.dart';

/// 模型只描述有限的状态序列。渲染器不执行代码，也不根据标题猜学习意图。
class TraceLesson {
  const TraceLesson._(this.title, this.kind, this.parameter, this.cases);

  final String title, kind, parameter;
  final List<TraceCase> cases;

  static const guide = r'''
根据用户意图和材料决定如何讲。需要逐步演示、预测下一步或对比参数时，可用独立的 trace 围栏讲任意主题。不按名称套用示例。只问概念正常回答。尊重用户提供的数据，信息不足先问，测验揭晓前不要在正文、问题或选项标记里透露结果。
需要通解时，把用户的样例代回最终公式或代码，展示关键中间值并与题面、推演核对。另用最小规模和边界情况独立检验，发现矛盾就修正。区分可行与最优，未证明的结论要说清局限。
```trace
{"title":"相邻两项求和","kind":"array","cases":[{"name":"示例","initial":["2","3","1"],"steps":[{"ask":"前两项之和？","choices":["4","5"],"answer":1,"values":["2","3","1"],"active":[0,1],"why":"2 + 3 = 5。"},{"values":["2","3","1"],"active":[1,2],"why":"向右移一格，3 + 1 = 4。"}]}]}
```
围栏只含 JSON，所有下标从 0 起。kind 按内容选 array 序列、table 表格或 graph 图。每个 case 有 name、initial 和 steps。initial 为一维短文本数组，可配等长 labels。table 另填 cols（1~8 列，按行铺满，最多 64 格）。graph 用 labels 标明不同顶点（最多 10 个），edges 如 [[0,1,"3"],[1,2,""]]，有向图加 directed:true。array 最多 24 格。
每步给完整等长的新 values 和解释 why，可用 active 标记格或点、links 标记边，均为下标数组。预测同时给 ask、2~6 个不同 choices 和正确下标 answer，并列可答任一项时用下标数组。需要调参数时在顶层给 parameter 名称，给至少两个不同输入的 cases，用 name 表示参数值，各自从头推演。每次选关键的 2~8 步，先验算，禁止脚本和外链。
''';

  /// 旧记录不带版本号。宿主若尚不能画自环，整段回退到文字提示。
  static TraceLesson? parse(String source, {bool supportsSelfLoops = true}) =>
      _parseTrace(source, supportsSelfLoops: supportsSelfLoops);
}
