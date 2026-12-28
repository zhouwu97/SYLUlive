library;

/// The overall state of the evaluation batch automation flow.
enum EvaluationAutomationState {
  idle,
  probing,
  filling,
  validating,
  saving,
  waitingForSave,
  switchingNext,
  waitingForForm,
  paused,
  completed,
  incomplete,
  needsVerification,
  stopped,
  failed,
}

/// The status of a single evaluation list item.
enum EvaluationItemStatus {
  pending,
  saved,
  submitted,
  unknown,
}

EvaluationItemStatus parseEvaluationItemStatus(String? s) {
  if (s == null) return EvaluationItemStatus.unknown;
  final lower = s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (lower.isEmpty) return EvaluationItemStatus.unknown;

  final negatedSaved = lower.contains('未保存') ||
      lower.contains('unsaved') ||
      lower.contains('un-saved') ||
      lower.contains('non-saved') ||
      lower.contains('not saved');
  if (negatedSaved) return EvaluationItemStatus.unknown;

  final hasNegatedEval = lower.contains('未评') ||
      lower.contains('待评') ||
      lower.contains('unevaluated') ||
      lower.contains('un-evaluated') ||
      lower.contains('not evaluated');

  final hasSavedWord = lower.contains('已保存') ||
      RegExp(r'(?<![a-z-])saved\b').hasMatch(lower);
  final hasEvaluatedWord = lower.contains('已评') || hasSavedWord;

  final negatedSubmit = lower.contains('未提交') ||
      lower.contains('待提交') ||
      lower.contains('unsubmitted') ||
      lower.contains('un-submitted') ||
      lower.contains('non-submitted') ||
      lower.contains('not submitted');
  final hasSubmittedWord = lower.contains('已提交') ||
      (!negatedSubmit && RegExp(r'(?<![a-z-])submitted\b').hasMatch(lower));

  final hasPendingWord = RegExp(r'(?<![a-z-])pending\b').hasMatch(lower);
  final negatedPending = lower.contains('not pending') ||
      lower.contains('non-pending') ||
      lower.contains('unpending');
  final isPendingCue = hasNegatedEval || (hasPendingWord && !negatedPending);

  // Any conflicting combination (e.g. "未评 / 已评" or "未评 / 已提交") fails closed as unknown.
  if (isPendingCue && (hasEvaluatedWord || hasSubmittedWord)) {
    return EvaluationItemStatus.unknown;
  }
  if (negatedSubmit) {
    return hasEvaluatedWord
        ? EvaluationItemStatus.saved
        : EvaluationItemStatus.unknown;
  }
  if (hasSubmittedWord) {
    return EvaluationItemStatus.submitted;
  }
  if (hasEvaluatedWord) {
    return EvaluationItemStatus.saved;
  }
  if (isPendingCue) {
    return EvaluationItemStatus.pending;
  }
  return EvaluationItemStatus.unknown;
}

/// Represents a row in the official evaluation jqGrid table.
class EvaluationListItem {
  final String safeId;
  final String rowId;
  final String fingerprint;
  final bool selected;
  final EvaluationItemStatus status;
  final int? page;

  const EvaluationListItem({
    required this.safeId,
    required this.rowId,
    required this.fingerprint,
    required this.selected,
    required this.status,
    required this.page,
  });

  factory EvaluationListItem.fromJson(Map<String, dynamic> json) {
    return EvaluationListItem(
      safeId: json['safeId']?.toString() ?? '',
      rowId: json['rowId']?.toString() ?? '',
      fingerprint: json['fingerprint']?.toString() ?? '',
      selected: json['selected'] == true,
      status: parseEvaluationItemStatus(json['status']?.toString()),
      page: (json['page'] as num?)?.toInt(),
    );
  }
}

/// Concrete record of a course saved during this session and awaiting explicit submit authorization.
class EvaluationSavedCourse {
  final String rowId;
  final String fingerprint;
  final String label;
  final String summary;
  final String formDigest;

  const EvaluationSavedCourse({
    required this.rowId,
    required this.fingerprint,
    required this.label,
    required this.summary,
    required this.formDigest,
  });
}

/// Read-only summary of the currently open evaluation form.
class EvaluationFormSummary {
  final String rowId;
  final String fingerprint;
  final int matchCount;
  final int radioTotalGroups;
  final int radioCheckedGroups;
  final int scoreInputCount;
  final int scoreInputFilledCount;
  final int commentCount;
  final int filledCommentCount;
  final List<String> unknownControls;
  final List<String> requiredEmptyComments;
  final String formDigest;
  final String summaryText;
  final String? error;

  const EvaluationFormSummary({
    this.rowId = '',
    this.fingerprint = '',
    this.matchCount = 0,
    this.radioTotalGroups = 0,
    this.radioCheckedGroups = 0,
    this.scoreInputCount = 0,
    this.scoreInputFilledCount = 0,
    this.commentCount = 0,
    this.filledCommentCount = 0,
    this.unknownControls = const [],
    this.requiredEmptyComments = const [],
    this.formDigest = '',
    this.summaryText = '',
    this.error,
  });

