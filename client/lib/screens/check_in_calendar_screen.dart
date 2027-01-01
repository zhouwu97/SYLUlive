import 'package:shenliyuan/widgets/app_surface_transition.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'dart:async';
import 'dart:math' show max;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../widgets/app_page_background.dart';
import '../providers/auth_provider.dart';
import '../utils/app_feedback.dart';
import '../widgets/app_card.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme_tokens.dart';
import '../widgets/stat_band.dart';
import '../theme/app_haptics.dart';
import '../theme/app_motion.dart';
import '../widgets/motion/rolling_count.dart';
import '../widgets/motion/spring_pop.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../widgets/motion/busy_label.dart';
import '../widgets/motion/pressable_scale.dart';
import '../widgets/fading_app_bar.dart';
import '../widgets/check_in/check_in_award.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class CheckInCalendarScreen extends StatefulWidget {
  final DateTime Function()? now;
  final bool autoCheckIn;

  const CheckInCalendarScreen({
    super.key,
    this.now,
    this.autoCheckIn = false,
  });

  @override
  State<CheckInCalendarScreen> createState() => _CheckInCalendarScreenState();
}

enum _CalendarDaySelection {
  signed,
  makeup,
  noMakeupCard,
  outsideMonth,
  future,
  today,
}

class _CheckInMonthSnapshot {
  final Map<DateTime, CheckInDayRecord> records;
  final int longestStreak;

  const _CheckInMonthSnapshot({
    required this.records,
    required this.longestStreak,
  });
}

