import '../japanese/words.dart';

/// 句子里值得注意的口语说法或语法点。
class SentenceNote {
  const SentenceNote({required this.kind, required this.text, required this.explanation});

  /// '口语' 或 '语法'。
  final String kind;

  /// 句子里的原样片段。
  final String text;
  final String explanation;
}

class Sentence {
  const Sentence({
    required this.language,
    required this.original,
    required this.translation,
    this.corrected = false,
    this.recognized = '',
    this.speaker = '',
    this.start,
    this.end,
    this.at,
    this.notes = const [],
    this.name = '',
    this.words = const [],
    this.marks = const [],
  });

  /// 日语原文的分词、读音和词性。
  final List<Word> words;

  /// (原文里的字符位置, 这个位置开始说的毫秒数)。
  final List<(int, int)> marks;

  /// 用户给发言人起的名字，空时按编号显示。
  final String name;

  /// 原文语言代码，可能为空。
  final String language;
  final String original;
  final String translation;

  /// 是否被大模型改过。
  final bool corrected;

  /// 原文被改过时，这里保留语音识别的原始结果；否则为空。
  final String recognized;

  /// Soniox 给出的发言人编号，例如 '1'；没有时为空。
  final String speaker;

  /// 这句话开始于录音的哪个时间点。
  final Duration? start;

  /// 这句话在录音里结束的时间点。
  final Duration? end;

  /// 说这句话时的时间。
  final DateTime? at;

  final List<SentenceNote> notes;

  Sentence copyWith({
    String? original,
    String? translation,
    bool? corrected,
    String? recognized,
    List<SentenceNote>? notes,
    String? name,
    List<Word>? words,
    List<(int, int)>? marks,
  }) => Sentence(
    language: language,
    original: original ?? this.original,
    translation: translation ?? this.translation,
    corrected: corrected ?? this.corrected,
    recognized: recognized ?? this.recognized,
    speaker: speaker,
    start: start,
    end: end,
    at: at,
    notes: notes ?? this.notes,
    name: name ?? this.name,
    words: words ?? this.words,
    marks: marks ?? this.marks,
  );

  Sentence withNotes(List<SentenceNote> notes) => copyWith(notes: notes);

  Sentence withName(String name) => copyWith(name: name);

  String get clockLabel {
    final time = at;
    if (time == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }

  String get speakerLabel => name.isNotEmpty
      ? name
      : speaker.isEmpty
      ? ''
      : '发言人 $speaker';

  String get timeLabel {
    final time = start;
    if (time == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(time.inMinutes)}:${two(time.inSeconds % 60)}';
  }

  /// 校对后的版本。原文变了，按原文做的分词和时间对应就作废了。
  Sentence withCorrection({required String original, required String translation}) {
    final same = original == this.original;
    return copyWith(
      original: original,
      translation: translation,
      corrected: true,
      recognized: same ? recognized : this.original,
      words: same ? null : const [],
      marks: same ? null : const [],
    );
  }
}

class SonioxException implements Exception {
  const SonioxException(this.message, {this.code});

  final String message;
  final int? code;

  /// 超时、单次连接时长到顶、限流和服务端故障换一个连接就可能恢复。
  bool get retryable => const {408, 413, 429, 500, 503}.contains(code);

  @override
  String toString() => message;
}

class _Segment {
  String speaker = '';
  String language = '';
  String original = '';
  String translation = '';
  int? startMs;
  int? endMs;
  final marks = <(int, int)>[];

  /// 没有时间戳时用收到第一个字的时间。
  DateTime? firstSeen;

  void describe(Map<String, dynamic> token) {
    firstSeen ??= DateTime.now();
    if (speaker.isEmpty) speaker = token['speaker'] as String? ?? '';
    if (language.isEmpty) language = token['language'] as String? ?? '';
    startMs ??= (token['start_ms'] as num?)?.toInt();
    endMs = (token['end_ms'] as num?)?.toInt() ?? endMs;
  }
}

/// 把 Soniox 返回的 token 拼成一句句的原文和译文，换发言人时另起一句。
class SonioxTranscript {
  SonioxTranscript({
    this.offset = Duration.zero,
    this.clock,
    this.speakerBase = 0,
    this.splitAt,
    this.timed = true,
  });

  /// 超过多少字就在句末切开；null 时按语言取默认值。
  final int? splitAt;

  /// false 时不记钟点（导入的视频只有播放位置）。
  final bool timed;

  /// 本次连接开始前已经录了多久。
  final Duration offset;

  /// 本次连接第一段声音的录制时间。
  final DateTime? clock;

  /// 每次连接的发言人都从 1 编号，加上之前用过的最大编号避免混在一起。
  final int speakerBase;

  /// 还没说完、重连时需要重发声音的部分从哪里开始（相对本次连接）。
  /// 没有未完成内容时返回 null。
  ({int? startMs})? get unfinished {
    final segment = _held ?? _active;
    if (segment.original.isEmpty && segment.translation.isEmpty) return null;
    return (startMs: segment.startMs);
  }

