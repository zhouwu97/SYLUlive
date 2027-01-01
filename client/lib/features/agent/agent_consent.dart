import 'dart:async';

import 'package:agent_core/agent_core.dart' show AgentBudget;
import 'package:flutter/material.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';
import '../../widgets/motion/loading_motion.dart';
import 'agent_surface.dart';
import 'package:shenliyuan/theme/app_icons.dart';

enum PermissionChoice { once, conversation, always, deny }

class AgentAccess {
  AgentAccess(this.prefs, this.key, {this.receiver});
  final Uri? receiver;
  final AppPreferencesStore prefs;
  final String key;
  bool conversation = false;
  bool get allowed => conversation || prefs.getBool(key) == true;
}

const schoolSources = {
  'get_grades': ['grades'],
  'calculate_academics': ['grades'],
  'check_graduation_requirements': ['credit_requirements', 'erke'],
  'get_erke': ['erke'],
  'get_physical_tests': ['physical_tests'],
};

const _data = {
  'history': ('这段对话中的历史资料', '接着上次的结果回答，含已查到的个人资料和问答'),
  'get_laundry_status': ('洗衣信息', '查看楼层、机位、共享状态、可用程序与价格或本人的洗衣进度'),
  'get_dryer_status': ('吹风机信息', '核对胖乖登录状态，确认扫码后查看设备位置、机位、状态和价格。设备码不发给模型'),
  'get_water_status': ('本楼热水设备', '查看登记的位置、机位与使用入口'),
  'get_lottery_status': ('校园抽奖信息', '查看本期奖品、开奖时间和你是否参加'),
  'get_schedule': ('课表', '查看课程时间和地点'),
  'find_free_slots': ('课表、考试和个人日历', '算出可用的空闲时间'),
  'get_exams': ('考试安排', '核对考试时间与考场'),
  'get_grades': ('成绩', '查询课程成绩'),
  'calculate_academics': ('成绩', '计算绩点和学分'),
  'check_graduation_requirements': ('学分与第二课堂记录', '核对毕业要求'),
  'get_erke': ('第二课堂记录', '核对各项学分、完成进度和参加过的活动'),
  'get_physical_tests': ('体测成绩', '查看体测项目与成绩'),
  'get_personal_calendar': ('个人日历', '查询日程安排')
};

class AgentPermission {
  final _response = Completer<PermissionChoice>();
  AgentPermission(String name, {this.receiver})
      : data = _data[name]!,
        refresh = schoolSources.containsKey(name);
  final bool refresh;
  final Uri? receiver;
  final (String, String) data;
  void choose(PermissionChoice value) {
    if (!_response.isCompleted) _response.complete(value);
  }
}

class TurnAccess {
  AgentPermission? pending;
  String? decision;
  bool denied = false;
  bool readPersonal = false;
  bool needsStandingAccess = false;
  void cancel() => pending?.choose(PermissionChoice.deny);

  Future<Object> read(String name, AgentAccess access, AgentBudget budget,
      VoidCallback changed, Future<Object> Function() load) async {
    // 同一批工具共享对话授权，但单次选择只交给提出请求的调用。
    while (pending != null) {
      await pending!._response.future;
    }
    var once = false;
    if (!denied && !access.allowed) {
      final request =
          pending = AgentPermission(name, receiver: access.receiver);
      changed();
      final PermissionChoice choice;
      try {
        choice = await budget.userWait(request._response.future);
      } finally {
        pending = null;
      }
      denied = choice == PermissionChoice.deny;
      once = choice == PermissionChoice.once;
      if (choice == PermissionChoice.conversation) access.conversation = true;
      if (choice == PermissionChoice.always) {
        await access.prefs.setBool(access.key, true);
      }
      decision = denied ? '已拒绝，仅使用公开信息' : '已允许读取${request.data.$1}';
      changed();
    }
    if (denied) return {'status': '用户未授权读取个人资料，请只用公开信息回答'};
    readPersonal = true;
    needsStandingAccess |= !once;
    return load();
  }
}

class ConsentCard extends StatelessWidget {
  const ConsentCard(this.request, {super.key});
  final AgentPermission request;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final (name, purpose) = request.data;
    Widget option(PermissionChoice choice, String label,
            {bool muted = false}) =>
        FilledButton(
            onPressed: () => request.choose(choice),
            style: agentButton(context, muted: muted),
            child: Text(label, textAlign: TextAlign.center));
    return ContentReveal(
        key: ObjectKey(request),
        child: AgentPanel(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              AgentAskTitle('允许助手读取你的$name？', '用来$purpose。'),
              const SizedBox(height: 12),
              if (request.refresh)
                const AgentFact(AppIcons.sync, '先从学校拉最新数据',
                    note: '失败或超时时用本机缓存'),
              if (request.receiver case final receiver?)
                AgentFact(AppIcons.send, '直接发送至 $receiver',
                    note: '由你选择的服务商处理，按该服务商的政策留存')
              else
                const AgentFact(AppIcons.send, '内容经本站转发给模型',
                    note: '本站代理不保存对话正文'),
              const SizedBox(height: 16),
              option(PermissionChoice.once, '仅此一次'),
              const SizedBox(height: 10),
              option(PermissionChoice.conversation, '本次对话都允许', muted: true),
              const SizedBox(height: 10),
              AgentActionPair(
                option(PermissionChoice.deny, '不允许', muted: true),
                option(PermissionChoice.always, '始终允许', muted: true),
              ),
              const SizedBox(height: 16),
              Text(
                  '选“本次对话”或“始终允许”，助手也能按需查询课表、成绩、二课、体测、日程、抽奖和宿舍设备，使用已开启的记忆及历史资料。\n'
                  '在左侧栏的“资料授权”中可撤销始终允许。\n'
                  '“本次对话”离开页面即失效。不允许时只用公开信息回答。',
                  style: TextStyle(
                      fontSize: 13,
                      height: 1.6,
                      color:
                          appContentSecondaryColor(context, t.textSecondary)))
            ])));
  }
}
