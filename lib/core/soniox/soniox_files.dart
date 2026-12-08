import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'soniox_transcript.dart';

const asyncModel = 'stt-async-v6';

class TranscribeException implements Exception {
  const TranscribeException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 整段音视频文件的转写和翻译。
abstract class Transcriber {
  Future<List<Map<String, dynamic>>> transcribe({
    required String apiKey,
    required String region,
    required File file,
    required String languageA,
    required String languageB,
    Map<String, dynamic>? context,
  });
}

/// 把整段转写的结果拼成句子，每个句末都分开。
List<Sentence> sentencesFromTokens(List<Map<String, dynamic>> tokens) {
  final transcript = SonioxTranscript(splitAt: 1, timed: false);
  final done = transcript.feed({
    'tokens': [
      for (final token in tokens) {...token, 'is_final': true},
    ],
  });
  return [...done, ...transcript.flush()];
}

class SonioxFiles implements Transcriber {
  SonioxFiles({this.origin, this.interval = const Duration(seconds: 3)});

  /// 测试时指向本机的假服务。
  final String? origin;

  /// 多久查一次进度。
  final Duration interval;

  Uri _uri(String region, String path) => origin != null
      ? Uri.parse('$origin$path')
      : Uri.https(region.isEmpty ? 'api.soniox.com' : 'api.$region.soniox.com', path);

  Future<Map<String, dynamic>> _send(
    HttpClient client,
    String method,
    Uri uri,
    String apiKey, {
    String? contentType,
    int? length,
    Stream<List<int>>? body,
  }) async {
    final request = await client.openUrl(method, uri);
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
    if (body != null) {
      request.headers.set(HttpHeaders.contentTypeHeader, contentType!);
      request.contentLength = length!;
      await request.addStream(body);
    }
    final response = await request.close().timeout(const Duration(minutes: 2));
    final text = await utf8.decodeStream(response).timeout(const Duration(minutes: 2));
    Map<String, dynamic> json = const {};
    if (text.isNotEmpty) {
      try {
        json = jsonDecode(text) as Map<String, dynamic>;
      } catch (_) {
        // 下面按状态码报错
      }
    }
    if (response.statusCode >= 300) {
      final message = json['error_message'] ?? json['message'] ?? '';
      throw TranscribeException('语音服务返回 ${response.statusCode} $message'.trim());
    }
    return json;
  }

  @override
  Future<List<Map<String, dynamic>>> transcribe({
    required String apiKey,
    required String region,
    required File file,
    required String languageA,
    required String languageB,
    Map<String, dynamic>? context,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    String? fileId;
    String? id;
    Future<Map<String, dynamic>> call(String method, String path) =>
        _send(client, method, _uri(region, path), apiKey);
    try {
      const boundary = '----kotoba-file-boundary';
      final head = utf8.encode(
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="file"; filename="${file.uri.pathSegments.last}"\r\n'
        'Content-Type: application/octet-stream\r\n\r\n',
      );
      final tail = utf8.encode('\r\n--$boundary--\r\n');
      final size = await file.length();
      Stream<List<int>> body() async* {
        yield head;
        yield* file.openRead();
        yield tail;
      }

      final uploaded = await _send(
        client,
        'POST',
        _uri(region, '/v1/files'),
        apiKey,
        contentType: 'multipart/form-data; boundary=$boundary',
        length: head.length + size + tail.length,
        body: body(),
      );
      fileId = uploaded['id'] as String;
      final config = utf8.encode(
        jsonEncode({
          'model': asyncModel,
          'file_id': fileId,
          'language_hints': [languageA, languageB],
          'enable_language_identification': true,
          'enable_speaker_diarization': true,
          'translation': {'type': 'two_way', 'language_a': languageA, 'language_b': languageB},
          'context': ?context,
        }),
      );
      final created = await _send(
        client,
        'POST',
        _uri(region, '/v1/transcriptions'),
        apiKey,
        contentType: 'application/json',
        length: config.length,
        body: Stream.value(config),
      );
      id = created['id'] as String;
      final deadline = DateTime.now().add(const Duration(hours: 1));
      while (true) {
        final status = await call('GET', '/v1/transcriptions/$id');
        if (status['status'] == 'completed') break;
        if (status['status'] == 'error') throw TranscribeException('转写失败：${status['error_message'] ?? '未知原因'}');
        if (DateTime.now().isAfter(deadline)) throw const TranscribeException('转写超时');
        await Future<void>.delayed(interval);
      }
      final transcript = await call('GET', '/v1/transcriptions/$id/transcript');
      return (transcript['tokens'] as List).cast<Map<String, dynamic>>();
    } on TranscribeException {
      rethrow;
    } catch (_) {
      throw const TranscribeException('连接语音服务失败，请检查网络');
    } finally {
      // 服务器上不留文件，清理失败不影响结果
      for (final path in [if (id != null) '/v1/transcriptions/$id', if (fileId != null) '/v1/files/$fileId']) {
        try {
          await call('DELETE', path);
        } catch (_) {}
      }
      client.close(force: true);
    }
  }
}

final transcriberProvider = Provider<Transcriber>((ref) => SonioxFiles());
