// 对照样例 v1。只用合成记录，两端逐字锁定同一份输入和预期。
const traceMotion = {
  'title': '匀速直线运动',
  'kind': 'array',
  'initial': [0, 2],
  'steps': [
    {
      'ask': '速度为 2 m/s，1 s 后离原点多远？',
      'choices': ['2 m', '200 cm', '4 m'],
      'answer': [0, 1],
      'values': [2, 2],
      'why': '2 m/s × 1 s = 2 m = 200 cm',
    },
    {
      'values': [4, 2],
      'why': '再过 1 s，位移再增加 2 m。',
    },
  ],
};

const traceAverage = {
  'title': '算术平均数',
  'kind': 'table',
  'cols': 2,
  'cases': [
    {
      'name': '两项',
      'initial': [3, 5],
      'steps': [
        {
          'values': [8, 4],
          'why': '和为 8，除以 2 得 4。',
        },
      ],
    },
  ],
};

const traceNetwork = {
  'title': '自定义路线',
  'kind': 'graph',
  'initial': [0, 0],
  'labels': ['甲', '乙'],
  'directed': true,
  'edges': [
    [0, 0, '等待'],
    [0, 1, '步行'],
    [0, 0, '休息'],
    [1, 0, '返程'],
    [0, 1, '骑行'],
  ],
  'steps': [
    {
      'values': [1, 0],
      'links': [2, 3, 4],
      'why': '高亮第二个自环、反向和第二条平行边。',
    },
  ],
};

const traceSolo = {
  'title': '状态保持',
  'kind': 'graph',
  'initial': [1],
  'edges': [
    [0, 0],
  ],
  'steps': [
    {
      'values': [1],
      'links': [0],
      'why': '回到原点。',
    },
  ],
};

const traceAccepted = [
  (input: traceMotion, output: ['4', '2']),
  (input: traceAverage, output: ['8', '4']),
  (input: traceNetwork, output: ['1', '0']),
  (input: traceSolo, output: ['1']),
  (
    input: {
      'title': '修辞',
      'kind': 'array',
      'initial': ['太阳像火球'],
      'steps': [
        {
          'values': ['明喻'],
          'why': '用“像”把太阳比作火球。',
        },
      ],
    },
    output: ['明喻'],
  ),
  (
    input: {
      'title': 'Past tense',
      'kind': 'array',
      'initial': ['run'],
      'steps': [
        {
          'values': ['ran'],
          'why': 'The past tense of run is ran.',
        },
      ],
    },
    output: ['ran'],
  ),
];

Map<String, Object> traceSequence(int size, int steps) {
  final cells = List.filled(size, 0);
  return {
    'initial': cells,
    'steps': List.filled(steps, {'values': cells, 'why': '保持'}),
  };
}

Map<String, Object> traceMany(List<int> counts) => {
  'title': '多组',
  'kind': 'array',
  'cases': [
    for (final (i, n) in counts.indexed) {'name': i, ...traceSequence(1, n)},
  ],
};

final traceRejected = {
  '未知版本': {...traceMotion, 'version': 2},
  '空版本': {...traceMotion, 'version': null},
  '字符串版本': {...traceMotion, 'version': '1'},
  '组内隐藏版本': {
    ...traceAverage,
    'cases': [
      {...traceSequence(2, 1), 'version': 1},
    ],
  },
  '混用单组与列表': {
    ...traceMotion,
    'cases': [traceSequence(1, 1)],
  },
  '非法字段': {...traceMotion, 'script': 'x'},
  '列数冲突': {
    ...traceAverage,
    'cases': [
      {...traceSequence(2, 1), 'cols': 1},
    ],
  },
  '数组超过 24 格': {...traceMotion, ...traceSequence(25, 1)},
  '表格超过 64 格': {
    ...traceAverage,
    'cases': [traceSequence(66, 1)],
  },
  '顶点超过 10 个': {...traceSolo, ...traceSequence(11, 1)},
  '边超过 24 条': {
    ...traceSolo,
    'edges': List.filled(25, [0, 0]),
  },
  '边端点越界': {
    ...traceSolo,
    'edges': [
      [0, 1],
    ],
  },
  '单组超过 40 步': traceMany([41]),
  '累计超过 80 步': traceMany([40, 40, 1]),
  '超过 8 组': traceMany(List.filled(9, 1)),
};

// 共享的操作序列。每次动作都校验已揭晓步数、待选和上一步判定。
const tracePlayback = [
  (action: 'predict', arg: 1, step: 0, guess: 1, correct: null),
  (action: 'advance', arg: 0, step: 1, guess: null, correct: true),
  (action: 'advance', arg: 0, step: 2, guess: null, correct: null),
  (action: 'back', arg: 0, step: 1, guess: null, correct: true),
  (action: 'back', arg: 0, step: 0, guess: null, correct: null),
  (action: 'predict', arg: 2, step: 0, guess: 2, correct: null),
  (action: 'advance', arg: 0, step: 1, guess: null, correct: false),
  (action: 'restart', arg: 0, step: 0, guess: null, correct: null),
  (action: 'predict', arg: 0, step: 0, guess: 0, correct: null),
  (action: 'advance', arg: 0, step: 1, guess: null, correct: true),
  (action: 'selectCase', arg: 1, step: 0, guess: null, correct: null),
  (action: 'selectCase', arg: 0, step: 0, guess: null, correct: null),
];

// 同一条记录分别走宿主选列、工具登记和旧图恢复。标记只应存在于本地原件。
const hiddenColumn = '内部备注';
const hiddenValue = 'HIDDEN_COLUMN';
const visibleRow = {'类别': '实践', '已修': 2};
const syntheticRow = {...visibleRow, hiddenColumn: hiddenValue};
const syntheticCsv = '类别,已修,$hiddenColumn\n实践,2,$hiddenValue';
const chartFields = 'x="类别" series={["已修"]}';

const expressionOutputs = {
  'null ?? 7': '7',
  '0 ?? 7': '0',
  'false && (null.x)': 'false',
  '2 ** 8': '256',
};

// 普通文字对除零的处理属于宿主兼容行为，图表数值两端均须拒绝非有限数。
const textDivision = '<text>{1 / 0}</text>';
const expressionErrors = {
  '非有限图表值': '<chart data={{a:1/0}}/>',
  '非有限坐标范围': '<chart data={{a:1}} y={[0,1/0]}/>',
  '非法对象键': '<text>{{a:1}.constructor}</text>',
  '语法错误': '<text>{1+}</text>',
  '预算超限':
      '{@const a=Array.from({length:500},()=>Array.from({length:500},()=>1))}',
  '分配超限': '{@const a=Array.from({length:1e100})}',
};
