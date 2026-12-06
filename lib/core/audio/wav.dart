import 'dart:typed_data';

import '../soniox/soniox_protocol.dart';

/// 给 16bit 单声道 PCM 加上 WAV 文件头，播放器才认得。
Uint8List wavBytes(Uint8List pcm, {int rate = sampleRate}) {
  final wav = Uint8List(44 + pcm.length)..setAll(44, pcm);
  final header = ByteData.sublistView(wav);
  void text(int at, String value) => wav.setAll(at, value.codeUnits);
  text(0, 'RIFF');
  header.setUint32(4, 36 + pcm.length, Endian.little);
  text(8, 'WAVEfmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little); // PCM
  header.setUint16(22, 1, Endian.little); // 单声道
  header.setUint32(24, rate, Endian.little);
  header.setUint32(28, rate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  text(36, 'data');
  header.setUint32(40, pcm.length, Endian.little);
  return wav;
}