  /// 丢掉临时结果。
  void dropPending() => _pending = _Segment();

  /// 换了发言人、但译文可能还没到齐的上一句。
  _Segment? _held;
  var _active = _Segment();

  /// 临时结果，每次返回都整体替换。
  var _pending = _Segment();

  /// 正在说的这一句，没有内容时为 null。
  Sentence? get current => _sentence(_active, _pending);

  /// 等待译文的上一句。
  Sentence? get held => _held == null ? null : _sentence(_held!);

  Sentence? _sentence(_Segment segment, [_Segment? pending]) {
    final original = (segment.original + (pending?.original ?? '')).trim();
    final translation = (segment.translation + (pending?.translation ?? '')).trim();
    if (original.isEmpty && translation.isEmpty) return null;
    String or(String a, String? b) => a.isNotEmpty ? a : b ?? '';
    final startMs = segment.startMs ?? pending?.startMs;
    final time = startMs == null ? null : Duration(milliseconds: startMs);
    final endMs = pending?.endMs ?? segment.endMs;
    final number = int.tryParse(or(segment.speaker, pending?.speaker));
    return Sentence(
      language: or(segment.language, pending?.language),
      speaker: number == null ? or(segment.speaker, pending?.speaker) : '${number + speakerBase}',
      start: time == null ? null : offset + time,
      end: endMs == null ? null : offset + Duration(milliseconds: endMs),
      at: !timed
          ? null
          : time == null || clock == null
          ? segment.firstSeen ?? pending?.firstSeen
          : clock!.add(time),
      marks: List.of(segment.marks),
      original: original,
      translation: translation,
    );
  }

  /// 处理一条返回，返回本次说完的句子。
  List<Sentence> feed(Map<String, dynamic> response) {
    if (response['error_code'] != null || response['error_type'] != null) {
      throw SonioxException(
        '${response['error_code']} ${response['error_type']}: ${response['error_message']}',
        code: (response['error_code'] as num?)?.toInt(),
      );
    }
    final done = <Sentence>[];
    _pending = _Segment();
    for (final token in (response['tokens'] as List? ?? const []).cast<Map<String, dynamic>>()) {
      final text = token['text'] as String? ?? '';
      final isFinal = token['is_final'] == true;
      if (text == '<end>' || text == '<fin>') {
        done.addAll(flush());
      } else if (token['translation_status'] == 'translation') {
        if (!isFinal) {
          _pending.translation += text;
          continue;
        }
        final target = _translationTarget(token);
        // 当前这句的译文开始到了，说明上一句的译文已经到齐
        if (target == _active) _releaseHeld(done);
        target.translation += text;
      } else if (!isFinal) {
        _pending.describe(token);
        _pending.original += text;
      } else {
        // 只按定稿结果换人，临时结果里的发言人经常跳变
        final speaker = token['speaker'] as String? ?? '';
        if (speaker.isNotEmpty &&
            _active.speaker.isNotEmpty &&
            speaker != _active.speaker &&
            _active.original.trim().isNotEmpty) {
          _releaseHeld(done);
          _held = _active;
          _active = _Segment();
        }
        if (_overlong(token)) {
          _releaseHeld(done);
          done.add(_sentence(_active)!);
          _active = _Segment();
        }
        _active.describe(token);
        final startMs = (token['start_ms'] as num?)?.toInt();
        if (startMs != null) _active.marks.add((_active.original.length, offset.inMilliseconds + startMs));
        _active.original += text;
      }
    }
    return done;
  }

  static final _sentenceEnd = RegExp(r'[。！？.!?]$');

  /// 说话没有停顿时一句会越拉越长。超过长度后，等原文和译文都停在句末再切开，免得译文错位。
  bool _overlong(Map<String, dynamic> token) {
    final original = _active.original.trimRight();
    final limit = splitAt ?? (const {'ja', 'zh', 'ko', 'th'}.contains(_active.language) ? 60 : 160);
    if (original.length < limit || !_sentenceEnd.hasMatch(original)) return false;
    // 不在互译语言里的话没有译文
    return token['translation_status'] == 'none' || _sentenceEnd.hasMatch(_active.translation.trimRight());
  }

  /// 官方没有保证译文带发言人，所以再用源语言辅助判断归属。
  _Segment _translationTarget(Map<String, dynamic> token) {
    final held = _held;
    if (held == null) return _active;
    final speaker = token['speaker'];
    if (speaker == _active.speaker) return _active;
    if (speaker == held.speaker) return held;
    final source = token['source_language'];
    return source == held.language && source != _active.language ? held : _active;
  }

  void _releaseHeld(List<Sentence> done) {
    final sentence = held;
    _held = null;
    if (sentence != null) done.add(sentence);
  }

  /// 把没说完的内容结束掉，按先后顺序返回。
  List<Sentence> flush() {
    final done = <Sentence>[];
    _releaseHeld(done);
    final sentence = current;
    if (sentence != null) done.add(sentence);
    _active = _Segment();
    _pending = _Segment();
    return done;
  }
}
