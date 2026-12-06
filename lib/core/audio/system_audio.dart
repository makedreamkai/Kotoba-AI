import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';

import 'mic.dart';

/// 手机自己正在播放的声音，当作另一种声音来源，不使用麦克风。
/// 数据格式和麦克风一样：16kHz 单声道 16bit PCM。
abstract class SystemAudio implements Mic {
  bool get supported;

  /// iOS 需要用户在系统面板里手动开始屏幕直播；其他平台不用。
  bool get needsBroadcast;

  /// 弹出系统的屏幕直播面板。
  Future<void> showBroadcastPicker();
}

/// Android 用系统的播放声音采集；iOS 由屏幕直播扩展把声音传给主应用。
class PlatformSystemAudio implements SystemAudio {
  static const _channel = MethodChannel('kotoba/system_audio');
  static const _data = EventChannel('kotoba/system_audio/data');

  bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  bool get needsBroadcast => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  bool get supported => _android || needsBroadcast;

  @override
  Future<bool> hasPermission() async {
    if (!supported) return false;
    // Android 采集播放声音也要录音权限
    if (_android) {
      final recorder = AudioRecorder();
      try {
        if (!await recorder.hasPermission()) return false;
      } finally {
        await recorder.dispose();
      }
    }
    return await _channel.invokeMethod<bool>('authorize') ?? false;
  }

  @override
  Future<Stream<Uint8List>> start(String? deviceId) async {
    final stream = _data.receiveBroadcastStream().map((chunk) => chunk as Uint8List);
    await _channel.invokeMethod<void>('start');
    return stream;
  }

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');

  @override
  Future<void> showBroadcastPicker() => _channel.invokeMethod<void>('showPicker');

  @override
  Future<List<MicDevice>> devices() async => const [];
}

final systemAudioProvider = Provider<SystemAudio>((ref) => PlatformSystemAudio());
