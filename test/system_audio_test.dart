import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:kotoba_ai/app.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/speech/speech_prefs.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';

import 'fakes.dart';

Map<String, dynamic> said() => response([
  token('来週リリースします'),
  token('下周发布', status: 'translation', language: 'zh'),
  token('<end>', status: 'none'),
]);

void main() {
  test('采集手机声音时不开麦克风、不朗读，记录带标记', () async {
    final fakes = Fakes()..speech.value = const SpeechPrefs(languages: {'zh': LanguageSpeech(enabled: true)});
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    final live = container.read(liveProvider.notifier);

    await live.start(system: true);
    expect((fakes.mic.recording, fakes.systemAudio.recording), (false, true));
    fakes.systemAudio.audio.add(Uint8List(3200));
    fakes.session.incoming.add(said());
    await pumpEventQueue();
    expect(fakes.session.sent.single.length, 3200);
    await live.stop();
    await pumpEventQueue();

    expect(fakes.systemAudio.recording, isFalse);
    expect(fakes.voices.spoken, isEmpty);
    final saved = MeetingRecord.fromJson(fakes.records.saved.values.single.toJson());
    expect((saved.system, saved.title), (true, '手机声音 · 下周发布'));
  });

  test('下一场普通会议照常用麦克风', () async {
    final fakes = Fakes();
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    final live = container.read(liveProvider.notifier);
    await live.start(system: true);
    await live.stop();
    live.clear();

    await live.start();

    expect((fakes.mic.recording, fakes.systemAudio.recording), (true, false));
    expect(container.read(liveProvider).system, isFalse);
  });

  test('没有授权时说明原因', () async {
    final fakes = Fakes()..systemAudio.permission = false;
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);

    await container.read(liveProvider.notifier).start(system: true);

    final state = container.read(liveProvider);
    expect(state.status, LiveStatus.idle);
    expect(state.error, contains('授权'));
  });

  test('系统停止采集后保留内容并停在暂停', () async {
    final fakes = Fakes();
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    await container.read(liveProvider.notifier).start(system: true);
    fakes.session.incoming.add(said());

    fakes.systemAudio.audio.addError(StateError('stopped'));
    await pumpEventQueue();

    final state = container.read(liveProvider);
    expect((state.status, state.sentences.length), (LiveStatus.paused, 1));
    expect(state.error, contains('手机声音'));
  });

  testWidgets('从首页进入手机声音转写并开始', (tester) async {
    final fakes = Fakes();
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('system_audio_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始采集'));
    await tester.pumpAndSettle();
    fakes.session.incoming.add(said());
    await tester.pumpAndSettle();

    expect(find.text('来週リリースします'), findsOneWidget);
    expect(find.text('结束'), findsOneWidget);
    expect(fakes.mic.recording, isFalse);
  });

  testWidgets('等系统授权时不误报有未结束的录音', (tester) async {
    final fakes = Fakes()..systemAudio.asking = Completer<void>();
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('system_audio_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始采集'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('还没结束'), findsNothing);
    expect(find.text('连接中…  00:00'), findsOneWidget);
    fakes.systemAudio.asking!.complete();
    await tester.pumpAndSettle();
    expect(find.text('结束'), findsOneWidget);
  });

  test('没授权时不改动上一场的标记', () async {
    final fakes = Fakes();
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    final live = container.read(liveProvider.notifier);
    fakes.systemAudio.permission = false;

    await live.start(system: true);

    expect(container.read(liveProvider).system, isFalse);
  });

  testWidgets('iOS：开始和继续时弹出屏幕直播面板，采集中可以再次打开', (tester) async {
    final fakes = Fakes()..systemAudio.needsBroadcast = true;
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('system_audio_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始采集'));
    await tester.pumpAndSettle();
    expect(fakes.systemAudio.pickers, 1);

    fakes.systemAudio.audio.add(Uint8List(32000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('屏幕直播'));
    await tester.pumpAndSettle();
    expect(fakes.systemAudio.pickers, 2);

    // 暂停会结束直播，继续时要重新开始
    await tester.tap(find.text('暂停'));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    expect(fakes.systemAudio.pickers, 3);
  });

  testWidgets('iOS：面板打不开时说明原因', (tester) async {
    final fakes = Fakes()
      ..systemAudio.needsBroadcast = true
      ..systemAudio.pickerError = StateError('no extension');
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('system_audio_button')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('开始采集'));
    await tester.pumpAndSettle();

    expect(find.textContaining('打不开屏幕直播面板'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('一直没声音时给出提示', (tester) async {
    final fakes = Fakes();
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('system_audio_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始采集'));
    await tester.pumpAndSettle();

    fakes.systemAudio.audio.add(Uint8List(32000 * 9));
    await tester.pumpAndSettle();

    expect(find.textContaining('还没有收到声音'), findsOneWidget);
  });
}
