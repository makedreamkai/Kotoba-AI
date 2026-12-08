import 'package:material_ui/material_ui.dart';

import '../../core/japanese/words.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../../core/theme.dart';

const _posColors = {
  '名詞': Color(0xFFF5DD5C),
  '動詞': Color(0xFFA8D86E),
  '形容詞': Color(0xFFF3A6B5),
  '副詞': Color(0xFFC29BE8),
  '助詞': Color(0xFF8ED8DD),
  '助動詞': Color(0xFFBDB5C6),
};

final _kanji = RegExp(r'[一-龯々]');

/// 一句日语：每个词上面是假名、下面是罗马音，按词性画下划线。还没分词时显示原句。
class WordLine extends StatelessWidget {
  const WordLine(this.sentence, {super.key, this.position, this.onWord});

  final Sentence sentence;

  /// 非空时给正在说的词加框。
  final Duration? position;

  /// 点了某个词。
  final ValueChanged<Word>? onWord;

  /// 正在说的是第几个词。
  int get _current {
    final now = position?.inMilliseconds;
    if (now == null) return -1;
    var offset = -1;
    for (final (at, ms) in sentence.marks) {
      if (ms <= now) offset = at;
    }
    if (offset < 0) return -1;
    var from = 0;
    var current = -1;
    for (var i = 0; i < sentence.words.length; i++) {
      final at = sentence.original.indexOf(sentence.words[i].text, from);
      if (at < 0 || at > offset) break;
      current = i;
      from = at + sentence.words[i].text.length;
    }
    return current;
  }

  @override
  Widget build(BuildContext context) {
    final locale = sentence.language.isEmpty ? null : Locale(sentence.language);
    if (sentence.words.isEmpty) {
      return Text(
        sentence.original,
        locale: locale,
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: AppColors.ink, height: 1.5),
      );
    }
    final current = _current;
    return Wrap(
      spacing: 6,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        for (var i = 0; i < sentence.words.length; i++)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onWord == null ? null : () => onWord!(sentence.words[i]),
            child: _word(sentence.words[i], i == current, locale),
          ),
      ],
    );
  }

  Widget _word(Word word, bool current, Locale? locale) {
    const small = TextStyle(fontSize: 11, color: AppColors.hint, height: 1.3);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: current ? AppColors.success : Colors.transparent, width: 2),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_kanji.hasMatch(word.text) ? word.reading : '', locale: locale, style: small),
          IntrinsicWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  word.text,
                  locale: locale,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.3),
                ),
                Container(height: 4, color: _posColors[word.pos] ?? Colors.transparent),
              ],
            ),
          ),
          Text(romaji(word.reading, particle: word.pos == '助詞'), style: small),
        ],
      ),
    );
  }
}
