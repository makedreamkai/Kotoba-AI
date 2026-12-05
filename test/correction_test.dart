import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/llm/prompts.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';

import 'fakes.dart';

void main() {
  const sentence = Sentence(language: 'ja', original: '来週の機関で確認します', translation: '下周在机关确认');

  test('校对请求要求同时给出原文和译文，且只改识别错误', () {
    final request = correctionRequest(llmSettings, sentence: sentence, context: const [], targetLanguage: 'zh');

    expect(request.system, allOf(contains('<原文>'), contains('<译文>'), contains('识别错误'), contains('拿不准')));
  });

  test('按标签取出修正后的原文和译文', () {
    final result = parseCorrection('<原文>来週の期間で確認します</原文>\n<译文>下周期间确认</译文>', sentence);

    expect(result, (original: '来週の期間で確認します', translation: '下周期间确认'));
  });

  test('只回了译文时原文不动', () {
    expect(parseCorrection('下周确认', sentence), (original: sentence.original, translation: '下周确认'));
  });

  test('格式残缺或改得面目全非时整句不改', () {
    const unchanged = (original: '来週の機関で確認します', translation: '下周在机关确认');

    expect(parseCorrection('<原文>来週の期間で', sentence), unchanged);
    expect(parseCorrection('', sentence), unchanged);
    expect(parseCorrection('<原文>はい</原文><译文>好</译文>', sentence), unchanged);
    expect(parseCorrection('<原文>${'長い' * 40}</原文><译文>很长</译文>', sentence), unchanged);
    expect(parseCorrection('<原文>来週の期間で確認します</原文><译文>${'很长' * 100}</译文>', sentence), unchanged);
  });

  test('修正过的原文替换显示内容，识别结果保留并随记录保存', () async {
    final fakes = Fakes(settings: llmSettings.copyWith(correction: true))
      ..llm.reply = (_) => Stream.value('<原文>来週の期間で確認します</原文><译文>下周期间确认</译文>');
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);

    await container.read(liveProvider.notifier).start();
    fakes.session.incoming.add(response([
      token(sentence.original),
      token(sentence.translation, status: 'translation', language: 'zh'),
      token('<end>', status: 'none'),
    ]));
    await pumpEventQueue();

    final result = container.read(liveProvider).sentences.single;
    expect((result.original, result.translation), ('来週の期間で確認します', '下周期间确认'));
    expect((result.recognized, result.corrected), (sentence.original, true));
    final saved = fakes.records.saved.values.single;
    expect(MeetingRecord.fromJson(saved.toJson()).sentences.single.recognized, sentence.original);
  });

  test('只改了译文时不记识别原文', () {
    final result = sentence.withCorrection(original: sentence.original, translation: '下周确认');

    expect((result.recognized, result.corrected), ('', true));
  });
}
