import 'dart:async';
import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/player.dart';
import '../../core/audio/wav.dart';
import '../../core/settings/settings_store.dart';
import '../../core/soniox/soniox_voices.dart';
import '../../core/speech/speech_prefs.dart';

/// 等一段时间，测试时换成不等。
final speechPauseProvider = Provider<Future<void> Function(Duration)>((ref) => Future<void>.delayed);

/// 朗读放完后再静音一小会儿，挡住房间里的回声。
const _echoTail = Duration(milliseconds: 300);

class SpeechState {
  const SpeechState({this.prefs = const SpeechPrefs(), this.speaking = false, this.previewing = false, this.message});

  final SpeechPrefs prefs;

  /// 正在出声。
  final bool speaking;

  /// 试听进行中（含等待合成）。
  final bool previewing;
  final String? message;

  /// 现在应该忽略麦克风。
  bool get muting => speaking && prefs.muteWhileSpeaking;

  /// 试听按钮上的文字。
  String previewLabel(String idle) => speaking ? '播放中…' : (previewing ? '生成中…' : idle);

  SpeechState copyWith({SpeechPrefs? prefs, bool? speaking, bool? previewing, String? Function()? message}) =>
      SpeechState(
        prefs: prefs ?? this.prefs,
        speaking: speaking ?? this.speaking,
        previewing: previewing ?? this.previewing,
        message: message != null ? message() : this.message,
      );
}

/// 朗读译文：按语言决定读不读、用什么音色，多句排队依次读。
class SpeechController extends Notifier<SpeechState> {
  late Future<void> _loaded;
  final _queue = Queue<({String text, String language})>();
  var _working = false;

  /// 停止一次加一，用来丢掉停止前排的内容。
  var _run = 0;

  @override
  SpeechState build() {
    _loaded = Future.microtask(_load);
    return const SpeechState();
  }

  Future<void> _load() async {
    try {
      final prefs = await ref.read(speechStoreProvider).load();
      if (ref.mounted) state = state.copyWith(prefs: prefs);
    } catch (_) {
      // 读不到就用默认设置
    }
  }

  Future<void> update(SpeechPrefs Function(SpeechPrefs prefs) change) async {
    await _loaded;
    final prefs = change(state.prefs);
    state = state.copyWith(prefs: prefs, message: () => null);
    try {
      await ref.read(speechStoreProvider).save(prefs);
    } catch (_) {
      if (ref.mounted) state = state.copyWith(message: () => '朗读设置没有保存成功');
    }
  }

  Future<void> setLanguage(String language, LanguageSpeech Function(LanguageSpeech value) change) =>
      update((prefs) => prefs.withLanguage(language, change(prefs.of(language))));

  /// 一句译文定稿了；这种语言开着播报才读。
  Future<void> say(String text, String language) async {
    final run = _run;
    await _loaded;
    if (!ref.mounted || run != _run || text.isEmpty || !state.prefs.of(language).enabled) return;
    _queue.add((text: text, language: language));
    if (!_working) await _drain();
  }

  Future<void> _drain() async {
    _working = true;
    while (_queue.isNotEmpty && ref.mounted) {
      final (:text, :language) = _queue.removeFirst();
      await _speak(text, language, delay: Duration(seconds: state.prefs.of(language).delaySeconds));
    }
    _working = false;
  }

  /// 试听当前音色。
  Future<void> preview(String text, String language, {String? voice}) async {
    if (state.previewing || state.speaking) return;
    state = state.copyWith(previewing: true, message: () => null);
    await _speak(text, language, voice: voice, delay: Duration.zero);
    if (ref.mounted) state = state.copyWith(previewing: false);
  }

  Future<void> _speak(String text, String language, {required Duration delay, String? voice}) async {
    final run = _run;
    try {
      final settings = await ref.read(settingsStoreProvider).load();
      final prefs = state.prefs.of(language);
      final pcm = await ref
          .read(voiceServiceProvider)
          .speak(
            apiKey: settings.apiKey,
            region: settings.region,
            language: language,
            voice: voice ?? prefs.voice,
            text: text,
          );
      final pause = ref.read(speechPauseProvider);
      if (delay > Duration.zero) await pause(delay);
      if (!ref.mounted || run != _run) return;
      state = state.copyWith(speaking: true, message: () => null);
      await ref.read(playerProvider).play(wavBytes(pcm, rate: ttsSampleRate), volume: prefs.volume);
      if (run == _run) await pause(_echoTail);
    } catch (e) {
      if (!ref.mounted || run != _run) return;
      state = state.copyWith(message: () => '朗读失败：${e is VoiceException ? e.message : '无法播放'}');
    }
    if (ref.mounted && run == _run) state = state.copyWith(speaking: false);
  }

  /// 停止朗读，丢掉排队的内容。
  void stop() {
    _run++;
    _queue.clear();
    if (!state.speaking) return;
    state = state.copyWith(speaking: false);
    ref.read(playerProvider).stop().ignore();
  }

  /// 删掉克隆的声音，用着它的语言改回默认音色。
  Future<void> deleteClone() async {
    await _loaded;
    final id = state.prefs.cloneId;
    if (id.isEmpty) return;
    try {
      final settings = await ref.read(settingsStoreProvider).load();
      await ref.read(voiceServiceProvider).delete(apiKey: settings.apiKey, region: settings.region, id: id);
    } catch (e) {
      if (ref.mounted) state = state.copyWith(message: () => '删除失败：$e');
      return;
    }
    await update(
      (prefs) => prefs.copyWith(
        cloneId: '',
        languages: {
          for (final MapEntry(:key, :value) in prefs.languages.entries)
            key: value.voice == id ? value.copyWith(voice: defaultVoice) : value,
        },
      ),
    );
  }
}

final speechProvider = NotifierProvider<SpeechController, SpeechState>(SpeechController.new);
