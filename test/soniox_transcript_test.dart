import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/soniox/soniox_protocol.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';

import 'fakes.dart';

void main() {
  test('临时结果每次被替换，定稿结果累积', () {
    final t = SonioxTranscript();
    t.feed(response([token('こん', isFinal: false)]));
    t.feed(response([token('こんにちは', isFinal: false)]));
    expect(t.current?.original, 'こんにちは');

    t.feed(response([token('こんにちは'), token('你好', status: 'translation', language: 'zh')]));
    expect(t.current?.original, 'こんにちは');
    expect(t.current?.translation, '你好');
  });

  test('<end> 结束一句', () {
    final t = SonioxTranscript();
    final done = t.feed(response([
      token('はい'),
      token('好的', status: 'translation', language: 'zh'),
      token('<end>', status: 'none'),
    ]));
    expect(done.single.language, 'ja');
    expect(done.single.original, 'はい');
    expect(done.single.translation, '好的');
    expect(t.current, isNull);
  });

  test('flush 只返回一次未说完的句子', () {
    final t = SonioxTranscript()..feed(response([token('你好', language: 'zh')]));
    expect(t.flush().single.original, '你好');
    expect(t.flush(), isEmpty);
  });

  test('换发言人时分成两句，记录编号和开始时间', () {
    final t = SonioxTranscript(offset: const Duration(seconds: 10));
    final done = t.feed(response([
      token('はい', speaker: '1', startMs: 500),
      token('好的', status: 'translation', language: 'zh'),
      token('いいえ', speaker: '2', startMs: 2000),
      token('不是', status: 'translation', language: 'zh'),
    ]));

    expect(done.single.speaker, '1');
    expect(done.single.start, const Duration(milliseconds: 10500));
    expect(done.single.translation, '好的');
    expect(t.current?.speaker, '2');
    expect(t.current?.start, const Duration(seconds: 12));
    expect(t.current?.translation, '不是');
  });

  test('换人后才到的上一句译文按源语言归回上一句', () {
    final t = SonioxTranscript();
    final done = t.feed(response([
      token('はい', speaker: '1'),
      token('你好', speaker: '2', language: 'zh'),
    ]));
    // 上一句还在等译文
    expect(done, isEmpty);
    expect(t.held?.original, 'はい');

    done.addAll(t.feed(response([token('好的', status: 'translation', language: 'zh', sourceLanguage: 'ja')])));
    expect(done, isEmpty);
    done.addAll(t.feed(response([token('こんにちは', status: 'translation', sourceLanguage: 'zh')])));

    expect(done.single.original, 'はい');
    expect(done.single.translation, '好的');
    expect(t.held, isNull);
    expect(t.current?.translation, 'こんにちは');
  });

  test('结束时按先后顺序交出所有未完成的句子', () {
    final t = SonioxTranscript()
      ..feed(response([token('一', speaker: '1'), token('二', speaker: '2')]));

    expect(t.flush().map((s) => s.original), ['一', '二']);
    expect(t.flush(), isEmpty);
  });

  test('错误返回抛异常', () {
    expect(
      () => SonioxTranscript().feed({'error_code': 401, 'error_type': 'unauthenticated', 'error_message': 'bad'}),
      throwsA(isA<SonioxException>().having((e) => e.message, 'message', contains('unauthenticated'))),
    );
  });

  test('配置为双向翻译，且不在配置里放 Key', () {
    final config = sonioxConfig('ja', 'zh');
    expect(config['model'], 'stt-rt-v6');
    expect(config['audio_format'], 'pcm_s16le');
    expect(config['sample_rate'], 16000);
    expect(config['translation'], {'type': 'two_way', 'language_a': 'ja', 'language_b': 'zh'});
    expect(config.containsKey('api_key'), isFalse);
    expect(config['enable_speaker_diarization'], isTrue);
    expect(sonioxUri('').toString(), 'wss://stt-rt.soniox.com/transcribe-websocket');
    expect(sonioxUri('jp').toString(), 'wss://stt-rt.jp.soniox.com/transcribe-websocket');
  });
}
