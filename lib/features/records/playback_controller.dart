import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/audio_store.dart';
import '../../core/audio/player.dart';
import '../../core/audio/wav.dart';
import '../../core/records/meeting_record.dart';
import '../../core/soniox/soniox_protocol.dart';
import '../live/live_controller.dart';

class PlaybackState {
  const PlaybackState({this.recordId, this.index, this.message});

  final String? recordId;

  /// 正在播放第几句，没在播放时为 null。
  final int? index;

  /// 播不了的原因。
  final String? message;
}

/// 句子前后多放一点，避免掐掉头尾。
const _before = Duration(milliseconds: 200);
const _after = Duration(milliseconds: 300);

/// 没有结束时间、后面也没有句子时最多放这么长。
const _longest = Duration(seconds: 15);

/// 逐句回放历史录音。
class PlaybackController extends Notifier<PlaybackState> {
  var _run = 0;

  @override
  PlaybackState build() {
    final player = ref.watch(playerProvider);
    ref.onDispose(() => player.stop().ignore());
    return const PlaybackState();
  }

  /// 播放一句；正在放的就是这句时停止。
  Future<void> toggle(MeetingRecord record, int index) async {
    if (state.recordId == record.id && state.index == index) return stop();
    final run = ++_run;
    final status = ref.read(liveProvider).status;
    if (status == LiveStatus.listening || status == LiveStatus.connecting) {
      return _fail(record.id, '正在录音，暂停后才能回放');
    }
    final sentence = record.sentences[index];
    final start = sentence.start;
    if (start == null) return _fail(record.id, '这句话没有时间信息，无法播放');
    final next = record.sentences.skip(index + 1).map((s) => s.start).nonNulls.firstOrNull;
    var end = sentence.end ?? (next != null && next > start ? next : start + _longest);
    if (end <= start) end = start + _longest;

    state = PlaybackState(recordId: record.id, index: index);
    try {
      final from = max(0, (start - _before).inMilliseconds);
      const bytesPerMs = sampleRate * 2 ~/ 1000;
      final pcm = await ref
          .read(audioStoreProvider)
          .read(record.id, from * bytesPerMs, (end + _after).inMilliseconds * bytesPerMs);
      if (run != _run) return;
      if (pcm.isEmpty) return _fail(record.id, '这条记录没有保存录音（更新前的旧记录没有声音）');
      await ref.read(playerProvider).play(wavBytes(pcm));
      if (run == _run && ref.mounted) state = PlaybackState(recordId: record.id);
    } catch (_) {
      if (run == _run && ref.mounted) _fail(record.id, '播放失败');
    }
  }

  Future<void> stop() async {
    _run++;
    state = PlaybackState(recordId: state.recordId);
    await ref.read(playerProvider).stop();
  }

  void _fail(String recordId, String message) => state = PlaybackState(recordId: recordId, message: message);
}

final playbackProvider = NotifierProvider<PlaybackController, PlaybackState>(PlaybackController.new);