  factory EvaluationFormSummary.fromJson(Map<String, dynamic> json) {
    List<String> stringList(dynamic src) =>
        src is List ? src.map((e) => e.toString()).toList() : const [];

    return EvaluationFormSummary(
      rowId: json['rowId']?.toString() ?? '',
      fingerprint: json['fingerprint']?.toString() ?? '',
      matchCount: (json['matchCount'] as num?)?.toInt() ?? 0,
      radioTotalGroups: (json['radioTotalGroups'] as num?)?.toInt() ?? 0,
      radioCheckedGroups: (json['radioCheckedGroups'] as num?)?.toInt() ?? 0,
      scoreInputCount: (json['scoreInputCount'] as num?)?.toInt() ?? 0,
      scoreInputFilledCount:
          (json['scoreInputFilledCount'] as num?)?.toInt() ?? 0,
      commentCount: (json['commentCount'] as num?)?.toInt() ?? 0,
      filledCommentCount: (json['filledCommentCount'] as num?)?.toInt() ?? 0,
      unknownControls: stringList(json['unknownControls']),
      requiredEmptyComments: stringList(json['requiredEmptyComments']),
      formDigest: json['formDigest']?.toString() ?? '',
      summaryText: json['summaryText']?.toString() ?? '',
      error: json['error']?.toString(),
    );
  }

  bool get hasBlockingIssues =>
      unknownControls.isNotEmpty || requiredEmptyComments.isNotEmpty;

  bool get allCompleted {
    final hasAny = radioTotalGroups > 0 || scoreInputCount > 0;
    if (!hasAny || hasBlockingIssues) return false;
    return radioCheckedGroups >= radioTotalGroups &&
        scoreInputFilledCount >= scoreInputCount;
  }
}

/// Snapshot of the automation process at any given moment.
class EvaluationAutomationProgress {
  final EvaluationAutomationState state;
  final int completedCount;
  final int? totalCount;
  final int uncertainCount;
  final String? currentItemLabel;
  final String? message;
  final bool pauseRequested;
  final String? error;
  final List<String> detailLines;

  const EvaluationAutomationProgress({
    this.state = EvaluationAutomationState.idle,
    this.completedCount = 0,
    this.totalCount,
    this.uncertainCount = 0,
    this.currentItemLabel,
    this.message,
    this.pauseRequested = false,
    this.error,
    this.detailLines = const [],
  });

  EvaluationAutomationProgress copyWith({
    EvaluationAutomationState? state,
    int? completedCount,
    int? totalCount,
    int? uncertainCount,
    String? currentItemLabel,
    String? message,
    bool? pauseRequested,
    String? error,
    bool clearError = false,
    List<String>? detailLines,
  }) {
    return EvaluationAutomationProgress(
      state: state ?? this.state,
      completedCount: completedCount ?? this.completedCount,
      totalCount: totalCount ?? this.totalCount,
      uncertainCount: uncertainCount ?? this.uncertainCount,
      currentItemLabel: currentItemLabel ?? this.currentItemLabel,
      message: message ?? this.message,
      pauseRequested: pauseRequested ?? this.pauseRequested,
      error: clearError ? null : (error ?? this.error),
      detailLines: detailLines ?? this.detailLines,
    );
  }
}

/// Read-only snapshot bound to a specific target row before/after save or submit.
class EvaluationSaveSnapshot {
  final String rowId;
  final String currentFingerprint;
  final int matchCount;
  final String? rowStatus;
  final String formDigest;
  final String? error;

  const EvaluationSaveSnapshot({
    this.rowId = '',
    required this.currentFingerprint,
    this.matchCount = 0,
    this.rowStatus,
    this.formDigest = '',
    this.error,
  });

  EvaluationItemStatus get parsedStatus => parseEvaluationItemStatus(rowStatus);

  factory EvaluationSaveSnapshot.fromJson(Map<String, dynamic> json) {
    final fp = json['fingerprint']?.toString() ?? '';
    return EvaluationSaveSnapshot(
      rowId: json['rowId']?.toString() ?? '',
      currentFingerprint: fp,
      matchCount: (json['matchCount'] as num?)?.toInt() ?? 0,
      rowStatus: json['rowStatus']?.toString(),
      formDigest: json['formDigest']?.toString() ?? '',
      error: json['error']?.toString(),
    );
  }
}

enum EvaluationNextItemStatus {
  found,
  exhausted,
  cancelled,
  incomplete,
  failed,
}

class EvaluationNextItemResult {
  final EvaluationNextItemStatus status;
  final EvaluationListItem? item;
  final String? reason;

  const EvaluationNextItemResult._(this.status, {this.item, this.reason});

  factory EvaluationNextItemResult.found(EvaluationListItem item) =>
      EvaluationNextItemResult._(EvaluationNextItemStatus.found, item: item);

  const EvaluationNextItemResult.exhausted()
      : this._(EvaluationNextItemStatus.exhausted);

  const EvaluationNextItemResult.cancelled()
      : this._(EvaluationNextItemStatus.cancelled);

  factory EvaluationNextItemResult.incomplete(String reason) =>
      EvaluationNextItemResult._(EvaluationNextItemStatus.incomplete,
          reason: reason);

  factory EvaluationNextItemResult.failed(String reason) =>
      EvaluationNextItemResult._(EvaluationNextItemStatus.failed,
          reason: reason);
}
