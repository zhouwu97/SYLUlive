DateTime? _date(String? raw) =>
    raw == null || raw.isEmpty ? null : DateTime.parse(raw).toLocal();

class GiftState {
  const GiftState({this.campaign, this.entry, this.verified = false});

  final GiftCampaign? campaign;
  final GiftEntry? entry;
  final bool verified;

  factory GiftState.fromJson(Map<String, dynamic> data) => GiftState(
        campaign: data['campaign'] == null
            ? null
            : GiftCampaign.fromJson(data['campaign']),
        entry: data['entry'] == null ? null : GiftEntry.fromJson(data['entry']),
        verified: data['verified'] == true,
      );
}

class GiftCampaign {
  const GiftCampaign({
    required this.id,
    required this.title,
    required this.mode,
    required this.letter,
    required this.skin,
    this.replyEnabled = true,
    this.test = false,
    this.startsAt,
    this.endsAt,
    this.lottery,
  });

  final int id;
  final String title, mode;
  final bool replyEnabled, test;
  final DateTime? startsAt, endsAt;
  final GiftLetter letter;
  final GiftSkin skin;
  final GiftLottery? lottery;

  factory GiftCampaign.fromJson(Map<String, dynamic> data) => GiftCampaign(
        id: data['id'],
        title: data['title'],
        mode: data['mode'],
        letter: GiftLetter.fromJson(data['letter']),
        skin: GiftSkin.fromJson(data['skin']),
        replyEnabled: data['reply_enabled'],
        test: data['test'] == true,
        startsAt: _date(data['starts_at']),
        endsAt: _date(data['ends_at']),
        lottery: data['lottery'] == null
            ? null
            : GiftLottery.fromJson(data['lottery']),
      );
}

class GiftLetter {
  const GiftLetter(
      {required this.body, required this.signer, required this.date});
  final String body, signer, date;
  factory GiftLetter.fromJson(Map<String, dynamic> data) => GiftLetter(
        body: data['body'],
        signer: data['signer'] ?? '',
        date: data['date'] ?? '',
      );
}

class GiftSkin {
  const GiftSkin({required this.id, required this.files});
  final int id;
  final Map<String, String> files;
  factory GiftSkin.fromJson(Map<String, dynamic> data) => GiftSkin(
        id: data['id'],
        files: Map<String, String>.from(data['files']),
      );
}

class GiftLottery {
  const GiftLottery(
      {required this.id, this.status = 0, this.joined = false, this.drawTime});
  final int id, status;
  final bool joined;
  final DateTime? drawTime;
  factory GiftLottery.fromJson(Map<String, dynamic> data) => GiftLottery(
        id: data['id'],
        status: data['status'],
        joined: data['joined'] == true,
        drawTime: _date(data['draw_time']),
      );
}

class GiftEntry {
  const GiftEntry({
    required this.ticketNo,
    this.openedAt,
    this.repliedAt,
    this.drawnAt,
    this.score,
    this.topics = const [],
    this.text = '',
    this.result,
  });
  final String ticketNo;
  final DateTime? openedAt, repliedAt, drawnAt;
  final int? score;
  final List<String> topics;
  final String text;
  final GiftResult? result;

  factory GiftEntry.fromJson(Map<String, dynamic> data) => GiftEntry(
        ticketNo: data['ticket_no'],
        openedAt: _date(data['opened_at']),
        repliedAt: _date(data['replied_at']),
        drawnAt: _date(data['drawn_at']),
        score: data['score'],
        topics: List<String>.from(data['topics'] ?? const []),
        text: data['text'] ?? '',
        result:
            data['result'] == null ? null : GiftResult.fromJson(data['result']),
      );
}

class GiftResult {
  const GiftResult({
    required this.kind,
    required this.name,
    this.description = '',
    this.amount = 0,
    this.animation = 'off',
    this.animationUrl = '',
    this.imageUrl = '',
    this.exp,
  });
  final String kind, name, description, animation, animationUrl, imageUrl;
  final int amount;
  final GiftExp? exp;

  factory GiftResult.fromJson(Map<String, dynamic> data) => GiftResult(
        kind: data['kind'],
        name: data['name'],
        description: data['description'] ?? '',
        amount: data['amount'] ?? 0,
        animation: data['animation'] ?? 'off',
        animationUrl: data['animation_url'] ?? '',
        imageUrl: data['image_url'] ?? '',
        exp: data['exp'] == null ? null : GiftExp.fromJson(data['exp']),
      );
}

class GiftExp {
  const GiftExp({required this.before, required this.after});
  final GiftLevel before, after;
  factory GiftExp.fromJson(Map<String, dynamic> data) => GiftExp(
        before: GiftLevel.fromJson(data['before']),
        after: GiftLevel.fromJson(data['after']),
      );
}

class GiftLevel {
  const GiftLevel(
      {required this.level, this.exp = 0, this.levelMin = 0, this.nextMin = 0});
  final int level, exp, levelMin, nextMin;
  factory GiftLevel.fromJson(Map<String, dynamic> data) => GiftLevel(
        level: data['level'],
        exp: data['exp'],
        levelMin: data['level_min'],
        nextMin: data['next_min'],
      );
}
