import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../gift_models.dart';
import '../gift_type.dart';
import 'letter_paper.dart';
import 'reply_marks.dart';

const _topics = ['课表', '考试', '食堂', '社区', '宿舍设备'];
const _grades = ['不及格', '及格', '中', '良', '优'];

/// 仅存在于当前一封信的 State。寄出失败时不丢失选项和输入法编辑状态。
class ReplyDraft {
  ReplyDraft(GiftEntry? entry)
      : score = entry?.score,
        text = TextEditingController(text: entry?.text) {
    for (final topic in entry?.topics ?? const <String>[]) {
      topics[topic] = random.nextInt(1 << 30);
    }
  }

  final random = math.Random();
  final TextEditingController text;
  final scroll = ScrollController();
  final focus = FocusNode();
  final topics = <String, int>{};
  int? score;
  int stroke = 0;

  void select(int value) {
    score = value;
    stroke = random.nextInt(1 << 30);
  }

  void toggle(String topic) {
    if (topics.remove(topic) == null) topics[topic] = random.nextInt(1 << 30);
  }

  void dispose() {
    text.dispose();
    scroll.dispose();
    focus.dispose();
  }
}

class ReplyPage extends StatelessWidget {
  const ReplyPage({
    super.key,
    required this.draft,
    required this.sent,
    required this.busy,
    required this.reduced,
    required this.onScore,
    required this.onTopic,
    required this.staticOffset,
  });

  final ReplyDraft draft;
  final bool sent, busy, reduced;
  final ValueChanged<int> onScore;
  final ValueChanged<String> onTopic;
  final double? staticOffset;

  bool get frozen => staticOffset != null;
  bool get locked => sent || busy || frozen;

  Widget _label(String name) {
    return Align(
        alignment: Alignment.centerLeft,
        child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(name, style: giftPrint(paperInk, 19))));
  }

  Widget _choice(
      {required bool selected,
      required String label,
      required Widget child,
      required VoidCallback callback,
      required bool radio}) {
    return Semantics(
      checked: radio ? selected : null,
      inMutuallyExclusiveGroup: radio,
      selected: radio ? null : selected,
      button: !radio,
      label: label,
      enabled: !locked,
      onTap: locked ? null : callback,
      child: ExcludeSemantics(
          child: TextButton(
              onPressed: locked ? null : callback,
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: paperInk,
                disabledForegroundColor: paperInk,
                enableFeedback: false,
                splashFactory: NoSplash.splashFactory,
              ),
              child: child)),
    );
  }

  Widget _box(int score) {
    final label = _grades[score - 1];
    final selected = draft.score == score;
    return _choice(
      selected: selected,
      label: label,
      radio: true,
      callback: () => onScore(score),
      child: SizedBox(
          width: 50,
          height: 48,
          child: Column(children: [
            SizedBox(
                height: 26,
                child: Center(
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(label,
                            style: letterFont.copyWith(fontSize: 16))))),
            const SizedBox(height: 3),
            SizedBox(
                height: 19,
                width: 50,
                child: selected
                    ? ReplyMark(
                        kind: Writing.square,
                        seed: draft.stroke,
                        instant: sent || reduced || frozen)
                    : const DecoratedBox(
                        decoration: BoxDecoration(
                            border: Border.fromBorderSide(
                                BorderSide(width: 1.25, color: cinnabar))))),
          ])),
    );
  }

  Widget _topic(String topic) {
    final seed = draft.topics[topic];
    return _choice(
      selected: seed != null,
      label: topic,
      radio: false,
      callback: () => onTopic(topic),
      child: Stack(clipBehavior: Clip.none, children: [
        SizedBox(
            width: topic.length == 2 ? 45 : 80,
            height: 44,
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Center(
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(topic,
                            style: letterFont.copyWith(fontSize: 16)))))),
        if (seed != null)
          Positioned(
              left: topic.length == 2 ? 0 : 1,
              right: topic.length == 2 ? 0 : 1,
              top: 1,
              bottom: 0,
              child: ReplyMark(
                  kind: Writing.circle,
                  seed: seed,
                  instant: sent || reduced || frozen)),
      ]),
    );
  }

  Widget _message(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final style =
        letterFont.copyWith(fontSize: 17, height: 35 / scaler.scale(17));
    final strut = StrutStyle.fromTextStyle(style, forceStrutHeight: true);
    if (frozen) {
      return Stack(children: [
        Positioned(
            left: 0,
            right: 0,
            top: -staticOffset!,
            child: CustomPaint(
                painter: PaperRules(35),
                child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 175),
                    child: Text(draft.text.text,
                        style: style, strutStyle: strut)))),
      ]);
    }
    return ClipRect(
        child: CustomPaint(
      painter: PaperRules(35, draft.scroll),
      child: Semantics(
        label: '回信正文',
        child: TextField(
          key: const ValueKey('gift-reply-text'),
          controller: draft.text,
          scrollController: draft.scroll,
          focusNode: draft.focus,
          readOnly: locked,
          keyboardType: TextInputType.multiline,
          inputFormatters: [LengthLimitingTextInputFormatter(300)],
          cursorColor: cinnabar,
          cursorHeight: scaler.scale(18),
          maxLines: null,
          expands: true,
          textAlignVertical: TextAlignVertical.top,
          scrollPadding: EdgeInsets.zero,
          decoration: const InputDecoration(
            isCollapsed: true,
            isDense: true,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: EdgeInsets.zero,
            hintText: '写在这里……',
            hintStyle: TextStyle(color: Color(0xff746b5d)),
          ),
          keyboardAppearance: Theme.of(context).brightness,
          style: style,
          strutStyle: strut,
          onTapOutside: (_) => draft.focus.unfocus(),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final score = draft.score;
    return Stack(children: [
      const LetterHeading(reply: true),
      Positioned(
          top: 95, left: 22, right: 22, height: 28, child: _label('给我们评个成绩')),
      Positioned(
          top: 131,
          left: 22,
          right: 22,
          height: 48,
          child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [for (int i = 5; i >= 1; i--) _box(i)])),
      Positioned(
          top: 206, left: 22, right: 22, height: 28, child: _label('最想先改哪里')),
      Positioned(
          top: 239,
          left: 16,
          right: 16,
          height: 44,
          child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [for (final topic in _topics) _topic(topic)])),
      Positioned(
          top: 293, left: 22, right: 22, height: 175, child: _message(context)),
      Positioned(
          top: 491,
          right: 22,
          height: 30,
          child: Transform.rotate(
              angle: -math.pi / 120,
              child:
                  Text('一位沈理的同学', style: letterFont.copyWith(fontSize: 18)))),
      if (score != null)
        Positioned(
            top: 3,
            right: 15,
            width: 112,
            height: 76,
            child: ReplyMark(
                kind: Writing.grade,
                seed: draft.stroke,
                instant: sent || reduced || frozen,
                label: _grades[score - 1])),
    ]);
  }
}

