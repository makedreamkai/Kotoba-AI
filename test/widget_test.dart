import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import 'package:kotoba_ai/app.dart';

import 'fakes.dart';

void main() {
  Future<void> pumpApp(WidgetTester tester, Fakes fakes) async {
    // 用常见手机尺寸，顺便检查窄屏不溢出
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
  }

  /// 等顶部轻提示自己消失，它的定时器不能留到测试结束。
  Future<void> dismissToasts(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  testWidgets('首页显示名称、计时、语言对和开始按钮', (tester) async {
    await pumpApp(tester, Fakes());

    expect(find.text('Kotoba-AI'), findsOneWidget);
    expect(find.text('00:00:00'), findsOneWidget);
    expect(find.text('ja ⇄ zh'), findsOneWidget);
    expect(find.text('麦克风声音'), findsOneWidget);
    expect(find.byKey(const Key('start_button')), findsOneWidget);
  });

  testWidgets('开始后显示原文和译文，仅看译文时隐藏原文', (tester) async {
    final fakes = Fakes();
    await pumpApp(tester, fakes);

    await tester.tap(find.byKey(const Key('start_button')));
    await tester.pump();
    fakes.session.incoming.add(response([
      token('今日はいい天気ですね'),
      token('今天天气真好', status: 'translation', language: 'zh'),
      token('<end>', status: 'none'),
    ]));
    await tester.pump();

    expect(find.text('聆听中'), findsOneWidget);
    expect(find.text('今日はいい天気ですね'), findsOneWidget);
    expect(find.text('今天天气真好'), findsOneWidget);

    await tester.tap(find.byKey(const Key('translation_only_button')));
    await tester.pump();
    expect(find.text('今日はいい天気ですね'), findsNothing);
    expect(find.text('今天天气真好'), findsOneWidget);
  });

  testWidgets('没有 Key 时可以去设置页保存', (tester) async {
    final fakes = Fakes(apiKey: '');
    await pumpApp(tester, fakes);

    await tester.tap(find.byKey(const Key('start_button')));
    await tester.pump();
    await tester.tap(find.text('去设置'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('api_key_field')), '  my-key  ');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(fakes.store.settings.apiKey, 'my-key');
    expect(find.text('Kotoba-AI'), findsOneWidget);
  });

  /// 说一句话然后点停止，停在会议记录页。
  Future<void> recordOneSentence(WidgetTester tester, Fakes fakes) async {
    await tester.tap(find.byKey(const Key('start_button')));
    await tester.pump();
    fakes.session.incoming.add(response([
      token('来週リリースします', speaker: '1', startMs: 5000),
      token('下周发布', status: 'translation', language: 'zh'),
      token('<end>', status: 'none'),
    ]));
    await tester.pump();
    await tester.tap(find.byKey(const Key('stop_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(shad.PrimaryButton, '结束'));
    // 取消音频订阅要靠真实事件循环推进，虚拟时钟里走不完
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('停止后跳到会议记录，点开始总结生成纪要', (tester) async {
    final fakes = Fakes(settings: llmSettings)..llm.reply = (_) => Stream.value('## 摘要\n- **发布**：下周');
    await pumpApp(tester, fakes);
    await recordOneSentence(tester, fakes);

    expect(find.text('会议记录'), findsOneWidget);
    expect(find.text('AI自动总结会议纪要'), findsOneWidget);
    expect(fakes.llm.requests, isEmpty);

    await tester.tap(find.text('开始总结'));
    await tester.pumpAndSettle();

    // Markdown 符号不直接显示出来
    expect(find.text('摘要', findRichText: true), findsOneWidget);
    expect(find.text('发布：下周', findRichText: true), findsOneWidget);
    expect(find.byTooltip('导出纪要'), findsOneWidget);
    expect(find.byTooltip('复制纪要'), findsOneWidget);
  });

  testWidgets('原文页显示发言人和时间，可以导出和逐句复制', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    final fakes = Fakes();
    await pumpApp(tester, fakes);
    await recordOneSentence(tester, fakes);

    await tester.tap(find.byKey(const Key('tab_transcript')));
    await tester.pumpAndSettle();
    expect(find.text('发言人 1'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^\d\d:\d\d:\d\d$')), findsWidgets);

    Future<(String, String)> export(String format) async {
      await tester.tap(find.byTooltip('导出聊天记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(format));
      await tester.pumpAndSettle();
      return fakes.shared.last;
    }

    final (name, content) = await export('Markdown 文件');
    expect(name, allOf(startsWith('聊天记录-'), endsWith('.md')));
    expect(content, contains('来週リリースします'));

    final (pdfName, pdf) = await export('PDF 文件');
    expect(pdfName, allOf(startsWith('聊天记录-'), endsWith('.pdf')));
    expect(pdf, allOf(startsWith('PDF:'), contains('来週リリースします')));

    await tester.tap(find.byTooltip('复制原文'));
    await tester.pump();
    expect(copied.single, '来週リリースします');

    // 关掉记录页回到同传界面
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('Kotoba-AI'), findsOneWidget);
    await dismissToasts(tester);
  });

  testWidgets('记录列表可以打开历史记录，确认后删除', (tester) async {
    final fakes = Fakes();
    await pumpApp(tester, fakes);
    await recordOneSentence(tester, fakes);

    await tester.tap(find.text('记录列表'));
    await tester.pumpAndSettle();
    expect(find.text('下周发布'), findsOneWidget);

    await tester.tap(find.text('下周发布'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tab_transcript')));
    await tester.pumpAndSettle();
    expect(find.text('来週リリースします'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('history_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    expect(fakes.records.saved, isNotEmpty);
    await tester.tap(find.widgetWithText(shad.DestructiveButton, '删除'));
    await tester.pumpAndSettle();

    expect(fakes.records.saved, isEmpty);
    expect(find.text('还没有记录'), findsOneWidget);

    // 删掉的是当前这场会议，同传界面也要清空，避免又被存回去
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('来週リリースします'), findsNothing);
  });

  testWidgets('实用日语页从日语对话提取表达，并导出 PDF', (tester) async {
    final fakes = Fakes(settings: llmSettings)
      ..llm.reply = (_) => Stream.value('## 1. リリースする\n\n* 发布\n\n| 表达 | 意思 |\n|---|---|\n| 出す | 推出 |');
    await pumpApp(tester, fakes);
    await recordOneSentence(tester, fakes);

    await tester.tap(find.byKey(const Key('tab_phrases')));
    await tester.pumpAndSettle();
    expect(fakes.llm.requests, isEmpty);
    await tester.tap(find.text('开始提取'));
    await tester.pumpAndSettle();

    expect(find.text('1. リリースする', findRichText: true), findsOneWidget);
    expect(find.text('推出', findRichText: true), findsOneWidget);

    await tester.tap(find.byTooltip('导出实用日语'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PDF 文件'));
    await tester.pumpAndSettle();
    final (name, content) = fakes.shared.last;
    expect(name, allOf(startsWith('实用日语-'), endsWith('.pdf')));
    expect(content, allOf(startsWith('PDF:# 实用日语'), contains('リリースする')));
    await dismissToasts(tester);
  });

  testWidgets('没有日语对话时不能提取', (tester) async {
    final fakes = Fakes(settings: llmSettings);
    await pumpApp(tester, fakes);
    await tester.tap(find.byKey(const Key('start_button')));
    await tester.pump();
    fakes.session.incoming.add(response([token('好的', language: 'zh'), token('<end>', status: 'none')]));
    await tester.pump();
    await tester.tap(find.byKey(const Key('stop_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(shad.PrimaryButton, '结束'));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('tab_phrases')));
    await tester.pumpAndSettle();

    expect(find.text('这条记录里没有日语对话'), findsOneWidget);
    expect(tester.widget<shad.PrimaryButton>(find.widgetWithText(shad.PrimaryButton, '开始提取')).onPressed, isNull);
  });

  testWidgets('原文被修正时可以点开看识别结果', (tester) async {
    final fakes = Fakes(settings: llmSettings.copyWith(correction: true))
      ..llm.reply = (_) => Stream.value('<原文>来週リリースします</原文><译文>下周发布</译文>');
    await pumpApp(tester, fakes);

    await tester.tap(find.byKey(const Key('start_button')));
    await tester.pump();
    fakes.session.incoming.add(response([
      token('来週リリーフします'),
      token('下周救援', status: 'translation', language: 'zh'),
      token('<end>', status: 'none'),
    ]));
    await tester.pumpAndSettle();

    expect(find.text('来週リリースします'), findsOneWidget);
    expect(find.textContaining('来週リリーフします'), findsNothing);
    await tester.tap(find.text('已校对 · 看识别原文'));
    await tester.pumpAndSettle();
    expect(find.text('识别结果：来週リリーフします'), findsOneWidget);
  });

  /// 等录音订阅在真实事件循环里取消完。
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('暂停和停止分开，停止要二次确认', (tester) async {
    final fakes = Fakes();
    await pumpApp(tester, fakes);
    expect(find.byKey(const Key('stop_button')), findsNothing);

    await tester.tap(find.byKey(const Key('start_button')));
    await tester.pump();
    fakes.session.incoming.add(response([token('はい'), token('<end>', status: 'none')]));
    await tester.pump();

    await tester.tap(find.byKey(const Key('start_button')));
    await settle(tester);
    expect(find.text('已暂停'), findsOneWidget);
    expect(find.text('会议记录'), findsNothing);

    await tester.tap(find.byKey(const Key('start_button')));
    await tester.pump();
    expect(find.text('聆听中'), findsOneWidget);

    await tester.tap(find.byKey(const Key('stop_button')));
    await tester.pumpAndSettle();
    expect(find.text('结束本次会议？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('聆听中'), findsOneWidget);
    expect(fakes.mic.recording, isTrue);

    await tester.tap(find.byKey(const Key('stop_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(shad.PrimaryButton, '结束'));
    await settle(tester);
    expect(find.text('会议记录'), findsOneWidget);
  });

  testWidgets('悬浮窗里只显示带时间的字幕', (tester) async {
    final fakes = Fakes();
    await pumpApp(tester, fakes);
    await tester.tap(find.byKey(const Key('start_button')));
    await tester.pump();
    fakes.session.incoming.add(response([
      token('こんにちは', speaker: '1'),
      token('你好', status: 'translation', language: 'zh'),
      token('<end>', status: 'none'),
    ]));
    await tester.pump();
    await tester.tap(find.byTooltip('悬浮窗'));
    expect(fakes.background.pipRequests, 1);

    // 系统把窗口缩小成悬浮窗
    tester.view.physicalSize = const Size(240, 135);
    fakes.background.inPip.value = true;
    await tester.pump();

    expect(find.text('こんにちは'), findsOneWidget);
    expect(find.text('你好'), findsOneWidget);
    expect(find.textContaining(RegExp(r'\d\d:\d\d:\d\d  发言人 1')), findsOneWidget);
    expect(find.text('麦克风声音'), findsNothing);

    tester.view.physicalSize = const Size(360, 740);
    fakes.background.inPip.value = false;
    await tester.pump();
    expect(find.text('麦克风声音'), findsOneWidget);
  });

  testWidgets('校对过的译文带成功图标', (tester) async {
    final fakes = Fakes(settings: llmSettings.copyWith(correction: true))
      ..llm.reply = (_) => Stream.value('下周上线');
    await pumpApp(tester, fakes);

    await tester.tap(find.byKey(const Key('start_button')));
    await tester.pump();
    fakes.session.incoming.add(response([
      token('来週リリースします'),
      token('下周发布', status: 'translation', language: 'zh'),
      token('<end>', status: 'none'),
    ]));
    await tester.pumpAndSettle();

    expect(find.text('已校对'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
  });

  testWidgets('设置页可以保存大模型接口和术语表', (tester) async {
    final fakes = Fakes();
    await pumpApp(tester, fakes);

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    Future<void> fill(String key, String text) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.enterText(find.byKey(Key(key)), text);
    }

    await fill('llm_url_field', ' https://llm.example ');
    await fill('llm_key_field', 'abc');
    await fill('glossary_field', '田中=田中部长');
    await tester.ensureVisible(find.byKey(const Key('correction_switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('correction_switch')));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final saved = fakes.store.settings;
    expect(saved.apiKey, 'test-key');
    expect(saved.llmBaseUrl, 'https://llm.example');
    expect(saved.llmKey, 'abc');
    expect(saved.glossary, '田中=田中部长');
    expect(saved.correction, isTrue);
    expect(saved.minutesModel, 'claude-sonnet-5-5');
  });

  testWidgets('点语言对可以互换语言', (tester) async {
    await pumpApp(tester, Fakes());

    await tester.tap(find.text('ja ⇄ zh'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('swap_languages')));
    await tester.pumpAndSettle();

    expect(find.text('zh ⇄ ja'), findsOneWidget);
  });

  /// 下拉列表展开时会一直跟随定位、不停刷帧，不能用 pumpAndSettle。
  Future<void> pumpPopup(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('语言选择器可以换语言', (tester) async {
    await pumpApp(tester, Fakes());

    await tester.tap(find.text('ja ⇄ zh'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('中文 (zh)'));
    await pumpPopup(tester);
    await tester.tap(find.text('英语 (en)'));
    await tester.pumpAndSettle();

    expect(find.text('ja ⇄ en'), findsOneWidget);
  });

  testWidgets('更多菜单可以打开设置', (tester) async {
    await pumpApp(tester, Fakes());

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    expect(find.text('开始新会议'), findsOneWidget);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('api_key_field')), findsOneWidget);
    expect(find.text('开始新会议'), findsNothing);
  });

  testWidgets('纪要语言可以在记录页选择', (tester) async {
    final fakes = Fakes(settings: llmSettings)..llm.reply = (_) => Stream.value('## 摘要');
    await pumpApp(tester, fakes);
    await recordOneSentence(tester, fakes);

    await tester.tap(find.byTooltip('纪要语言'));
    await pumpPopup(tester);
    await tester.tap(find.text('🇯🇵 日语'));
    await tester.pumpAndSettle();

    expect(find.text('🇯🇵 日语'), findsOneWidget);
  });
}
