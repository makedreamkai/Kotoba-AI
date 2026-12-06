import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:kotoba_ai/app.dart';
import 'package:kotoba_ai/features/practice/practice_page.dart';
import 'package:kotoba_ai/features/system_audio/system_audio_page.dart';

import 'fakes.dart';

Map<String, dynamic> said() => response([
  token('来週リリースします'),
  token('下周发布', status: 'translation', language: 'zh'),
  token('<end>', status: 'none'),
]);

Future<void> open(WidgetTester tester, Fakes fakes) async {
  await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> back(WidgetTester tester, Type page) async {
  Navigator.of(tester.element(find.byType(page))).pop();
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

void main() {
  testWidgets('练习进行中回到主页：不显示练习内容，只给返回入口', (tester) async {
    final fakes = Fakes();
    await open(tester, fakes);
    await tap(tester, find.byKey(const Key('practice_button')));
    await tap(tester, find.text('开始对话'));
    fakes.session.incoming.add(said());
    await tester.pumpAndSettle();

    await back(tester, PracticePage);

    expect(find.text('来週リリースします'), findsNothing);
    expect(find.text('对话练习进行中'), findsWidgets);
    expect(find.byKey(const Key('stop_button')), findsNothing);

    // 主按钮是回到练习，而不是暂停它
    await tap(tester, find.byKey(const Key('start_button')));
    expect(find.byType(PracticePage), findsOneWidget);
    expect(find.text('来週リリースします'), findsOneWidget);
    expect(fakes.mic.recording, isTrue);
  });

  testWidgets('手机声音转写结束后回到主页是干净的', (tester) async {
    final fakes = Fakes();
    await open(tester, fakes);
    await tap(tester, find.byKey(const Key('system_audio_button')));
    await tap(tester, find.text('开始采集'));
    fakes.systemAudio.audio.add(Uint8List(32000 * 3));
    fakes.session.incoming.add(said());
    await tester.pumpAndSettle();
    await tap(tester, find.text('结束'));
    await tester.tap(find.text('结束').last);
    await drain(tester);

    Navigator.of(tester.element(find.byType(Navigator).first)).popUntil((route) => route.isFirst);
    await tester.pumpAndSettle();

    expect(find.text('来週リリースします'), findsNothing);
    expect(find.text('未连接'), findsOneWidget);
    expect(find.text('00:00:00'), findsOneWidget);
    expect(fakes.records.saved.values.single.system, isTrue);
  });

  testWidgets('主页的会议内容不会因为进出其他功能而丢失', (tester) async {
    final fakes = Fakes();
    await open(tester, fakes);
    await tap(tester, find.byKey(const Key('start_button')));
    fakes.session.incoming.add(said());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('stop_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('结束').last);
    await drain(tester);
    Navigator.of(tester.element(find.byType(Navigator).first)).popUntil((route) => route.isFirst);
    await tester.pumpAndSettle();

    await tap(tester, find.byKey(const Key('practice_button')));
    await back(tester, PracticePage);

    expect(find.text('来週リリースします'), findsOneWidget);
  });

  testWidgets('别的功能开始失败，错误不带到主页', (tester) async {
    final fakes = Fakes()..systemAudio.permission = false;
    await open(tester, fakes);
    await tap(tester, find.byKey(const Key('system_audio_button')));
    await tap(tester, find.text('开始采集'));
    expect(find.textContaining('授权'), findsWidgets);

    await back(tester, SystemAudioPage);

    expect(find.text('没有获得声音采集授权'), findsNothing);
    await tap(tester, find.byKey(const Key('practice_button')));
    expect(find.text('没有获得声音采集授权'), findsNothing);
  });

  testWidgets('主页的错误只在主页显示', (tester) async {
    final fakes = Fakes()..mic.permission = false;
    await open(tester, fakes);
    await tap(tester, find.byKey(const Key('start_button')));
    expect(find.textContaining('麦克风权限'), findsOneWidget);

    await tap(tester, find.byKey(const Key('system_audio_button')));

    expect(find.textContaining('麦克风权限'), findsNothing);
  });

  testWidgets('练习结束后主页开始会议失败，错误照常显示', (tester) async {
    final fakes = Fakes();
    await open(tester, fakes);
    await tap(tester, find.byKey(const Key('practice_button')));
    await tap(tester, find.text('开始对话'));
    await tap(tester, find.text('结束并批改'));
    await tester.tap(find.text('结束').last);
    await drain(tester);
    // 没说话就结束会弹提示，等它自己消失
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await back(tester, PracticePage);
    fakes.mic.permission = false;

    await tap(tester, find.byKey(const Key('start_button')));

    expect(find.textContaining('麦克风权限'), findsOneWidget);
  });

  testWidgets('占用中的提示说清是哪个功能', (tester) async {
    final fakes = Fakes();
    await open(tester, fakes);
    await tap(tester, find.byKey(const Key('system_audio_button')));
    await tap(tester, find.text('开始采集'));
    await back(tester, SystemAudioPage);

    await tap(tester, find.byKey(const Key('practice_button')));

    expect(find.textContaining('手机声音转写还没结束'), findsOneWidget);
    expect(find.text('开始对话'), findsNothing);
  });
}
