import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/llm/llm_client.dart';
import 'package:kotoba_ai/core/llm/prompts.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';
import 'package:kotoba_ai/features/phrases/phrases_controller.dart';
import 'package:kotoba_ai/features/records/records_controller.dart';

import 'fakes.dart';

const sentences = [Sentence(language: 'ja', original: '今日、いつもより忙しいね', translation: '今天比平时忙啊')];

String notes(int from, int count) =>
    [for (var i = from; i < from + count; i++) '## $i. 表达$i\n\n* 意思$i\n\n---'].join('\n\n');

void main() {
  test('读出已经列出的表达', () {
    expect(phraseTitles('## 1. いつもより\n* x\n### 🔸「a」和「b」\n##2. とりあえず \n## 小结'), ['いつもより', 'とりあえず']);
  });

  test('继续提取的请求带上已经列出的表达', () {
    final request = phrasesRequest(llmSettings, sentences: sentences, exclude: ['いつもより', 'とりあえず']);

    expect(request.user, allOf(contains('<已经列出>'), contains('いつもより'), contains('とりあえず')));
    expect(request.system, contains('不要再输出'));
    expect(phrasesRequest(llmSettings, sentences: sentences).user, isNot(contains('<已经列出>')));
  });

  test('新内容接在后面并连续编号，重复的表达丢掉', () {
    final merged = appendPhrases(notes(1, 2), '好的：\n\n## 1. 表达2\n\n* 重复\n\n## 2. 新表达\n\n* 新意思');

    expect(phraseTitles(merged), ['表达1', '表达2', '新表达']);
    expect(merged, contains('## 3. 新表达'));
    expect(merged, isNot(contains('重复')));
    expect(merged, isNot(contains('好的')));
  });

  test('没有新表达时原内容不变', () {
    expect(appendPhrases(notes(1, 2), '没有更多可以提取的表达了。'), notes(1, 2));
  });

  Future<(ProviderContainer, Fakes)> setUpRecord() async {
    final fakes = Fakes(settings: llmSettings);
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    final records = container.read(recordsProvider.notifier);
    await records.saveTranscript(id: 'r1', startedAt: DateTime(2026), duration: Duration.zero, sentences: sentences);
    await records.savePhrases('r1', notes(1, 30));
    return (container, fakes);
  }

  test('继续提取后新旧内容一起存进记录', () async {
    final (container, fakes) = await setUpRecord();
    fakes.llm.reply = (_) => Stream.value('## 31. 追加\n\n* 意思');

    await container.read(phrasesProvider.notifier).more('r1', sentences, notes(1, 30));
    await pumpEventQueue();

    final saved = fakes.records.saved['r1']!.phrases;
    expect(phraseTitles(saved).length, 31);
    expect(saved, startsWith('## 1. 表达1'));
    expect(container.read(phrasesProvider).exhausted, isFalse);
  });

  test('没有更多时给出提示，记录不变', () async {
    final (container, fakes) = await setUpRecord();
    fakes.llm.reply = (_) => Stream.value('没有更多可以提取的表达了。');

    await container.read(phrasesProvider.notifier).more('r1', sentences, notes(1, 30));
    await pumpEventQueue();

    expect(container.read(phrasesProvider).exhausted, isTrue);
    expect(container.read(phrasesProvider).text, notes(1, 30));
    expect(fakes.records.saved['r1']!.phrases, notes(1, 30));
  });

  test('继续提取中途失败时保留原来的内容', () async {
    final (container, fakes) = await setUpRecord();
    fakes.llm.reply = (_) async* {
      yield '## 31. 半截';
      throw const LlmException('网络错误');
    };

    await container.read(phrasesProvider.notifier).more('r1', sentences, notes(1, 30));

    final state = container.read(phrasesProvider);
    expect((state.text, state.error), (notes(1, 30), '网络错误'));
    expect(fakes.records.saved['r1']!.phrases, notes(1, 30));
  });
}
