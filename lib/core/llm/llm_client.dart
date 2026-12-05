import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../settings/settings_store.dart';

class LlmRequest {
  const LlmRequest({
    required this.model,
    required this.system,
    required this.user,
    required this.maxTokens,
    this.quick = false,
  });

  final String model;
  final String system;
  final String user;
  final int maxTokens;

  /// 追求速度的请求（实时校对）。
  final bool quick;
}

class LlmException implements Exception {
  const LlmException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract class LlmClient {
  /// 逐段返回生成的文字；没有完整结束时抛出 [LlmException]。
  Stream<String> stream(AppSettings settings, LlmRequest request);
}

/// 接口地址允许填域名、带 `/v1` 的地址或完整路径。
Uri llmEndpoint(String base, String format) {
  var url = base.trim().replaceFirst(RegExp(r'/+$'), '');
  final path = format == 'anthropic' ? '/messages' : '/chat/completions';
  if (!url.endsWith(path)) {
    url += RegExp(r'/v\d+$').hasMatch(url) ? path : '/v1$path';
  }
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) throw const LlmException('接口地址不正确');
  // 明文传输会泄露 Key，只放行本机调试
  final local = uri.host == '127.0.0.1' || uri.host == 'localhost';
  if (uri.scheme != 'https' && !(uri.scheme == 'http' && local)) {
    throw const LlmException('接口地址必须以 https:// 开头');
  }
  return uri;
}

class HttpLlmClient implements LlmClient {
  const HttpLlmClient();

  static const _idleTimeout = Duration(seconds: 120);

  @override
  Stream<String> stream(AppSettings settings, LlmRequest request) async* {
    final anthropic = settings.llmFormat == 'anthropic';
    final uri = llmEndpoint(settings.llmBaseUrl, settings.llmFormat);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final http = await client.postUrl(uri);
      http.followRedirects = false;
      http.headers.contentType = ContentType.json;
      if (anthropic) {
        http.headers.set('x-api-key', settings.llmKey);
        http.headers.set('anthropic-version', '2023-06-01');
      } else {
        http.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${settings.llmKey}');
      }
      http.add(utf8.encode(jsonEncode(_body(request, anthropic))));
      final response = await http.close().timeout(_idleTimeout);
      if (response.statusCode != 200) {
        final text = await utf8.decoder.bind(response).join().timeout(_idleTimeout);
        throw LlmException('接口返回 ${response.statusCode}：${_errorMessage(text)}');
      }

      var complete = false;
      final lines = response.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
      await for (final line in lines.timeout(_idleTimeout)) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data == '[DONE]') break;
        final event = jsonDecode(data) as Map<String, dynamic>;
        if (event['error'] != null) throw LlmException('接口返回错误：${_errorMessage(data)}');
        final String? text;
        final String? stopReason;
        if (anthropic) {
          final delta = event['delta'] as Map<String, dynamic>?;
          text = delta?['type'] == 'text_delta' ? delta!['text'] as String? : null;
          stopReason = delta?['stop_reason'] as String?;
        } else {
          final choices = event['choices'] as List?;
          final choice = choices == null || choices.isEmpty ? null : choices.first as Map<String, dynamic>;
          text = (choice?['delta'] as Map<String, dynamic>?)?['content'] as String?;
          stopReason = choice?['finish_reason'] as String?;
        }
        if (text != null && text.isNotEmpty) yield text;
        switch (stopReason) {
          case null:
            break;
          case 'max_tokens' || 'length' || 'model_context_window_exceeded':
            throw const LlmException('内容太长，结果被截断了');
          case 'refusal' || 'content_filter':
            throw const LlmException('模型拒绝处理这段内容');
          default:
            complete = true;
        }
      }
      if (!complete) throw const LlmException('连接中断，结果不完整');
    } on LlmException {
      rethrow;
    } on TimeoutException {
      throw const LlmException('接口响应超时');
    } on FormatException {
      throw const LlmException('接口返回的内容无法识别，请检查接口地址和格式');
    } on IOException {
      throw const LlmException('网络连接失败，请检查网络和接口地址');
    } finally {
      client.close(force: true);
    }
  }

  Map<String, dynamic> _body(LlmRequest request, bool anthropic) => {
        'model': request.model,
        'max_tokens': request.maxTokens,
        'stream': true,
        if (anthropic) 'system': request.system,
        // 5.5 系列支持 effort，调低可以让实时校对更快
        if (anthropic && request.quick && request.model.contains('-5-5')) 'output_config': {'effort': 'low'},
        'messages': [
          if (!anthropic) {'role': 'system', 'content': request.system},
          {'role': 'user', 'content': request.user},
        ],
      };

  static String _errorMessage(String body) {
    var message = body;
    try {
      final error = (jsonDecode(body) as Map<String, dynamic>)['error'];
      message = error is Map ? '${error['message']}' : '$error';
    } catch (_) {
      // 不是 JSON 时直接显示原文
    }
    message = message.trim();
    return message.length > 200 ? '${message.substring(0, 200)}…' : message;
  }
}

final llmClientProvider = Provider<LlmClient>((ref) => const HttpLlmClient());
