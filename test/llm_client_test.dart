import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/llm/llm_client.dart';
import 'package:kotoba_ai/core/settings/settings_store.dart';

void main() {
  const request = LlmRequest(model: 'claude-haiku-5-5', system: 'sys', user: 'hi', maxTokens: 100, quick: true);

  /// 起一个本机服务假扮聚合平台。
  Future<(AppSettings, List<(HttpHeaders, String, Map<String, dynamic>)>)> serve(
    String format,
    List<String> events, {
    int status = 200,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final received = <(HttpHeaders, String, Map<String, dynamic>)>[];
    server.listen((r) async {
      final body = jsonDecode(await utf8.decoder.bind(r).join()) as Map<String, dynamic>;
      received.add((r.headers, r.uri.path, body));
      r.response.statusCode = status;
      r.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
      r.response.add(utf8.encode(events.join('\n\n')));
      await r.response.close();
    });
    final settings = AppSettings(llmFormat: format, llmBaseUrl: 'http://127.0.0.1:${server.port}', llmKey: 'k-123');
    return (settings, received);
  }

  String openai(String text, [String? finish]) =>
      'data: ${jsonEncode({'choices': [{'delta': {'content': text}, 'finish_reason': finish}]})}';

  String anthropic(Map<String, dynamic> event) => 'event: ${event['type']}\ndata: ${jsonEncode(event)}';

  test('接口地址可以填域名、带 /v1 或完整路径', () {
    String url(String base, String format) => llmEndpoint(base, format).toString();

    expect(url('https://a.com', 'openai'), 'https://a.com/v1/chat/completions');
    expect(url(' https://a.com/v1/ ', 'openai'), 'https://a.com/v1/chat/completions');
    expect(url('https://a.com/api/v1/chat/completions', 'openai'), 'https://a.com/api/v1/chat/completions');
    expect(url('https://a.com', 'anthropic'), 'https://a.com/v1/messages');
    expect(url('https://a.com/v1', 'anthropic'), 'https://a.com/v1/messages');
  });

  test('拒绝明文 http，避免 Key 泄露', () {
    expect(() => llmEndpoint('http://a.com', 'openai'), throwsA(isA<LlmException>()));
    expect(() => llmEndpoint('', 'openai'), throwsA(isA<LlmException>()));
  });

  test('OpenAI 兼容格式：带 Bearer 头，拼接流式文字', () async {
    final (settings, received) = await serve('openai', [openai('你'), openai('好', 'stop'), 'data: [DONE]']);

    final text = await const HttpLlmClient().stream(settings, request).join();

    expect(text, '你好');
    final (headers, path, body) = received.single;
    expect(path, '/v1/chat/completions');
    expect(headers.value('authorization'), 'Bearer k-123');
    expect(body['model'], 'claude-haiku-5-5');
    expect(body['stream'], true);
    expect(body['messages'], [
      {'role': 'system', 'content': 'sys'},
      {'role': 'user', 'content': 'hi'},
    ]);
  });

  test('Anthropic 格式：带 x-api-key，只取正文文字', () async {
    final (settings, received) = await serve('anthropic', [
      anthropic({'type': 'content_block_delta', 'delta': {'type': 'thinking_delta', 'thinking': '想'}}),
      anthropic({'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': '纪要'}}),
      anthropic({'type': 'message_delta', 'delta': {'stop_reason': 'end_turn'}}),
      anthropic({'type': 'message_stop'}),
    ]);

    final text = await const HttpLlmClient().stream(settings, request).join();

    expect(text, '纪要');
    final (headers, path, body) = received.single;
    expect(path, '/v1/messages');
    expect(headers.value('x-api-key'), 'k-123');
    expect(headers.value('anthropic-version'), '2023-06-01');
    expect(body['system'], 'sys');
    expect(body['output_config'], {'effort': 'low'});
  });

  test('HTTP 错误带出原因', () async {
    final (settings, _) = await serve('openai', ['{"error":{"message":"invalid key"}}'], status: 401);

    await expectLater(
      const HttpLlmClient().stream(settings, request).join(),
      throwsA(isA<LlmException>().having((e) => e.message, 'message', allOf(contains('401'), contains('invalid key')))),
    );
  });

  test('超出长度或中途断开都算失败，不能当作完整结果', () async {
    final (long, _) = await serve('openai', [openai('半', 'length'), 'data: [DONE]']);
    await expectLater(const HttpLlmClient().stream(long, request).join(), throwsA(isA<LlmException>()));

    final (cut, _) = await serve('openai', [openai('半')]);
    await expectLater(const HttpLlmClient().stream(cut, request).join(), throwsA(isA<LlmException>()));

    final (refused, _) = await serve('anthropic', [
      anthropic({'type': 'message_delta', 'delta': {'stop_reason': 'refusal'}}),
      anthropic({'type': 'message_stop'}),
    ]);
    await expectLater(const HttpLlmClient().stream(refused, request).join(), throwsA(isA<LlmException>()));
  });
}
