import 'package:shenliyuan/theme/app_theme_tokens.dart';
import '../widgets/glass_capsule.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'dart:convert';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../providers/edu_provider.dart';
import '../services/publish_session_scope.dart';
import '../features/physical/physical_data_sync_service.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../widgets/app_page_background.dart';
import '../providers/theme_provider.dart';
import '../theme/app_colors.dart';
import '../features/campus_data/storage/physical_cache_store.dart';
import '../features/physical/physical_percentile_models.dart';
import '../features/physical/physical_percentile_service.dart';
import '../utils/sign_utils.dart';
import '../utils/app_feedback.dart';
import '../widgets/glass_container.dart';
import '../services/physical_credential_store.dart';
import 'physical_percentile_report_screen.dart';
import '../widgets/app_card.dart';
import '../widgets/fading_app_bar.dart';

class PhysicalTestPage extends StatefulWidget {
  final String appUserId;
  final String username;
  final String password;
  final Dio? dio;
  final PhysicalCredentialStore? credentialStore;
  final PhysicalCacheStore? cacheStore;

  const PhysicalTestPage({
    super.key,
    required this.appUserId,
    required this.username,
    required this.password,
    this.dio,
    this.credentialStore,
    this.cacheStore,
  });

  @override
  State<PhysicalTestPage> createState() => _PhysicalTestPageState();
}

class _PhysicalTestPageState extends State<PhysicalTestPage> {
  static const String _baseUrl = 'http://47.92.231.221';
  late final PhysicalCredentialStore _credentialStore =
      widget.credentialStore ?? PhysicalCredentialStore();
  late final PublishSessionScope _session;
  bool _initializing = false;
  late final PhysicalCacheStore _cacheStore;

  static const _headers = {
    'X-Requested-With': 'com.wisedu.cpdaily',
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 12; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/120.0.6099.43 Mobile Safari/537.36',
    'Content-Type': 'application/json;charset=UTF-8',
  };

  late final Dio _dio;

  bool _loggingIn = true;
  bool _passwordSaveFailed = false;
  bool _loadingYear = false;
  String? _errorMessage;
  String? _userId;
  String? _token;
  PhysicalGender _studentGender = PhysicalGender.unknown;
  String _currentYear = '';
  late final List<String> _availableYears;

  // year → {total_grade, total_score, scores[]}
  final Map<String, _YearData> _yearData = {};

  String _testCode = '';
  int _displayMode = 0; // 0: 成绩, 1: 得分, 2: 评级

