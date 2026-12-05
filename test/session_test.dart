import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';

import 'fakes.dart';

const second = 32000;

Map<String, dynamic> said(String text, {String speaker = '1', int startMs = 0, int? provedMs, bool end = true}) => {
      ...response([
        token(text, speaker: speaker, startMs: startMs),
        if (end) token('<end>', status: 'none'),
      ]),
      'final_audio_proc_ms': ?provedMs,
    };

void main() {
  Future<(ProviderContainer, LiveController, Fakes)> started([Fakes? given]) async {
    final fakes = given ?? Fakes();
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    final controller = container.read(liveProvider.notifier);
    await controller.start();
    return (container, controller, fakes);
  }

  test('暂停后可以继续，仍是同一场；停止后再开始是新的一场', () async {
    final (container, controller, fakes) = await started();
    fakes.mic.audio.add(Uint8List(second));
    fakes.session.incoming.add(said('一'));

    await controller.pause();
    expect(container.read(liveProvider).status, LiveStatus.paused);
    expect(fakes.mic.recording, isFalse);
    final id = container.read(liveProvider).recordId;

    await controller.resume();
    fakes.session.incoming.add(said('二'));
    expect(container.read(liveProvider).recordId, id);
    expect(container.read(liveProvider).sentences.map((s) => s.original), ['一', '二']);

    await controller.stop();
    expect(container.read(liveProvider).status, LiveStatus.idle);
    await controller.start();
    expect(container.read(liveProvider).sentences, isEmpty);
    expect(container.read(liveProvider).elapsed, Duration.zero);
    expect(container.read(liveProvider).recordId, isNot(id));
  });

  test('重新连接后的发言人不和之前的混在一起', () async {
    final (container, controller, fakes) = await started();
    fakes.session.incoming.add(said('一', speaker: '2'));
    await controller.pause();
    await controller.resume();
    fakes.session.incoming.add(said('二', speaker: '1'));

    expect(container.read(liveProvider).sentences.map((s) => s.speaker), ['2', '3']);
  });

  test('每句话带说话时的时间，并随记录保存', () async {
    final before = DateTime.now();
    final (container, _, fakes) = await started();
    fakes.session.incoming.add(said('一', startMs: 3000));
    await pumpEventQueue();

    final sentence = container.read(liveProvider).sentences.single;
    expect(sentence.at!.difference(before).inSeconds, inInclusiveRange(2, 4));
    expect(sentence.clockLabel, matches(r'^\d\d:\d\d:\d\d$'));
    final saved = fakes.records.saved.values.single;
    expect(MeetingRecord.fromJson(saved.toJson()).sentences.single.at, sentence.at);
  });

  test('断线后自动重连，把没识别完的声音补发过去，内容不重复', () async {
    final (container, _, fakes) = await started();
    final first = fakes.session;
    for (var i = 1; i <= 3; i++) {
      fakes.mic.audio.add(Uint8List(second)..[0] = i);
    }
    // 前 1 秒已经定稿；第二句说到一半
    first.incoming.add(said('一', provedMs: 1000));
    first.incoming.add(said('半', startMs: 1000, provedMs: 2000, end: false));
    fakes.connectError = Exception('offline');

    await first.incoming.close();
    await pumpEventQueue();
    expect(container.read(liveProvider).status, LiveStatus.listening);
    expect(container.read(liveProvider).reconnecting, isTrue);
    expect(container.read(liveProvider).current?.original, '半');

    fakes.mic.audio.add(Uint8List(second)..[0] = 4); // 断线期间继续录
    fakes.connectError = null;
    await pumpEventQueue();

    expect(fakes.session, isNot(same(first)));
    expect(fakes.session.sent.map((c) => c[0]), [2, 3, 4]);
    expect(container.read(liveProvider).reconnecting, isFalse);
    expect(container.read(liveProvider).current, isNull);

    fakes.session.incoming.add(said('半句话说完'));
    final state = container.read(liveProvider);
    expect(state.sentences.map((s) => s.original), ['一', '半句话说完']);
    // 时间轴接着原来的位置
    expect(state.sentences.last.start, const Duration(seconds: 1));
    expect(state.elapsed, const Duration(seconds: 4));
  });

  test('服务端临时错误也会重连', () async {
    final (container, _, fakes) = await started();
    final first = fakes.session;

    first.incoming.add({'error_code': 503, 'error_type': 'service_unavailable', 'error_message': 'busy'});
    await pumpEventQueue();

    expect(fakes.session, isNot(same(first)));
    expect(container.read(liveProvider).status, LiveStatus.listening);
    expect(container.read(liveProvider).error, isNull);
  });

  test('Key 之类的错误不重连，已有内容保留为暂停', () async {
    final (container, _, fakes) = await started();
    final first = fakes.session;
    first.incoming.add(said('一'));

    first.incoming.add({'error_code': 402, 'error_type': 'balance', 'error_message': 'no funds'});
    await pumpEventQueue();

    final state = container.read(liveProvider);
    expect(state.status, LiveStatus.paused);
    expect(state.error, contains('no funds'));
    expect(fakes.session, same(first));
    expect(fakes.mic.recording, isFalse);
  });

  test('网络一直没恢复时停止，保留说到一半的内容并提示', () async {
    final (container, controller, fakes) = await started();
    fakes.mic.audio.add(Uint8List(second * 2));
    fakes.session.incoming.add(said('半', end: false));
    fakes.connectError = Exception('offline');
    await fakes.session.incoming.close();
    await pumpEventQueue();

    await controller.stop();

    final state = container.read(liveProvider);
    expect(state.status, LiveStatus.idle);
    expect(state.reconnecting, isFalse);
    expect(state.sentences.single.original, '半');
    expect(state.notice, contains('没能识别'));
  });

  test('上一场结束后下一场连不上，不会变成暂停的旧会议', () async {
    final (container, controller, fakes) = await started();
    fakes.session.incoming.add(said('一'));
    await controller.stop();
    fakes.connectError = Exception('offline');

    await controller.start();

    final state = container.read(liveProvider);
    expect(state.status, LiveStatus.idle);
    expect(state.error, contains('连接失败'));
    expect(state.sentences.single.original, '一');
  });

  test('停止时刚重连上又断了，说到一半的内容不丢并提示', () async {
    final (container, controller, fakes) = await started();
    fakes.mic.audio.add(Uint8List(second * 2));
    fakes.session.incoming.add(said('半', end: false));
    fakes.connectError = Exception('offline');
    await fakes.session.incoming.close();
    await pumpEventQueue();
    fakes
      ..connectError = null
      ..dropNewSessions = true;
    // 不等自动重连，直接停止
    await controller.stop();

    final state = container.read(liveProvider);
    expect(state.sentences.map((s) => s.original), ['半']);
    expect(state.notice, contains('没能识别'));
  });

  test('录音时开启后台保活，暂停和停止后关闭', () async {
    final (_, controller, fakes) = await started();
    expect(fakes.background.active, isTrue);

    await controller.pause();
    expect(fakes.background.active, isFalse);
    await controller.resume();
    expect(fakes.background.active, isTrue);
    await controller.stop();
    expect(fakes.background.active, isFalse);
  });
}
