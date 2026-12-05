import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';

import '../soniox/soniox_protocol.dart';

class MicDevice {
  const MicDevice(this.id, this.label);

  final String id;
  final String label;
}

abstract class Mic {
  Future<bool> hasPermission();

  /// 返回 16kHz 单声道 16bit PCM 数据流。
  Future<Stream<Uint8List>> start(String? deviceId);
  Future<void> stop();
  Future<List<MicDevice>> devices();
}

class RecordMic implements Mic {
  late final AudioRecorder _recorder = AudioRecorder();

  @override
  Future<bool> hasPermission() => _recorder.hasPermission();

  @override
  Future<Stream<Uint8List>> start(String? deviceId) async {
    final all = deviceId == null ? const <InputDevice>[] : await _recorder.listInputDevices();
    return _recorder.startStream(RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: sampleRate,
      numChannels: 1,
      // 来电或其他声音打断后自动恢复
      audioInterruption: AudioInterruptionMode.pauseResume,
      device: all.where((d) => d.id == deviceId).firstOrNull,
    ));
  }

  @override
  Future<void> stop() async {
    await _recorder.stop();
  }

  @override
  Future<List<MicDevice>> devices() async {
    if (!await _recorder.hasPermission()) return const [];
    return [for (final d in await _recorder.listInputDevices()) MicDevice(d.id, d.label)];
  }
}

/// 一段 PCM 数据的音量，0～1。开平方让小声音也看得出变化。
double pcmLevel(Uint8List chunk) {
  final data = ByteData.sublistView(chunk);
  var peak = 0;
  for (var i = 0; i + 1 < data.lengthInBytes; i += 2) {
    peak = max(peak, data.getInt16(i, Endian.little).abs());
  }
  return min(1, sqrt(peak / 32768));
}

final micProvider = Provider<Mic>((ref) => RecordMic());
