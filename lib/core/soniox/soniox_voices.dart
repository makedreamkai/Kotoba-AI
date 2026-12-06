import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

const ttsModel = 'tts-rt-v2';

/// 合成语音的采样率。
const ttsSampleRate = 24000;

class VoiceException implements Exception {
  const VoiceException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum VoiceStatus { processing, ready, failed }

/// 语音合成和声音克隆。
abstract class VoiceService {
  /// 返回 [ttsSampleRate] 单声道 16bit PCM。
  Future<Uint8List> speak({
    required String apiKey,
    required String region,
    required String language,
    required String voice,
    required String text,
  });

  /// 上传一段声音样本生成音色，返回音色编号。
  Future<String> create({required String apiKey, required String region, required String name, required Uint8List wav});
  Future<VoiceStatus> status({required String apiKey, required String region, required String id});
  Future<void> delete({required String apiKey, required String region, required String id});
}

class SonioxVoices implements VoiceService {
  SonioxVoices({this.origin});

  /// 测试时指向本机的假服务。
  final String? origin;

  Uri _uri(String host, String region, String path) {
    if (origin != null) return Uri.parse('$origin$path');
    return Uri.https(region.isEmpty ? '$host.soniox.com' : '$host.$region.soniox.com', path);
  }

  Uri ttsUri(String region) => _uri('tts-rt', region, '/tts');
  Uri apiUri(String region, String path) => _uri('api', region, path);

  Future<Uint8List> _send(String method, Uri uri, String apiKey, {String? contentType, List<int>? body}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.openUrl(method, uri);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      if (body != null) {
        request.headers.set(HttpHeaders.contentTypeHeader, contentType!);
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close().timeout(const Duration(seconds: 60));
      final bytes = await response
          .fold(BytesBuilder(copy: false), (all, part) => all..add(part))
          .timeout(const Duration(seconds: 60));
      final data = bytes.takeBytes();
      if (response.statusCode >= 300) throw VoiceException(_error(response.statusCode, data));
      return data;
    } on VoiceException {
      rethrow;
    } catch (_) {
      throw const VoiceException('连接语音服务失败，请检查网络');
    } finally {
      client.close(force: true);
    }
  }

  String _error(int status, Uint8List body) {
    try {
      final json = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      final message = json['error_message'] ?? json['message'];
      if (message != null) return '语音服务返回 $status：$message';
    } catch (_) {
      // 返回的不是 JSON
    }
    return '语音服务返回 $status';
  }

  Map<String, dynamic> _json(Uint8List body) {
    try {
      return jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
    } catch (_) {
      throw const VoiceException('语音服务返回的内容无法识别');
    }
  }

  @override
  Future<Uint8List> speak({
    required String apiKey,
    required String region,
    required String language,
    required String voice,
    required String text,
  }) => _send(
    'POST',
    ttsUri(region),
    apiKey,
    contentType: 'application/json',
    body: utf8.encode(
      jsonEncode({
        'model': ttsModel,
        'language': language,
        'voice': voice,
        'text': text,
        'audio_format': 'pcm_s16le',
        'sample_rate': ttsSampleRate,
      }),
    ),
  );

  @override
  Future<String> create({
    required String apiKey,
    required String region,
    required String name,
    required Uint8List wav,
  }) async {
    const boundary = '----kotoba-voice-boundary';
    final body = BytesBuilder()
      ..add(
        utf8.encode(
          '--$boundary\r\n'
          'Content-Disposition: form-data; name="name"\r\n\r\n'
          '$name\r\n'
          '--$boundary\r\n'
          'Content-Disposition: form-data; name="file"; filename="$name.wav"\r\n'
          'Content-Type: audio/wav\r\n\r\n',
        ),
      )
      ..add(wav)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    final reply = await _send(
      'POST',
      apiUri(region, '/v1/voices'),
      apiKey,
      contentType: 'multipart/form-data; boundary=$boundary',
      body: body.takeBytes(),
    );
    return _json(reply)['id'] as String;
  }

  @override
  Future<VoiceStatus> status({required String apiKey, required String region, required String id}) async {
    final voice = _json(await _send('GET', apiUri(region, '/v1/voices/$id'), apiKey));
    final model = (voice['models'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .where((m) => m['model'] == ttsModel)
        .firstOrNull;
    return switch (model?['status']) {
      'ready' => VoiceStatus.ready,
      'failed' => VoiceStatus.failed,
      _ => VoiceStatus.processing,
    };
  }

  @override
  Future<void> delete({required String apiKey, required String region, required String id}) async {
    await _send('DELETE', apiUri(region, '/v1/voices/$id'), apiKey);
  }
}

final voiceServiceProvider = Provider<VoiceService>((ref) => SonioxVoices());
