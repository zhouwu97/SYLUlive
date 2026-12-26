import 'package:flutter/material.dart';

/// 功能入口的插画图标，全套同一画风，深浅色共用一份。
///
/// 只用在入口页（校园、我、工具箱、抽屉、教务、设置首页、发布）；
/// 二级页的设置行不放图标，搜索、关闭这类操作按钮仍用 [Icons] 的圆角款。
enum AppArt {
  // 校园服务
  edu,
  canteen,
  ranking,
  team,
  cats,
  map,
  calendar,
  laundry,
  contest,
  toolbox,
  // 学习与娱乐
  grade,
  exam,
  erke,
  fitness,
  papers,
  hub,
  quiz,
  lottery,
  vote,
  game,
  emoji,
  timetable,
  idcard,
  // 我
  chat,
  notify,
  like,
  history,
  review,
  support,
  settings,
  checkin,
  launch,
  // 首页抽屉与发布
  announce,
  sections,
  group,
  write,
  // 设置首页
  appearance,
  security,
  privacy,
  bot,
  diagnose,
  about,
  // 管理
  admin,
  crown,
  members,
  ticket,

  // 课表设置
  sync,
  archive,
  semester,
  scan,
  share,
  timer,
  battery,
  textcolor,
  swatch,
  reset,
  widget,
  reload,
  importfile,
  save,
  fontsize,
  opacity;

  String get asset => 'assets/icons/entry/$name.webp';
}

class AppArtIcon extends StatelessWidget {
  const AppArtIcon(this.art, {super.key, this.size = 32});

  final AppArt art;
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
        art.asset,
        width: size,
        height: size,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
      );
}
