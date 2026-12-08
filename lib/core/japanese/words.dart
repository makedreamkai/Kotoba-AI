/// 一个日语词：原文、假名读音、词性。
class Word {
  const Word(this.text, this.reading, this.pos);

  final String text;
  final String reading;
  final String pos;
}

final _punctuation = RegExp(r'[\s、。，．,.!?！？「」『』（）()・…~〜"“”]');

/// 解析分词结果，返回 句子下标 → 分词。拼起来和原句对不上的丢掉。
Map<int, List<Word>> parseWords(String reply, List<String> sentences) {
  final result = <int, List<Word>>{};
  for (final line in reply.split('\n')) {
    final match = RegExp(r'^\s*(\d+)\s*[|｜](.+)$').firstMatch(line);
    if (match == null) continue;
    final index = int.parse(match[1]!) - 1;
    if (index < 0 || index >= sentences.length) continue;
    final words = <Word>[];
    for (final part in match[2]!.trim().split(RegExp(r'\s+'))) {
      final fields = part.split('/');
      if (fields.length == 3 && fields[0].isNotEmpty) words.add(Word(fields[0], fields[1], fields[2]));
    }
    String plain(String text) => text.replaceAll(_punctuation, '');
    if (plain(words.map((w) => w.text).join()) == plain(sentences[index])) result[index] = words;
  }
  return result;
}

const _romaji = {
  'あ': 'a', 'い': 'i', 'う': 'u', 'え': 'e', 'お': 'o',
  'か': 'ka', 'き': 'ki', 'く': 'ku', 'け': 'ke', 'こ': 'ko',
  'さ': 'sa', 'し': 'shi', 'す': 'su', 'せ': 'se', 'そ': 'so',
  'た': 'ta', 'ち': 'chi', 'つ': 'tsu', 'て': 'te', 'と': 'to',
  'な': 'na', 'に': 'ni', 'ぬ': 'nu', 'ね': 'ne', 'の': 'no',
  'は': 'ha', 'ひ': 'hi', 'ふ': 'fu', 'へ': 'he', 'ほ': 'ho',
  'ま': 'ma', 'み': 'mi', 'む': 'mu', 'め': 'me', 'も': 'mo',
  'や': 'ya', 'ゆ': 'yu', 'よ': 'yo',
  'ら': 'ra', 'り': 'ri', 'る': 'ru', 'れ': 're', 'ろ': 'ro',
  'わ': 'wa', 'を': 'o', 'ん': 'n',
  'が': 'ga', 'ぎ': 'gi', 'ぐ': 'gu', 'げ': 'ge', 'ご': 'go',
  'ざ': 'za', 'じ': 'ji', 'ず': 'zu', 'ぜ': 'ze', 'ぞ': 'zo',
  'だ': 'da', 'ぢ': 'ji', 'づ': 'zu', 'で': 'de', 'ど': 'do',
  'ば': 'ba', 'び': 'bi', 'ぶ': 'bu', 'べ': 'be', 'ぼ': 'bo',
  'ぱ': 'pa', 'ぴ': 'pi', 'ぷ': 'pu', 'ぺ': 'pe', 'ぽ': 'po',
  'ぁ': 'a', 'ぃ': 'i', 'ぅ': 'u', 'ぇ': 'e', 'ぉ': 'o', 'ゔ': 'vu',
};

/// 片假名转成平假名。
String _hiragana(String text) => String.fromCharCodes([
  for (final c in text.runes) c >= 0x30A1 && c <= 0x30F6 ? c - 0x60 : c,
]);

/// 假名读音转罗马音。[particle] 时助词按实际发音读。
String romaji(String reading, {bool particle = false}) {
  final kana = _hiragana(reading);
  if (particle && kana == 'は') return 'wa';
  if (particle && kana == 'へ') return 'e';
  var result = '';
  var geminate = false;
  for (var i = 0; i < kana.length; i++) {
    final c = kana[i];
    if (c == 'っ') {
      geminate = true;
      continue;
    }
    if (c == 'ー') {
      if (result.isNotEmpty) result += result[result.length - 1];
      continue;
    }
    var sound = _romaji[c] ?? c;
    final next = i + 1 < kana.length ? kana[i + 1] : '';
    final glide = const {'ゃ': 'a', 'ゅ': 'u', 'ょ': 'o'}[next];
    if (glide != null && sound.length > 1) {
      final head = sound.substring(0, sound.length - 1);
      sound = const {'sh', 'ch', 'j'}.contains(head) ? '$head$glide' : '${head}y$glide';
      i++;
    } else if (const {'ぁ', 'ぃ', 'ぅ', 'ぇ', 'ぉ'}.contains(next) && sound.length > 1) {
      // ファ、ティ 之类的外来语写法
      sound = '${sound.substring(0, sound.length - 1)}${_romaji[next]}';
      i++;
    }
    if (geminate && sound.isNotEmpty) sound = '${sound.startsWith('ch') ? 't' : sound[0]}$sound';
    geminate = false;
    result += sound;
  }
  return result;
}
