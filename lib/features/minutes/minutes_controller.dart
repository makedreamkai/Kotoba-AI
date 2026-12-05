import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/llm/llm_client.dart';
import '../../core/llm/prompts.dart';
import '../../core/settings/settings_store.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../records/records_controller.dart';
import 'generation_controller.dart';

/// 会议纪要。
class MinutesController extends GenerationController {
  @override
  LlmRequest request(AppSettings settings, List<Sentence> sentences, String language) =>
      minutesRequest(settings, sentences: sentences, language: language);

  @override
  Future<void> save(RecordsController records, String recordId, String text, String language) =>
      records.saveMinutes(recordId, text, language);
}

final minutesProvider = NotifierProvider<MinutesController, GenerationState>(MinutesController.new);
