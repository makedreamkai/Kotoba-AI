import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:kotoba_ai/core/audio/mic.dart';
import 'package:kotoba_ai/core/llm/llm_client.dart';
import 'package:kotoba_ai/core/platform/background.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/export/pdf_export.dart';
import 'package:kotoba_ai/core/export/share_file.dart';
import 'package:kotoba_ai/core/settings/settings_store.dart';
import 'package:kotoba_ai/core/soniox/soniox_session.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';

Map<String, dynamic> token(
  String text, {
  String status = 'original',
  bool isFinal = true,
  String language = 'ja',
  String? speaker,
  String? sourceLanguage,
  int? startMs,
}) =>
    {
      'text': text,
      'translation_status': status,
      'is_final': isFinal,
      'language': language,
      'speaker': ?speaker,
      'source_language': ?sourceLanguage,
      'start_ms': ?startMs,
    };

Map<String, dynamic> response(List<Map<String, dynamic>> tokens, {bool finished = false}) =>
    {'tokens': tokens, if (finished) 'finished': true};

class FakeMic implements Mic {
  bool permission = true;
  bool recording = false;
  final audio = StreamController<Uint8List>.broadcast(sync: true);

  @override
  Future<bool> hasPermission() async => permission;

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
  final background = FakeBackground();
  var session = FakeSession();
  bool dropNewSessions = false;
  final records = MemoryRecordStore();

  /// 连接关闭后需要一个新的假连接。
  void newSession() => session = FakeSession()..dropOnFinish = dropNewSessions;
  final MemorySettingsStore store;
  Object? connectError;

  List<Override> get overrides => [
        llmClientProvider.overrideWithValue(llm),
        recordStoreProvider.overrideWithValue(records),
        fileSharerProvider.overrideWithValue(
          (name, bytes, mimeType) async => shared.add((name, utf8.decode(bytes))),
        ),
        // 假 PDF：前缀加上原始内容，方便断言
        pdfBuilderProvider.overrideWithValue((markdown) async => utf8.encode('PDF:$markdown')),
        micProvider.overrideWithValue(mic),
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
