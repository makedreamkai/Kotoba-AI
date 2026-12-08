import 'dart:async';

import 'package:flutter/foundation.dart' show protected;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/knowledge/knowledge.dart';
import '../../core/llm/llm_client.dart';
import '../../core/settings/settings_store.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../records/records_controller.dart';

class GenerationState {
  const GenerationState({
    this.text = '',
    this.language = 'zh',
    this.recordId,
    this.generating = false,
    this.error,
    this.needsSettings = false,
    this.exhausted = false,
  });

  final String text;
  final String language;

  /// 当前结果属于哪条记录。
  final String? recordId;
  final bool generating;
  final String? error;
  final bool needsSettings;

  /// 上一次继续生成没有得到新内容。
  final bool exhausted;
}

/// 用大模型根据一条记录生成内容。放在这里生成，离开页面不会中断；完成后存进记录。
abstract class GenerationController extends Notifier<GenerationState> {
  StreamSubscription<String>? _subscription;
  Completer<void>? _done;
  var _run = 0;

  LlmRequest request(AppSettings settings, List<Sentence> sentences, String language);

  Future<void> save(RecordsController records, String recordId, String text, String language);

  @override
  GenerationState build() {
    ref.onDispose(() => _cancel());
    return const GenerationState();
  }

  /// 只切换语言，不生成。
  void setLanguage(String language) {
    _run++;
    _cancel();
    state = GenerationState(language: language);
  }

  Future<void> generate(String recordId, List<Sentence> sentences, {String? language}) =>
      run(recordId, language ?? state.language, (settings, lang) => request(settings, sentences, lang));

  /// 发一次生成请求。[previous] 非空时是在它后面接着生成，由 [merge] 把回复并进去；
  /// 并完和原来一样说明没有新内容，失败时也保留原内容。
  @protected
  Future<void> run(
    String recordId,
    String lang,
    LlmRequest Function(AppSettings settings, String language) build, {
    String previous = '',
    String Function(String previous, String reply)? merge,
  }) async {
    final run = ++_run;
    _cancel();
    GenerationState result({
      String? text,
      bool generating = false,
      String? error,
      bool needsSettings = false,
      bool exhausted = false,
    }) => GenerationState(
      language: lang,
      recordId: recordId,
      text: text ?? previous,
      generating: generating,
      error: error,
      needsSettings: needsSettings,
      exhausted: exhausted,
    );
    String combine(String reply) => merge == null ? reply : merge(previous, reply);
    state = result(generating: true);

    final AppSettings settings;
    try {
      settings = await ref.read(settingsStoreProvider).load();
    } catch (_) {
      if (run == _run) state = result(error: '读取设置失败');
      return;
    }
    if (run != _run) return;
    if (!settings.llmReady) {
      state = result(error: '还没有填写大模型接口', needsSettings: true);
      return;
    }

    final groups = await loadKnowledge(ref.read(knowledgeStoreProvider));
    if (run != _run) return;

    final done = _done = Completer<void>();
    var reply = '';
    _subscription = ref
        .read(llmClientProvider)
        .stream(settings, build(withKnowledge(settings, groups), lang))
        .listen(
          (chunk) {
            reply += chunk;
            state = result(text: combine(reply), generating: true);
          },
          onError: (Object error) {
            state = result(
              text: previous.isEmpty ? reply : previous,
              error: error is LlmException ? error.message : '生成失败',
            );
            done.complete();
          },
          onDone: () {
            if (done.isCompleted) return;
            final text = combine(reply);
            if (reply.trim().isEmpty) {
              state = result(error: '模型没有返回内容');
            } else if (previous.isNotEmpty && text == previous) {
              state = result(exhausted: true);
            } else {
              state = result(text: text);
              save(ref.read(recordsProvider.notifier), recordId, text, lang).catchError((Object _) {
                if (run == _run) state = result(text: text, error: '保存失败，请及时导出');
              }).ignore();
            }
            done.complete();
          },
          cancelOnError: true,
        );
    await done.future;
  }

  void _cancel() {
    _subscription?.cancel().ignore();
    _subscription = null;
    if (_done?.isCompleted == false) _done!.complete();
  }
}
