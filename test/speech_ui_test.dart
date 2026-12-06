import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import 'package:kotoba_ai/app.dart';
import 'package:kotoba_ai/core/speech/speech_prefs.dart';
import 'package:kotoba_ai/features/speech/voice_clone_page.dart';

import 'fakes.dart';

Future<void> open(WidgetTester tester, Fakes fakes) async {
  await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// 取消音频订阅要靠真实事件循环推进，虚拟时钟里走不完。
Future<void> drain(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> record(WidgetTester tester, Fakes fakes, int seconds) async {
  await tap(tester, find.byKey(const Key('clone_record')));
  fakes.mic.audio.add(Uint8List(seconds * 32000));
  await tester.pump();
  await tester.tap(find.byKey(const Key('clone_record')));
  await drain(tester);
}

Future<void> openClone(WidgetTester tester, Fakes fakes) async {
  await open(tester, fakes);
  await tap(tester, find.byKey(const Key('speak_zh')));
  await tap(tester, find.text('声音克隆'));
  await tap(tester, find.text('确认'));
}

bool enabled(WidgetTester tester, String label) =>
    tester.widget<shad.PrimaryButton>(find.widgetWithText(shad.PrimaryButton, label)).onPressed != null;

void main() {
  testWidgets('主页按语言分别开关播报', (tester) async {
    final fakes = Fakes();
    await open(tester, fakes);
    expect(find.byKey(const Key('speak_ja')), findsOneWidget);

    await tap(tester, find.byKey(const Key('speak_zh')));
    expect(find.text('只朗读翻译成中文的内容'), findsOneWidget);
    await tap(tester, find.byKey(const Key('speak_switch')));
    await tap(tester, find.text('2 秒'));

    final prefs = fakes.speech.value;
    expect((prefs.of('zh').enabled, prefs.of('zh').delaySeconds, prefs.of('ja').enabled), (true, 2, false));
  });

  testWidgets('试听用当前音色', (tester) async {
    final fakes = Fakes();
    await open(tester, fakes);
    await tap(tester, find.byKey(const Key('speak_ja')));

    await tester.ensureVisible(find.text('试听'));
    await tester.tap(find.text('试听'));
    await tester.pump();
    await tester.pump();
    fakes.player.complete();
    await tester.pumpAndSettle();

    expect((fakes.voices.spoken.single.$1, fakes.voices.spoken.single.$2), ('ja', defaultVoice));
  });

  testWidgets('试听合成时给出提示，且不能重复点', (tester) async {
    final fakes = Fakes()..voices.synthesizing = Completer<void>();
    await open(tester, fakes);
    await tap(tester, find.byKey(const Key('speak_ja')));

    await tester.ensureVisible(find.text('试听'));
    await tester.tap(find.text('试听'));
    await tester.pump();
    await tester.pump();

    expect(find.text('生成中…'), findsOneWidget);
    await tester.tap(find.text('生成中…'));
    await tester.pump();
    expect(fakes.voices.spoken.length, 1);

    fakes.voices.synthesizing!.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('播放中…'), findsOneWidget);
    fakes.player.complete();
    await tester.pumpAndSettle();
    expect(find.text('试听'), findsOneWidget);
  });

  testWidgets('声音克隆：朗读一段话、试听、确认后使用', (tester) async {
    final fakes = Fakes();
    await openClone(tester, fakes);
    expect(find.text('录制声音'), findsOneWidget);
    expect(find.textContaining('点击开始录音'), findsOneWidget);
    expect(enabled(tester, '下一步'), isFalse);

    await record(tester, fakes, 12);
    expect(enabled(tester, '下一步'), isTrue);
    await tap(tester, find.widgetWithText(shad.PrimaryButton, '下一步'));

    expect(find.text('声音克隆已就绪'), findsOneWidget);
    await tester.tap(find.byKey(const Key('clone_preview')));
    await tester.pump();
    await tester.pump();
    fakes.player.complete();
    await tester.pumpAndSettle();
    expect(fakes.voices.spoken.single.$2, 'voice-1');

    await tap(tester, find.widgetWithText(shad.PrimaryButton, '确认'));

    expect(find.byType(VoiceClonePage), findsNothing);
    expect(fakes.speech.value.cloneId, 'voice-1');
    expect(fakes.voices.deleted, isEmpty);
    expect(find.text('重新克隆'), findsOneWidget);
    expect(find.text('我的声音'), findsOneWidget);
  });

  testWidgets('录得太短不能下一步，没确认就返回会删掉音色', (tester) async {
    final fakes = Fakes();
    await openClone(tester, fakes);
    await record(tester, fakes, 4);
    expect(enabled(tester, '下一步'), isFalse);

    await tap(tester, find.byKey(const Key('clone_redo')));
    await record(tester, fakes, 12);
    await tap(tester, find.widgetWithText(shad.PrimaryButton, '下一步'));
    Navigator.of(tester.element(find.byType(VoiceClonePage))).pop();
    await tester.pumpAndSettle();

    expect(fakes.voices.deleted, ['voice-1']);
    expect(fakes.speech.value.cloneId, '');
  });

  testWidgets('删除我的声音要先确认', (tester) async {
    final fakes = Fakes()
      ..speech.value = const SpeechPrefs(
        cloneId: 'mine',
        languages: {'zh': LanguageSpeech(voice: 'mine')},
      );
    await open(tester, fakes);
    await tap(tester, find.byKey(const Key('speak_zh')));

    await tap(tester, find.byKey(const Key('clone_delete')));
    await tap(tester, find.widgetWithText(shad.ComponentTheme<shad.DestructiveButtonTheme>, '删除'));

    expect(fakes.voices.deleted, ['mine']);
    expect(fakes.speech.value.of('zh').voice, defaultVoice);
  });
}
