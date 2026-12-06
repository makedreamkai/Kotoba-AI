import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

abstract class Player {
  /// 播放一段 WAV 声音，放完或被停止后返回。会打断正在放的内容。
  Future<void> play(Uint8List audio, {double volume = 1});
  Future<void> stop();
}

class AudioPlayersPlayer implements Player {
  AudioPlayer? _player;
  Completer<void>? _done;
  var _count = 0;

  Future<AudioPlayer> _create() async {
    final player = AudioPlayer();
    // 不抢占音频焦点：录音时朗读译文，麦克风不能因此被暂停
    await player.setAudioContext(
      AudioContext(
        android: const AudioContextAndroid(audioFocus: AndroidAudioFocus.none),
        iOS: AudioContextIOS(
          category: AVAudioSessionCategory.playAndRecord,
          options: const {
            AVAudioSessionOptions.mixWithOthers,
            AVAudioSessionOptions.defaultToSpeaker,
            AVAudioSessionOptions.allowBluetoothA2DP,
          },
        ),
      ),
    );
    player.onPlayerComplete.listen((_) => _finish());
    return player;
  }

  @override
  Future<void> play(Uint8List audio, {double volume = 1}) async {
    await stop();
    final done = _done = Completer<void>();
    try {
      final player = _player ??= await _create();
      // iOS 不支持直接播放内存里的声音，先写成临时文件；轮换两个文件名避免读到旧缓存
      final file = File('${(await getTemporaryDirectory()).path}/playback_${_count++ % 2}.wav');
      await file.writeAsBytes(audio, flush: true);
      if (done.isCompleted) return;
      await player.play(DeviceFileSource(file.path), volume: volume);
      await done.future;
    } finally {
      if (_done == done) _finish();
    }
  }

  void _finish() {
    final done = _done;
    _done = null;
    if (done?.isCompleted == false) done!.complete();
  }

  @override
  Future<void> stop() async {
    _finish();
    await _player?.stop();
  }
}

final playerProvider = Provider<Player>((ref) => AudioPlayersPlayer());