class ReplyButtons extends StatelessWidget {
  const ReplyButtons(
      {super.key,
      required this.sent,
      required this.off,
      required this.draft,
      required this.busy,
      required this.onSubmit,
      required this.onSkip});

  final bool sent, off, busy;
  final ReplyDraft draft;
  final VoidCallback onSubmit, onSkip;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      ValueListenableBuilder(
        valueListenable: draft.text,
        builder: (context, value, _) {
          final ready =
              sent || draft.score != null || value.text.trim().isNotEmpty;
          return FilledButton(
            onPressed: busy || !ready ? null : onSubmit,
            style: FilledButton.styleFrom(
              minimumSize: const Size(162, 48),
              foregroundColor: dark ? const Color(0xff192e49) : Colors.white,
              backgroundColor: dark ? Colors.white : const Color(0xff203751),
              disabledForegroundColor:
                  dark ? const Color(0xffb6c2d1) : const Color(0xff555e68),
              disabledBackgroundColor:
                  dark ? const Color(0xff35455c) : const Color(0xffd7dce3),
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              textStyle:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            child: busy
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, semanticsLabel: '正在寄出'))
                : Text(sent ? (off ? '收好' : '看抽奖结果') : '寄出'),
          );
        },
      ),
      if (!sent) ...[
        const SizedBox(width: 20),
        TextButton(
            onPressed: busy ? null : onSkip,
            style: TextButton.styleFrom(
              minimumSize: const Size(80, 48),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              foregroundColor:
                  dark ? const Color(0xfffafafa) : const Color(0xff303a48),
              textStyle: const TextStyle(fontSize: 16),
            ),
            child: const Text('先不写')),
      ],
    ]);
  }
}
