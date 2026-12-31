import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

import '../../platform/app_platform.dart';

class GiftSound {
  AudioPlayer? _player;
  final _context = AudioContext(
    android: const AudioContextAndroid(
        contentType: AndroidContentType.sonification,
        usageType: AndroidUsageType.assistanceSonification,
        audioFocus: AndroidAudioFocus.none),
    iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
  );

  Future<void> play(String cue) async {
    final platform = AppPlatforms.current;
    if (!platform.isAndroid && !platform.isIOS) return;
    try {
      final player = _player ??= AudioPlayer();
      await player.play(AssetSource('gift/$cue.wav'), ctx: _context);
    } on PlatformException {
      // 音频设备不可用时不阻止开奖。
    } on MissingPluginException {
      // 没有音频插件的宿主静音。
    }
  }

  Future<void> stop() async {
    await _player?.stop();
  }

  void dispose() {
    _player?.dispose();
  }
}
