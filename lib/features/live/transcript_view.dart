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

Color _noteColor(String kind) => kind == '语法' ? AppColors.speakers[1] : AppColors.accent;

/// 有标注的片段加下划线。
Widget _highlighted(String text, List<SentenceNote> notes, {required TextStyle style, Locale? locale}) {
  final marks = [
    for (final note in notes)
      if (text.contains(note.text)) (start: text.indexOf(note.text), note: note),
  ]..sort((a, b) => a.start.compareTo(b.start));
  if (marks.isEmpty) return Text(text, locale: locale, style: style);
  final spans = <TextSpan>[];
  var done = 0;
  for (final (:start, :note) in marks) {
    if (start < done) continue; // 和前一个重叠
    spans
      ..add(TextSpan(text: text.substring(done, start)))
      ..add(
        TextSpan(
          text: note.text,
          style: TextStyle(
            decoration: TextDecoration.underline,
            decorationColor: _noteColor(note.kind),
            decorationThickness: 2,
          ),
        ),
      );
    done = start + note.text.length;
  }
  spans.add(TextSpan(text: text.substring(done)));
  return Text.rich(
    TextSpan(children: spans),
    locale: locale,
    style: style,
  );
}

/// 一句话下面的标注标签，点开看说明。
class _Notes extends StatefulWidget {
  const _Notes(this.notes);

  final List<SentenceNote> notes;

  @override
  State<_Notes> createState() => _NotesState();
}

class _NotesState extends State<_Notes> {
  String? _open;

  @override
  Widget build(BuildContext context) {
    final open = widget.notes.where((n) => n.text == _open).firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final note in widget.notes)
                Material(
                  color: _noteColor(note.kind).withValues(alpha: _open == note.text ? 0.22 : 0.1),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setState(() => _open = _open == note.text ? null : note.text),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      child: Text(
                        '${note.kind} · ${note.text}',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _noteColor(note.kind)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (open != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(open.explanation, style: const TextStyle(fontSize: 13, color: AppColors.original)),
            ),
        ],
      ),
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
    this.bottomInset = 0,
    this.onPlay,
    this.playing,
  });

  final List<Sentence> sentences;
  final Sentence? held;
  final Sentence? current;
  final bool translationOnly;
  final double fontSize;

  /// 非空时点一句话可以回放它。
  final ValueChanged<int>? onPlay;

  /// 正在回放第几句。
  final int? playing;

  /// 底部被悬浮操作台挡住的高度。
  final double bottomInset;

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
      padding: EdgeInsets.fromLTRB(20, 18, 20, 18 + widget.bottomInset),
      itemCount: count + pending.length,
      separatorBuilder: (_, _) => const SizedBox(height: 18),
      itemBuilder: (_, i) => i < count ? _playable(i) : _item(pending[i - count], pending: true),
    );
  }

  Widget _playable(int index) {
    final sentence = widget.sentences[index];
    final onPlay = widget.onPlay;
    if (onPlay == null || sentence.start == null) return _item(sentence, pending: false);
    final active = widget.playing == index;
    return Material(
      color: active ? AppColors.chip : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: Key('play_$index'),
        borderRadius: BorderRadius.circular(14),
        onTap: () => onPlay(index),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _item(sentence, pending: false)),
              const SizedBox(width: 8),
              Icon(
                active ? Icons.stop_circle_rounded : Icons.play_circle_outline_rounded,
                color: AppColors.accent,
                size: 24,
              ),
            ],
          ),
        ),
      ),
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
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: _speakerColor(sentence.speaker),
                      ),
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
            _highlighted(
              sentence.original,
              sentence.notes,
              // 按语言选字形，避免中日汉字混用字体
              locale: sentence.language.isEmpty ? null : Locale(sentence.language),
              style: TextStyle(fontSize: widget.fontSize - 3, color: AppColors.original, height: 1.45),
            ),
          if (showOriginal && hasTranslation) const SizedBox(height: 4),
          if (hasTranslation)
            _highlighted(
              sentence.translation,
              sentence.notes,
              style: TextStyle(
                fontSize: widget.fontSize,
                color: AppColors.ink,
                fontWeight: FontWeight.w600,
                height: 1.45,
              ),
            ),
          if (sentence.notes.isNotEmpty) _Notes(sentence.notes),
          if (sentence.corrected) Align(alignment: Alignment.centerLeft, child: _CorrectedBadge(sentence.recognized)),
        ],
      ),
    );
  }
}
