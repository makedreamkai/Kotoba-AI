import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/llm/llm_client.dart';
import 'package:kotoba_ai/core/llm/prompts.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';
import 'package:kotoba_ai/features/minutes/minutes_controller.dart';

import 'fakes.dart';

void main() {
  const sentences = [Sentence(language: 'ja', original: '来週リリースします', translation: '下周发布')];

  test('纪要请求带上原文、译文、术语表和输出语言', () {
    final request = minutesRequest(llmSettings.copyWith(glossary: 'リリース=发版'), sentences: sentences, language: 'ja');

    expect(request.model, 'claude-sonnet-5-5');
    expect(request.user, allOf(contains('来週リリースします'), contains('下周发布'), contains('リリース=发版')));
    expect(request.system, contains('日语'));
  });

  test('导出的 Markdown 可以附双语全文', () {
    final date = DateTime(2026, 12, 5, 9, 7);
    final plain = exportMarkdown('## 摘要\n内容', sentences, includeTranscript: false, date: date);
    final full = exportMarkdown('## 摘要\n内容', sentences, includeTranscript: true, date: date);

    expect(plain, allOf(startsWith('# 会议纪要 2026-12-05 09:07'), contains('## 摘要'), isNot(contains('来週'))));
    expect(full, allOf(contains('## 双语全文'), contains('来週リリースします'), contains('下周发布')));
  });

  test('聊天记录可以单独导出，没有译文的句子只写原文', () {
    final text = exportChat(
      const [...sentences, Sentence(language: 'zh', original: '好的', translation: '')],
      date: DateTime(2026, 12, 5, 9, 7),
    );

    expect(text, startsWith('# 聊天记录 2026-12-05 09:07\n'));
    expect(text, contains('来週リリースします  \n**下周发布**\n'));
    expect(text, contains('好的'));
    expect(text, isNot(contains('****')));
  });

  (ProviderContainer, MinutesController) setUpController(Fakes fakes) {
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    return (container, container.read(minutesProvider.notifier));
  }

  test('生成纪要并记住它属于哪条记录', () async {
    final fakes = Fakes(settings: llmSettings)..llm.reply = (_) => Stream.fromIterable(['## 摘要', '\n下周发布']);
    final (container, controller) = setUpController(fakes);

    await controller.generate('r1', sentences);

    final state = container.read(minutesProvider);
    expect(state.text, '## 摘要\n下周发布');
    expect(state.generating, isFalse);
    expect(state.recordId, 'r1');
  });

  test('没有配置大模型时提示去设置', () async {
    final fakes = Fakes();
    final (container, controller) = setUpController(fakes);

    await controller.generate('r1', sentences);

    expect(container.read(minutesProvider).needsSettings, isTrue);
    expect(fakes.llm.requests, isEmpty);
  });

  test('生成失败时显示原因', () async {
    final fakes = Fakes(settings: llmSettings)..llm.reply = (_) => Stream.error(const LlmException('超时'));
    final (container, controller) = setUpController(fakes);

    await controller.generate('r1', sentences);

    expect(container.read(minutesProvider).error, contains('超时'));
  });

  test('导出和纪要请求带发言人和时间', () {
    const spoken = [
      Sentence(language: 'ja', original: 'はい', translation: '好的', speaker: '2', start: Duration(seconds: 65)),
    ];

    expect(exportChat(spoken, date: DateTime(2026, 12, 5)), contains('发言人 2  01:05  \nはい'));
    expect(minutesRequest(llmSettings, sentences: spoken, language: 'zh').user, contains('[发言人 2]'));
  });
}
