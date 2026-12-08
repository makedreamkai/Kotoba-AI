import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba_ai/app.dart';
import 'package:kotoba_ai/core/japanese/words.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/soniox/soniox_files.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';
import 'package:kotoba_ai/features/import/import_controller.dart';
import 'package:kotoba_ai/features/records/records_controller.dart';
import 'package:kotoba_ai/features/study/study_controller.dart';
import 'package:kotoba_ai/features/study/study_page.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

Map<String, dynamic> _spoken(String text, int ms) => {'text': text, 'start_ms': ms, 'end_ms': ms + 400, 'language': 'ja'};

Map<String, dynamic> _translated(String text) => {'text': text, 'translation_status': 'translation', 'language': 'zh'};

final _tokens = [
  _spoken('今日は', 0),
  _spoken('寒い。', 500),
  _translated('今天很冷。'),
  _spoken('帰ります。', 2000),
  _translated('我回去了。'),
];

void main() {
  test('整段转写按句切开，带播放位置，不带钟点', () {
    final sentences = sentencesFromTokens(_tokens);
    expect(sentences.map((s) => s.original), ['今日は寒い。', '帰ります。']);
    expect(sentences.first.translation, '今天很冷。');
    expect(sentences.last.start, const Duration(seconds: 2));
    expect(sentences.first.at, isNull);
    expect(sentences.first.marks, [(0, 0), (3, 500)]);
  });

  test('假名转罗马音', () {
    expect(romaji('きょう'), 'kyou');
    expect(romaji('ちょっと'), 'chotto');
    expect(romaji('がんばれません'), 'ganbaremasen');
    expect(romaji('コーヒー'), 'koohii');
    expect(romaji('は', particle: true), 'wa');
  });

  test('解析分词结果，和原句对不上的丢掉', () {
    final words = parseWords('1|今日/きょう/名詞 は/は/助詞 寒い/さむい/形容詞\n2|違う/ちがう/動詞', ['今日は寒い。', '帰ります。']);
    expect(words.keys, [0]);
    expect(words[0]!.map((w) => w.text), ['今日', 'は', '寒い']);
  });

  test('上传、转写、取结果后删掉服务器上的文件', () async {
    // 界面测试会让所有网络请求返回 400，这里要连本机的假服务
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final calls = <String>[];
    var polls = 0;
    Map<String, dynamic>? created;
    server.listen((request) async {
      calls.add('${request.method} ${request.uri.path}');
      final body = await request.fold(<int>[], (all, part) => all..addAll(part));
      Object reply = {};
      if (request.uri.path == '/v1/files') {
        expect(latin1.decode(body), contains('VIDEO'));
        reply = {'id': 'f1'};
      } else if (request.method == 'POST') {
        created = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
        reply = {'id': 't1', 'status': 'queued'};
      } else if (request.uri.path == '/v1/transcriptions/t1' && request.method == 'GET') {
        reply = {'status': ++polls < 2 ? 'processing' : 'completed'};
      } else if (request.uri.path.endsWith('/transcript')) {
        reply = {'tokens': _tokens};
      }
      request.response.add(utf8.encode(jsonEncode(reply)));
      await request.response.close();
    });
    final directory = await Directory.systemTemp.createTemp('kotoba');
    addTearDown(() => directory.delete(recursive: true));
    final file = await File('${directory.path}/a.mp4').writeAsString('VIDEO');

    final tokens = await SonioxFiles(
      origin: 'http://127.0.0.1:${server.port}',
      interval: Duration.zero,
    ).transcribe(apiKey: 'k', region: '', file: file, languageA: 'ja', languageB: 'zh');

    expect(tokens.length, _tokens.length);
    expect(created!['file_id'], 'f1');
    expect(created!['translation'], {'type': 'two_way', 'language_a': 'ja', 'language_b': 'zh'});
    expect(calls, containsAll(['DELETE /v1/transcriptions/t1', 'DELETE /v1/files/f1']));
  });

  test('导入链接后生成带视频的记录，删记录时视频一起删', () async {
    final fakes = Fakes()..transcriber.tokens = _tokens;
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);

    final id = await container.read(importProvider.notifier).import('https://youtu.be/abc');

    final record = fakes.records.saved[id]!;
    expect(record.title, '测试视频');
    expect(record.media, '$id.mp4');
    expect(record.sentences.length, 2);
    expect(MeetingRecord.fromJson(record.toJson()).sentences.first.marks, [(0, 0), (3, 500)]);
    await container.read(recordsProvider.notifier).delete(id!);
    expect(fakes.media.deleted, ['$id.mp4']);
  });

  test('转写失败时提示原因并删掉下载的视频', () async {
    final fakes = Fakes()..transcriber.error = const TranscribeException('余额不足');
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);

    expect(await container.read(importProvider.notifier).import('https://youtu.be/abc'), isNull);
    expect(container.read(importProvider).error, '余额不足');
    expect(fakes.media.deleted, hasLength(1));
  });

  test('分词结果存进记录', () async {
    final fakes = Fakes(settings: llmSettings)
      ..llm.reply = (_) => Stream.value('1|今日/きょう/名詞 は/は/助詞 寒い/さむい/形容詞');
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    await container
        .read(recordsProvider.notifier)
        .saveTranscript(
          id: 'a',
          startedAt: DateTime(2026),
          duration: Duration.zero,
          sentences: const [Sentence(language: 'ja', original: '今日は寒い。', translation: '今天很冷。')],
        );

    await container.read(studyProvider.notifier).annotate('a', 0);

    final saved = MeetingRecord.fromJson(fakes.records.saved['a']!.toJson());
    expect(saved.sentences.single.words.map((w) => w.reading), ['きょう', 'は', 'さむい']);
  });

  testWidgets('字幕页显示假名、罗马音和译文，点句子跳过去播', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fakes = Fakes()..transcriber.tokens = _tokens;
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    final id = await container.read(importProvider.notifier).import('https://youtu.be/abc');
    await container.read(recordsProvider.notifier).saveSentences(id!, [
      for (final s in fakes.records.saved[id]!.sentences)
        s.original.startsWith('今日')
            ? s.copyWith(words: const [Word('今日', 'きょう', '名詞'), Word('は', 'は', '助詞'), Word('寒い', 'さむい', '形容詞')])
            : s,
    ]);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const KotobaApp()),
    );
    await tester.pump();
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => StudyPage(recordId: id)))
        .ignore();
    await tester.pumpAndSettle();

    expect(find.text('きょう'), findsOneWidget);
    expect(find.text('kyou'), findsOneWidget);
    expect(find.text('wa'), findsOneWidget);
    expect(find.text('我回去了。'), findsOneWidget);
    await tester.tap(find.text('我回去了。'));
    expect(fakes.video.seeks, [const Duration(seconds: 2)]);
    await tester.pump(const Duration(seconds: 9));
  });

  testWidgets('点字幕里的词弹出中文意思和搭配，不跳转播放', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fakes = Fakes(settings: llmSettings)
      ..llm.reply = (_) => Stream.value('意思：冷\n搭配：\n・風が寒い（风很冷）');
    fakes.records.saved['a'] = MeetingRecord(
      id: 'a',
      startedAt: DateTime(2026),
      duration: Duration.zero,
      media: 'a.mp3',
      sentences: const [
        Sentence(
          language: 'ja',
          original: '今日は寒い。',
          translation: '今天很冷。',
          start: Duration.zero,
          words: [Word('今日', 'きょう', '名詞'), Word('は', 'は', '助詞'), Word('寒い', 'さむい', '形容詞')],
        ),
      ],
    );
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pump();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    // 记录列表读完再打开
    ProviderScope.containerOf(navigator.context).read(recordsProvider);
    await tester.pump();
    navigator.push(MaterialPageRoute<void>(builder: (_) => const StudyPage(recordId: 'a'))).ignore();
    await tester.pumpAndSettle();
    fakes.video.playing.value = true;

    await tester.tap(find.text('寒い'));
    await tester.pumpAndSettle();

    expect(find.textContaining('風が寒い'), findsOneWidget);
    expect(fakes.llm.requests.single.user, allOf(contains('寒い'), contains('今日は寒い。')));
    expect(fakes.video.seeks, isEmpty);
    // 看解释时先暂停，关掉后接着播
    expect(fakes.video.playing.value, isFalse);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(fakes.video.playing.value, isTrue);
    await tester.pump(const Duration(seconds: 9));
  });
}
