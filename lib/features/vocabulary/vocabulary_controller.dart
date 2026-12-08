import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/llm/llm_client.dart';
import '../../core/llm/prompts.dart';
import '../../core/settings/settings_store.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../minutes/generation_controller.dart';
import '../records/records_controller.dart';

/// 难点词汇和搭配动词短语。
class VocabularyController extends GenerationController {
  @override
  LlmRequest request(AppSettings settings, List<Sentence> sentences, String language) =>
      vocabularyRequest(settings, sentences: sentences);

  @override
  Future<void> save(RecordsController records, String recordId, String text, String language) =>
      records.saveVocabulary(recordId, text);
}

final vocabularyProvider = NotifierProvider<VocabularyController, GenerationState>(VocabularyController.new);
