import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/soniox/soniox_voices.dart';
import 'package:kotoba_ai/core/speech/speech_prefs.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';
import 'package:kotoba_ai/features/speech/speech_controller.dart';
import 'package:kotoba_ai/features/speech/voice_clone_controller.dart';

import 'fakes.dart';

/// 对方说 [language]，[translation] 是译成另一种语言的结果。
Map<String, dynamic> said(String original, String translation, {String language = 'zh'}) => response([
  token(original, language: language),
  token(translation, status: 'translation', language: language == 'zh' ? 'ja' : 'zh'),
  token('<end>', status: 'none'),
]);

void main() {
  test('朗读设置可以存取，坏数据按默认处理', () {
    const prefs = SpeechPrefs(
      languages: {'ja': LanguageSpeech(enabled: true, voice: 'Maya', delaySeconds: 2, volume: 0.5)},
      cloneId: 'abc',
      muteWhileSpeaking: false,
    );
    final read = SpeechPrefs.decode(prefs.encode());
    final ja = read.of('ja');

    expect((ja.enabled, ja.voice, ja.delaySeconds, ja.volume), (true, 'Maya', 2, 0.5));
    expect((read.cloneId, read.muteWhileSpeaking), ('abc', false));
    expect(SpeechPrefs.decode('{坏').of('zh').enabled, isFalse);
    expect(SpeechPrefs.decode('').muteWhileSpeaking, isTrue);
  });

  group('接口', () {
    late HttpServer server;
    late SonioxVoices voices;
    final requests = <(String, String, String, List<int>)>[];
    var status = 200;
    var body = <int>[];

    setUp(() async {
      requests.clear();
      status = 200;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final sent = await request.fold<List<int>>([], (all, part) => all..addAll(part));
        requests.add((request.method, request.uri.path, request.headers.value('authorization') ?? '', sent));
        request.response.statusCode = status;
        request.response.add(body);
        await request.response.close();
      });
      voices = SonioxVoices(origin: 'http://127.0.0.1:${server.port}');
    });
    tearDown(() => server.close(force: true));

    test('合成语音', () async {
      body = [1, 2, 3, 4];

      final pcm = await voices.speak(apiKey: 'k', region: '', language: 'ja', voice: 'Maya', text: 'こんにちは');

      expect(pcm, [1, 2, 3, 4]);
      final (method, path, auth, sent) = requests.single;
      expect((method, path, auth), ('POST', '/tts', 'Bearer k'));
      expect(jsonDecode(utf8.decode(sent)), {
        'model': 'tts-rt-v2',
        'language': 'ja',
        'voice': 'Maya',
        'text': 'こんにちは',
        'audio_format': 'pcm_s16le',
        'sample_rate': 24000,
      });
    });

    test('上传声音样本、读取状态、删除', () async {
      status = 201;
      body = utf8.encode('{"id":"v1","models":[{"model":"tts-rt-v2","status":"processing"}]}');
      expect(await voices.create(apiKey: 'k', region: '', name: 'n1', wav: Uint8List.fromList([82, 73])), 'v1');
      final (method, path, _, sent) = requests.single;
      expect((method, path), ('POST', '/v1/voices'));
      expect(latin1.decode(sent), allOf(contains('name="name"'), contains('n1'), contains('filename="n1.wav"')));

      status = 200;
      body = utf8.encode('{"id":"v1","models":[{"model":"tts-rt-v2","status":"ready"}]}');
      expect(await voices.status(apiKey: 'k', region: '', id: 'v1'), VoiceStatus.ready);

      status = 204;
      body = [];
      await voices.delete(apiKey: 'k', region: '', id: 'v1');
      expect((requests.last.$1, requests.last.$2), ('DELETE', '/v1/voices/v1'));
    });

    test('错误带上服务端的说明', () async {
      status = 402;
      body = utf8.encode('{"error_type":"x","error_message":"余额不足"}');

      await expectLater(
        voices.speak(apiKey: 'k', region: '', language: 'ja', voice: 'Maya', text: 'a'),
        throwsA(isA<VoiceException>().having((e) => e.message, 'message', contains('余额不足'))),
      );
    });

    test('按区域选择节点', () {
      expect(SonioxVoices().ttsUri('').toString(), 'https://tts-rt.soniox.com/tts');
      expect(SonioxVoices().ttsUri('jp').toString(), 'https://tts-rt.jp.soniox.com/tts');
      expect(SonioxVoices().apiUri('jp', '/v1/voices').toString(), 'https://api.jp.soniox.com/v1/voices');
    });
  });

  group('同传朗读', () {
    late Fakes fakes;
    late ProviderContainer container;

    Future<void> startWith(SpeechPrefs prefs) async {
      fakes = Fakes()..speech.value = prefs;
      container = ProviderContainer(overrides: fakes.overrides);
      addTearDown(container.dispose);
      await container.read(liveProvider.notifier).start();
    }

    const japanese = SpeechPrefs(languages: {'ja': LanguageSpeech(enabled: true, voice: 'Maya', volume: 0.4)});

    test('只朗读开启了播报的那种译文', () async {
      await startWith(japanese);

      fakes.session.incoming.add(said('你好', 'こんにちは'));
      await pumpEventQueue();
      fakes.player.complete();
      await pumpEventQueue();
      // 对方说日语，中文播报没开
      fakes.session.incoming.add(said('はい', '好的', language: 'ja'));
      await pumpEventQueue();

      expect(fakes.voices.spoken, [('ja', 'Maya', 'こんにちは')]);
      expect(fakes.player.played.length, 1);
      expect(fakes.player.volumes.single, 0.4);
    });

    test('多句按顺序一句句读', () async {
      await startWith(japanese);

      fakes.session.incoming.add(said('一', 'いち'));
      fakes.session.incoming.add(said('二', 'に'));
      await pumpEventQueue();
      expect(fakes.player.played.length, 1);
      fakes.player.complete();
      await pumpEventQueue();

      expect(fakes.voices.spoken.map((s) => s.$3), ['いち', 'に']);
      expect(fakes.player.played.length, 2);
    });

    test('朗读时送去识别的是静音，保存的录音保持原样', () async {
      await startWith(japanese);
      fakes.session.incoming.add(said('你好', 'こんにちは'));
      await pumpEventQueue();

      fakes.mic.audio.add(Uint8List(3200)..fillRange(0, 3200, 9));

      expect(fakes.session.sent.last.every((b) => b == 0), isTrue);
      expect(fakes.audio.files.values.single.every((b) => b == 9), isTrue);
      fakes.player.complete();
      await pumpEventQueue();
      fakes.mic.audio.add(Uint8List(3200)..fillRange(0, 3200, 9));
      expect(fakes.session.sent.last.first, 9);
    });

    test('戴耳机时可以关掉朗读静音', () async {
      await startWith(const SpeechPrefs(languages: {'ja': LanguageSpeech(enabled: true)}, muteWhileSpeaking: false));
      fakes.session.incoming.add(said('你好', 'こんにちは'));
      await pumpEventQueue();

      fakes.mic.audio.add(Uint8List(3200)..fillRange(0, 3200, 9));

      expect(fakes.session.sent.last.first, 9);
    });

    test('暂停时停止朗读，排队的不再读', () async {
      await startWith(japanese);
      fakes.session.incoming.add(said('一', 'いち'));
      fakes.session.incoming.add(said('二', 'に'));
      await pumpEventQueue();

      await container.read(liveProvider.notifier).pause();
      await pumpEventQueue();

      expect(fakes.player.playing, isFalse);
      expect(fakes.player.played.length, 1);
    });

    test('合成失败时提示，同传继续', () async {
      await startWith(japanese);
      fakes.voices.error = const VoiceException('余额不足');

      fakes.session.incoming.add(said('你好', 'こんにちは'));
      await pumpEventQueue();

      expect(container.read(speechProvider).message, contains('余额不足'));
      expect(container.read(liveProvider).status, LiveStatus.listening);
    });
  });

  group('声音克隆', () {
    late Fakes fakes;
    late ProviderContainer container;
    late VoiceCloneController clone;
    VoiceCloneState state() => container.read(voiceCloneProvider);

    setUp(() {
      fakes = Fakes();
      container = ProviderContainer(overrides: fakes.overrides);
      container.listen(voiceCloneProvider, (_, _) {});
      clone = container.read(voiceCloneProvider.notifier);
    });
    tearDown(() => container.dispose());

    Future<void> record(int seconds) async {
      clone.begin();
      await clone.toggleRecording();
      fakes.mic.audio.add(Uint8List(seconds * 32000));
      await clone.toggleRecording();
    }

    test('录得太短不能下一步', () async {
      await record(5);

      expect((state().step, state().longEnough), (CloneStep.record, false));
      await clone.create();
      expect(fakes.voices.created, isEmpty);
    });

    test('生成音色、确认后两种语言都用它', () async {
      await record(12);
      await clone.create();

      expect(state().step, CloneStep.ready);
      expect(fakes.voices.created.single.length, 44 + 12 * 32000);
      await clone.confirm();

      final prefs = container.read(speechProvider).prefs;
      expect((prefs.cloneId, prefs.of('ja').voice, prefs.of('zh').voice), ('voice-1', 'voice-1', 'voice-1'));
      expect(fakes.voices.deleted, isEmpty);
    });

    test('重录时删掉没确认的音色', () async {
      await record(12);
      await clone.create();
      await clone.redo();

      expect(fakes.voices.deleted, ['voice-1']);
      expect((state().step, state().longEnough), (CloneStep.record, false));
    });

    test('生成失败时回到录音页并说明原因', () async {
      fakes.voices.nextStatus = VoiceStatus.failed;
      await record(12);

      await clone.create();

      expect(state().step, CloneStep.record);
      expect(state().error, contains('重录'));
      expect(fakes.voices.deleted, ['voice-1']);
    });

    test('会议录音中不能录样本', () async {
      await container.read(liveProvider.notifier).start();
      clone.begin();

      await clone.toggleRecording();

      expect(state().recording, isFalse);
      expect(state().error, contains('暂停'));
    });

    test('删除我的声音后改回默认音色', () async {
      await record(12);
      await clone.create();
      await clone.confirm();

      await container.read(speechProvider.notifier).deleteClone();

      final prefs = container.read(speechProvider).prefs;
      expect((prefs.cloneId, prefs.of('ja').voice), ('', defaultVoice));
      expect(fakes.voices.deleted, ['voice-1']);
    });
  });
}
