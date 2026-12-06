import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:kotoba_ai/core/audio/audio_store.dart';
import 'package:kotoba_ai/core/audio/mic.dart';
import 'package:kotoba_ai/core/audio/player.dart';
import 'package:kotoba_ai/core/audio/system_audio.dart';
import 'package:kotoba_ai/core/llm/llm_client.dart';
import 'package:kotoba_ai/core/platform/background.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/export/pdf_export.dart';
import 'package:kotoba_ai/core/export/share_file.dart';
import 'package:kotoba_ai/core/settings/settings_store.dart';
import 'package:kotoba_ai/core/soniox/soniox_session.dart';
import 'package:kotoba_ai/core/soniox/soniox_voices.dart';
import 'package:kotoba_ai/core/speech/speech_prefs.dart';
import 'package:kotoba_ai/features/speech/speech_controller.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';

Map<String, dynamic> token(
  String text, {
  String status = 'original',
  bool isFinal = true,
  String language = 'ja',
  String? speaker,
  String? sourceLanguage,
  int? startMs,
}) => {
  'text': text,
  'translation_status': status,
  'is_final': isFinal,
  'language': language,
  'speaker': ?speaker,
  'source_language': ?sourceLanguage,
  'start_ms': ?startMs,
};

Map<String, dynamic> response(List<Map<String, dynamic>> tokens, {bool finished = false}) => {
  'tokens': tokens,
  if (finished) 'finished': true,
};

class FakeMic implements Mic {
  bool permission = true;

  /// 设置后，授权要等它完成才返回。
  Completer<void>? asking;
  bool recording = false;
  final audio = StreamController<Uint8List>.broadcast(sync: true);

  @override
  Future<bool> hasPermission() async {
    await asking?.future;
    return permission;
  }

  @override
  Future<Stream<Uint8List>> start(String? deviceId) async {
    recording = true;
    return audio.stream;
  }

  @override
  Future<void> stop() async => recording = false;

  @override
  Future<List<MicDevice>> devices() async => const [];
}

class FakeSystemAudio extends FakeMic implements SystemAudio {
  @override
  bool get supported => true;

  @override
  bool needsBroadcast = false;

  int pickers = 0;

  /// 设置后，弹系统面板会抛出它。
  Object? pickerError;

  @override
  Future<void> showBroadcastPicker() async {
    pickers++;
    if (pickerError != null) throw pickerError!;
  }
}

class FakeSession implements SpeechSession {
  final incoming = StreamController<Map<String, dynamic>>(sync: true);
  final sent = <Uint8List>[];
  bool closed = false;

  /// 模拟刚发完结束标记连接就断了。
  bool dropOnFinish = false;

  @override
  Stream<Map<String, dynamic>> get responses => incoming.stream;

  @override
  void sendAudio(Uint8List chunk) => sent.add(chunk);

  @override
  void finish() => dropOnFinish ? incoming.close() : incoming.add(response([], finished: true));

  @override
  Future<void> close() async => closed = true;
}

class MemorySettingsStore implements SettingsStore {
  MemorySettingsStore([this.settings = const AppSettings()]);

  AppSettings settings;

  @override
  Future<AppSettings> load() async => settings;

  @override
  Future<void> save(AppSettings value) async => settings = value;
}

/// 已经配好大模型接口的设置。
const llmSettings = AppSettings(apiKey: 'test-key', llmBaseUrl: 'https://llm.example', llmKey: 'llm-key');

class FakeLlm implements LlmClient {
  final requests = <LlmRequest>[];
  Stream<String> Function(LlmRequest) reply = (_) => Stream.value('ok');

  @override
  Stream<String> stream(AppSettings settings, LlmRequest request) {
    requests.add(request);
    return reply(request);
  }
}

class MemoryRecordStore implements RecordStore {
  final saved = <String, MeetingRecord>{};

  @override
  Future<List<MeetingRecord>> list() async => saved.values.toList();

  @override
  Future<void> save(MeetingRecord record) async => saved[record.id] = record;

  @override
  Future<void> delete(String id) async => saved.remove(id);
}

class MemoryAudioStore implements AudioStore {
  final files = <String, List<int>>{};

  @override
  Future<void> append(String id, Uint8List chunk) async => (files[id] ??= []).addAll(chunk);

  @override
  Future<int> length(String id) async => files[id]?.length ?? 0;

  @override
  Future<Uint8List> read(String id, int from, int to) async {
    final file = files[id] ?? const [];
    if (from >= file.length) return Uint8List(0);
    return Uint8List.fromList(file.sublist(from, to < file.length ? to : file.length));
  }

  @override
  Future<void> delete(String id) async => files.remove(id);
}

