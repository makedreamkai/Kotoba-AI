import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba_ai/core/media/bilibili.dart';
import 'package:kotoba_ai/core/soniox/soniox_files.dart';

void main() {
  late HttpServer server;
  late Directory directory;
  final asked = <Uri>[];
  var playable = 120000;

  setUp(() async {
    asked.clear();
    playable = 120000;
    directory = await Directory.systemTemp.createTemp('kotoba');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      asked.add(request.uri);
      final here = 'http://127.0.0.1:${server.port}';
      if (request.uri.path == '/video.mp4') {
        request.response.write('VIDEO');
      } else {
        final data = request.uri.path.endsWith('/view')
            ? {
                'title': '日语课',
                'pages': [
                  {'cid': 11, 'part': '第一课', 'duration': 60},
                  {'cid': 22, 'part': '第二课', 'duration': 120},
                ],
              }
            : {
                'durl': [
                  {'url': '$here/video.mp4', 'length': playable},
                ],
              };
        request.response.add(utf8.encode(jsonEncode({'code': 0, 'data': data})));
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await directory.delete(recursive: true);
  });

  Future<String> download(String url) => BilibiliDownloader(origin: 'http://127.0.0.1:${server.port}')
      .download(url, (extension) => File('${directory.path}/a.$extension'), (_) {});

  test('按链接里的分 P 下载', () async {
    final title = await download('https://www.bilibili.com/video/BV1dKgc6WEoh/?p=2');

    expect(title, '日语课 - 第二课');
    expect(await File('${directory.path}/a.mp4').readAsString(), 'VIDEO');
    expect(asked[1].queryParameters, containsPair('cid', '22'));
    expect(asked[1].queryParameters, containsPair('bvid', 'BV1dKgc6WEoh'));
  });

  test('只能试看的视频不导入', () async {
    playable = 6000;
    await expectLater(
      download('https://www.bilibili.com/video/BV1dKgc6WEoh/?p=2'),
      throwsA(isA<TranscribeException>().having((e) => e.message, 'message', contains('试看'))),
    );
  });

  test('从分享文字里认出链接', () {
    expect(videoLink('【日语课】 https://b23.tv/abc123 复制打开'), 'https://b23.tv/abc123');
    expect(videoLink('https://youtu.be/abc'), 'https://youtu.be/abc');
    expect(videoLink('https://example.com/video/BV1'), isNull);
  });
}
