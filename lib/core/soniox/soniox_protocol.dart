const sonioxModel = 'stt-rt-v6';
const sampleRate = 16000;

/// region 为空时用默认（美国）节点，'jp' 为日本节点。
Uri sonioxUri(String region) {
  final host = region.isEmpty ? 'stt-rt.soniox.com' : 'stt-rt.$region.soniox.com';
  return Uri.parse('wss://$host/transcribe-websocket');
}

/// 建立连接后发送的第一条配置。Key 放在请求头里，不在这里。
Map<String, dynamic> sonioxConfig(String languageA, String languageB, [Map<String, dynamic>? context]) => {
      'model': sonioxModel,
      'audio_format': 'pcm_s16le',
      'sample_rate': sampleRate,
      'num_channels': 1,
      'language_hints': [languageA, languageB],
      'enable_language_identification': true,
      'enable_speaker_diarization': true,
      'enable_endpoint_detection': true,
      // 比默认（2000、0）断得勤一些，说话快时一句不至于太长；再激进会影响发言人区分
      'max_endpoint_delay_ms': 1200,
      'endpoint_sensitivity': 0.2,
      'context': ?context,
      'translation': {'type': 'two_way', 'language_a': languageA, 'language_b': languageB},
    };