  @override
  void initState() {
    super.initState();
    final auth = context.read<AuthProvider>();
    _session = PublishSessionScope(
        accountId: auth.user!.id,
        accountSessionEpoch: auth.accountSessionEpoch);
    _cacheStore = widget.cacheStore ??
        PhysicalCacheStore(
          appUserId: widget.appUserId,
          sourceAccountId: widget.username,
        );
    // 动态生成可用年份列表：当年份优先，递减
    final now = DateTime.now();
    final currentYear = now.month >= 9 ? now.year + 1 : now.year;
    _availableYears = List.generate(4, (i) => (currentYear - i).toString());

    _dio = widget.dio ??
        Dio(
          BaseOptions(
            baseUrl: _baseUrl,
            headers: _headers,
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 15),
          ),
        );
    if (widget.dio == null) _dio.interceptors.add(CookieManager(CookieJar()));
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  bool get _isCurrent {
    if (!mounted) return false;
    final auth = context.read<AuthProvider>();
    final studentId = context.read<EduProvider?>()?.studentId.trim() ?? '';
    return auth.isLoggedIn &&
        auth.user?.id.toString() == widget.appUserId &&
        _session.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch) &&
        (studentId.isEmpty ? auth.user?.studentId : studentId) ==
            widget.username;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    context.watch<AuthProvider>();
    context.watch<EduProvider?>();
    if (!_isCurrent) {
      _yearData.clear();
      _testCode = '';
      _userId = null;
      _token = null;
      _loggingIn = false;
      _errorMessage = '账号已切换，请返回重新打开体测';
    }
  }

  @override
  void dispose() {
    if (widget.dio == null) _dio.close(force: true);
    super.dispose();
  }

  void _debugLog(String message) {
    if (kDebugMode) {
      debugPrint(message);
    }
  }

  Future<void> _init() async {
    if (_initializing || !_isCurrent) return;
    _initializing = true;
    setState(() {
      _loggingIn = true;
      _errorMessage = null;
      _passwordSaveFailed = false;
    });
    try {
      final ok = await _login();
      if (!ok) {
        if (mounted) setState(() => _loggingIn = false);
        return;
      }
      if (!_isCurrent) return;
      setState(() => _loggingIn = false);

      // 获取学生信息（含 testCode 二维码内容）
      await _fetchStudentInfo();
      if (!_isCurrent) return;

      // 尝试从本地缓存加载已有的年份数据
      await _loadCached();
      if (!_isCurrent) return;
      // 自动选中最新有数据的年份：优先当前学年，无数据则取最近有缓存的
      final now = DateTime.now();
      final academicYear = now.month >= 9 ? now.year + 1 : now.year;
      final currentYearStr = academicYear.toString();
      // 服务端的 school_date 可能返回旧年份，不要直接信任
      if (mounted) {
        setState(() {
          _currentYear = _yearData[currentYearStr] != null
              ? currentYearStr // 当前学年有数据，优先用
              : _availableYears.firstWhere(
                  (y) => _yearData[y] != null,
                  orElse: () => currentYearStr, // 都没数据，用当前学年
                );
        });
      }

      await _fetchYear(_currentYear);
    } finally {
      _initializing = false;
    }
  }

  Future<void> _loadCached() async {
    await _cacheStore.discardUnownedLegacy(_availableYears);
    for (final year in _availableYears) {
      final map = await _cacheStore.readYear(year);
      if (!_isCurrent) return;
      if (map != null) {
        try {
          _yearData[year] = _YearData(
            totalGrade: map['total_grade'] ?? '',
            totalScore: (map['total_score'] ?? 0).toDouble(),
            scores: (map['scores'] as List?)
                    ?.map(
                      (e) => _GymScoreItem.fromJson(e as Map<String, dynamic>),
                    )
                    .toList() ??
                [],
          );
        } catch (_) {}
      }
    }
  }

  Future<void> _saveCache(String year, _YearData data) async {
    await _cacheStore.writeYear(year, {
      'fetched_at': DateTime.now().toUtc().toIso8601String(),
      'total_grade': data.totalGrade,
      'total_score': data.totalScore,
      'scores': data.scores.map((s) {
        return {
          'sub_name': s.subName,
          'result': s.result,
          'grade': s.grade,
          'score': s.score,
        };
      }).toList(),
    });
  }

  Future<bool> _login() async {
    try {
      final login = await PhysicalDataSyncService(dio: _dio)
          .login(widget.username, widget.password);
      if (!_isCurrent) return false;
      _userId = login.userId;
      _token = login.token;
      _currentYear = login.schoolYear ?? '';
    } on PhysicalLoginException catch (error) {
      if (_isCurrent) setState(() => _errorMessage = error.message);
      return false;
    } on DioException {
      if (_isCurrent) {
        setState(() => _errorMessage = '体测服务连接失败或响应超时，请检查网络后重试');
      }
      return false;
    } catch (_) {
      if (_isCurrent) {
        setState(() => _errorMessage = '体测登录未完成，请稍后重试');
      }
      return false;
    }
    // 登录结果与本机保存分开处理，存储失败不能抹掉已建立的会话。
    try {
      await _credentialStore.write(widget.username, widget.password);
    } catch (_) {
      if (mounted && _isCurrent) {
        _passwordSaveFailed = true;
        AppFeedback.showSnackBar(context, '登录成功，但密码未能安全保存，请稍后重试');
      }
    }
    return _isCurrent;
  }

  /// 获取学生信息（含 testCode 作为二维码内容）
  Future<void> _fetchStudentInfo() async {
    if (!_isCurrent || _userId == null) return;
    final bodyData = <String, dynamic>{'userId': _userId};
    bodyData['sign'] = SignUtils.generateSign(bodyData);
    try {
      final resp = await _dio.post(
        '/service/sysUser/mobile/findStudent',
        data: bodyData,
        options: Options(
          headers: {
            'Authorization': _token ?? _userId!,
            'Cookie': 'userid=$_userId',
          },
        ),
      );
      if (!_isCurrent) return;
      if (resp.statusCode == 200 && resp.data is Map) {
        final data = resp.data['data'];
        if (data is Map) {
          if (data['testCode'] != null) {
            _testCode = data['testCode'].toString();
            _debugLog('获取到 testCode: <redacted>, length=${_testCode.length}');
          }
          for (final key in ['sex', 'gender', 'xb', 'studentSex', 'userSex']) {
            final parsed = PhysicalPercentileService.parseGender(data[key]);
            if (parsed != PhysicalGender.unknown) {
              _studentGender = parsed;
              break;
            }
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _fetchYear(String year) async {
    if (!_isCurrent || _userId == null) {
      _debugLog('获取成绩失败: _userId 为空！');
      return;
    }
    if (mounted) setState(() => _loadingYear = true);

    // _token 登录返回已是 "userId:hash" 格式，直接用
    final authValue = _token ?? _userId!;
    final bodyData = <String, dynamic>{'user_id': _userId, 'school_year': year};
    bodyData['sign'] = SignUtils.generateSign(bodyData);

    _debugLog('--- [体测成绩查询] 请求开始 ---');
    _debugLog('URL: $_baseUrl/service/mobile/gymResult/selectUserPlanScore');
    _debugLog('Headers Authorization: <redacted>, length=${authValue.length}');
    _debugLog('Payload keys: ${bodyData.keys.toList()}, schoolYear=$year');

    try {
      final resp = await _dio.post(
        '/service/mobile/gymResult/selectUserPlanScore',
        data: bodyData,
        options: Options(
          headers: {'Authorization': authValue, 'Cookie': 'userid=$_userId'},
        ),
      );
      final bodyText = resp.data?.toString() ?? '';
      _debugLog('Status Code: ${resp.statusCode}');
      _debugLog('Response bodyLength: ${bodyText.length}');

      if (!_isCurrent) return;
      if (resp.statusCode == 200) {
        var data = resp.data;
        if (data is String) {
          try {
            data = jsonDecode(data);
          } catch (_) {}
        }
        if (data is Map && data['data'] is Map) {
          final inner = data['data'] as Map;
          final totalGrade = inner['total_grade']?.toString() ?? '';
          final totalScore = (inner['total_score'] ?? 0).toDouble();
          final list = inner['data_arr'];
          final scores = (list is List)
              ? list
                  .map(
                    (e) => _GymScoreItem.fromJson(e as Map<String, dynamic>),
                  )
                  .toList()
              : <_GymScoreItem>[];

          _debugLog('成功解析到成绩数据，长度: ${scores.length}');

          final yearData = _YearData(
            totalGrade: totalGrade,
            totalScore: totalScore,
            scores: scores,
          );
          _yearData[year] = yearData;
          await _saveCache(year, yearData);
          if (mounted && _isCurrent && !_passwordSaveFailed) {
            AppFeedback.showSnackBar(context, '成绩已更新');
          }
        } else {
          _debugLog('成绩查询返回的不是预期的 Map 或 data 字段不是 Map');
        }
      }
    } catch (e, st) {
      _debugLog('获取成绩失败，发生异常: ${e.runtimeType}');
      if (kDebugMode) debugPrintStack(stackTrace: st);
    }
    if (mounted) setState(() => _loadingYear = false);
  }

  @override
  Widget build(BuildContext context) =>
      AppPageBackground(builder: _buildPageWithBackground);

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: AppPageBackground.color(
          context, isDark ? const Color(0xFF14161A) : kCleanBackgroundLight),
      appBar: FadingAppBar(child: AppBar(
        title: const Text('体测成绩查询'),
        backgroundColor: AppPageBackground.color(
            context, isDark ? const Color(0xFF14161A) : kCleanBackgroundLight),
        elevation: 0,
        actions: [
          GlassCapsuleActions(children: [
            IconButton(
              icon: _loadingYear
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
              onPressed: _loggingIn || _loadingYear
                  ? null
                  : _errorMessage != null
                      ? _init
                      : () => _fetchYear(_currentYear),
              tooltip: '刷新当前学年',
            ),
          ]),
        ],
      )),
      body: _loggingIn ? _buildLoading() : _buildContent(isDark),
    );
  }

  Widget _buildLoading() {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('正在登录…'),
        ],
      ),
    );
  }

  Widget _buildContent(bool isDark) {
    if (_errorMessage != null) return _buildError(isDark);

    final data = _yearData[_currentYear];
    final scores = data?.scores ?? [];

    return Column(
      children: [
        _buildYearSelector(isDark),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              children: [
                _buildQrSection(isDark),
                const SizedBox(height: 16),
                if (data != null) ...[
                  _buildSummaryCard(data, isDark),
                  const SizedBox(height: 12),
                  _buildPercentileReportButton(data.scores, isDark),
                  const SizedBox(height: 16),
                ],
                if (scores.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 12, top: 8),
                    child: Row(
                      children: [
                        const Text(
                          '成绩明细',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Spacer(),
                        _buildDisplayModeSelector(isDark),
                      ],
                    ),
                  ),
                  _buildScoreListCard(scores, isDark, _displayMode),
                ] else if (data != null)
                  Padding(
                    padding: const EdgeInsets.all(40),
                    child: Text(
                      '暂无成绩数据',
                      style: TextStyle(
                        color: AppThemeTokens.of(context).textSecondary,
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.all(40),
                    child: Text(
                      '选择学年查看成绩',
                      style: TextStyle(
                        color: AppThemeTokens.of(context).textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildYearSelector(bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
      child: Row(
        children: [
          const Text('学年',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
          const Spacer(),
          GestureDetector(
            onTap: () {
              showAppModalBottomSheet(
                context: context,
                backgroundColor: isDark ? Colors.grey[900] : Colors.white,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                ),
                builder: (context) {
                  return SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Padding(
                          padding: EdgeInsets.all(16.0),
                          child: Text('选择学年',
                              style: TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold)),
                        ),
                        ..._availableYears.map((y) => ListTile(
                              title: Text(_academicYearLabel(y),
                                  textAlign: TextAlign.center),
                              trailing: _currentYear == y
                                  ? Icon(Icons.check,
                                      color:
                                          Theme.of(context).colorScheme.primary)
                                  : const SizedBox(width: 24),
                              onTap: () {
                                Navigator.pop(context);
                                if (mounted) setState(() => _currentYear = y);
                                if (_yearData[y] == null) {
                                  _fetchYear(y);
                                }
                              },
                            )),
                      ],
                    ),
                  );
                },
              );
            },
            child: Row(
              children: [
                Text(
                  _academicYearLabel(_currentYear),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.keyboard_arrow_down, size: 20),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showPhysicalQrDialog(BuildContext context, bool isDark) async {
    await showAppDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (dialogContext) {
        final screenWidth = MediaQuery.sizeOf(dialogContext).width;
        final dialogWidth = (screenWidth * 0.84).clamp(300.0, 360.0);
        final qrSize = (dialogWidth - 72).clamp(220.0, 260.0);

        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 24),
          backgroundColor: Colors.transparent,
          elevation: 0,
          child: AppCardSurface(
            width: dialogWidth,
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 22),
            decoration: BoxDecoration(
              color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.16),
                  blurRadius: 30,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const SizedBox(width: 36),
                    Expanded(
                      child: Text(
                        '体测身份码',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? AppColors.textPrimaryDark
                              : AppColors.textPrimaryLight,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 36,
                      height: 36,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 21,
                          color: isDark
                              ? AppColors.textSecondaryDark
                              : AppColors.textSecondaryLight,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Container(
                  width: qrSize,
                  height: qrSize,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: QrImageView(
                    data: _testCode.isNotEmpty ? _testCode : widget.username,
                    version: QrVersions.auto,
                    size: qrSize,
                    backgroundColor: Colors.white,
                    eyeStyle: const QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: AppColors.brandPrimary,
                    ),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Color(0xFF1A1A2E),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  '扫码进行体测身份核验',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: isDark
                        ? AppColors.textPrimaryDark
                        : AppColors.textPrimaryLight,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  '学号：${widget.username}',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? AppColors.textSecondaryDark
                        : AppColors.textSecondaryLight,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildQrSection(bool isDark) {
    return GestureDetector(
      onTap: () => _showPhysicalQrDialog(context, isDark),
      child: GlassContainer(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        borderRadius: 16,
        child: Row(
          children: [
            Icon(Icons.qr_code_2,
                size: 20, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 10),
            const Text(
              '体测身份码',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const Spacer(),
            Text(
              '查看',
              style: TextStyle(
                fontSize: 13,
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.chevron_right_rounded,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryCard(_YearData data, bool isDark) {
    final gradeColor =
        AppColors.gradeStatusColor(data.totalGrade, isDark: isDark);
    final gradeBg =
        AppColors.gradeStatusSurface(data.totalGrade, isDark: isDark);

    return GlassContainer(
      padding: const EdgeInsets.all(16),
      borderRadius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '体测总评',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              if (data.totalGrade.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: gradeBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    data.totalGrade,
                    style: TextStyle(
                      color: gradeColor,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${data.totalScore} 分',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: isDark
                  ? AppColors.textPrimaryDark
                  : AppColors.textPrimaryLight,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                '当前采用：${_currentYear.isNotEmpty ? _currentYear : ""}年体测标准',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark
                      ? AppColors.textSecondaryDark
                      : AppColors.textSecondaryLight,
                ),
              ),
              const Spacer(),
              Text(
                '评分标准',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPercentileReportButton(List<_GymScoreItem> scores, bool isDark) {
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: ElevatedButton.icon(
        onPressed: scores.isEmpty ? null : () => _openPercentileReport(scores),
        icon: const Icon(Icons.trending_up_rounded, size: 20),
        label: const Text(
          '查看超越了多少大学生',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        style: ElevatedButton.styleFrom(
          elevation: 0,
          backgroundColor: AppColors.brandPrimary,
          disabledBackgroundColor:
              isDark ? Colors.white10 : const Color(0xFFE1E5EE),
          foregroundColor: Colors.white,
          disabledForegroundColor:
              isDark ? Colors.white38 : const Color(0xFF98A1B2),
        ),
      ),
    );
  }

  void _openPercentileReport(List<_GymScoreItem> scores) {
    final rawScores = scores
        .map(
          (score) => PhysicalRawScore(
            name: score.subName,
            result: score.result,
          ),
        )
        .toList(growable: false);
    final normalized =
        PhysicalPercentileService.normalizeStudentResults(rawScores);
    final inferredGender = _studentGender == PhysicalGender.unknown
        ? PhysicalPercentileService.inferGenderFromMetricIds(
            normalized.map((result) => result.metricId),
          )
        : _studentGender;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PhysicalPercentileReportScreen(
          scores: rawScores,
          gender: inferredGender,
        ),
      ),
    );
  }

  Widget _buildDisplayModeSelector(bool isDark) {
    return GestureDetector(
      onTap: () => setState(() => _displayMode = _displayMode == 0 ? 1 : 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color:
              isDark ? AppColors.surfaceMutedDark : AppColors.surfaceMutedLight,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _displayMode == 0 ? '得分' : '评级',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.swap_horiz_rounded,
              size: 16,
              color: isDark
                  ? AppColors.textSecondaryDark
                  : AppColors.textSecondaryLight,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScoreListCard(
      List<_GymScoreItem> scores, bool isDark, int displayMode) {
    return AppCardSurface(
      decoration: BoxDecoration(
        color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: scores.asMap().entries.map((entry) {
          final index = entry.key;
          final item = entry.value;

          final Color gradeColor;
          final Color gradeBg;
          if (displayMode == 0) {
            gradeColor = AppColors.scoreColor(item.score, isDark: isDark);
            gradeBg = AppColors.scoreSurface(item.score, isDark: isDark);
          } else {
            gradeColor = AppColors.gradeStatusColor(item.grade, isDark: isDark);
            gradeBg = AppColors.gradeStatusSurface(item.grade, isDark: isDark);
          }

          Widget rightWidget;
          if (displayMode == 0) {
            rightWidget = Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: gradeBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '${item.score}分',
                style: TextStyle(
                  color: gradeColor,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            );
          } else {
            rightWidget = Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: gradeBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                item.statusLabel,
                style: TextStyle(
                  color: gradeColor,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            );
          }

          final w = item.standardWeight;

          return Column(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Text(
                            item.subName,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: isDark
                                  ? AppColors.textPrimaryDark
                                  : AppColors.textPrimaryLight,
                            ),
                          ),
                          if (w.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Text(
                              '· $w%',
                              style: TextStyle(
                                fontSize: 11,
                                color: isDark
                                    ? AppColors.iconMutedDark
                                    : AppColors.textMutedLight,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Text(
                      item.result,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? AppColors.textPrimaryDark
                            : AppColors.textPrimaryLight,
                      ),
                    ),
                    const SizedBox(width: 18),
                    SizedBox(
                      width: 64,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: rightWidget,
                      ),
                    ),
                  ],
                ),
              ),
              if (index < scores.length - 1)
                const AppCardDivider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                ),
            ],
          );
        }).toList(),
      ),
    );
  }

  Widget _buildError(bool isDark) {
    return Center(
      child: AppContentSurface.card(
          child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 48,
              color: AppThemeTokens.of(context).textTertiary,
            ),
            const SizedBox(height: 16),
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppThemeTokens.of(context).textSecondary,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _isCurrent ? _init : null,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.brandPrimary,
                foregroundColor: Colors.white,
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('返回修改密码'),
            ),
          ],
        ),
      )),
    );
  }
}

class _YearData {
  final List<_GymScoreItem> scores;
  final String totalGrade;
  final double totalScore;

  const _YearData({
    this.scores = const [],
    this.totalGrade = '',
    this.totalScore = 0,
  });
}

class _GymScoreItem {
  final String subName;
  final String result;
  final String grade;
  final int score;
  final String weight;

  const _GymScoreItem({
    required this.subName,
    required this.result,
    required this.grade,
    this.score = 0,
    this.weight = '',
  });

  String get standardWeight {
    if (weight.isNotEmpty) return weight;
    if (subName.contains('BMI') || subName.contains('体重指数')) return '15';
    if (subName.contains('肺活量')) return '15';
    if (subName.contains('50')) return '20';
    if (subName.contains('前屈')) return '10';
    if (subName.contains('跳远')) return '10';
    if (subName.contains('引体') || subName.contains('仰卧')) return '10';
    if (subName.contains('1000') || subName.contains('800')) return '20';
    return '';
  }

  factory _GymScoreItem.fromJson(Map<String, dynamic> json) {
    String name = (json['sub_name'] ?? '').toString();
    if (name == '1000') name = '1000 米跑';
    if (name == '800') name = '800 米跑';
    if (name.contains('50米跑')) name = name.replaceAll('50米跑', '50 米跑');

    String rawResult = '${json['result'] ?? ''} ${json['unit'] ?? ''}'.trim();
    rawResult = rawResult.replaceAll('ml', 'mL');
    rawResult = rawResult.replaceAll('times', '次');
    rawResult = rawResult.replaceAll(' min', ' 分钟');

    rawResult = rawResult.replaceAll(RegExp(r"m's['" '"' r"]*"), "");
    if (rawResult.contains("'") || rawResult.contains('"')) {
      rawResult = rawResult
          .replaceAll("''", "″")
          .replaceAll("'", "′")
          .replaceAll("\"", "″");
    }
    rawResult = rawResult.trim();

    String w = (json['weight'] ?? json['percent'] ?? '').toString();
    w = w.replaceAll('%', '');

    return _GymScoreItem(
      subName: name,
      result: rawResult,
      grade: (json['grade'] ?? '').toString(),
      score: int.tryParse(json['score']?.toString() ?? '') ?? 0,
      weight: w,
    );
  }

  String get statusLabel => grade.isNotEmpty ? grade : '--';
}

/// 学年区间展示：'2025' → '2025—2026'。
///
/// 学年串来自教务或本地存储，可能是空串、'2023-2024' 或 '上午' 这类脏数据；
/// 这里统一退化展示，而不是在 build 期间抛 FormatException。
String _academicYearLabel(String year) {
  final trimmed = year.trim();
  if (trimmed.isEmpty) return '...—...';
  final parsed = int.tryParse(trimmed);
  if (parsed == null) return trimmed;
  return '$trimmed—${parsed + 1}';
}
