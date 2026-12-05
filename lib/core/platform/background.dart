import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 息屏、切后台时继续录音，以及悬浮窗。
abstract class Background {
  /// 当前是否缩成了悬浮窗。
  ValueListenable<bool> get inPip;
  bool get supportsPip;

  /// 录音开始：保持后台运行，离开 App 时自动缩成悬浮窗。
  Future<void> start();
  Future<void> stop();
  Future<void> enterPip();
}

/// 目前只有 Android 需要原生代码；iOS 靠 Info.plist 里的后台音频模式录音，还没有悬浮窗。
class PlatformBackground implements Background {
  PlatformBackground() {
    if (!_android) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pip') _inPip.value = call.arguments == true;
    });
  }

  static const _channel = MethodChannel('kotoba/background');
  final _inPip = ValueNotifier(false);

  bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  ValueListenable<bool> get inPip => _inPip;

  @override
  bool get supportsPip => _android;

  Future<void> _invoke(String method) async {
    if (_android) await _channel.invokeMethod<void>(method);
  }

  @override
  Future<void> start() => _invoke('start');

  @override
  Future<void> stop() => _invoke('stop');

  @override
  Future<void> enterPip() => _invoke('enterPip');
}

final backgroundProvider = Provider<Background>((ref) => PlatformBackground());
