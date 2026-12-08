import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/japanese/words.dart';
import '../../core/llm/llm_client.dart';
import '../../core/llm/prompts.dart';
import '../../core/settings/settings_store.dart';
import '../../core/theme.dart';

/// 查过的词这次运行里不重复请求，键是（词，句子）。
final _explainedProvider = Provider((ref) => <(String, String), String>{});

/// 小窗解释一个词的中文意思和搭配。
Future<void> showWordSheet(BuildContext context, Word word, String sentence) =>
    showGlassSheet<void>(context, (_) => _WordSheet(word, sentence), tall: true);

class _WordSheet extends ConsumerStatefulWidget {
  const _WordSheet(this.word, this.sentence);

  final Word word;
  final String sentence;

  @override
  ConsumerState<_WordSheet> createState() => _WordSheetState();
}

class _WordSheetState extends ConsumerState<_WordSheet> {
  var _text = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cache = ref.read(_explainedProvider);
    final key = (widget.word.text, widget.sentence);
    final llm = ref.read(llmClientProvider);
    final store = ref.read(settingsStoreProvider);
    final cached = cache[key];
    if (cached != null) {
      _text = cached;
      return;
    }
    try {
      final settings = await store.load();
      if (!mounted) return;
      if (!settings.llmReady) {
        setState(() => _error = '要查词，请先在设置里填写大模型接口');
        return;
      }
      final request = wordRequest(settings, word: widget.word.text, sentence: widget.sentence);
      // 弹窗关掉后跳出循环，请求随之取消
      await for (final part in llm.stream(settings, request)) {
        if (!mounted) return;
        setState(() => _text += part);
      }
      if (_text.isNotEmpty) cache[key] = _text;
    } catch (e) {
      if (mounted) setState(() => _error = e is LlmException ? e.message : '查词失败，请检查网络');
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.word.text,
            locale: const Locale('ja'),
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.ink),
          ),
          Text(
            '${widget.word.reading} · ${widget.word.pos}',
            locale: const Locale('ja'),
            style: const TextStyle(fontSize: 13, color: AppColors.hint),
          ),
          const SizedBox(height: 12),
          if (_text.isNotEmpty)
            Text(_text.trim(), style: const TextStyle(fontSize: 15, height: 1.7, color: AppColors.ink)),
          if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.errorText)),
          if (_text.isEmpty && _error == null)
            const Center(child: shad.CircularProgressIndicator(size: 24)),
        ],
      ),
    ),
  );
}
