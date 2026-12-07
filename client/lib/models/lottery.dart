import 'user.dart';

class LotteryEvent {
  static const int statusOngoing = 0;
  static const int statusDrawn = 1;
  static const int statusNoWinner = 2;
  static const int statusCancelled = 3;
  static const int minWinnerCount = 1;
  static const int maxWinnerCount = 10;

  final int id;
  final String title;
  final String description;
  final String prizeName;

  /// 奖品图的 /uploads/ 路径；空串表示未上传。
  final String prizeImage;
  final int winnerCount;
  final DateTime drawTime;
  final int status; // 0: 进行中, 1: 已开奖, 2: 已流拍, 3: 已取消
  final int? winnerId;
  final List<int> winnerIds;
  final DateTime? drawnAt;
  final String drawMode;
  final User? winner;
  final List<User> winners;
  final int participantCount;
  final bool joined;

  LotteryEvent({
    required this.id,
    required this.title,
    required this.description,
    required this.prizeName,
    this.prizeImage = '',
    this.winnerCount = minWinnerCount,
    required this.drawTime,
    required this.status,
    this.winnerId,
    this.winnerIds = const [],
    this.drawnAt,
    this.drawMode = '',
    this.winner,
    this.winners = const [],
    this.participantCount = 0,
    this.joined = false,
  });

  bool get isOngoing => status == statusOngoing;
  bool get isDrawn => status == statusDrawn;
  bool get isNoWinner => status == statusNoWinner;
  bool get isCancelled => status == statusCancelled;

  /// 中奖者总人数（含已注销用户）。
  int get drawnWinnerTotal {
    if (winnerIds.isNotEmpty) return winnerIds.length;
    if (winners.isNotEmpty) return winners.length;
    return winnerId != null || winner != null ? 1 : 0;
  }

  /// 已注销的中奖人数。
  int get deletedWinnerCount {
    final diff = drawnWinnerTotal - winners.length;
    return diff > 0 ? diff : 0;
  }

  bool isWinnerUser(int? userId) {
    if (userId == null) return false;
    if (winnerIds.contains(userId)) return true;
    return winnerId != null && winnerId == userId;
  }

  String get winnerSummaryText {
    if (!isDrawn) return statusLabel;
    final names = [for (final u in winners) u.nickname];
    final deleted = deletedWinnerCount;
    if (deleted > 0) {
      names.add(deleted == 1 ? '已注销用户' : '已注销用户×$deleted');
    }
    if (names.isEmpty) return '暂无中奖者';
    return names.join('、');
  }

  String get statusLabel {
    switch (status) {
      case statusOngoing:
        return '进行中';
      case statusDrawn:
        return '已开奖';
      case statusNoWinner:
        return '已流拍';
      case statusCancelled:
        return '已取消';
      default:
        return '已结束';
    }
  }

  factory LotteryEvent.fromJson(Map<String, dynamic> json) {
    final drawnAtRaw = json['drawn_at']?.toString();
    final rawWinnerCount = (json['winner_count'] as num?)?.toInt() ?? 1;
    final normalizedWinnerCount =
        rawWinnerCount.clamp(minWinnerCount, maxWinnerCount);
    final singleWinner = json['winner'] is Map
        ? User.fromJson(Map<String, dynamic>.from(json['winner'] as Map))
        : null;
    final singleWinnerId = (json['winner_id'] as num?)?.toInt();

    final parsedWinners = json['winners'] is List
        ? (json['winners'] as List)
            .whereType<Map>()
            .map((item) => User.fromJson(Map<String, dynamic>.from(item)))
            .toList()
        : singleWinner != null
            ? <User>[singleWinner]
            : const <User>[];

    final parsedWinnerIds = json['winner_ids'] is List
        ? (json['winner_ids'] as List)
            .whereType<num>()
            .map((n) => n.toInt())
            .toList()
        : parsedWinners.isNotEmpty
            ? [for (final u in parsedWinners) u.id]
            : singleWinnerId != null
                ? <int>[singleWinnerId]
                : const <int>[];

    return LotteryEvent(
      id: (json['id'] as num?)?.toInt() ?? 0,
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      prizeName: json['prize_name']?.toString() ?? '',
      prizeImage: json['prize_image']?.toString() ?? '',
      winnerCount: normalizedWinnerCount,
      drawTime:
          DateTime.tryParse(json['draw_time']?.toString() ?? '') ?? DateTime.now(),
      status: (json['status'] as num?)?.toInt() ?? statusOngoing,
      winnerId: singleWinnerId ??
          (parsedWinnerIds.isNotEmpty ? parsedWinnerIds.first : null),
      winnerIds: parsedWinnerIds,
      drawnAt: (drawnAtRaw != null && drawnAtRaw.isNotEmpty)
          ? DateTime.tryParse(drawnAtRaw)
          : null,
      drawMode: json['draw_mode']?.toString() ?? '',
      winner: singleWinner ??
          (parsedWinners.isNotEmpty ? parsedWinners.first : null),
      winners: parsedWinners,
      participantCount: (json['participant_count'] as num?)?.toInt() ?? 0,
      joined: json['joined'] == true,
    );
  }
}
