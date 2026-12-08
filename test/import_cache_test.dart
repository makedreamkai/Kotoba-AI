import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba_ai/core/media/bilibili.dart';
import 'package:kotoba_ai/core/podcast/podcast.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';
import 'package:kotoba_ai/features/import/import_controller.dart';
import 'package:kotoba_ai/features/records/records_controller.dart';
import 'package:kotoba_ai/features/study/study_controller.dart';

import 'fakes.dart';

const _episode = Episode(title: '第1回', audioUrl: 'https://example.com/1.mp3', duration: Duration(seconds: 20));

void main() {
  ProviderContainer start(Fakes fakes) {
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    return container;
  }

  Fakes withTokens() => Fakes()
    ..transcriber.tokens = [
      {'text': 'こんにちは。', 'start_ms': 0, 'end_ms': 15000, 'language': 'ja'},
    ];

  test('同一集再点直接打开，不再下载和转写', () async {
    final fakes = withTokens();
    final importer = start(fakes).read(importProvider.notifier);
    final first = await importer.importEpisode(_episode);
    fakes.media.sizes['$first.mp3'] = 1;

    expect(await importer.importEpisode(_episode), first);
    expect(fakes.podcasts.downloaded, hasLength(1));
    expect(fakes.records.saved, hasLength(1));
  });

  test('缓存被清掉后只重新下载，字幕沿用', () async {
    final fakes = withTokens();
    final importer = start(fakes).read(importProvider.notifier);
    final first = await importer.importEpisode(_episode);
    fakes.transcriber.tokens = [];

    expect(await importer.importEpisode(_episode), first);
    expect(fakes.podcasts.downloaded, hasLength(2));
    expect(fakes.records.saved[first]!.sentences, hasLength(1));
  });

  test('同一个视频换种链接写法也认得', () async {
    final fakes = withTokens();
    final importer = start(fakes).read(importProvider.notifier);
    final first = await importer.import('https://www.bilibili.com/video/BV1dKgc6WEoh/?p=7&vd_source=x');
    fakes.media.sizes['$first.mp4'] = 1;

    expect(await importer.import('https://m.bilibili.com/video/BV1dKgc6WEoh?p=7'), first);
    expect(videoKey('https://youtu.be/abc'), videoKey('https://www.youtube.com/watch?v=abc&t=3'));
    expect(videoKey('https://www.bilibili.com/video/BV1dKgc6WEoh'), isNot(videoKey('https://www.bilibili.com/video/BV1dKgc6WEoh?p=2')));
  });

  test('改版前生成的节目按标题和时长认出来', () async {
    final fakes = withTokens();
    fakes.records.saved['old'] = MeetingRecord(
      id: 'old',
      startedAt: DateTime(2026),
      duration: const Duration(seconds: 15),
      sentences: const [],
      name: '第1回',
      media: 'old.mp3',
    );
    fakes.media.sizes['old.mp3'] = 1;

    expect(await start(fakes).read(importProvider.notifier).importEpisode(_episode), 'old');
    expect(fakes.podcasts.downloaded, isEmpty);
  });

  test('正在给别的节目分词时，新打开的排队，不丢掉', () async {
    final fakes = Fakes(settings: llmSettings);
    final first = StreamController<String>();
    fakes.llm.reply = (_) => fakes.llm.requests.length == 1 ? first.stream : Stream.value('1|犬/いぬ/名詞');
    final container = start(fakes);
    for (final (id, text) in [('a', '猫。'), ('b', '犬。')]) {
      await container
          .read(recordsProvider.notifier)
          .saveTranscript(
            id: id,
            startedAt: DateTime(2026),
            duration: Duration.zero,
            sentences: [Sentence(language: 'ja', original: text, translation: '')],
          );
    }
    final study = container.read(studyProvider.notifier);
    final running = study.annotate('a', 0);
    await study.annotate('b', 0);
    first.add('1|猫/ねこ/名詞');
    await first.close();
    await running;
    await pumpEventQueue();

    expect(fakes.records.saved['b']!.sentences.single.words, isNotEmpty);
  });
}
