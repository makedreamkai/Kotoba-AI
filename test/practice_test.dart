import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import 'package:kotoba_ai/app.dart';
import 'package:kotoba_ai/core/llm/prompts.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';
import 'package:kotoba_ai/features/practice/review_controller.dart';
import 'package:kotoba_ai/features/records/records_controller.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

const sentences = [
  Sentence(language: 'ja', speaker: '1', original: '昨日、映画を見るました', translation: '昨天看了电影'),
  Sentence(language: 'ja', speaker: '2', original: 'どうでしたか', translation: '怎么样'),
];

Map<String, dynamic> said(String text, String speaker) => response([
  token(text, speaker: speaker),
  token('译', status: 'translation', language: 'zh', speaker: speaker),
  token('<end>', status: 'none'),
]);

void main() {
  test('批改请求按发言人带上整段对话，要求给正确说法', () {
    final request = reviewRequest(llmSettings, sentences: sentences);

    expect(request.user, allOf(contains('[发言人 1]'), contains('映画を見るました'), contains('[发言人 2]')));
    expect(request.system, allOf(contains('正确说法'), contains('语音识别'), contains('不要为了凑数')));
    expect(request.model, llmSettings.minutesModel);
  });

  test('练习对话做标记、不做校对，批改结果存进记录', () async {
    final fakes = Fakes(settings: llmSettings.copyWith(correction: true))
      ..llm.reply = (_) => Stream.value('## 总体评价\n不错');
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    final live = container.read(liveProvider.notifier);

    await live.start(practice: true);
    fakes.session.incoming.add(said('映画を見るました', '1'));
    await pumpEventQueue();
    await live.stop();
    // 校对会把学习者的错误改掉，练习时不能做
    expect(fakes.llm.requests, isEmpty);

    final state = container.read(liveProvider);
    await container.read(reviewProvider.notifier).generate(state.recordId!, state.sentences);
    await pumpEventQueue();

    final saved = MeetingRecord.fromJson(fakes.records.saved.values.single.toJson());
    expect((saved.practice, saved.review), (true, '## 总体评价\n不错'));
    expect(saved.title, startsWith('练习 · '));
    container.read(recordsProvider);
  });

  test('普通会议不带练习标记', () async {
    final fakes = Fakes();
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    final live = container.read(liveProvider.notifier);
    await live.start(practice: true);
    await live.stop();
    live.clear();
    await live.start();
    fakes.session.incoming.add(said('はい', '1'));
    await live.stop();
    await pumpEventQueue();

    expect(fakes.records.saved.values.single.practice, isFalse);
  });

  testWidgets('对话练习：开始、结束后自动批改', (tester) async {
    final fakes = Fakes(settings: llmSettings)..llm.reply = (_) => Stream.value('## 总体评价\n助词用得很好');
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('practice_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始对话'));
    await tester.pumpAndSettle();
    fakes.session.incoming.add(said('映画を見るました', '1'));
    await tester.pumpAndSettle();
    expect(find.text('映画を見るました'), findsOneWidget);

    await tester.tap(find.text('结束并批改'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(shad.PrimaryButton, '结束'));
    // 取消音频订阅要靠真实事件循环推进，虚拟时钟里走不完
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(find.textContaining('助词用得很好', findRichText: true), findsOneWidget);
    expect(fakes.llm.requests.single.system, contains('正确说法'));
  });

  testWidgets('等麦克风授权时不误报有未结束的会议', (tester) async {
    final fakes = Fakes()..mic.asking = Completer<void>();
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('practice_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始对话'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('先结束'), findsNothing);
    expect(find.text('连接中…  00:00'), findsOneWidget);
    fakes.mic.asking!.complete();
    await tester.pumpAndSettle();
    expect(find.text('结束并批改'), findsOneWidget);
  });

  testWidgets('会议进行中时不能开始练习', (tester) async {
    final fakes = Fakes();
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('start_button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('practice_button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('先结束'), findsOneWidget);
    expect(find.text('开始对话'), findsNothing);
  });
}
