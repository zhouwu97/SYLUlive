part of '../admin_teacher_governance_screen.dart';

class _AliasTargetPicker extends StatefulWidget {
  const _AliasTargetPicker({
    required this.label,
    required this.hint,
    required this.targetType,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final String hint;
  final String targetType;
  final AliasTargetItem? selected;
  final ValueChanged<AliasTargetItem> onSelected;

  @override
  State<_AliasTargetPicker> createState() => _AliasTargetPickerState();
}

class _AliasTargetPickerState
    extends _GovernancePickerState<_AliasTargetPicker, AliasTargetItem> {
  @override
  String get _resource => 'alias-targets';
  @override
  Map<String, dynamic> get _filters => {'type': widget.targetType};
  @override
  AliasTargetItem _decode(Map<String, dynamic> data) =>
      AliasTargetItem.fromJson(data);

  @override
  void initState() {
    super.initState();
    if (widget.selected == null) _search();
  }

  void _select(AliasTargetItem item) {
    FocusScope.of(context).unfocus();
    _controller.clear();
    widget.onSelected(item);
    if (item.id == 0) _search();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = widget.selected;

    if (selected != null) {
      return InputDecorator(
        decoration: InputDecoration(
          labelText: widget.label,
          border: const OutlineInputBorder(),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                selected.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            SizedBox(
              width: 44,
              height: 44,
              child: IconButton(
                tooltip: '清空选择',
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.close, size: 20),
                onPressed: () =>
                    _select(const AliasTargetItem(id: 0, name: '')),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _controller,
          onChanged: (_) => _search(debounce: true),
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            border: const OutlineInputBorder(),
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _isLoading
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : null,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: _error == null
              ? _buildOptions(theme)
              : Row(children: [
                  Expanded(
                      child: Text(_error!,
                          style: TextStyle(
                              fontSize: 12, color: theme.colorScheme.error))),
                  TextButton(onPressed: _search, child: const Text('重试')),
                ]),
        ),
      ],
    );
  }

  Widget _buildOptions(ThemeData theme) {
    if (_options.isEmpty) {
      return Text(
        _isLoading ? '搜索中…' : '没有匹配的目标，请换关键词',
        style: TextStyle(
          fontSize: 12,
          color: theme.textTheme.bodySmall?.color,
        ),
      );
    }
    return Container(
      constraints: const BoxConstraints(maxHeight: 200),
      decoration: BoxDecoration(
        border: Border.all(color: theme.dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final item in _options)
              InkWell(
                onTap: () => _select(item),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '#${item.id}  ${item.label}',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
