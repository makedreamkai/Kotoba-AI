import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xml/xml.dart';

class Podcast {
  const Podcast({required this.name, required this.author, required this.feedUrl, this.cover = ''});

  final String name;
  final String author;
  final String feedUrl;

  /// 封面图地址。
  final String cover;
}

class Episode {
  const Episode({required this.title, required this.audioUrl, this.info = '', this.duration});

  final String title;
  final String audioUrl;

  /// 发布日期和时长。
  final String info;

  /// 订阅地址里没写时为 null。
  final Duration? duration;
}

/// 读订阅地址（RSS）里的节目，没有音频的跳过。
List<Episode> parseFeed(String feed) {
  final episodes = <Episode>[];
  for (final item in XmlDocument.parse(feed).findAllElements('item')) {
    final url = item.getElement('enclosure')?.getAttribute('url') ?? '';
    if (url.isEmpty) continue;
    // `Tue, 08 Dec 2026 09:00:00 +0900` 只留日期
    final published = item.getElement('pubDate')?.innerText ?? '';
    final date = RegExp(r'\d{1,2} \w{3} \d{4}').stringMatch(published) ?? '';
    var duration = item.getElement('itunes:duration')?.innerText.trim() ?? '';
    // 写法有 `754`、`12:34`、`1:02:03`
    final parts = duration.split(':').map(int.tryParse).toList();
    final length = duration.isEmpty || parts.contains(null)
        ? null
        : Duration(seconds: parts.fold(0, (total, part) => total * 60 + part!));
    // 有的节目写秒数
    final seconds = int.tryParse(duration);
    if (seconds != null) duration = '${(seconds / 60).ceil()} 分钟';
    episodes.add(
      Episode(
        title: item.getElement('title')?.innerText.trim() ?? '未命名节目',
        audioUrl: url,
        duration: length,
        info: [date, duration].where((part) => part.isNotEmpty).join(' · '),
      ),
    );
  }
  return episodes;
}

abstract class PodcastService {
  Future<List<Podcast>> search(String term);

  Future<List<Episode>> episodes(String feedUrl);

  Future<void> download(String url, File target, void Function(double) onProgress);
}

/// 用苹果的公开搜索接口找播客，节目和音频直接从各家的订阅地址取。
class ApplePodcasts implements PodcastService {
  ApplePodcasts({this.origin = 'https://itunes.apple.com'});

  final String origin;

  Future<T> _get<T>(Uri uri, Future<T> Function(HttpClientResponse) read) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(uri);
      // 播客音频常经过好几层统计跳转
      request.maxRedirects = 20;
      final response = await request.close();
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}', uri: uri);
      return await read(response);
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _text(Uri uri) => _get(uri, (response) => response.transform(utf8.decoder).join());

  @override
  Future<List<Podcast>> search(String term) async {
    final uri = Uri.parse('$origin/search').replace(
      queryParameters: {'media': 'podcast', 'entity': 'podcast', 'country': 'JP', 'limit': '30', 'term': term},
    );
    final reply = jsonDecode(await _text(uri)) as Map<String, dynamic>;
    return [
      for (final result in (reply['results'] as List).cast<Map<String, dynamic>>())
        if (result['feedUrl'] case final String feedUrl)
          Podcast(
            name: result['collectionName'] as String? ?? '未命名播客',
            author: result['artistName'] as String? ?? '',
            feedUrl: feedUrl,
            cover: result['artworkUrl600'] as String? ?? '',
          ),
    ];
  }

  @override
  Future<List<Episode>> episodes(String feedUrl) async => parseFeed(await _text(Uri.parse(feedUrl)));

  @override
  Future<void> download(String url, File target, void Function(double) onProgress) =>
      _get(Uri.parse(url), (response) async {
        await target.parent.create(recursive: true);
        final sink = target.openWrite();
        var received = 0;
        try {
          await sink.addStream(
            response.map((chunk) {
              received += chunk.length;
              if (response.contentLength > 0) onProgress(received / response.contentLength);
              return chunk;
            }),
          );
        } finally {
          await sink.close();
        }
      });
}

final podcastServiceProvider = Provider<PodcastService>((ref) => ApplePodcasts());
