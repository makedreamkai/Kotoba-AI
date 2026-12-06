import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const defaultVoice = 'Maya';

/// 一部分内置音色和给人看的名字。
const builtInVoices = {
  'Maya': '女声 Maya',
  'Nina': '女声 Nina',
  'Emma': '女声 Emma',
  'Claire': '女声 Claire',
  'Mina': '女声 Mina',
  'Daniel': '男声 Daniel',
  'Noah': '男声 Noah',
  'Jack': '男声 Jack',
  'Adrian': '男声 Adrian',
  'Kenji': '男声 Kenji',
};

/// 某一种译文语言的播报设置。
class LanguageSpeech {
  const LanguageSpeech({this.enabled = false, this.voice = defaultVoice, this.delaySeconds = 1, this.volume = 1});

  final bool enabled;

  /// 内置音色名，或克隆音色的编号。
  final String voice;

  /// 一句话说完后等几秒再读。
  final int delaySeconds;

  /// 0～1。
  final double volume;

  LanguageSpeech copyWith({bool? enabled, String? voice, int? delaySeconds, double? volume}) => LanguageSpeech(
    enabled: enabled ?? this.enabled,
    voice: voice ?? this.voice,
    delaySeconds: delaySeconds ?? this.delaySeconds,
    volume: volume ?? this.volume,
  );
}

class SpeechPrefs {
  const SpeechPrefs({this.languages = const {}, this.cloneId = '', this.muteWhileSpeaking = true});

  final Map<String, LanguageSpeech> languages;

  /// 克隆出来的“我的声音”，没有时为空。
  final String cloneId;

  /// 朗读时不收音，免得朗读声又被识别。戴耳机时可以关掉。
  final bool muteWhileSpeaking;

  LanguageSpeech of(String language) => languages[language] ?? const LanguageSpeech();

  SpeechPrefs copyWith({Map<String, LanguageSpeech>? languages, String? cloneId, bool? muteWhileSpeaking}) =>
      SpeechPrefs(
        languages: languages ?? this.languages,
        cloneId: cloneId ?? this.cloneId,
        muteWhileSpeaking: muteWhileSpeaking ?? this.muteWhileSpeaking,
      );

  SpeechPrefs withLanguage(String language, LanguageSpeech value) =>
      copyWith(languages: {...languages, language: value});

  String encode() => jsonEncode({
    'languages': {
      for (final MapEntry(:key, :value) in languages.entries)
        key: {'enabled': value.enabled, 'voice': value.voice, 'delay': value.delaySeconds, 'volume': value.volume},
    },
    'cloneId': cloneId,
    'mute': muteWhileSpeaking,
  });

  static SpeechPrefs decode(String text) {
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      return SpeechPrefs(
        languages: {
          for (final MapEntry(:key, :value) in (json['languages'] as Map<String, dynamic>).entries)
            key: LanguageSpeech(
              enabled: value['enabled'] as bool,
              voice: value['voice'] as String,
              delaySeconds: value['delay'] as int,
              volume: (value['volume'] as num).toDouble(),
            ),
        },
        cloneId: json['cloneId'] as String,
        muteWhileSpeaking: json['mute'] as bool,
      );
    } catch (_) {
      return const SpeechPrefs();
    }
  }
}

abstract class SpeechStore {
  Future<SpeechPrefs> load();
  Future<void> save(SpeechPrefs prefs);
}

class SecureSpeechStore implements SpeechStore {
  static const _storage = FlutterSecureStorage();

  @override
  Future<SpeechPrefs> load() async => SpeechPrefs.decode(await _storage.read(key: 'speech') ?? '');

  @override
  Future<void> save(SpeechPrefs prefs) => _storage.write(key: 'speech', value: prefs.encode());
}

final speechStoreProvider = Provider<SpeechStore>((ref) => SecureSpeechStore());