class _CheckInCalendarScreenState extends State<CheckInCalendarScreen>
    with SingleTickerProviderStateMixin {
  late DateTime _visibleMonth;
  final Map<String, _CheckInMonthSnapshot> _monthCache = {};
  final Map<String, Future<_CheckInMonthSnapshot>> _monthRequests = {};
  Map<DateTime, CheckInDayRecord> _records = const {};
  bool _loading = true;
  bool _checkingIn = false;
  bool _makingUp = false;
  bool _checkedInToday = false;
  int _streakDays = 0;
  int _longestStreak = 0;
  int _nextExp = 1;
  int _makeupCards = 0;
  String? _errorMessage;
  DateTime? _serverToday;
  DateTime? _selectedDate;
  _CalendarDaySelection? _selectedDaySelection;
  bool _autoCheckInAttempted = false;
  int _monthTransitionDirection = 0;

  /// 本次打开页面刚签到领到的奖励，播一次动效。
  CheckInAward? _award;
  CheckInAwardStage? _awardStage;
  // 系统开了减少动画时，文字停留的时间不缩短。
  late final _awardClock = AnimationController(
      vsync: this, animationBehavior: AnimationBehavior.preserve);
  final _contentKey = GlobalKey();
  final _levelBarKey = GlobalKey();
  final _statsKey = GlobalKey();

  DateTime get _deviceToday {
    final now = widget.now?.call() ?? DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  DateTime get _today => _serverToday ?? _deviceToday;

  DateTime? get _selectedMakeupDate =>
      _selectedDaySelection == _CalendarDaySelection.makeup
          ? _selectedDate
          : null;

  bool get _isCurrentMonth =>
      _visibleMonth.year == _today.year && _visibleMonth.month == _today.month;

  @override
  void initState() {
    super.initState();
    _visibleMonth = DateTime(_deviceToday.year, _deviceToday.month);
    _loadData();
  }

  @override
  void dispose() {
    _awardClock.dispose();
    super.dispose();
  }

  Future<void> _loadData({
    bool showLoading = true,
    bool forceRefresh = false,
  }) async {
    final requestedMonth = _visibleMonth;
    final monthKey = _formatMonth(requestedMonth);
    final cachedMonth = _monthCache[monthKey];
    final followsDeviceMonth =
        _serverToday == null && _sameMonth(requestedMonth, _deviceToday);
    if (!forceRefresh && _serverToday != null && cachedMonth != null) {
      setState(() {
        _records = cachedMonth.records;
        _longestStreak = cachedMonth.longestStreak;
        _loading = false;
        _errorMessage = null;
      });
      _prefetchAround(requestedMonth);
      return;
    }
    if (showLoading && mounted) {
      setState(() {
        _loading = true;
        _errorMessage = null;
      });
    }

    final auth = context.read<AuthProvider>();
    try {
      final shouldLoadStatus = _serverToday == null || forceRefresh;
      final Future<Response<dynamic>?> statusRequest = shouldLoadStatus
          ? auth.dio.get('/user/checkin/status')
          : Future<Response<dynamic>?>.value(null);
      final monthRequest = _loadMonthSnapshot(
        auth.dio,
        requestedMonth,
        forceRefresh: forceRefresh,
      );
      // 同时订阅两个请求的失败，避免状态请求先失败后留下未处理的日历异常。
      final results = await Future.wait<Object?>([statusRequest, monthRequest]);
      final statusResponse = results[0] as Response<dynamic>?;
      final monthSnapshot = results[1] as _CheckInMonthSnapshot;
      if (!mounted || requestedMonth != _visibleMonth) return;

      final status = statusResponse?.data is Map
          ? Map<String, dynamic>.from(statusResponse!.data as Map)
          : null;
      final serverToday = _parseDateOnly(status?['check_in_date']) ?? _today;
      if (followsDeviceMonth && !_sameMonth(requestedMonth, serverToday)) {
        setState(() {
          _serverToday = serverToday;
          _visibleMonth = DateTime(serverToday.year, serverToday.month);
          _checkedInToday = status?['checked_in'] == true;
          _streakDays = _readInt(status?['streak_days']);
          _nextExp = _readInt(status?['next_exp'], fallback: 1);
          _makeupCards = _readInt(status?['makeup_cards']);
          _records = const {};
        });
        await _loadData();
        return;
      }

      setState(() {
        _serverToday = serverToday;
        if (status != null) {
          _checkedInToday = status['checked_in'] == true;
          _streakDays = _readInt(status['streak_days']);
          _nextExp = _readInt(status['next_exp'], fallback: 1);
          _makeupCards = _readInt(status['makeup_cards']);
        }
        _longestStreak = monthSnapshot.longestStreak;
        _records = monthSnapshot.records;
        if (_selectedMakeupDate != null &&
            monthSnapshot.records.containsKey(_selectedMakeupDate)) {
          _selectedDate = null;
          _selectedDaySelection = null;
        }
        _loading = false;
        _errorMessage = null;
      });
      _prefetchAround(requestedMonth);
      _maybeAutoCheckIn();
    } on DioException catch (error) {
      if (!mounted || requestedMonth != _visibleMonth) return;
      _handleLoadError(
        requestedMonth,
        AppFeedback.dioErrorMessage(
          error,
          fallback: '签到记录加载失败，请稍后重试',
        ),
      );
    } catch (_) {
      if (!mounted || requestedMonth != _visibleMonth) return;
      _handleLoadError(requestedMonth, '签到记录加载失败，请稍后重试');
    }
  }

  Future<_CheckInMonthSnapshot> _loadMonthSnapshot(
    Dio dio,
    DateTime month, {
    bool forceRefresh = false,
  }) async {
    final key = _formatMonth(month);
    if (!forceRefresh) {
      final cached = _monthCache[key];
      if (cached != null) return cached;
      final activeRequest = _monthRequests[key];
      if (activeRequest != null) return activeRequest;
    }

    final request = _requestMonthSnapshot(dio, month);
    _monthRequests[key] = request;
    try {
      final snapshot = await request;
      _monthCache[key] = snapshot;
      return snapshot;
    } finally {
      if (identical(_monthRequests[key], request)) {
        _monthRequests.remove(key);
      }
    }
  }

  Future<_CheckInMonthSnapshot> _requestMonthSnapshot(
    Dio dio,
    DateTime month,
  ) async {
    final response = await dio.get(
      '/user/checkin/calendar',
      queryParameters: {'month': _formatMonth(month)},
    );
    final calendar = Map<String, dynamic>.from(response.data as Map);
    final rawRecords = calendar['records'] as List<dynamic>? ?? const [];
    final records = <DateTime, CheckInDayRecord>{};
    for (final raw in rawRecords) {
      final record = CheckInDayRecord.fromJson(
        Map<String, dynamic>.from(raw as Map),
      );
      records[record.date] = record;
    }
    return _CheckInMonthSnapshot(
      records: records,
      longestStreak: _readInt(calendar['longest_streak']),
    );
  }

  void _prefetchAround(DateTime month) {
    if (!mounted) return;
    final dio = context.read<AuthProvider>().dio;
    for (final offset in const [-1, -2, 1]) {
      final target = DateTime(month.year, month.month + offset);
      if (_isMonthAfter(target, _today)) continue;
      unawaited(
        _loadMonthSnapshot(dio, target).catchError(
          (_) => _CheckInMonthSnapshot(
            records: const {},
            longestStreak: _longestStreak,
          ),
        ),
      );
    }
  }

  void _handleLoadError(DateTime requestedMonth, String message) {
    final cached = _monthCache[_formatMonth(requestedMonth)];
    setState(() {
      _loading = false;
      if (cached != null) {
        _records = cached.records;
        _longestStreak = cached.longestStreak;
        _errorMessage = null;
      } else {
        _errorMessage = message;
      }
    });
    if (cached != null) {
      AppFeedback.showSnackBar(context, message, isError: true);
    }
  }

  void _maybeAutoCheckIn() {
    if (!widget.autoCheckIn ||
        _autoCheckInAttempted ||
        _checkedInToday ||
        _loading) {
      return;
    }
    _autoCheckInAttempted = true;
    unawaited(_doCheckIn());
  }

  Future<void> _changeMonth(int offset) async {
    if (_loading || (offset > 0 && _isCurrentMonth)) return;
    final next = DateTime(
      _visibleMonth.year,
      _visibleMonth.month + offset,
    );
    final cached = _monthCache[_formatMonth(next)];
    setState(() {
      _monthTransitionDirection = offset;
      _visibleMonth = next;
      _records = cached?.records ?? const {};
      _longestStreak = cached?.longestStreak ?? _longestStreak;
      _loading = cached == null;
      _errorMessage = null;
      _selectedDate = null;
      _selectedDaySelection = null;
    });
    await _loadData(showLoading: cached == null);
  }

  void _handleMonthSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 250) return;
    _changeMonth(velocity > 0 ? -1 : 1);
  }

  void _selectCalendarDay(
    DateTime date,
    _CalendarDaySelection selection,
  ) {
    setState(() {
      if (_selectedDate == date) {
        _selectedDate = null;
        _selectedDaySelection = null;
      } else {
        _selectedDate = date;
        _selectedDaySelection = selection;
      }
    });
  }

  void _handleCalendarDayTap(
    DateTime date,
    CheckInDayRecord? record,
  ) {
    if (record != null) {
      _selectCalendarDay(date, _CalendarDaySelection.signed);
      return;
    }
    if (!_sameMonth(date, _today)) {
      _selectCalendarDay(date, _CalendarDaySelection.outsideMonth);
      return;
    }
    if (date == _today) {
      _selectCalendarDay(date, _CalendarDaySelection.today);
      return;
    }
    if (date.isAfter(_today)) {
      _selectCalendarDay(date, _CalendarDaySelection.future);
      return;
    }
    _selectCalendarDay(
      date,
      _makeupCards > 0
          ? _CalendarDaySelection.makeup
          : _CalendarDaySelection.noMakeupCard,
    );
  }

  Future<void> _doMakeup() async {
    final date = _selectedMakeupDate;
    if (date == null || _makingUp || _makeupCards <= 0) return;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AppAlertDialog(
          title: const Text('使用补签卡'),
          content: Text(
            '确定补签 ${date.month} 月 ${date.day} 日吗？\n'
            '补签只限本月，补签卡永久有效。\n'
            '将消耗 1 张补签卡，并按连续签到规则补发经验。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('确认补签'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;

    setState(() => _makingUp = true);
    try {
      final auth = context.read<AuthProvider>();
      final response = await auth.dio.post(
        '/user/checkin/makeup',
        data: {'check_in_date': _formatDate(date)},
      );
      if (!mounted || response.statusCode != 200) return;
      final data = Map<String, dynamic>.from(response.data as Map);
      final already = data['already'] == true;
      final checkInExp = _readInt(data['check_in_exp']);
      final streakExpAdjustment = _readInt(data['exp_earned']) - checkInExp;
      final cardsAwarded = _readInt(data['makeup_cards_awarded']);
      setState(() {
        _makeupCards = _readInt(data['makeup_cards']);
        _selectedDate = null;
        _selectedDaySelection = null;
      });
      await _loadData(showLoading: false, forceRefresh: true);
      unawaited(auth.refreshUser());
      if (!mounted) return;
      if (already) {
        AppFeedback.showSnackBar(context, '该日期已经签到');
      } else {
        AppHaptics.success();
        final streakMessage =
            streakExpAdjustment > 0 ? '，连续签到补差 +$streakExpAdjustment' : '';
        final cardMessage = cardsAwarded > 0 ? '，获得补签卡 +$cardsAwarded' : '';
        AppFeedback.showSnackBar(
          context,
          '补签成功，补签日 +$checkInExp$streakMessage$cardMessage',
        );
      }
    } on DioException catch (error) {
      if (!mounted) return;
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(error, fallback: '补签失败，请稍后再试'),
        isError: true,
      );
    } catch (_) {
      if (!mounted) return;
      AppFeedback.showSnackBar(context, '补签失败，请稍后再试', isError: true);
    } finally {
      if (mounted) setState(() => _makingUp = false);
    }
  }

  Future<void> _doCheckIn() async {
    if (_checkingIn || _checkedInToday) return;
    setState(() => _checkingIn = true);
    try {
      final auth = context.read<AuthProvider>();
      final response = await auth.dio.post('/user/checkin');
      if (!mounted || response.statusCode != 200) return;

      final data = Map<String, dynamic>.from(response.data as Map);
      final already = data['already'] == true;
      final streak = _readInt(data['streak_days'], fallback: 1);
      final earnedExp = _readInt(data['exp_earned']);
      final serverToday = _parseDateOnly(data['check_in_date']) ?? _today;
      setState(() {
        _serverToday = serverToday;
        _visibleMonth = DateTime(serverToday.year, serverToday.month);
      });
      // 日历、天数和按钮等新数据到齐后一起变化。
      await _loadData(showLoading: false, forceRefresh: true);
      unawaited(auth.refreshUser());
      if (!mounted) return;
      setState(() {
        _checkedInToday = true;
        _streakDays = streak;
        _makeupCards = _readInt(data['makeup_cards']);
      });

      if (already) {
        AppFeedback.showSnackBar(context, '今天已经签过到了');
      } else {
        AppHaptics.success();
        _playAward(CheckInAward(
          exp: earnedExp,
          totalExp: _readInt(data['total_exp']),
          cards: _readInt(data['makeup_cards_awarded']),
        ));
      }
    } on DioException catch (error) {
      if (!mounted) return;
      AppFeedback.showSnackBar(
        context,
        AppFeedback.dioErrorMessage(error, fallback: '签到失败，请稍后再试'),
        isError: true,
      );
    } catch (_) {
      if (!mounted) return;
      AppFeedback.showSnackBar(context, '签到失败，请稍后再试', isError: true);
    } finally {
      if (mounted) setState(() => _checkingIn = false);
    }
  }

  void _playAward(CheckInAward award) {
    _awardClock
      ..duration = award.duration
      ..value = 0;
    setState(() {
      _award = award;
      _awardStage = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (AppMotion.reducedMotion(context)) {
        if (award.cards > 0) {
          AppFeedback.success('补签卡 +${award.cards}', context: context);
        }
      } else {
        setState(() => _awardStage = _measureAwardStage());
      }
      _awardClock.forward(from: 0);
    });
  }

  /// 动效层和内容一起滚动，所以开播时量一次位置就够。
  CheckInAwardStage? _measureAwardStage() {
    final content = _contentKey.currentContext!;
    final origin = content.findRenderObject()! as RenderBox;
    Rect rectOf(BuildContext target) {
      final box = target.findRenderObject()! as RenderBox;
      return box.localToGlobal(Offset.zero, ancestor: origin) & box.size;
    }

    final todayKey = ValueKey('check-in-day-${_formatDate(_today)}');
    BuildContext? day;
    void visit(Element element) {
      if (element.widget.key == todayKey) day = element;
      if (day == null) element.visitChildren(visit);
    }

    content.visitChildElements(visit);
    if (day == null) return null;
    final bar = _levelBarKey.currentContext;
    final stats = rectOf(_statsKey.currentContext!);
    return CheckInAwardStage(
      day: rectOf(day!).center,
      bar: bar == null ? null : rectOf(bar),
      // 三格里的最后一格是补签卡，落在数字上。
      cards: Offset(stats.left + stats.width * 5 / 6, stats.top + 25),
    );
  }

  Widget _buildMonthContent() {
    final Widget content;
    final String stateKey;
    if (_loading) {
      stateKey = 'loading';
      content = const SizedBox(
        height: 360,
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (_errorMessage != null) {
      stateKey = 'error';
      content = _CalendarError(
        message: _errorMessage!,
        onRetry: _loadData,
      );
    } else {
      stateKey = 'ready';
      content = CheckInMonthCalendar(
        month: _visibleMonth,
        today: _today,
        records: _records,
        selectedDate: _selectedDate,
        onDayTap: _handleCalendarDayTap,
      );
    }
    final beginX = _monthTransitionDirection == 0
        ? 0.0
        : (_monthTransitionDirection > 0 ? 0.06 : -0.06);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return AppSurfaceFadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(beginX, 0),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(
          key: ValueKey('${_formatMonth(_visibleMonth)}-$stateKey'),
          child: content,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final selection = _selectedDaySelection;
    final selectedDateText = _selectedDate == null
        ? ''
        : '${_selectedDate!.month} 月 ${_selectedDate!.day} 日';
    final blocksAction = selection == _CalendarDaySelection.signed ||
        selection == _CalendarDaySelection.noMakeupCard ||
        selection == _CalendarDaySelection.outsideMonth ||
        selection == _CalendarDaySelection.future;
    final VoidCallback? actionOnPressed;
    if (selection == _CalendarDaySelection.makeup) {
      actionOnPressed = _makingUp || _makeupCards <= 0 ? null : _doMakeup;
    } else if (blocksAction) {
      actionOnPressed = null;
    } else {
      actionOnPressed = _checkedInToday || _checkingIn ? null : _doCheckIn;
    }
    final actionLabel = switch (selection) {
                _CalendarDaySelection.makeup => '使用补签卡补签 $selectedDateText',
                _CalendarDaySelection.signed =>
                  _records[_selectedDate]?.isCompensation == true
                      ? '$selectedDateText已补偿'
                      : '$selectedDateText已签到',
                _CalendarDaySelection.noMakeupCard => '暂无补签卡',
                _CalendarDaySelection.outsideMonth => '非本月日期不可补签',
                _CalendarDaySelection.future => '未来日期不可补签',
                _CalendarDaySelection.today ||
                null =>
                  _checkedInToday ? '今天已签到' : '签到领取 $_nextExp 经验',
              };
    final tokens = AppThemeTokens.of(context);
    final doneToday = _checkedInToday &&
        (selection == null || selection == _CalendarDaySelection.today);
    return Scaffold(
      appBar: FadingAppBar(child: AppBar(
        title: const Text('签到日历'),
      )),
      body: AppRefreshIndicator(
        onRefresh: () => _loadData(
          showLoading: false,
          forceRefresh: true,
        ),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Stack(
                    key: _contentKey,
                    children: [
                    Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _CheckInSummary(
                          checkedInToday: _checkedInToday,
                          streakDays: _streakDays,
                          longestStreak: _longestStreak,
                          monthCount: _records.length,
                          nextExp: _nextExp,
                          makeupCards: _makeupCards,
                          exp: context.select<AuthProvider, int?>(
                              (auth) => auth.user?.exp),
                          animateStreak: _checkingIn || _award != null,
                          award: _award,
                          awardClock: _awardClock,
                          levelBarKey: _levelBarKey,
                          statsKey: _statsKey,
                        ),
                        const SizedBox(height: 14),
                        GestureDetector(
                          key: const ValueKey('check-in-month-swipe-area'),
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragEnd: _handleMonthSwipe,
                          child: AppCardSurface(
                              padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
                              decoration: BoxDecoration(
                                color: AppThemeTokens.of(context).card,
                                borderRadius: BorderRadius.circular(
                                    AppShape.of(context).lg),
                              ),
                              child: Column(
                                children: [
                                  _MonthHeader(
                                    month: _visibleMonth,
                                    canGoNext: !_isCurrentMonth,
                                    onPrevious: () => _changeMonth(-1),
                                    onNext: () => _changeMonth(1),
                                  ),
                                  const SizedBox(height: 10),
                                  _buildMonthContent(),
                                  const SizedBox(height: 16),
                                  _CalendarLegend(
                                      todaySigned:
                                          _records.containsKey(_today)),
                                ],
                              )),
                        ),
                      ],
                    ),
                  ),
                    if (_awardStage case final stage?)
                      Positioned.fill(
                        child: CheckInAwardOverlay(
                          award: _award!,
                          stage: stage,
                          clock: _awardClock,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 648),
              child: PressableScale(
                enabled: actionOnPressed != null,
                child: FilledButton(
                key: const ValueKey('check-in-primary-action'),
                onPressed: actionOnPressed,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: const StadiumBorder(),
                  disabledBackgroundColor:
                      doneToday ? tokens.primaryContainer : null,
                  disabledForegroundColor:
                      doneToday ? tokens.onPrimaryContainer : null,
                  textStyle: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600),
                ),
                child: BusyLabel(
                  label: actionLabel,
                  busy: _checkingIn || _makingUp,
                  done: doneToday,
                ),
              ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckInSummary extends StatelessWidget {
  final bool checkedInToday;
  final int streakDays;
  final int longestStreak;
  final int monthCount;
  final int nextExp;
  final int makeupCards;

  /// 账号的累计经验，没拿到时不显示等级条。
  final int? exp;
  final bool animateStreak;
  final CheckInAward? award;
  final Animation<double> awardClock;
  final Key levelBarKey;
  final Key statsKey;

  const _CheckInSummary({
    required this.checkedInToday,
    required this.streakDays,
    required this.longestStreak,
    required this.monthCount,
    required this.nextExp,
    required this.makeupCards,
    required this.exp,
    required this.animateStreak,
    required this.award,
    required this.awardClock,
    required this.levelBarKey,
    required this.statsKey,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Column(
      children: [
        AppCardSurface(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: BorderRadius.circular(AppShape.of(context).lg),
          ),
          child: Column(children: [
            Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RollingCount(
                    streakDays,
                    animate: animateStreak,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 52,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '天连续签到',
                    style: TextStyle(color: tokens.textSecondary, fontSize: 13),
                  ),
                ],
              ),
              const SizedBox(width: 16),
              Expanded(
                child: CheckInAwardText(
                  award: award,
                  clock: awardClock,
                  child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      checkedInToday ? '今天已完成签到' : '今天还未签到',
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      checkedInToday
                          ? '明天继续可领取 $nextExp 经验'
                          : '签到后可领取 $nextExp 经验',
                      textAlign: TextAlign.end,
                      style:
                          TextStyle(color: tokens.textSecondary, fontSize: 13),
                    ),
                  ],
                ),
                ),
              ),
            ],
            ),
            // 刚签到时账号资料还没刷新，以签到接口返回的为准。
            if (max(exp ?? 0, award?.totalExp ?? 0) case final exp
                when exp > 0) ...[
              const SizedBox(height: 12),
              CheckInLevelBar(
                exp: exp,
                award: award,
                clock: awardClock,
                barKey: levelBarKey,
              ),
            ],
          ]),
        ),
        const SizedBox(height: 14),
        AnimatedBuilder(
          key: statsKey,
          animation: awardClock,
          builder: (context, _) {
            final award = this.award;
            final waiting = award != null &&
                !award.cardsArrived(award.ms(awardClock));
            return StatBand(items: [
              ('本月签到', '$monthCount', null),
              ('最长连续', '$longestStreak', null),
              ('补签卡', '${makeupCards - (waiting ? award.cards : 0)}', null),
            ]);
          },
        ),
        const SizedBox(height: 12),
        Text('通过教务认证后，每连续签到 7 天可得 1 张永久补签卡。帖子首次加精、主题每售出一次也各得 1 张。',
          style: TextStyle(fontSize: 12, height: 1.5, color: tokens.textSecondary)),
      ],
    );
  }
}

