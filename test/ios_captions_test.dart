import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/platform/background.dart';
import 'package:kotoba_ai/features/live/live_controller.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('kotoba/background');

  /// 记录发给原生代码的调用。
  List<MethodCall> nativeCalls(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    return calls;
  }

  const caption = (header: '10:00:00  发言人 1', original: 'こんにちは', translation: '你好');

  test('iPhone 上支持悬浮窗，字幕交给原生代码画', () async {
    final calls = nativeCalls(TargetPlatform.iOS);
    final background = PlatformBackground();

    expect(background.supportsPip, isTrue);
    await background.start();
    await background.showCaptions([caption]);
    await background.enterPip();
    await background.stop();

    expect(calls.map((c) => c.method), ['start', 'captions', 'enterPip', 'stop']);
    expect(calls[1].arguments, [
      {'header': '10:00:00  发言人 1', 'original': 'こんにちは', 'translation': '你好'},
    ]);
  });

  test('Android 的悬浮窗直接显示页面，不用传字幕', () async {
    final calls = nativeCalls(TargetPlatform.android);
    await PlatformBackground().showCaptions([caption]);
    expect(calls, isEmpty);
  });

  test('字幕只保留最近三句，包括正在说的，变化时才发送', () async {
    final fakes = Fakes();
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    await container.read(liveProvider.notifier).start();

    for (final text in ['一', '二', '三']) {
      fakes.session.incoming.add(response([token(text), token('<end>', status: 'none')]));
    }
    fakes.session.incoming.add(response([token('四', isFinal: false)]));
    await pumpEventQueue();

    final latest = fakes.background.captions.last;
    expect(latest.map((c) => c.original), ['二', '三', '四']);
    expect(latest.first.header, matches(r'^\d\d:\d\d:\d\d'));

    final sent = fakes.background.captions.length;
    fakes.mic.audio.add(Uint8List(3200)); // 只有音量变化
    await pumpEventQueue();
    expect(fakes.background.captions.length, sent);
  });
}
