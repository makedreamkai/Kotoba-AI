import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/audio/audio_store.dart';
import 'package:kotoba_ai/core/audio/wav.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';
import 'package:kotoba_ai/features/records/playback_controller.dart';
import 'package:kotoba_ai/features/records/records_controller.dart';

import 'fakes.dart';

/// [ms] 毫秒的声音。
Uint8List audio(int ms, [int value = 0]) => Uint8List(ms * 32)..fillRange(0, ms * 32, value);

MeetingRecord record(List<Sentence> sentences) =>
    MeetingRecord(id: 'r1', startedAt: DateTime(2026), duration: Duration.zero, sentences: sentences);

Sentence sentence(int? start, [int? end]) => Sentence(
  language: 'ja',
  original: 'こんにちは',
  translation: '你好',
  start: start == null ? null : Duration(milliseconds: start),
  end: end == null ? null : Duration(milliseconds: end),
);

void main() {
  test('句子记下开始和结束时间', () {
    final transcript = SonioxTranscript(offset: const Duration(seconds: 10));
    final done = transcript.feed(
      response([
        {...token('こんに', startMs: 500), 'end_ms': 900},
        {...token('ちは', startMs: 900), 'end_ms': 1400},
        token('<end>'),
      ]),
    );

    expect(
      (done.single.start, done.single.end),
      (const Duration(milliseconds: 10500), const Duration(milliseconds: 11400)),
    );
    final corrected = done.single.withCorrection(original: 'こんにちは', translation: '您好');
    final json = record([corrected]).toJson();
    expect(MeetingRecord.fromJson(json).sentences.single.end, done.single.end);
  });

  test('PCM 加上 WAV 头', () {
    final wav = wavBytes(audio(1000));
    final data = ByteData.sublistView(wav);

    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 16)), 'WAVEfmt ');
    expect(data.getUint32(24, Endian.little), 16000);
    expect(data.getUint32(40, Endian.little), 32000);
    expect(wav.length, 44 + 32000);
  });

  test('录音按顺序写进文件，可以按范围读出和删除', () async {
    final directory = await Directory.systemTemp.createTemp('kotoba_audio');
    addTearDown(() => directory.delete(recursive: true));
    final store = FileAudioStore(() async => directory);

    store.append('a', Uint8List.fromList([1, 2, 3, 4])).ignore();
    store.append('a', Uint8List.fromList([5, 6])).ignore();

    expect(await store.length('a'), 6);
    expect(await store.read('a', 2, 5), [3, 4, 5]);
    expect(await store.read('a', 4, 100), [5, 6]);
    expect(await store.length('missing'), 0);
    expect(await store.read('missing', 0, 4), isEmpty);
    await store.delete('a');
    expect(await store.length('a'), 0);
  });

  test('录音时把声音存进当前记录，没有内容的会议不留文件', () async {
    final fakes = Fakes();
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    final controller = container.read(liveProvider.notifier);

    await controller.start();
    final id = container.read(liveProvider).recordId!;
    fakes.mic.audio.add(audio(100, 7));
    fakes.session.incoming.add(response([token('はい'), token('<end>')]));
    await controller.pause();
    await controller.resume();
    fakes.mic.audio.add(audio(100, 8));
    await controller.stop();

    expect(fakes.audio.files[id]!.length, 6400);
    expect(fakes.audio.files[id]![3200], 8);

    controller.clear();
    await controller.start();
    final empty = container.read(liveProvider).recordId!;
    fakes.mic.audio.add(audio(100));
    await controller.stop();
    await pumpEventQueue();

    expect(fakes.audio.files.containsKey(empty), isFalse);
    expect(fakes.audio.files.containsKey(id), isTrue);
  });

  test('删除记录时一起删掉录音', () async {
    final fakes = Fakes();
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    fakes.audio.files['r1'] = [1, 2];

    await container.read(recordsProvider.notifier).delete('r1');

    expect(fakes.audio.files, isEmpty);
  });

  group('逐句播放', () {
    late Fakes fakes;
    late ProviderContainer container;
    late PlaybackController playback;

    setUp(() {
      fakes = Fakes()..audio.files['r1'] = List.filled(10000 * 32, 0);
      container = ProviderContainer(overrides: fakes.overrides);
      playback = container.read(playbackProvider.notifier);
    });
    tearDown(() => container.dispose());

    /// 播出去的声音时长（毫秒）。
    int played() => (fakes.player.played.last.length - 44) ~/ 32;

    test('播放这句话前后略留余量的一段', () async {
      final done = playback.toggle(record([sentence(1000, 2000)]), 0);
      await pumpEventQueue();

      expect(container.read(playbackProvider).index, 0);
      expect(played(), 1500);
      fakes.player.complete();
      await done;
      expect(container.read(playbackProvider).index, isNull);
    });

    test('没有结束时间时播到下一句开始', () async {
      playback.toggle(record([sentence(1000), sentence(4000)]), 0).ignore();
      await pumpEventQueue();

      expect(played(), 3500);
    });

    test('再点一次停止，点别的句子换着播', () async {
      final two = record([sentence(1000, 2000), sentence(3000, 4000)]);
      playback.toggle(two, 0).ignore();
      await pumpEventQueue();
      playback.toggle(two, 1).ignore();
      await pumpEventQueue();
      expect(container.read(playbackProvider).index, 1);

      await playback.toggle(two, 1);
      await pumpEventQueue();
      expect(container.read(playbackProvider).index, isNull);
      expect(fakes.player.played.length, 2);
    });

    test('没有保存录音时给出原因', () async {
      fakes.audio.files.clear();

      await playback.toggle(record([sentence(1000, 2000)]), 0);

      expect(container.read(playbackProvider).message, contains('没有保存录音'));
      expect(fakes.player.played, isEmpty);
    });

    test('录音进行中不播放，避免又被录进去', () async {
      await container.read(liveProvider.notifier).start();

      await playback.toggle(record([sentence(1000, 2000)]), 0);

      expect(container.read(playbackProvider).message, contains('暂停'));
      expect(fakes.player.played, isEmpty);
    });
  });
}
