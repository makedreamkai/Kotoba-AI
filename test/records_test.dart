import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';
import 'package:kotoba_ai/features/minutes/minutes_controller.dart';
import 'package:kotoba_ai/features/records/records_controller.dart';

import 'fakes.dart';

void main() {
  MeetingRecord record(String id, DateTime startedAt) => MeetingRecord(
        id: id,
        startedAt: startedAt,
        duration: const Duration(seconds: 90),
        sentences: const [
          Sentence(
            language: 'ja',
            original: 'はい',
            translation: '好的',
            corrected: true,
            speaker: '2',
            start: Duration(seconds: 5),
          ),
        ],
        minutes: '## 摘要',
        minutesLanguage: 'ja',
      );

  Future<(Directory, FileRecordStore)> fileStore() async {
    final directory = await Directory.systemTemp.createTemp('kotoba_records');
    addTearDown(() => directory.delete(recursive: true));
    return (directory, FileRecordStore(() async => directory));
  }

  test('记录写到文件里，读回来内容完整，新的排前面', () async {
    final (_, store) = await fileStore();

    await store.save(record('1', DateTime(2026, 12, 1)));
    await store.save(record('2', DateTime(2026, 12, 5)));
    final records = await store.list();

    expect(records.map((r) => r.id), ['2', '1']);
    final saved = records.first;
    expect(saved.duration, const Duration(seconds: 90));
    expect(saved.minutes, '## 摘要');
    expect(saved.minutesLanguage, 'ja');
    final sentence = saved.sentences.single;
    expect((sentence.original, sentence.translation, sentence.corrected), ('はい', '好的', true));
    expect((sentence.speaker, sentence.start), ('2', const Duration(seconds: 5)));
    expect(saved.title, '好的');
  });

  test('可以删除；损坏的文件跳过但不删', () async {
    final (directory, store) = await fileStore();
    await store.save(record('1', DateTime(2026, 12, 1)));
    final broken = File('${directory.path}/broken.json');
    await broken.writeAsString('{坏的');

    expect((await store.list()).single.id, '1');
    await store.delete('1');

    expect(await store.list(), isEmpty);
    expect(await broken.exists(), isTrue);
  });

  (ProviderContainer, LiveController) setUpController(Fakes fakes) {
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    return (container, container.read(liveProvider.notifier));
  }

  test('说完的句子立即保存，开始新会议后另存一条', () async {
    final fakes = Fakes();
    final (container, controller) = setUpController(fakes);

    await controller.start();
    fakes.mic.audio.add(Uint8List(64000));
    fakes.session.incoming.add(response([token('一'), token('<end>', status: 'none')]));
    await pumpEventQueue();
    // 还在录音时就已经落盘
    expect(fakes.records.saved.values.single.sentences.single.original, '一');

    await controller.stop();
    await pumpEventQueue();
    expect(fakes.records.saved.values.single.duration, const Duration(seconds: 2));

    controller.clear();
    fakes.newSession();
    await controller.start();
    fakes.session.incoming.add(response([token('二'), token('<end>', status: 'none')]));
    await controller.stop();
    await pumpEventQueue();

    expect(fakes.records.saved.length, 2);
    expect(container.read(recordsProvider).map((r) => r.sentences.single.original), ['二', '一']);
  });

  test('生成的纪要存进对应的记录，之后继续录音不会丢', () async {
    final fakes = Fakes(settings: llmSettings)..llm.reply = (_) => Stream.value('## 摘要');
    final (container, controller) = setUpController(fakes);

    await controller.start();
    fakes.session.incoming.add(response([token('一'), token('<end>', status: 'none')]));
    await pumpEventQueue();
    final live = container.read(liveProvider);
    await container.read(minutesProvider.notifier).generate(live.recordId!, live.sentences);
    fakes.session.incoming.add(response([token('二'), token('<end>', status: 'none')]));
    await pumpEventQueue();

    final saved = fakes.records.saved.values.single;
    expect(saved.minutes, '## 摘要');
    expect(saved.sentences.length, 2);
  });
}
