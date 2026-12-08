import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'soniox_protocol.dart';

/// 一次实时识别翻译连接。
abstract class SpeechSession {
  Stream<Map<String, dynamic>> get responses;
  void sendAudio(Uint8List chunk);

  /// 告诉服务端音频结束，之后仍会收到剩余结果。
  void finish();
  Future<void> close();
}

typedef SessionConnector = Future<SpeechSession> Function({
  required String apiKey,
  required String region,
  required String languageA,
  required String languageB,
  Map<String, dynamic>? context,
});

class SonioxSession implements SpeechSession {
  SonioxSession._(this._socket);

  final WebSocket _socket;

  static Future<SpeechSession> connect({
    required String apiKey,
    required String region,
    required String languageA,
    required String languageB,
    Map<String, dynamic>? context,
  }) async {
    final pending = WebSocket.connect(
      sonioxUri(region).toString(),
      headers: {HttpHeaders.authorizationHeader: 'Bearer $apiKey'},
    );
    final socket = await pending.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        // 超时后连接若才建立，立即关掉
        pending.then((late) => late.close()).ignore();
        throw TimeoutException('连接超时');
      },
    );
    // 网络悄悄断掉时靠心跳发现
    socket.pingInterval = const Duration(seconds: 5);
    socket.add(jsonEncode(sonioxConfig(languageA, languageB, context)));
    return SonioxSession._(socket);
  }

  @override
  Stream<Map<String, dynamic>> get responses =>
      _socket.map((message) => jsonDecode(message as String) as Map<String, dynamic>);

  @override
  void sendAudio(Uint8List chunk) => _socket.add(chunk);

  @override
  void finish() => _socket.add(''); // 空文本帧表示结束

  @override
  Future<void> close() async {
    await _socket.close().timeout(const Duration(seconds: 2), onTimeout: () => null);
  }
}

final sessionConnectorProvider = Provider<SessionConnector>((ref) => SonioxSession.connect);
