import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba_ai/core/knowledge/knowledge.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/soniox/soniox_protocol.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';
import 'package:kotoba_ai/features/records/records_controller.dart';
import 'package:kotoba_ai/features/vocabulary/vocabulary_controller.dart';

import 'fakes.dart';

void main() {
  group('长句切分', () {
    final long = '${'あ' * 60}。';

    test('断句参数比默认更积极', () {
      final config = sonioxConfig('ja', 'zh');
      expect(config['max_endpoint_delay_ms'], 1200);
      expect(config['endpoint_sensitivity'], 0.2);
      expect(config.containsKey('context'), isFalse);
    });

    test('说得很长且译文跟上时在句末切开', () {
      final transcript = SonioxTranscript();
      transcript.feed(response([token(long), token('很长。', status: 'translation', language: 'zh')]));
      final done = transcript.feed(response([token('次です')]));
      expect(done.single.original, long);
      expect(done.single.translation, '很长。');
      expect(transcript.current!.original, '次です');
    });

    test('译文还没到句末时不切', () {
      final transcript = SonioxTranscript();
      transcript.feed(response([token(long), token('很长，', status: 'translation', language: 'zh')]));
      expect(transcript.feed(response([token('次です')])), isEmpty);
    });

    test('短句不切', () {
      final transcript = SonioxTranscript();
      transcript.feed(response([token('はい。'), token('好。', status: 'translation', language: 'zh')]));
      expect(transcript.feed(response([token('次です')])), isEmpty);
    });
  });

  group('知识库', () {
    const groups = [
      KnowledgeGroup(
        id: '1',
        name: '项目',
        enabled: true,
        entries: [KnowledgeEntry('田中', note: '人名'), KnowledgeEntry('見積もり', translation: '报价')],
      ),
      KnowledgeGroup(id: '2', name: '没勾选', entries: [KnowledgeEntry('別件')]),
    ];

    test('按行解析和还原，忽略空行和重复', () {
      final entries = parseEntries('田中|人名\n\n- 見積もり｜｜报价\n田中\n');
      expect(entries.map((e) => e.term), ['田中', '見積もり']);
      expect(entries[1].translation, '报价');
      expect(formatEntries(entries), '田中|人名|\n見積もり||报价');
    });

    test('只把勾选的词组交给语音识别', () {
      expect(sonioxContext(groups), {
        'terms': ['田中', '見積もり'],
        'translation_terms': [
          {'source': '見積もり', 'target': '报价'},
        ],
      });
      expect(sonioxContext(const []), isNull);
    });

    test('词太多时不超过上限', () {
      final many = KnowledgeGroup(
        id: '3',
        name: '大',
        enabled: true,
        entries: [for (var i = 0; i < 2000; i++) KnowledgeEntry('専門用語$i')],
      );
      final terms = sonioxContext([many])!['terms'] as List;
      expect(terms.join().length, lessThanOrEqualTo(maxContextChars));
    });

    test('开会时带给语音识别和校对', () async {
      final fakes = Fakes(settings: llmSettings.copyWith(correction: true));
      fakes.knowledge.groups = groups;
      final container = ProviderContainer(overrides: fakes.overrides);
      addTearDown(container.dispose);
      await container.read(liveProvider.notifier).start();
      expect(fakes.context!['terms'], contains('田中'));
      fakes.session.incoming.add(
        response([token('田中です'), token('我是田中', status: 'translation', language: 'zh'), token('<end>')]),
      );
      await pumpEventQueue();
      expect(fakes.llm.requests.single.user, allOf(contains('見積もり'), isNot(contains('別件'))));
    });
  });

  group('发言人改名', () {
    test('整场同步替换，之后的话也用新名字并存进记录', () async {
      final fakes = Fakes();
      final container = ProviderContainer(overrides: fakes.overrides);
      addTearDown(container.dispose);
      final controller = container.read(liveProvider.notifier);
      await controller.start();
      void say(String text) => fakes.session.incoming.add(response([token(text, speaker: '1'), token('<end>')]));
      say('一');
      controller.renameSpeaker('1', '田中');
      say('二');
      await pumpEventQueue();

      expect(container.read(liveProvider).sentences.map((s) => s.speakerLabel), ['田中', '田中']);
      final saved = fakes.records.saved.values.single;
      expect(MeetingRecord.fromJson(saved.toJson()).sentences.last.speakerLabel, '田中');
    });

    test('历史记录改名', () async {
      final fakes = Fakes();
      final container = ProviderContainer(overrides: fakes.overrides);
      addTearDown(container.dispose);
      final records = container.read(recordsProvider.notifier);
      await records.saveTranscript(
        id: 'a',
        startedAt: DateTime(2026),
        duration: Duration.zero,
        sentences: const [
          Sentence(language: 'ja', original: '一', translation: '', speaker: '1'),
          Sentence(language: 'ja', original: '二', translation: '', speaker: '2'),
        ],
      );
      await records.renameSpeaker('a', '2', '佐藤');
      expect(fakes.records.saved['a']!.sentences.map((s) => s.speakerLabel), ['发言人 1', '佐藤']);
    });
  });

  test('难点词汇单独生成并存进记录', () async {
    final fakes = Fakes(settings: llmSettings)..llm.reply = (_) => Stream.value('- **見積もり**：見積もりを出す');
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    const sentences = [Sentence(language: 'ja', original: '見積もりを出します', translation: '')];
    await container
        .read(recordsProvider.notifier)
        .saveTranscript(id: 'a', startedAt: DateTime(2026), duration: Duration.zero, sentences: sentences);
    await container.read(vocabularyProvider.notifier).generate('a', sentences);
    await pumpEventQueue();

    expect(fakes.llm.requests.single.system, contains('搭配'));
    final saved = fakes.records.saved['a']!;
    expect(MeetingRecord.fromJson(saved.toJson()).vocabulary, '- **見積もり**：見積もりを出す');
  });
}
