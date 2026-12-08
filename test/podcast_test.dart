import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba_ai/app.dart';
import 'package:kotoba_ai/core/podcast/podcast.dart';
import 'package:kotoba_ai/features/import/import_controller.dart';
import 'package:kotoba_ai/features/media/media_page.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

const _feed = '''<?xml version="1.0" encoding="UTF-8"?>
<rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>
<title>節目</title>
<item><title>第2回</title><pubDate>Tue, 08 Dec 2026 09:00:00 +0900</pubDate>
<itunes:duration>12:34</itunes:duration><enclosure url="https://example.com/2.mp3" type="audio/mpeg"/></item>
<item><title><![CDATA[第1回]]></title><enclosure url="https://example.com/1.m4a?x=1" type="audio/x-m4a"/></item>
<item><title>只有文字</title></item>
</channel></rss>''';

void main() {
  test('读订阅地址里的节目，没有音频的跳过', () {
    final episodes = parseFeed(_feed);
    expect(episodes.map((e) => e.title), ['第2回', '第1回']);
    expect(episodes.first.audioUrl, 'https://example.com/2.mp3');
    expect(episodes.first.info, '08 Dec 2026 · 12:34');
    expect(episodes.first.duration, const Duration(minutes: 12, seconds: 34));
  });

  test('搜索播客，没有订阅地址的跳过', () async {
    // 界面测试会让所有网络请求返回 400，这里要连本机的假服务
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    Uri? asked;
    server.listen((request) async {
      asked = request.uri;
      request.response.add(
        utf8.encode(
          jsonEncode({
            'results': [
              {'collectionName': '日本語の番組', 'artistName': '先生', 'feedUrl': 'https://example.com/feed', 'artworkUrl600': 'https://example.com/a.jpg'},
              {'collectionName': '没有订阅地址'},
            ],
          }),
        ),
      );
      await request.response.close();
    });

    final found = await ApplePodcasts(origin: 'http://127.0.0.1:${server.port}').search('日本語');

    expect(found.single.name, '日本語の番組');
    expect(found.single.cover, 'https://example.com/a.jpg');
    expect(asked!.queryParameters, containsPair('term', '日本語'));
    expect(asked!.queryParameters, containsPair('media', 'podcast'));
  });

  test('点一集后下载、转写、存成带音频的记录', () async {
    final fakes = Fakes()
      ..transcriber.tokens = [
        {'text': 'こんにちは。', 'start_ms': 0, 'language': 'ja'},
      ];
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);

    final id = await container
        .read(importProvider.notifier)
        .importEpisode(const Episode(title: '第1回', audioUrl: 'https://example.com/1.m4a?x=1'));

    final record = fakes.records.saved[id]!;
    expect(record.title, '第1回');
    expect(record.media, '$id.m4a');
    expect(fakes.podcasts.downloaded, ['https://example.com/1.m4a?x=1']);
  });

  testWidgets('首页图标进影音模块，可以切到视频链接', (tester) async {
    final fakes = Fakes();
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pump();
    expect(find.byTooltip('设置'), findsNothing);
    await tester.tap(find.byTooltip('播客和视频'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('视频链接'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('video_url_field')), findsOneWidget);
  });

  testWidgets('搜播客、点节目、点一集生成字幕，再导出整篇 TXT', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fakes = Fakes()
      ..transcriber.tokens = [
        {'text': 'こんにちは。', 'start_ms': 65000, 'language': 'ja'},
        {'text': '你好。', 'translation_status': 'translation', 'language': 'zh'},
      ];
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pump();
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => const MediaPage()))
        .ignore();
    await tester.pumpAndSettle();

    expect(fakes.podcasts.searched, ['日本語']);
    // 封面在列表项右侧
    expect(
      tester.getCenter(find.byType(PodcastCover)).dx,
      greaterThan(tester.getCenter(find.text('日本語の番組')).dx),
    );
    await tester.tap(find.text('日本語の番組'));
    await tester.pumpAndSettle();
    // 详情页：封面、名称、作者和节目列表
    expect(find.byKey(const Key('podcast_header_cover')), findsOneWidget);
    expect(find.text('先生'), findsOneWidget);
    await tester.tap(find.text('第1回'));
    await tester.pumpAndSettle();
    expect(fakes.podcasts.downloaded, isEmpty);
    // 弹窗里列出时长和预计费用
    expect(find.text('48:00'), findsOneWidget);
    expect(find.text('≈ \$0.08'), findsOneWidget);
    await tester.tap(find.text('开始生成'));
    await tester.pumpAndSettle();
    expect(find.text('你好。'), findsOneWidget);

    await tester.tap(find.byTooltip('导出 TXT'));
    await tester.pumpAndSettle();
    final (name, text) = fakes.shared.single;
    expect(name, startsWith('第1回-'));
    expect(name, endsWith('.txt'));
    expect(text, '第1回\n\n[01:05]\nこんにちは。\n你好。\n');
  });
}
