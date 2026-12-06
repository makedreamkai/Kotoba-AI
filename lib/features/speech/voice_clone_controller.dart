import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/mic.dart';
import '../../core/audio/player.dart';
import '../../core/audio/wav.dart';
import '../../core/settings/settings_store.dart';
import '../../core/soniox/soniox_protocol.dart';
import '../../core/soniox/soniox_voices.dart';
import '../live/live_controller.dart';
import 'speech_controller.dart';

const minSampleSeconds = 10;
const maxSampleSeconds = 30;
const _maxBytes = maxSampleSeconds * sampleRate * 2;

enum CloneStep { intro, record, creating, ready }

class VoiceCloneState {
  const VoiceCloneState({
    this.step = CloneStep.intro,
    this.recording = false,
    this.bytes = 0,
    this.levels = const [],
    this.error,
  });

  final CloneStep step;
  final bool recording;

  /// 已经录下的声音大小。
  final int bytes;
  final List<double> levels;
  final String? error;

  int get seconds => bytes ~/ (sampleRate * 2);
  bool get longEnough => seconds >= minSampleSeconds;

  VoiceCloneState copyWith({
    CloneStep? step,
    bool? recording,
    int? bytes,
    List<double>? levels,
    String? Function()? error,
  }) => VoiceCloneState(
    step: step ?? this.step,
    recording: recording ?? this.recording,
    bytes: bytes ?? this.bytes,
    levels: levels ?? this.levels,
    error: error != null ? error() : this.error,
  );
}

/// 声音克隆：录一段样本 → 上传生成音色 → 试听后确认。没确认的音色会删掉。
class VoiceCloneController extends Notifier<VoiceCloneState> {
  final _sample = BytesBuilder();
  StreamSubscription<Uint8List>? _audio;
  late Mic _mic;
  late VoiceService _voices;
  AppSettings _settings = const AppSettings();

  /// 已经生成、还没确认的音色。
  String? _pending;

  String? get pendingVoice => _pending;

  @override
  VoiceCloneState build() {
    _mic = ref.watch(micProvider);
    _voices = ref.watch(voiceServiceProvider);
    ref.onDispose(() {
      if (_audio != null) {
        _audio!.cancel().ignore();
        _mic.stop().ignore();
      }
      _discard().ignore();
    });
    return const VoiceCloneState();
  }

  void begin() => state = const VoiceCloneState(step: CloneStep.record);

  Future<void> toggleRecording() async {
    if (state.recording) return _stopRecording();
    final live = ref.read(liveProvider).status;
    if (live != LiveStatus.idle && live != LiveStatus.paused) {
      state = state.copyWith(error: () => '正在同传录音，请先暂停');
      return;
    }
    try {
      if (!await _mic.hasPermission()) {
        state = state.copyWith(error: () => '没有麦克风权限，请在系统设置里允许');
        return;
      }
      ref.read(playerProvider).stop().ignore();
      _sample.clear();
      state = state.copyWith(recording: true, bytes: 0, levels: const [], error: () => null);
      final audio = await _mic.start(null);
      _audio = audio.listen(_onAudio);
    } catch (_) {
      if (ref.mounted) state = state.copyWith(recording: false, error: () => '录音出错');
    }
  }

  void _onAudio(Uint8List chunk) {
    final room = _maxBytes - _sample.length;
    if (room <= 0) return;
    _sample.add(Uint8List.fromList(chunk.length > room ? chunk.sublist(0, room) : chunk));
    final levels = [...state.levels, pcmLevel(chunk)];
    state = state.copyWith(
      bytes: _sample.length,
      levels: levels.length > levelCount ? levels.sublist(levels.length - levelCount) : levels,
    );
    if (_sample.length >= _maxBytes) _stopRecording().ignore();
  }

  Future<void> _stopRecording() async {
    final audio = _audio;
    _audio = null;
    state = state.copyWith(recording: false);
    try {
      await _mic.stop();
      await audio?.cancel();
    } catch (_) {
      // 已经录到的声音还能用
    }
  }

  Uint8List get _wav => wavBytes(_sample.toBytes());

  /// 回放刚录的样本。
  Future<void> playSample() async {
    if (state.recording || state.bytes == 0) return;
    try {
      await ref.read(playerProvider).play(_wav);
    } catch (_) {
      if (ref.mounted) state = state.copyWith(error: () => '播放失败');
    }
  }

  /// 上传样本生成音色，等到可以使用。
  Future<void> create() async {
    if (state.recording || !state.longEnough || state.step != CloneStep.record) return;
    state = state.copyWith(step: CloneStep.creating, error: () => null);
    try {
      _settings = await ref.read(settingsStoreProvider).load();
      final key = _settings.apiKey, region = _settings.region;
      if (key.isEmpty) throw const VoiceException('还没有填写 Soniox Key');
      final id = await _voices.create(
        apiKey: key,
        region: region,
        name: 'kotoba-${DateTime.now().millisecondsSinceEpoch}',
        wav: _wav,
      );
      _pending = id;
      // 处理通常几秒完成
      for (var i = 0; i < 60; i++) {
        if (!ref.mounted) return await _discard();
        final status = await _voices.status(apiKey: key, region: region, id: id);
        if (status == VoiceStatus.ready) {
          if (!ref.mounted) return await _discard();
          state = state.copyWith(step: CloneStep.ready);
          return;
        }
        if (status == VoiceStatus.failed) throw const VoiceException('音色生成失败，请在安静环境里重录');
        if (!ref.mounted) return await _discard();
        await ref.read(speechPauseProvider)(const Duration(seconds: 1));
      }
      throw const VoiceException('音色生成超时，请稍后重试');
    } catch (e) {
      await _discard();
      if (ref.mounted) {
        state = state.copyWith(step: CloneStep.record, error: () => e is VoiceException ? e.message : '音色生成失败');
      }
    }
  }

  Future<void> _discard() async {
    final id = _pending;
    _pending = null;
    if (id == null) return;
    try {
      await _voices.delete(apiKey: _settings.apiKey, region: _settings.region, id: id);
    } catch (_) {
      // 删不掉的话可以在 Soniox 控制台里删
    }
  }

  /// 不满意，重新录。
  Future<void> redo() async {
    ref.read(playerProvider).stop().ignore();
    await _discard();
    _sample.clear();
    if (ref.mounted) state = const VoiceCloneState(step: CloneStep.record);
  }

  /// 使用这个音色：两种语言都换成它，旧的克隆音色删掉。
  Future<void> confirm() async {
    final id = _pending;
    if (id == null) return;
    _pending = null;
    final live = ref.read(liveProvider);
    final speech = ref.read(speechProvider.notifier);
    var old = '';
    await speech.update((prefs) {
      old = prefs.cloneId;
      var next = prefs.copyWith(cloneId: id);
      for (final language in {live.languageA, live.languageB}) {
        next = next.withLanguage(language, next.of(language).copyWith(voice: id));
      }
      return next;
    });
    if (old.isNotEmpty) {
      try {
        await _voices.delete(apiKey: _settings.apiKey, region: _settings.region, id: old);
      } catch (_) {
        // 旧音色删不掉不影响使用新的
      }
    }
  }
}

final voiceCloneProvider = NotifierProvider.autoDispose<VoiceCloneController, VoiceCloneState>(
  VoiceCloneController.new,
);
