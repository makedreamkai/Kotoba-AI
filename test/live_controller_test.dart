import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/llm/llm_client.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';

import 'fakes.dart';

void main() {
  (ProviderContainer, LiveController) setUpController(Fakes fakes) {
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    return (container, container.read(liveProvider.notifier));
  }

  test('没有 Key 时不录音，提示去设置', () async {
    final fakes = Fakes(apiKey: '');
    final (container, controller) = setUpController(fakes);

    await controller.start();

    final state = container.read(liveProvider);
    expect(state.status, LiveStatus.idle);
    expect(state.needsKey, isTrue);
    expect(fakes.mic.recording, isFalse);
  });

  test('没有麦克风权限时报错', () async {
    final fakes = Fakes()..mic.permission = false;
    final (container, controller) = setUpController(fakes);

    await controller.start();

    expect(container.read(liveProvider).error, contains('麦克风权限'));
    expect(container.read(liveProvider).status, LiveStatus.idle);
  });

  test('录音发给识别服务，按音频长度计时，结果上屏', () async {
    final fakes = Fakes();
    final (container, controller) = setUpController(fakes);

    await controller.start();
    fakes.mic.audio.add(Uint8List(64000)); // 2 秒
    fakes.session.incoming.add(response([token('はい'), token('<end>', status: 'none')]));
    fakes.session.incoming.add(response([token('次', isFinal: false)]));

    final state = container.read(liveProvider);
    expect(state.status, LiveStatus.listening);
    expect(fakes.session.sent.length, 1);
    expect(state.elapsed, const Duration(seconds: 2));
    expect(state.sentences.single.original, 'はい');
    expect(state.current?.original, '次');
  });

  test('停止后保留内容并关闭连接', () async {
    final fakes = Fakes();
    final (container, controller) = setUpController(fakes);

    await controller.start();
    fakes.session.incoming.add(response([token('はい')]));
    await controller.stop();

    final state = container.read(liveProvider);
    expect(state.status, LiveStatus.idle);
    expect(state.sentences.single.original, 'はい');
    expect(state.current, isNull);
    expect(fakes.mic.recording, isFalse);
    expect(fakes.session.closed, isTrue);
  });

  test('服务返回错误时停止录音并显示原因', () async {
    final fakes = Fakes();
    final (container, controller) = setUpController(fakes);

    await controller.start();
    fakes.session.incoming.add({'error_code': 401, 'error_type': 'unauthenticated', 'error_message': 'bad key'});
    await pumpEventQueue();

    final state = container.read(liveProvider);
    expect(state.status, LiveStatus.idle);
    expect(state.error, contains('unauthenticated'));
    expect(fakes.mic.recording, isFalse);
  });

  test('连接失败时回到未连接', () async {
    final fakes = Fakes()..connectError = Exception('offline');
    final (container, controller) = setUpController(fakes);

    await controller.start();

    expect(container.read(liveProvider).status, LiveStatus.idle);
    expect(container.read(liveProvider).error, contains('连接'));
  });

  Future<(ProviderContainer, Fakes)> sayOneSentence(Fakes fakes) async {
    final (container, controller) = setUpController(fakes);
    await controller.start();
    fakes.session.incoming.add(response([
      token('記者が汽車で帰社した'),
      token('记者坐火车回去了', status: 'translation', language: 'zh'),
      token('<end>', status: 'none'),
    ]));
    await pumpEventQueue();
    return (container, fakes);
  }

  test('开启校对后用大模型替换译文', () async {
    final fakes = Fakes(settings: llmSettings.copyWith(correction: true))
      ..llm.reply = (_) => Stream.value('记者坐火车回了公司');

    final (container, _) = await sayOneSentence(fakes);

    final sentence = container.read(liveProvider).sentences.single;
    expect(sentence.translation, '记者坐火车回了公司');
    expect(sentence.corrected, isTrue);
    expect(sentence.original, '記者が汽車で帰社した');
    expect(fakes.llm.requests.single.model, 'claude-haiku-5-5');
    expect(fakes.llm.requests.single.system, contains('中文'));
  });

  test('校对失败时保留原译文并提示', () async {
    final fakes = Fakes(settings: llmSettings.copyWith(correction: true))
      ..llm.reply = (_) => Stream.error(const LlmException('超时'));

    final (container, _) = await sayOneSentence(fakes);

    final state = container.read(liveProvider);
    expect(state.sentences.single.translation, '记者坐火车回去了');
    expect(state.sentences.single.corrected, isFalse);
    expect(state.notice, contains('超时'));
    expect(state.status, LiveStatus.listening);
  });

  test('没开校对时不调用大模型', () async {
    final (_, fakes) = await sayOneSentence(Fakes(settings: llmSettings));

    expect(fakes.llm.requests, isEmpty);
  });

  test('选了相同语言时自动互换，清空会重置计时', () async {
    final fakes = Fakes();
    final (container, controller) = setUpController(fakes);

    controller.setLanguages('zh', 'zh');
    expect(container.read(liveProvider).languageA, 'zh');
    expect(container.read(liveProvider).languageB, 'ja');

    await controller.start();
    fakes.mic.audio.add(Uint8List(32000));
    await controller.stop();
    controller.clear();
    expect(container.read(liveProvider).elapsed, Duration.zero);
    expect(container.read(liveProvider).sentences, isEmpty);
  });
}
