import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../soniox/soniox_files.dart';
import 'video.dart';

final _link = RegExp(r'https?://(?:[\w-]+\.)*(?:youtube\.com|youtu\.be|bilibili\.com|b23\.tv)/[\w\-./?=&%]*');

/// 从粘贴的内容（常带标题等分享文字）里找出支持的视频链接。
String? videoLink(String text) => _link.stringMatch(text);

bool isBilibili(String url) {
  final host = Uri.tryParse(url)?.host ?? '';
  return host == 'b23.tv' || host == 'bilibili.com' || host.endsWith('.bilibili.com');
}

/// 同一个视频的各种链接写法归成一个。
String videoKey(String link) {
  final uri = Uri.parse(link);
  if (isBilibili(link)) {
    final id = RegExp(r'BV[0-9A-Za-z]{10}').stringMatch(uri.path);
    return id == null ? link : 'bilibili:$id:${uri.queryParameters['p'] ?? '1'}';
  }
  final id = uri.queryParameters['v'] ?? uri.pathSegments.lastOrNull;
  return id == null ? link : 'youtube:$id';
}

/// 只用公开接口取不用登录就能看的视频，不带 Cookie；会员、付费内容不支持。
class BilibiliDownloader implements VideoDownloader {
  BilibiliDownloader({this.origin = 'https://api.bilibili.com'});

  final String origin;

  @override
  Future<String> download(String url, File Function(String extension) target, void Function(double) onProgress) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      var uri = Uri.parse(url);
      if (uri.host == 'b23.tv') uri = await _expand(client, uri);
      final id = RegExp(r'BV[0-9A-Za-z]{10}').stringMatch(uri.path);
      if (id == null) throw const TranscribeException('没认出视频编号，请粘贴带 BV 号的链接');

      final view = await _api(client, '/x/web-interface/view', {'bvid': id});
      final pages = (view['pages'] as List).cast<Map<String, dynamic>>();
      final number = int.tryParse(uri.queryParameters['p'] ?? '') ?? 1;
      if (number < 1 || number > pages.length) throw const TranscribeException('这个视频没有这一集');
      final page = pages[number - 1];

      // html5 版返回带声音的完整 mp4
      final play = await _api(client, '/x/player/playurl', {
        'bvid': id,
        'cid': '${page['cid']}',
        'platform': 'html5',
        'fnval': '1',
      });
      final parts = (play['durl'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      if (parts.length != 1) throw const TranscribeException('这个视频没有可直接下载的版本');
      // 试看版比整集短很多
      if ((parts.single['length'] as num) < (page['duration'] as num) * 900) {
        throw const TranscribeException('这个视频只能试看（会员或付费内容），不支持导入');
      }

      final response = await _get(client, Uri.parse(parts.single['url'] as String));
      final sink = target('mp4').openWrite();
      var received = 0;
      try {
        await sink.addStream(
          response.timeout(const Duration(seconds: 60)).map((chunk) {
            received += chunk.length;
            if (response.contentLength > 0) onProgress(received / response.contentLength);
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      final title = view['title'] as String;
      return pages.length > 1 ? '$title - ${page['part']}' : title;
    } finally {
      client.close(force: true);
    }
  }

  /// 短链接跳转到的完整地址。
  Future<Uri> _expand(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close();
    await response.drain<void>();
    final location = response.headers.value(HttpHeaders.locationHeader);
    if (location == null) throw const TranscribeException('短链接打不开，请粘贴完整链接');
    return uri.resolve(location);
  }

  Future<HttpClientResponse> _get(HttpClient client, Uri uri) async {
    final response = await (await client.getUrl(uri)).close();
    if (response.statusCode != 200) {
      throw TranscribeException('B 站拒绝了这次请求（${response.statusCode}），过一会儿再试');
    }
    return response;
  }

  Future<Map<String, dynamic>> _api(HttpClient client, String path, Map<String, String> query) async {
    final response = await _get(client, Uri.parse('$origin$path').replace(queryParameters: query));
    final reply = jsonDecode(await response.transform(utf8.decoder).join()) as Map<String, dynamic>;
    if (reply['code'] != 0) throw TranscribeException('B 站返回：${reply['message']}');
    return reply['data'] as Map<String, dynamic>;
  }
}

final bilibiliDownloaderProvider = Provider<VideoDownloader>((ref) => BilibiliDownloader());