class _MonthHeader extends StatelessWidget {
  final DateTime month;
  final bool canGoNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  const _MonthHeader({
    required this.month,
    required this.canGoNext,
    required this.onPrevious,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          tooltip: '上个月',
          onPressed: onPrevious,
          icon: const Icon(AppIcons.back),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            child: Text(
              '${month.year}年${month.month}月',
              key: ValueKey(_formatMonth(month)),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: '下个月',
          onPressed: canGoNext ? onNext : null,
          icon: const Icon(AppIcons.right),
        ),
      ],
    );
  }
}

typedef CheckInCalendarDayTap = void Function(
  DateTime date,
  CheckInDayRecord? record,
);

class CheckInMonthCalendar extends StatelessWidget {
  final DateTime month;
  final DateTime today;
  final Map<DateTime, CheckInDayRecord> records;
  final DateTime? selectedDate;
  final CheckInCalendarDayTap? onDayTap;

  const CheckInMonthCalendar({
    super.key,
    required this.month,
    required this.today,
    required this.records,
    this.selectedDate,
    this.onDayTap,
  });

  @override
  Widget build(BuildContext context) {
    const weekdayLabels = ['日', '一', '二', '三', '四', '五', '六'];
    final firstDay = DateTime(month.year, month.month, 1);
    final leadingEmptyDays = firstDay.weekday % 7;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          Row(
            children: weekdayLabels
                .map(
                  (label) => Expanded(
                    child: Center(
                      child: Text(
                        label,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: 0.88,
            ),
            itemCount: 42,
            itemBuilder: (context, index) {
              final dayNumber = index - leadingEmptyDays + 1;
              if (dayNumber < 1 || dayNumber > daysInMonth) {
                return const SizedBox.shrink();
              }
              final date = DateTime(month.year, month.month, dayNumber);
              final record = records[date];
              return _CalendarDay(
                date: date,
                today: today,
                record: record,
                selected: date == selectedDate,
                onTap: onDayTap == null
                    ? null
                    : (tappedDate) => onDayTap!(tappedDate, record),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _CalendarDay extends StatelessWidget {
  final DateTime date;
  final DateTime today;
  final CheckInDayRecord? record;
  final bool selected;
  final ValueChanged<DateTime>? onTap;

  const _CalendarDay({
    required this.date,
    required this.today,
    required this.record,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isSigned = record != null;
    final isToday = date == today;
    final isFuture = date.isAfter(today);
    final isMissed = date.isBefore(today) && !isSigned;
    final fillColor = !isSigned
        ? Colors.transparent
        : isToday
            ? tokens.primaryFill
            : scheme.primaryContainer;
    final textColor = isSigned
        ? (isToday ? tokens.onPrimaryFill : scheme.onPrimaryContainer)
        : isFuture
            ? tokens.textDisabled
            : isMissed
                ? tokens.textSecondary
                : tokens.textPrimary;
    final isCompensation = record?.isCompensation == true;
    final dateState = isCompensation
        ? '${isToday ? '，今天' : ''}，已补偿'
        : isToday
            ? (isSigned ? '，今天，已签到' : '，今天')
            : isSigned
                ? (record!.isMakeup ? '，已补签' : '，已签到')
                : isMissed
                    ? '，未签到'
                    : '';
    final semanticsState = '$dateState${selected ? '，已选择' : ''}';

    return Semantics(
      label: '${date.month}月${date.day}日$semanticsState',
      button: onTap != null,
      excludeSemantics: true,
      child: Center(
        child: InkResponse(
          radius: 24,
          onTap: onTap == null ? null : () => onTap!(date),
          child: Container(
            key: ValueKey('check-in-day-${_formatDate(date)}'),
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: selected || isToday
                  ? Border.all(
                      color: selected ? tokens.textPrimary : scheme.primary,
                      width: 1.5,
                    )
                  : null,
            ),
            child: Stack(
              // 撑满圆圈，底色才不会缩成数字那么窄。
              fit: StackFit.expand,
              children: [
                // 刚签上的这天，底色从中间填满。
                Positioned.fill(
                  child: SpringPop(
                    active: isSigned,
                    from: 0,
                    milliseconds: 420,
                    bounce: .4,
                    child: DecoratedBox(
                      key: ValueKey('check-in-fill-${_formatDate(date)}'),
                      decoration: BoxDecoration(
                          color: fillColor, shape: BoxShape.circle),
                    ),
                  ),
                ),
                Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${date.day}',
                  style: TextStyle(
                    color: textColor,
                    fontSize: isCompensation ? 13 : 15,
                    height: isCompensation ? 1 : null,
                    fontWeight:
                        isSigned || isToday ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                if (isCompensation)
                  Text('补偿',
                      style:
                          TextStyle(color: textColor, fontSize: 10, height: 1)),
              ],
            ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CalendarLegend extends StatelessWidget {
  const _CalendarLegend({required this.todaySigned});

  final bool todaySigned;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(
      color: AppThemeTokens.of(context).textSecondary,
      fontSize: 13,
    );
    Widget dot(Color fill, Color border) => Container(
          width: 12,
          height: 12,
          margin: const EdgeInsets.only(right: 6),
          decoration: BoxDecoration(
            color: fill,
            shape: BoxShape.circle,
            border: Border.all(color: border),
          ),
        );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        dot(scheme.primaryContainer, scheme.primaryContainer),
        Text('已签到', style: style),
        const SizedBox(width: 18),
        dot(
            todaySigned
                ? AppThemeTokens.of(context).primaryFill
                : Colors.transparent,
            AppThemeTokens.of(context).primaryFill),
        Text('今天', style: style),
      ],
    );
  }
}

class _CalendarError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _CalendarError({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 360,
      child: Center(
        child: AppContentSurface.reading(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              AppIcons.offline,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              size: 34,
            ),
            const SizedBox(height: 10),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(AppIcons.refresh),
              label: const Text('重新加载'),
            ),
          ],
        )),
      ),
    );
  }
}

class CheckInDayRecord {
  final DateTime date;
  final int streakDays;
  final int expEarned;
  final bool isMakeup;
  final bool isCompensation;

  const CheckInDayRecord({
    required this.date,
    required this.streakDays,
    required this.expEarned,
    this.isMakeup = false,
    this.isCompensation = false,
  });

  factory CheckInDayRecord.fromJson(Map<String, dynamic> json) {
    final date = DateTime.parse(json['check_in_date'] as String);
    return CheckInDayRecord(
      date: DateTime(date.year, date.month, date.day),
      streakDays: _readInt(json['streak_days']),
      expEarned: _readInt(json['exp_earned']),
      isMakeup: json['is_makeup'] == true,
      isCompensation: json['is_compensation'] == true,
    );
  }
}

int _readInt(dynamic value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

DateTime? _parseDateOnly(dynamic value) {
  final parsed = DateTime.tryParse(value?.toString() ?? '');
  if (parsed == null) return null;
  return DateTime(parsed.year, parsed.month, parsed.day);
}

bool _sameMonth(DateTime left, DateTime right) {
  return left.year == right.year && left.month == right.month;
}

bool _isMonthAfter(DateTime left, DateTime right) {
  return left.year > right.year ||
      (left.year == right.year && left.month > right.month);
}

String _formatMonth(DateTime value) {
  final month = value.month.toString().padLeft(2, '0');
  return '${value.year}-$month';
}

String _formatDate(DateTime value) {
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  return '${value.year}-$month-$day';
}
