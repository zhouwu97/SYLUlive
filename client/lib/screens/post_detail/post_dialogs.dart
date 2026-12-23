part of '../post_detail_screen.dart';

class _PinPostDialogResult {
  final DateTime until;
  final int weight;
  final String reason;

  const _PinPostDialogResult({
    required this.until,
    required this.weight,
    required this.reason,
  });
}

class _PinPostDialog extends StatefulWidget {
  final bool isSuperAdmin;

  const _PinPostDialog({required this.isSuperAdmin});

  @override
  State<_PinPostDialog> createState() => _PinPostDialogState();
}

class _PinPostDialogState extends State<_PinPostDialog> {
  final _reasonController = TextEditingController();
  int _days = 3;
  double _weight = 50;

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dayOptions = <int>[1, 3, 7];
    if (widget.isSuperAdmin) {
      dayOptions.add(30);
    }

    return AppAlertDialog(
      title: const Text('置顶到首页'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<int>(
              initialValue: _days,
              decoration: const InputDecoration(labelText: '置顶时长'),
              items: dayOptions
                  .map(
                    (days) => DropdownMenuItem(
                      value: days,
                      child: Text('$days 天'),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value == null) return;
                setState(() => _days = value);
              },
            ),
            const SizedBox(height: 18),
            Text('权重：${_weight.round()}'),
            Slider(
              value: _weight,
              min: 0,
              max: 100,
              divisions: 20,
              label: _weight.round().toString(),
              onChanged: (value) => setState(() => _weight = value),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _reasonController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: '置顶理由',
                hintText: '可选，默认显示为管理员置顶',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(
              context,
              _PinPostDialogResult(
                until: DateTime.now().add(Duration(days: _days)),
                weight: _weight.round(),
                reason: _reasonController.text.trim(),
              ),
            );
          },
          child: const Text('置顶'),
        ),
      ],
    );
  }
}

class _PremiumInputDialog extends StatefulWidget {
  final String title;
  final String hint;
  final String confirmText;

  const _PremiumInputDialog({
    required this.title,
    required this.hint,
    required this.confirmText,
  });

  @override
  State<_PremiumInputDialog> createState() => _PremiumInputDialogState();
}

class _PremiumInputDialogState extends State<_PremiumInputDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dialogBackground = isDark ? const Color(0xFF1E1E2E) : Colors.white;
    final titleColor = isDark ? Colors.white : const Color(0xFF2D3142);
    final accent = isDark ? const Color(0xFF7ED6C5) : const Color(0xFF147C72);

    return AppAlertDialog(
      backgroundColor: dialogBackground,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(widget.title,
          style: TextStyle(
              color: titleColor, fontSize: 18, fontWeight: FontWeight.bold)),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          hintText: widget.hint,
          hintStyle: TextStyle(color: isDark ? Colors.white38 : Colors.black38),
          filled: true,
          fillColor: isDark ? const Color(0x0AFFFFFF) : const Color(0x08000000),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: accent, width: 1.5),
          ),
        ),
        maxLines: 3,
        minLines: 1,
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
              foregroundColor: isDark ? Colors.white54 : Colors.black54),
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Colors.white,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: Text(widget.confirmText),
        ),
      ],
    );
  }
}

class _PremiumOptionsDialog<T> extends StatelessWidget {
  final String title;
  final List<T> options;
  final String Function(T) labelBuilder;

  const _PremiumOptionsDialog({
    required this.title,
    required this.options,
    required this.labelBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dialogBackground = isDark ? const Color(0xFF1E1E2E) : Colors.white;
    final titleColor = isDark ? Colors.white : const Color(0xFF2D3142);
    final tileColor =
        isDark ? const Color(0x0AFFFFFF) : const Color(0x08000000);

    return AppAlertDialog(
      backgroundColor: dialogBackground,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(title,
          style: TextStyle(
              color: titleColor, fontSize: 18, fontWeight: FontWeight.bold)),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: options.map((opt) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8.0),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => Navigator.pop(context, opt),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                decoration: BoxDecoration(
                  color: tileColor,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  labelBuilder(opt),
                  style: TextStyle(
                    color: titleColor,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

// 图片仍完整绘制；正文覆盖的部分不再占用滚动布局，避免整体平移留下底部空带。
