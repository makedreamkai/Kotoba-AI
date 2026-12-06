import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/llm/llm_client.dart';
import '../../core/llm/prompts.dart';
import '../../core/settings/settings_store.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../minutes/generation_controller.dart';
import '../records/records_controller.dart';

/// 从对话里提取的实用日语，讲解固定用中文。
class PhrasesController extends GenerationController {
  @override
  LlmRequest request(AppSettings settings, List<Sentence> sentences, String language) =>
      phrasesRequest(settings, sentences: sentences);

  /// 接着 [existing] 提取剩下的表达。
  Future<void> more(String recordId, List<Sentence> sentences, String existing) => run(
    recordId,
    state.language,
    (settings, _) => phrasesRequest(settings, sentences: sentences, exclude: phraseTitles(existing)),
    previous: existing,
    merge: appendPhrases,
  );

  @override
  Future<void> save(RecordsController records, String recordId, String text, String language) =>
      records.savePhrases(recordId, text);
}

final phrasesProvider = NotifierProvider<PhrasesController, GenerationState>(PhrasesController.new);
