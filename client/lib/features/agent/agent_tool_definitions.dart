part of 'agent_tools.dart';

const _text = {'type': 'string', 'minLength': 1, 'maxLength': 500};
const _date = {'type': 'string', 'description': '本地时间 ISO 8601，包含日期与时分'};
const _range = {'from': _date, 'to': _date};
const _query = {'query': _text};
const _notice = {
  'query': {..._text, 'description': '事项关键词，如“四六级报名”“某某学院期末考试安排”，不写年份'}
};
const _minute = {'type': 'integer', 'minimum': 1, 'maximum': 1440};
const _remote = {
  'search_competitions': (
    '查询竞赛',
    {
      'query': {..._text, 'description': '赛事名、方向或专业，如“数学建模”“计算机”，不填则看全部'}
    }
  ),
  'search_posts': (
    '搜索帖子',
    {
      ..._query,
      'include_replies': {'type': 'boolean', 'description': '需要评论时附上首条匹配帖的热门评论'}
    }
  ),
  'search_marketplace': ('搜索二手集市', _query),
  'search_canteens': ('查询食堂和菜品', _query),
  'search_campus_notices': ('查询校园通知', _notice),
  'search_teams': ('搜索组队招募', _query),
  'search_exam_papers': ('搜索试卷库', _query),
  'search_teachers': ('查询教师评价', _query),
  'search_campus_cats': ('查阅校园猫图鉴', _query),
  'search_policies': (
    '查询学校规定',
    {
      'query': {..._text, 'description': '两三个关键词，如“重修 成绩记载”“转专业 条件”'}
    }
  ),
  'get_campus_calendar': ('查看校历', _range),
  'get_campus_polls': (
    '查看校园投票',
    {
      'sort': {
        'type': 'string',
        'enum': ['latest', 'ending'],
        'description': '最新或即将结束，默认最新'
      },
      'category': {
        'type': 'string',
        'enum': ['all', 'campus_life', 'study', 'activity', 'other']
      }
    }
  ),
};
const _local = {
  'get_schedule': ('查看课表', _range),
  'find_free_slots': ('计算空闲时间', {..._range, 'minutes': _minute}),
  'get_exams': ('查看考试安排', _range),
  'get_grades': ('查看成绩', {'course': _text}),
  'calculate_academics': (
    '计算绩点和学分',
    {
      'target_gpa': {'type': 'number', 'maximum': 5},
      'remaining_credits': {'type': 'number', 'minimum': 0}
    }
  ),
  'check_graduation_requirements': ('核对毕业要求', <String, dynamic>{}),
  'get_erke': ('查看第二课堂记录', _erkeParameters),
  'get_physical_tests': (
    '查看体测成绩',
    {
      'year': {'type': 'string', 'description': '学年结束年份'}
    }
  ),
  'get_personal_calendar': ('查看个人日历', _range),
  'get_lottery_status': ('查看本期校园抽奖', <String, dynamic>{}),
  ..._deviceTools,
};
const _writes = {
  'propose_study_plan': (
    '复习计划',
    {
      'title': _planTitle,
      'tasks': {
        'type': 'array',
        'minItems': 1,
        'maxItems': _maxStudyTasks,
        'items': {
          'type': 'object',
          'properties': {'title': _planTitle, 'start': _date, 'end': _date},
          'required': ['title', 'start', 'end'],
          'additionalProperties': false,
        }
      }
    }
  ),
  'propose_calendar_event': (
    '添加日历事件',
    {
      'title': _text,
      'start': _date,
      'end': _date,
      'location': _text,
      'minutes_before': {..._minute, 'description': '若需要为新事件设置提醒，填写提前分钟数'}
    }
  ),
  'propose_reminder': (
    '设置提醒',
    {
      'event_id': {'type': 'integer', 'description': '先查询个人日历获得事件 ID'},
      'minutes_before': _minute
    }
  ),
  'propose_exam_import': (
    '导入考试',
    {
      'class_label': {'type': 'string', 'description': '仅在用户明确选择班级后填写'}
    }
  ),
  'propose_marketplace_draft': ('生成二手帖草稿', {'title': _text, 'content': _text}),
};
const _definitions = {..._local, ..._remote, ..._writes};
List<String> get agentToolNames => [
      for (final name in _definitions.keys)
        if ((name != 'search_teams' || teamRecruitmentAvailable) &&
            (!_deviceTools.containsKey(name) ||
                AppPlatforms.current.isAndroid ||
                AppPlatforms.current.isIOS))
          name
    ];
bool isAgentRead(String name) =>
    _remote.containsKey(name) || _local.containsKey(name);
String agentToolLabel(String name) => switch (name) {
      loadSkillName => '载入技能',
      recallName => '参考记忆',
      'propose_calendar_event' => '生成日历事件提案',
      'propose_reminder' => '生成提醒提案',
      'propose_study_plan' => '预览复习计划',
      'propose_exam_import' => '预览考试导入',
      _ => _definitions[name]!.$1,
    };
