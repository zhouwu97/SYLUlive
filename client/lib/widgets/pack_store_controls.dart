import 'package:flutter/material.dart';

import '../theme/app_haptics.dart';
import '../theme/app_motion.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme_tokens.dart';
import 'app_input_surface.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class PackStoreSearch extends StatelessWidget {
  const PackStoreSearch({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.hint,
    required this.onSearch,
    this.onFilter,
    this.filtered = false,
    this.instant = false,
    this.autofocus = false,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onSearch;
  final VoidCallback? onFilter;
  final bool filtered;
  final bool instant;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final radius = AppShape.of(context).md;
    return AppInputSurface(
      radius: radius,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) => TextField(
          key: fieldKey,
          controller: controller,
          textInputAction: TextInputAction.search,
          autofocus: autofocus,
          onChanged: instant ? (text) => onSearch(text.trim()) : null,
          onSubmitted: instant ? null : (text) => onSearch(text.trim()),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(fontSize: 14, color: t.textSecondary),
            prefixIcon: Icon(AppIcons.search, color: t.textSecondary),
            suffixIcon: value.text.isEmpty && onFilter == null
                ? null
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    if (value.text.isNotEmpty)
                      IconButton(
                        tooltip: '清除搜索',
                        icon: const Icon(AppIcons.close),
                        onPressed: () {
                          controller.clear();
                          onSearch('');
                        },
                      ),
                    if (onFilter != null)
                      IconButton(
                        tooltip: '筛选风格',
                        onPressed: onFilter,
                        icon: Icon(AppIcons.filter,
                            size: 20,
                            color: filtered ? t.primary : t.textSecondary),
                      ),
                  ]),
            filled: false,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radius),
                borderSide: BorderSide.none),
          ),
        ),
      ),
    );
  }
}

class PackStoreTabs extends StatelessWidget {
  const PackStoreTabs(
      {super.key,
      required this.items,
      required this.value,
      required this.onChanged,
      this.trailing});

  final Map<String, String> items;
  final String value;
  final ValueChanged<String> onChanged;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Row(children: [
      Expanded(
          child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final item in items.entries)
            Padding(
              padding: const EdgeInsets.only(right: 15),
              child: Semantics(
                  selected: value == item.key,
                  button: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      if (value == item.key) return;
                      AppHaptics.tick();
                      onChanged(item.key);
                    },
                    child: ConstrainedBox(
                      constraints:
                          const BoxConstraints(minWidth: 46, minHeight: 48),
                      child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(height: 8),
                            Text(item.value,
                                style: TextStyle(
                                    color: value == item.key
                                        ? t.textPrimary
                                        : t.textSecondary,
                                    fontWeight: value == item.key
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    fontSize: 16)),
                            const SizedBox(height: 5),
                            AnimatedContainer(
                              duration: AppMotion.duration(
                                  context, AppMotion.fast,
                                  reduced: Duration.zero),
                              width: value == item.key ? 22 : 0,
                              height: 3,
                              decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(2),
                                  color: t.primary),
                            ),
                          ]),
                    ),
                  )),
            ),
        ]),
      )),
      if (trailing != null) trailing!,
    ]);
  }
}
