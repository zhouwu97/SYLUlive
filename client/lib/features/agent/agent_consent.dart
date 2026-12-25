import 'dart:async';
import 'package:agent_core/agent_core.dart' show AgentBudget;
import 'package:flutter/material.dart';
import '../../platform/contracts/preferences_store.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_motion.dart';
import 'agent_surface.dart';

enum PermissionChoice { once, conversation, always, deny }

class AgentAccess {
  AgentAccess(this.prefs, this.key);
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
  'get_schedule': ('课表', '查看课程时间和地点'),
  'find_free_slots': ('课表、考试和个人日历', '算出可用的空闲时间'),
  'get_exams': ('考试安排', '核对考试时间与考场'),
  'get_grades': ('成绩', '查询课程成绩'),
  'calculate_academics': ('成绩', '计算绩点和学分'),
  'check_graduation_requirements': ('学分与第二课堂记录', '核对毕业要求'),
  'get_erke': ('第二课堂记录', '查询活动记录和积分'),
  'get_physical_tests': ('体测成绩', '查看体测项目与成绩'),
  'get_personal_calendar': ('个人日历', '查询日程安排')
};

class AgentPermission {
  final _response = Completer<PermissionChoice>();
  AgentPermission(String name)
      : data = _data[name]!,
        refresh = schoolSources.containsKey(name);
  final bool refresh;
  final (String, String) data;
  void choose(PermissionChoice value) {
    if (!_response.isCompleted) _response.complete(value);
  }
}

class TurnAccess {
  AgentPermission? pending;
  String? decision;
  bool denied = false;
  void cancel() => pending?.choose(PermissionChoice.deny);

  Future<Object> read(String name, AgentAccess access, AgentBudget budget,
      VoidCallback changed, Future<Object> Function() load) async {
    // 同一批工具共享对话授权，但单次选择只交给提出请求的调用。
    while (pending != null) {
      await pending!._response.future;
    }
    if (!denied && !access.allowed) {
      final request = pending = AgentPermission(name);
      changed();
      final PermissionChoice choice;
      try {
        choice = await budget.userWait(request._response.future);
      } finally {
        pending = null;
      }
      denied = choice == PermissionChoice.deny;
      if (choice == PermissionChoice.conversation) access.conversation = true;
      if (choice == PermissionChoice.always) {
        access.prefs.setBool(access.key, true);
      }
      decision = denied ? '已拒绝，仅使用公开信息' : '已允许读取${request.data.$1}';
      changed();
    }
    if (denied) return {'status': '用户未授权读取个人资料，请只用公开信息回答'};
    return load();
  }
}

class ConsentCard extends StatelessWidget {
  const ConsentCard(this.request, {super.key});
  final AgentPermission request;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final wall = AgentStyle.wall(context);
    final (name, purpose) = request.data;
    final options = Container(
        decoration: BoxDecoration(
            color: wall ? t.surfaceMuted : null,
            borderRadius: BorderRadius.circular(16)),
        padding: EdgeInsets.symmetric(horizontal: wall ? 16 : 0),
        child: Column(children: [
          for (final (choice, label, hint) in const [
            (PermissionChoice.once, '仅此一次', ''),
            (PermissionChoice.conversation, '本次对话都允许', '离开页面即失效'),
            (PermissionChoice.always, '始终允许，不再询问', '可在 设置 › 隐私与数据 撤销')
          ]) ...[
            if (!wall || choice != PermissionChoice.once)
              Divider(height: .6, thickness: .6, color: t.divider),
            AiPressable(
                onTap: () => request.choose(choice),
                child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Text(label,
                                style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: wall ? t.primary : t.textPrimary)),
                            if (hint.isNotEmpty)
                              Text(hint,
                                  style: TextStyle(
                                      fontSize: 11, color: t.textSecondary))
                          ])),
                      Icon(Icons.chevron_right_rounded,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron)
                    ])))
          ],
          if (!wall) Divider(height: .6, thickness: .6, color: t.divider)
        ]));
    return AiRise(
        key: ObjectKey(request),
        child: Container(
            padding: wall
                ? EdgeInsets.zero
                : const EdgeInsets.fromLTRB(16, 16, 16, 4),
            decoration: wall
                ? null
                : BoxDecoration(
                    color: t.card,
                    border: Border.all(width: .6, color: t.cardBorder),
                    borderRadius: BorderRadius.circular(20)),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('允许助手读取你的$name？',
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: t.textPrimary)),
                  const SizedBox(height: 8),
                  Text(
                      '用来$purpose。${request.refresh ? '会先从学校拉取最新数据，失败或超时时使用本机缓存。' : ''}选“本次对话”或“始终允许”后，提问时会附上你的学院、专业和年级。内容会经本站转发给模型，服务端和模型都不保存对话。',
                      style: TextStyle(
                          fontSize: 13.5,
                          height: 1.55,
                          color: t.textSecondary)),
                  const SizedBox(height: 18),
                  options,
                  AiPressable(
                      onTap: () => request.choose(PermissionChoice.deny),
                      child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Text('不允许，只用公开信息回答',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontSize: 14, color: t.textSecondary))))
                ])));
  }
}
