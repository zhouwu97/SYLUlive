import 'package:flutter/material.dart';

import '../app_card.dart';
import '../app_choice_chip.dart';
import '../app_page_background.dart';
import 'canteen_theme.dart';
import '../fading_app_bar.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class CanteenMerchantForm extends StatelessWidget {
  const CanteenMerchantForm(
      {super.key,
      required this.title,
      required this.children,
      required this.submitLabel,
      this.onSubmit,
      this.busy = false});

  final String title;
  final List<Widget> children;
  final String submitLabel;
  final VoidCallback? onSubmit;
  final bool busy;

  @override
  Widget build(BuildContext context) => AppPageBackground(builder: (context) {
        final dark = Theme.of(context).brightness == Brightness.dark;
        final background =
            AppPageBackground.color(context, CanteenTheme.pageBg(dark));
        return Scaffold(
          backgroundColor: background,
          appBar: FadingAppBar(child: AppBar(
            title: Text(title),
            backgroundColor: background,
          )),
          bottomNavigationBar: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: FilledButton(
                key: const ValueKey('merchant-submit'),
                onPressed: busy ? null : onSubmit,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: const StadiumBorder(),
                  textStyle: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600),
                ),
                child: Text(submitLabel),
              ),
            ),
          ),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                child: AppContentSurface(
                    child: Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: children,
                        ))),
              ),
            ),
          ),
        );
      });
}

class CanteenMerchantNameField extends StatelessWidget {
  const CanteenMerchantNameField(
      {super.key, required this.controller, this.enabled = true});

  final TextEditingController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(CanteenTheme.radiusLg),
      borderSide: BorderSide.none,
    );
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CanteenFormLabel('商家名称',
              trailing: '${value.text.characters.length}/100'),
          TextFormField(
            controller: controller,
            enabled: enabled,
            maxLength: 100,
            textInputAction: TextInputAction.done,
            style: theme.textTheme.bodyLarge,
            decoration: InputDecoration(
              hintText: '请输入商家名称',
              counterText: '',
              filled: true,
              fillColor: enabled
                  ? CanteenTheme.surfaceBg(dark)
                  : CanteenTheme.surfaceMutedBg(dark),
              border: border,
              enabledBorder: border,
              disabledBorder: border,
              focusedBorder: border.copyWith(
                  borderSide: BorderSide(color: scheme.primary, width: 1.5)),
              errorBorder:
                  border.copyWith(borderSide: BorderSide(color: scheme.error)),
              focusedErrorBorder: border.copyWith(
                  borderSide: BorderSide(color: scheme.error, width: 1.5)),
              errorMaxLines: 2,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              suffixIcon: value.text.isEmpty
                  ? null
                  : IconButton(
                      key: const ValueKey('merchant-name-clear'),
                      tooltip: '清空商家名称',
                      onPressed: enabled ? controller.clear : null,
                      icon: const Icon(AppIcons.closeCircle, size: 19)),
            ),
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (value) {
              final length = value?.trim().runes.length ?? 0;
              return length < 2 || length > 100 ? '商家名称需为 2–100 个字符' : null;
            },
          ),
        ],
      ),
    );
  }
}

class CanteenLocationFields extends StatelessWidget {
  const CanteenLocationFields(
      {super.key,
      required this.areas,
      required this.floors,
      required this.area,
      required this.floor,
      required this.onAreaChanged,
      required this.onFloorChanged,
      this.allowUnset = false,
      this.enabled = true});

  final List<String> areas;
  final List<String> floors;
  final String area;
  final String floor;
  final ValueChanged<String> onAreaChanged;
  final ValueChanged<String> onFloorChanged;
  final bool allowUnset;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Widget options(String title, String key, List<String> values,
            String current, ValueChanged<String> onChanged) =>
        Column(
          key: ValueKey(key),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CanteenFormLabel(title,
                trailing: allowUnset && current.isEmpty ? '未设置' : null),
            Wrap(spacing: 8, children: [
              for (final value in values)
                AppChoiceChip(
                  label: Text(value),
                  selected: current == value,
                  onSelected: !enabled
                      ? null
                      : (selected) {
                          FocusScope.of(context).unfocus();
                          onChanged(selected || !allowUnset ? value : '');
                        },
                ),
            ]),
          ],
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      options('所在区域', 'merchant-area', areas, area, onAreaChanged),
      if (area == '其他')
        const CanteenFormHint('食堂以外的商家')
      else
        options('所在楼层', 'merchant-floor', floors, floor, onFloorChanged),
    ]);
  }
}

/// 表单每一组上方的小标题。
class CanteenFormLabel extends StatelessWidget {
  const CanteenFormLabel(this.text, {super.key, this.trailing});
  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 14,
      color: CanteenTheme.textSecondaryColor(
          Theme.of(context).brightness == Brightness.dark),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Row(children: [
        Expanded(child: Text(text, style: style)),
        if (trailing != null) Text(trailing!, style: style),
      ]),
    );
  }
}

class CanteenFormHint extends StatelessWidget {
  const CanteenFormHint(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            height: 1.45,
            color: CanteenTheme.textSecondaryColor(
                Theme.of(context).brightness == Brightness.dark),
          ),
        ),
      );
}

class CanteenFormNotice extends StatelessWidget {
  const CanteenFormNotice(this.message, {super.key, this.error = false});
  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: error,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Text(message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: error
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  )),
        ),
      );
}
