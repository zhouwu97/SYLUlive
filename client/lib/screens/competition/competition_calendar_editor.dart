part of 'competition_center_screen.dart';

class CompetitionCalendarItemEditorScreen extends StatefulWidget {
  final List<CompetitionCategory> categories;
  final Map<String, dynamic>? item;

  const CompetitionCalendarItemEditorScreen({
    super.key,
    required this.categories,
    this.item,
  });

  @override
  State<CompetitionCalendarItemEditorScreen> createState() =>
      _CompetitionCalendarItemEditorScreenState();
}

class _CompetitionCalendarItemEditorScreenState
    extends State<CompetitionCalendarItemEditorScreen> {
  late final _CalendarEditor _form;
  @override
  void initState() {
    super.initState();
    _form =
        _CalendarEditor(_repository(context), widget.item, widget.categories);
  }

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final title = _form._titleController.text.trim();
    if (title.isEmpty) {
      AppFeedback.showSnackBar(context, '请填写比赛名称', isError: true);
      return;
    }
    if (_form._categoryId == null || _form._categoryId == 0) {
      AppFeedback.showSnackBar(context, '请选择比赛分类', isError: true);
      return;
    }
    setState(() => _form._saving = true);
    try {
      await _form.save();
      if (!mounted) return;
      AppFeedback.showSnackBar(context, _form._isEditing ? '已更新比赛' : '已新增比赛');
      Navigator.pop(context, true);
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() => _form._saving = false);
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(e,
            fallback: _form._isEditing ? '更新失败' : '新增失败'),
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = CompetitionUiTokens.pageBg(isDark);
    final titleColor = CompetitionUiTokens.titleColor(isDark);

    return Scaffold(
      backgroundColor: AppPageBackground.color(context, pageBg),
      appBar: AppBar(
        backgroundColor: AppPageBackground.color(context, pageBg),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        foregroundColor: titleColor,
        centerTitle: true,
        title: Text(
          _form._isEditing ? '编辑比赛' : '新增比赛',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: titleColor,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _buildFormGroup(
              '基础信息',
              [
                _input(_form._titleController, '比赛名称',
                    required: true, isDark: isDark),
                const SizedBox(height: 12),
                _input(_form._summaryController, '一句话摘要', isDark: isDark),
                const SizedBox(height: 12),
                _input(
                  _form._descriptionController,
                  '比赛说明',
                  minLines: 4,
                  maxLines: 8,
                  isDark: isDark,
                ),
              ],
              isDark),
          _buildFormGroup(
              '分类与推荐',
              [
                DropdownButtonFormField<int>(
                  initialValue: _form._categoryId,
                  decoration: _inputDecoration('比赛分类', isDark),
                  items: widget.categories
                      .map(
                        (c) =>
                            DropdownMenuItem(value: c.id, child: Text(c.name)),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setState(() => _form._categoryId = value),
                ),
                const SizedBox(height: 12),
                _input(_form._competitionLevelController, '比赛级别',
                    isDark: isDark),
                const SizedBox(height: 12),
                _recommendationFields(isDark),
              ],
              isDark),
          _buildFormGroup(
              '时间安排',
              [
                _input(
                  _form._registrationEndController,
                  '报名截止日期 YYYY-MM-DD',
                  isDark: isDark,
                ),
                const SizedBox(height: 12),
                _input(_form._registrationTextController, '报名时间说明',
                    isDark: isDark),
                const SizedBox(height: 12),
                _input(_form._eventStartController, '比赛开始日期 YYYY-MM-DD',
                    isDark: isDark),
                const SizedBox(height: 12),
                _input(_form._eventTextController, '比赛时间说明', isDark: isDark),
                const SizedBox(height: 12),
                SwitchListTile(
                  value: _form._isOnline,
                  onChanged: (value) => setState(() => _form._isOnline = value),
                  title: const Text('线上比赛'),
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: Colors.white,
                  activeTrackColor: CompetitionUiTokens.accent(isDark),
                ),
              ],
              isDark),
          _buildFormGroup(
              '地点与链接',
              [
                _input(_form._locationController, '地点', isDark: isDark),
                const SizedBox(height: 12),
                _input(_form._officialUrlController, '官网链接', isDark: isDark),
                const SizedBox(height: 12),
                _input(_form._noticeUrlController, '通知链接', isDark: isDark),
              ],
              isDark),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: _form._saving ? null : _save,
            style: FilledButton.styleFrom(
              backgroundColor: CompetitionUiTokens.accent(isDark),
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            child: Text(_form._saving ? '保存中...' : '保存比赛'),
          ),
        ),
      ),
    );
  }

  Widget _recommendationFields(bool isDark) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: 'S 强烈推荐',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        // 选项文字、箭头与输入框内边距必须能同时放下，否则整项换行。
        final minimumWidth = painter.width + 24 + 28;
        painter.dispose();
        final halfWidth = (constraints.maxWidth - 10) / 2;
        final fieldWidth =
            halfWidth >= minimumWidth ? halfWidth : constraints.maxWidth;
        return Wrap(
          spacing: 10,
          runSpacing: 12,
          children: [
            SizedBox(
              width: fieldWidth,
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _form._recommendation,
                decoration: _inputDecoration('推荐程度', isDark),
                items: const [
                  DropdownMenuItem(value: 'S', child: Text('S 强烈推荐')),
                  DropdownMenuItem(value: 'A', child: Text('A 推荐')),
                  DropdownMenuItem(value: 'B', child: Text('B 可参加')),
                  DropdownMenuItem(value: 'C', child: Text('C 兴趣')),
                ],
                onChanged: (value) =>
                    setState(() => _form._recommendation = value ?? 'A'),
              ),
            ),
            SizedBox(
              width: fieldWidth,
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _form._recognition,
                decoration: _inputDecoration('学校认定', isDark),
                items: const [
                  DropdownMenuItem(value: 'recognized', child: Text('已认定')),
                  DropdownMenuItem(value: 'not_recognized', child: Text('未认定')),
                  DropdownMenuItem(value: 'pending', child: Text('待确认')),
                  DropdownMenuItem(value: 'unknown', child: Text('未知')),
                ],
                onChanged: (value) =>
                    setState(() => _form._recognition = value ?? 'pending'),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildFormGroup(String title, List<Widget> children, bool isDark) {
    return AppCardSurface(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: CompetitionUiTokens.cardDecoration(isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: CompetitionUiTokens.titleColor(isDark),
            ),
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }

  Widget _input(
    TextEditingController controller,
    String label, {
    bool required = false,
    int minLines = 1,
    int maxLines = 1,
    required bool isDark,
  }) {
    return TextField(
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      decoration: _inputDecoration(required ? '$label *' : label, isDark),
    );
  }

  InputDecoration _inputDecoration(String label, bool isDark) {
    return InputDecoration(
      labelText: label,
      filled: true,
      fillColor: CompetitionUiTokens.cardBg(isDark),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: CompetitionUiTokens.borderColor(isDark)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: CompetitionUiTokens.borderColor(isDark)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(
          color: CompetitionUiTokens.accent(isDark),
          width: 1.3,
        ),
      ),
    );
  }
}
