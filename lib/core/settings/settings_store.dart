import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const defaultMinutesModel = 'claude-sonnet-5-5';
const defaultCorrectionModel = 'claude-haiku-5-5';

class AppSettings {
  const AppSettings({
    this.apiKey = '',
    this.region = '',
    this.llmFormat = 'openai',
    this.llmBaseUrl = '',
    this.llmKey = '',
    this.minutesModel = defaultMinutesModel,
    this.correctionModel = defaultCorrectionModel,
    this.correction = false,
    this.annotate = false,
    this.glossary = '',
  });

  /// Soniox Key。
  final String apiKey;

  /// 空字符串为默认节点，'jp' 为日本节点。
  final String region;

  /// 大模型接口格式：'openai'（OpenAI 兼容）或 'anthropic'。
  final String llmFormat;
  final String llmBaseUrl;
  final String llmKey;
  final String minutesModel;
  final String correctionModel;

  /// 是否在每句话说完后用大模型校对译文。
  final bool correction;

  /// 是否给每句日语标注口语说法和语法点。
  final bool annotate;

  /// 术语表，一行一条，例如 `田中=田中部长`。
  final String glossary;

  bool get llmReady => llmBaseUrl.isNotEmpty && llmKey.isNotEmpty;

  AppSettings copyWith({
    String? apiKey,
    String? region,
    String? llmFormat,
    String? llmBaseUrl,
    String? llmKey,
    String? minutesModel,
    String? correctionModel,
    bool? correction,
    bool? annotate,
    String? glossary,
  }) => AppSettings(
    apiKey: apiKey ?? this.apiKey,
    region: region ?? this.region,
    llmFormat: llmFormat ?? this.llmFormat,
    llmBaseUrl: llmBaseUrl ?? this.llmBaseUrl,
    llmKey: llmKey ?? this.llmKey,
    minutesModel: minutesModel ?? this.minutesModel,
    correctionModel: correctionModel ?? this.correctionModel,
    correction: correction ?? this.correction,
    annotate: annotate ?? this.annotate,
    glossary: glossary ?? this.glossary,
  );
}

abstract class SettingsStore {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

/// 设置（含两个 Key）加密保存在本设备上。
class SecureSettingsStore implements SettingsStore {
  static const _storage = FlutterSecureStorage();

  @override
  Future<AppSettings> load() async {
    final values = await _storage.readAll();
    return AppSettings(
      apiKey: values['soniox_api_key'] ?? '',
      region: values['soniox_region'] ?? '',
      llmFormat: values['llm_format'] ?? 'openai',
      llmBaseUrl: values['llm_base_url'] ?? '',
      llmKey: values['llm_key'] ?? '',
      minutesModel: values['llm_minutes_model'] ?? defaultMinutesModel,
      correctionModel: values['llm_correction_model'] ?? defaultCorrectionModel,
      correction: values['llm_correction'] == 'true',
      annotate: values['llm_annotate'] == 'true',
      glossary: values['glossary'] ?? '',
    );
  }

  @override
  Future<void> save(AppSettings settings) async {
    final values = {
      'soniox_api_key': settings.apiKey,
      'soniox_region': settings.region,
      'llm_format': settings.llmFormat,
      'llm_base_url': settings.llmBaseUrl,
      'llm_key': settings.llmKey,
      'llm_minutes_model': settings.minutesModel,
      'llm_correction_model': settings.correctionModel,
      'llm_correction': '${settings.correction}',
      'llm_annotate': '${settings.annotate}',
      'glossary': settings.glossary,
    };
    for (final MapEntry(:key, :value) in values.entries) {
      await _storage.write(key: key, value: value);
    }
  }
}

final settingsStoreProvider = Provider<SettingsStore>((ref) => SecureSettingsStore());
