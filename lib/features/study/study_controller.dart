import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/japanese/words.dart';
import '../../core/llm/llm_client.dart';
import '../../core/llm/prompts.dart';
import '../../core/settings/settings_store.dart';
import '../records/records_controller.dart';

/// 一次给多少句分词。
const _batch = 15;

/// 看到哪里分词到哪里。state 是出错信息。
class StudyController extends Notifier<String?> {
  var _busy = false;

  /// 忙的时候来的请求，做完这批接着做。
  (String, int)? _next;

  /// 请求过但模型没给出可用结果的句子，不反复请求。
  final _tried = <String>{};

  @override
  String? build() => null;

  void retry() {
    _tried.clear();
    state = null;
  }

  Future<void> annotate(String recordId, int from) async {
    if (state != null) return;
    if (_busy) {
      // 同一页的多句只记第一个
      if (_next?.$1 != recordId) _next = (recordId, from);
      return;
    }
    final record = ref.read(recordsProvider).where((r) => r.id == recordId).firstOrNull;
    if (record == null) return;
    final wanted = <int>[];
    for (var i = from; i < record.sentences.length && wanted.length < _batch; i++) {
      final s = record.sentences[i];
      if (s.language == 'ja' && s.words.isEmpty && s.original.isNotEmpty && !_tried.contains('$recordId/$i')) {
        wanted.add(i);
      }
    }
    if (wanted.isEmpty) return;
    _busy = true;
    try {
      final settings = await ref.read(settingsStoreProvider).load();
      if (!settings.llmReady) {
        state = '要显示假名和罗马音，请先在设置里填写大模型接口';
        return;
      }
      final texts = [for (final i in wanted) record.sentences[i].original];
      final reply = await ref.read(llmClientProvider).stream(settings, wordsRequest(settings, texts)).join();
      _tried.addAll([for (final i in wanted) '$recordId/$i']);
      final words = parseWords(reply, texts);
      if (words.isEmpty) return;
      // 等待期间记录可能改过，按原文对上号再写
      final latest = ref.read(recordsProvider).where((r) => r.id == recordId).firstOrNull;
      if (latest == null) return;
      final sentences = [...latest.sentences];
      for (final MapEntry(key: n, :value) in words.entries) {
        final i = wanted[n];
        if (i < sentences.length && sentences[i].original == texts[n]) {
          sentences[i] = sentences[i].copyWith(words: value);
        }
      }
      await ref.read(recordsProvider.notifier).saveSentences(recordId, sentences);
    } catch (e) {
      state = e is LlmException ? e.message : '分词失败';
    } finally {
      _busy = false;
      final next = _next;
      _next = null;
      if (next != null) annotate(next.$1, next.$2).ignore();
    }
  }
}

final studyProvider = NotifierProvider<StudyController, String?>(StudyController.new);