class FakePlayer implements Player {
  /// 播过的每一段声音。
  final played = <Uint8List>[];
  final volumes = <double>[];
  Completer<void>? _playing;

  bool get playing => _playing != null;

  @override
  Future<void> play(Uint8List audio, {double volume = 1}) {
    complete();
    played.add(audio);
    volumes.add(volume);
    return (_playing = Completer<void>()).future;
  }

  /// 模拟这一段放完。
  void complete() {
    final playing = _playing;
    _playing = null;
    playing?.complete();
  }

  @override
  Future<void> stop() async => complete();
}

class MemorySpeechStore implements SpeechStore {
  var value = const SpeechPrefs();

  @override
  Future<SpeechPrefs> load() async => value;

  @override
  Future<void> save(SpeechPrefs prefs) async => value = prefs;
}

class FakeVoices implements VoiceService {
  /// (语言, 音色, 文字)
  final spoken = <(String, String, String)>[];
  final created = <Uint8List>[];
  final deleted = <String>[];
  var nextStatus = VoiceStatus.ready;
  VoiceException? error;

  /// 不为空时，合成要等它完成才返回。
  Completer<void>? synthesizing;

  @override
  Future<Uint8List> speak({
    required String apiKey,
    required String region,
    required String language,
    required String voice,
    required String text,
  }) async {
    if (error != null) throw error!;
    spoken.add((language, voice, text));
    await synthesizing?.future;
    return Uint8List(4);
  }

  @override
  Future<String> create({
    required String apiKey,
    required String region,
    required String name,
    required Uint8List wav,
  }) async {
    if (error != null) throw error!;
    created.add(wav);
    return 'voice-${created.length}';
  }

  @override
  Future<VoiceStatus> status({required String apiKey, required String region, required String id}) async => nextStatus;

  @override
  Future<void> delete({required String apiKey, required String region, required String id}) async => deleted.add(id);
}

class FakeBackground implements Background {
  bool active = false;
  int pipRequests = 0;

  @override
  final ValueNotifier<bool> inPip = ValueNotifier(false);

  @override
  bool get supportsPip => true;

  @override
  Future<void> start() async => active = true;

  @override
  Future<void> stop() async => active = false;

  @override
  Future<void> enterPip() async => pipRequests++;

  /// 每次发给悬浮窗的字幕。
  final captions = <List<Caption>>[];

  @override
  Future<void> showCaptions(List<Caption> value) async => captions.add(value);
}

class Fakes {
  Fakes({String apiKey = 'test-key', AppSettings? settings})
    : store = MemorySettingsStore(settings ?? AppSettings(apiKey: apiKey));

  final llm = FakeLlm();

  /// 分享出去的文件：(文件名, 内容)。
  final shared = <(String, String)>[];
  final mic = FakeMic();
  final systemAudio = FakeSystemAudio();
  final background = FakeBackground();
  var session = FakeSession();
  bool dropNewSessions = false;
  final records = MemoryRecordStore();
  final audio = MemoryAudioStore();
  final player = FakePlayer();
  final speech = MemorySpeechStore();
  final voices = FakeVoices();

  /// 连接关闭后需要一个新的假连接。
  void newSession() => session = FakeSession()..dropOnFinish = dropNewSessions;
  final MemorySettingsStore store;
  Object? connectError;

  List<Override> get overrides => [
    llmClientProvider.overrideWithValue(llm),
    recordStoreProvider.overrideWithValue(records),
    audioStoreProvider.overrideWithValue(audio),
    playerProvider.overrideWithValue(player),
    speechStoreProvider.overrideWithValue(speech),
    voiceServiceProvider.overrideWithValue(voices),
    speechPauseProvider.overrideWithValue((_) async {}),
    fileSharerProvider.overrideWithValue((name, bytes, mimeType) async => shared.add((name, utf8.decode(bytes)))),
    // 假 PDF：前缀加上原始内容，方便断言
    pdfBuilderProvider.overrideWithValue((markdown) async => utf8.encode('PDF:$markdown')),
    micProvider.overrideWithValue(mic),
    systemAudioProvider.overrideWithValue(systemAudio),
    backgroundProvider.overrideWithValue(background),
    reconnectDelayProvider.overrideWithValue((_) => Duration.zero),
    settingsStoreProvider.overrideWithValue(store),
    sessionConnectorProvider.overrideWithValue(({
      required apiKey,
      required region,
      required languageA,
      required languageB,
    }) async {
      if (connectError != null) throw connectError!;
      // 用过的连接不能再用
      if (session.closed || session.incoming.hasListener || session.incoming.isClosed) newSession();
      return session;
    }),
  ];
}
