import '../models/reply.dart';

typedef _Like = ({
  bool liked,
  int count,
  int version,
  bool pending,
  bool confirming
});

/// 仅存活于一个帖子和一次登录。主列表、楼中楼、深链按相同的回复 ID 读写。
final class ReplyLikeState {
  final _values = <int, _Like>{};
  int _version = 0;

  int startRead() => ++_version;
  bool pending(int id) => _values[id]?.pending ?? false;

  // 写入前发出的请求、其他排序的缓存以及没有这条回复的分页都不能撤销本次点赞。
  void observe(Iterable<Reply> replies, int version) {
    for (final reply in replies) {
      final old = _values[reply.id];
      if (old != null &&
          (old.pending ||
              old.version >= version ||
              (old.confirming && old.liked != reply.isLiked))) {
        continue;
      }
      _values[reply.id] = (
        liked: reply.isLiked,
        count: reply.likeCount,
        version: version,
        pending: false,
        confirming: false
      );
    }
  }

  Reply current(Reply reply) {
    final value = _values[reply.id];
    if (value == null ||
        value.liked == reply.isLiked && value.count == reply.likeCount) {
      return reply;
    }
    return reply.copyWith(isLiked: value.liked, likeCount: value.count);
  }

  Reply? begin(Reply reply) {
    if (pending(reply.id)) return null;
    final previous = current(reply);
    final liked = !previous.isLiked;
    _values[reply.id] = (
      liked: liked,
      count: (previous.likeCount + (liked ? 1 : -1)).clamp(0, 1 << 30),
      version: ++_version,
      pending: true,
      confirming: false,
    );
    return previous;
  }

  void finish(Reply previous, {required bool success}) {
    final changed = success ? current(previous) : previous;
    _values[previous.id] = (
      liked: changed.isLiked,
      count: changed.likeCount,
      version: ++_version,
      pending: false,
      confirming: success
    );
  }
}
