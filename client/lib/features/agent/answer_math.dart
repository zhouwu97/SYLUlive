import 'package:flutter_math_fork/tex.dart'
    show MacroDefinition, TexParserSettings;

// 解析库默认把中点展开为数学模式命令，导致文本里的复合单位整式失效。
// 仅调整渲染时的字形宏，保留源文和其他数学命令。每条公式使用独立的宏表。
TexParserSettings get answerMathSettings => TexParserSettings(
      maxExpand: 128,
      macros: {
        '·': MacroDefinition.fromString('⋅'),
        r'\cdot': MacroDefinition.fromString('⋅'),
        r'\cdotp': MacroDefinition.fromString('⋅'),
      },
    );
