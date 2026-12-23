part of 'theme_workshop_screen.dart';

extension _CourseEditor on _ThemeWorkshopScreenState {
  Future<void> _editCourseColor(int index) async {
    final v = _editor._currentVariant;
    final ctrl = TextEditingController(text: v.coursePalette[index]);
    final res = await showAppDialog<String>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: Text('修改课程色 ${index + 1}'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(labelText: '#RRGGBB'),
        ),
        actions: [
          if (v.coursePalette.length > 5)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(''),
              child: const Text('删除'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final p = ThemeResolver.tryParseHex(ctrl.text);
              if (p != null) {
                Navigator.of(ctx).pop(ThemeResolver.formatHex(p));
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (res == null || !mounted) return;
    _editor._mutate(() {
      if (res.isEmpty) {
        v.coursePalette.removeAt(index);
      } else {
        v.coursePalette[index] = res;
      }
    });
  }

  List<Widget> _buildCourseSegments() {
    final v = _editor._currentVariant;
    final appTokens = AppThemeTokens.of(context);
    final tonal = Theme.of(context)
        .colorScheme
        .surfaceContainerHighest
        .withValues(alpha: .55);

    Widget tile({
      required VoidCallback? onTap,
      required Widget swatch,
      required String label,
      String? caption,
    }) {
      return Material(
        color: tonal,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                swatch,
                const SizedBox(height: 5),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: appTokens.textPrimary,
                  ),
                ),
                if (caption != null)
                  Text(
                    caption,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: appTokens.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return [
      _settingRow(
        leading: _rowIcon(Icons.auto_awesome_outlined),
        title: '从种子色生成',
        subtitle: '按主题色生成 6 种课程色，配白色课程文字',
        trailing: _rowValue('生成'),
        onTap: () {
          final generated = ThemeResolver.generateCoursePalette(
              seedColor: ThemeContrast.parseColor(v.seedColor),
              brightness: _editor._brightness);
          _editor._mutate(() => v.coursePalette = generated);
        },
      ),
      _settingRow(
        leading: _rowIcon(Icons.restart_alt_rounded),
        title: '恢复原版课程色',
        subtitle: '蓝、绿、紫、红、橙五色',
        trailing: _rowValue('恢复'),
        onTap: () => _editor._mutate(() => v.coursePalette =
            ThemeResolver.originalCoursePalette(_editor._brightness)),
      ),
      Padding(
        padding: const EdgeInsets.all(10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const gap = 8.0;
            final width = (constraints.maxWidth - 3 * gap) / 4;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (var i = 0; i < v.coursePalette.length; i++)
                  SizedBox(
                    width: width,
                    child: tile(
                      onTap: () => _editCourseColor(i),
                      swatch: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: ThemeContrast.parseColor(v.coursePalette[i]),
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                      label: '课程 ${i + 1}',
                      caption: v.coursePalette[i],
                    ),
                  ),
                if (v.coursePalette.length < 12)
                  SizedBox(
                    width: width,
                    child: tile(
                      onTap: () =>
                          _editor._mutate(() => v.coursePalette.add('#26A69A')),
                      swatch: SizedBox(
                        width: 40,
                        height: 40,
                        child: Icon(Icons.add_rounded,
                            color: appTokens.textPrimary),
                      ),
                      label: '新增',
                      caption: '${v.coursePalette.length}/12',
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ];
  }
}
