import 'package:material_ui/material_ui.dart';

import '../../core/soniox/soniox_transcript.dart';
import '../../core/theme.dart';

Color _speakerColor(String speaker) =>
    AppColors.speakers[((int.tryParse(speaker) ?? 1) - 1) % AppColors.speakers.length];

/// “已校对”标记；原文改过时可以点开看识别结果。
class _CorrectedBadge extends StatefulWidget {
  const _CorrectedBadge(this.recognized);

  final String recognized;

  @override
  State<_CorrectedBadge> createState() => _CorrectedBadgeState();
}

class _CorrectedBadgeState extends State<_CorrectedBadge> {
  var _open = false;

  @override
  Widget build(BuildContext context) {
    final changed = widget.recognized.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Material(
            color: AppColors.successBackground,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: changed ? () => setState(() => _open = !_open) : null,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 3, 9, 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.check_circle_rounded, size: 14, color: AppColors.success),
                    const SizedBox(width: 4),
                    Text(
                      changed ? '已校对 · 看识别原文' : '已校对',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.success),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_open && changed)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('识别结果：${widget.recognized}', style: const TextStyle(fontSize: 12, color: AppColors.hint)),
          ),
      ],
    );
  }
}

/// 逐句显示原文和译文，新内容出现时自动滚到底部（用户往上翻时不打扰）。
class TranscriptView extends StatefulWidget {
  const TranscriptView({
    super.key,
    required this.sentences,
    required this.held,
    required this.current,
    required this.translationOnly,
    required this.fontSize,
  });

  final List<Sentence> sentences;
  final Sentence? held;
  final Sentence? current;
  final bool translationOnly;
  final double fontSize;

  @override
  State<TranscriptView> createState() => _TranscriptViewState();
}

class _TranscriptViewState extends State<TranscriptView> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(TranscriptView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final atBottom = !_scroll.hasClients || _scroll.position.extentAfter < 80;
    if (!atBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 还没定稿的句子半透明显示
    final pending = [?widget.held, ?widget.current];
    final count = widget.sentences.length;
    return ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.all(18),
      itemCount: count + pending.length,
      separatorBuilder: (_, _) => const SizedBox(height: 18),
      itemBuilder: (_, i) =>
          i < count ? _item(widget.sentences[i], pending: false) : _item(pending[i - count], pending: true),
    );
  }

  Widget _item(Sentence sentence, {required bool pending}) {
    final hasTranslation = sentence.translation.isNotEmpty;
    // 仅看译文时，还没有译文的句子仍显示原文
    final showOriginal = sentence.original.isNotEmpty && (!widget.translationOnly || !hasTranslation);
    return Opacity(
      opacity: pending ? 0.55 : 1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (sentence.at != null || sentence.speaker.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  if (sentence.at != null) ...[
                    Text(sentence.clockLabel, style: const TextStyle(fontSize: 12, color: AppColors.hint)),
                    const SizedBox(width: 10),
                  ],
                  if (sentence.speaker.isNotEmpty)
                    Text(
                      sentence.speakerLabel,
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _speakerColor(sentence.speaker)),
                    ),
                  // 旧记录没有时间，显示在录音里的位置
                  if (sentence.at == null) ...[
                    const SizedBox(width: 10),
                    Text(sentence.timeLabel, style: const TextStyle(fontSize: 12, color: AppColors.hint)),
                  ],
                ],
              ),
            ),
          if (showOriginal)
            Text(
              sentence.original,
              // 按语言选字形，避免中日汉字混用字体
              locale: sentence.language.isEmpty ? null : Locale(sentence.language),
              style: TextStyle(fontSize: widget.fontSize - 3, color: AppColors.original, height: 1.45),
            ),
          if (showOriginal && hasTranslation) const SizedBox(height: 4),
          if (hasTranslation)
            Text(
              sentence.translation,
              style: TextStyle(
                fontSize: widget.fontSize,
                color: AppColors.ink,
                fontWeight: FontWeight.w600,
                height: 1.45,
              ),
            ),
          if (sentence.corrected)
            Align(alignment: Alignment.centerLeft, child: _CorrectedBadge(sentence.recognized)),
        ],
      ),
    );
  }
}
