import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/llm/llm_client.dart';
import 'package:kotoba_ai/core/llm/prompts.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/settings/settings_store.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';

import 'fakes.dart';

const text = 'もう食べちゃったから、とりあえず大丈夫';

void main() {
  test('解析标注：只要原句里出现的内容，最多四条', () {
    final notes = parseNotes(
      '口语|とりあえず|暂且、先\n语法｜ちゃった｜「てしまった」的口语形，表示做完了\n口语|やばい|句子里没有\n'
      '其他|もう|类型不对\n语法|から|表示原因\n口语|大丈夫|没问题\n口语|食べ|第五条\n无',
      text,
    );

    expect(notes.map((n) => (n.kind, n.text)), [('口语', 'とりあえず'), ('语法', 'ちゃった'), ('语法', 'から'), ('口语', '大丈夫')]);
    expect(parseNotes('无', text), isEmpty);
  });

  Future<(ProviderContainer, Fakes)> speak(AppSettings settings, {String language = 'ja'}) async {
    final fakes = Fakes(settings: settings)
      ..llm.reply = (request) =>
          Stream.value(request.system.contains('校对员') ? '<原文>$text</原文><译文>已经吃过了，暂时没事</译文>' : '口语|とりあえず|暂且、先');
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    await container.read(liveProvider.notifier).start();
    final ja = language == 'ja';
    fakes.session.incoming.add(
      response([
        token(ja ? text : '先这样吧', language: language),
        token(ja ? '暂时没事' : 'とりあえずこれで', status: 'translation', language: ja ? 'zh' : 'ja'),
        token('<end>', status: 'none'),
      ]),
    );
    await pumpEventQueue();
    return (container, fakes);
  }

  test('开启后给日语句子加上标注并存进记录', () async {
    final (container, fakes) = await speak(llmSettings.copyWith(annotate: true));

    final sentence = container.read(liveProvider).sentences.single;
    expect(sentence.notes.single.text, 'とりあえず');
    final saved = fakes.records.saved.values.single;
    expect(MeetingRecord.fromJson(saved.toJson()).sentences.single.notes.single.explanation, '暂且、先');
  });

  test('说中文时标注日语译文', () async {
    final (container, fakes) = await speak(llmSettings.copyWith(annotate: true), language: 'zh');

    expect(fakes.llm.requests.single.user, contains('とりあえずこれで'));
    expect(container.read(liveProvider).sentences.single.notes.single.text, 'とりあえず');
  });

  test('和校对一起开时在校对结果上标注', () async {
    final (container, fakes) = await speak(llmSettings.copyWith(annotate: true, correction: true));

    final sentence = container.read(liveProvider).sentences.single;
    expect((sentence.corrected, sentence.notes.length), (true, 1));
    expect(fakes.llm.requests.length, 2);
  });

  test('没开启时不请求', () async {
    final (_, fakes) = await speak(llmSettings);

    expect(fakes.llm.requests, isEmpty);
  });

  test('标注失败时保留句子并提示', () async {
    final fakes = Fakes(settings: llmSettings.copyWith(annotate: true))
      ..llm.reply = (_) => Stream.error(const LlmException('限流'));
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    await container.read(liveProvider.notifier).start();
    fakes.session.incoming.add(response([token(text), token('<end>', status: 'none')]));
    await pumpEventQueue();

    expect(container.read(liveProvider).sentences.single.original, text);
    expect(container.read(liveProvider).notice, contains('限流'));
  });

  test('请求只带这一句日语', () {
    final request = notesRequest(llmSettings, text);

    expect(request.user, contains(text));
    expect(request.model, llmSettings.correctionModel);
    expect(request.quick, isTrue);
  });
}
