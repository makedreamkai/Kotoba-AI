import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 悬浮窗里的一句字幕。
typedef Caption = ({String header, String original, String translation});

/// 息屏、切后台时继续录音，以及悬浮窗。
abstract class Background {
  /// 当前是否缩成了悬浮窗。
  ValueListenable<bool> get inPip;
  bool get supportsPip;

  /// 录音开始：保持后台运行，离开 App 时自动缩成悬浮窗。
  Future<void> start();
  Future<void> stop();
  Future<void> enterPip();

  /// 更新悬浮窗字幕，旧的在前。
  Future<void> showCaptions(List<Caption> captions);
}

/// Android 的悬浮窗是把页面缩小；iOS 只能用系统画中画，字幕由原生代码画出来。
/// iOS 后台录音靠 Info.plist 里的后台音频模式。
class PlatformBackground implements Background {
  PlatformBackground() {
    if (!_android) return; // 只有 Android 需要在悬浮窗里切换页面
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pip') _inPip.value = call.arguments == true;
    });
  }

  static const _channel = MethodChannel('kotoba/background');
  final _inPip = ValueNotifier(false);

  bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  ValueListenable<bool> get inPip => _inPip;

  bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  bool get supportsPip => _android || _ios;

  Future<void> _invoke(String method, [Object? arguments]) async {
    if (supportsPip) await _channel.invokeMethod<void>(method, arguments);
  }

  @override
  Future<void> start() => _invoke('start');

  @override
  Future<void> stop() => _invoke('stop');

  @override
  Future<void> enterPip() => _invoke('enterPip');

  @override
  Future<void> showCaptions(List<Caption> captions) async {
    if (!_ios) return;
    await _invoke('captions', [
      for (final c in captions) {'header': c.header, 'original': c.original, 'translation': c.translation},
    ]);
  }
}

final backgroundProvider = Provider<Background>((ref) => PlatformBackground());
