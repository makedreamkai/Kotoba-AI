import 'dart:async';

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

/// 往上翻之后多久不操作就回到最新内容。
const _resumeAfter = Duration(seconds: 8);

/// 逐句显示原文和译文，新内容出现时自动滚到底部；往上翻时先不打扰，停手一阵后再跟上。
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
    this.onCopy,
    this.onRename,
  });

  /// 非空时每句原文旁边有复制按钮。
  final ValueChanged<String>? onCopy;

  /// 非空时点发言人可以改名。
  final ValueChanged<Sentence>? onRename;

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

  /// 手指按着列表。
  var _touching = false;

  /// 用户正在翻看（按着或惯性滑动中），这时跳到底部会打断手势。
  bool get _busy => _touching || (_scroll.hasClients && _scroll.position.isScrollingNotifier.value);

  /// 手指离开后开始计时。
  Timer? _resume;

  /// 往上翻期间来过新内容。
  var _missed = false;

  @override
  void didUpdateWidget(TranscriptView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 只算新说的话；改发言人名字之类不算
    final changed =
        oldWidget.sentences.length != widget.sentences.length ||
        !identical(oldWidget.current, widget.current) ||
        !identical(oldWidget.held, widget.held);
    final atBottom = !_scroll.hasClients || _scroll.position.extentAfter < 80;
    if (atBottom) {
      _missed = false;
      if (!_busy) _toBottom();
    } else if (changed) {
      // 停手够久了就直接跟上，否则等计时结束
      if (!_busy && _resume?.isActive != true) {
        _toBottom();
      } else {
        _missed = true;
      }
    }
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients && !_busy) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _released() {
    _touching = false;
    _resume?.cancel();
    _resume = Timer(_resumeAfter, () {
      if (!_missed || _busy) return;
      _missed = false;
      _toBottom();
    });
  }

  @override
  void dispose() {
    _resume?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 还没定稿的句子半透明显示
    final pending = [?widget.held, ?widget.current];
    final count = widget.sentences.length;
    return Listener(
      onPointerDown: (_) {
        _touching = true;
        _resume?.cancel();
      },
      onPointerUp: (_) => _released(),
      onPointerCancel: (_) => _released(),
      child: ListView.separated(
        controller: _scroll,
        padding: EdgeInsets.fromLTRB(20, 18, 20, 18 + widget.bottomInset),
        itemCount: count + pending.length,
        separatorBuilder: (_, _) => const SizedBox(height: 18),
        itemBuilder: (_, i) => i < count ? _playable(i) : _item(pending[i - count], pending: true),
      ),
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

  Widget _withCopy(String original, Widget text) {
    final onCopy = widget.onCopy;
    if (onCopy == null) return text;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: text),
        IconButton(
          tooltip: '复制原文',
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          onPressed: () => onCopy(original),
          icon: const Icon(Icons.copy_rounded, size: 17, color: AppColors.hint),
        ),
      ],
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
                    InkWell(
                      onTap: widget.onRename == null ? null : () => widget.onRename!(sentence),
                      child: Text(
                        sentence.speakerLabel,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _speakerColor(sentence.speaker),
                        ),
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
            _withCopy(
              sentence.original,
              _highlighted(
                sentence.original,
                sentence.notes,
                // 按语言选字形，避免中日汉字混用字体
                locale: sentence.language.isEmpty ? null : Locale(sentence.language),
                style: TextStyle(fontSize: widget.fontSize - 3, color: AppColors.original, height: 1.45),
              ),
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
