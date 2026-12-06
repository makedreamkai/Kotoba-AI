import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/llm/llm_client.dart';
import '../../core/llm/prompts.dart';
import '../../core/settings/settings_store.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../minutes/generation_controller.dart';
import '../records/records_controller.dart';

/// 对话练习的批改，讲解固定用中文。
class ReviewController extends GenerationController {
  @override
  LlmRequest request(AppSettings settings, List<Sentence> sentences, String language) =>
      reviewRequest(settings, sentences: sentences);

  @override
  Future<void> save(RecordsController records, String recordId, String text, String language) =>
      records.saveReview(recordId, text);
}

final reviewProvider = NotifierProvider<ReviewController, GenerationState>(ReviewController.new);
