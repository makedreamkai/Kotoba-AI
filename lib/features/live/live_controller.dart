import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/audio_store.dart';
import '../../core/audio/mic.dart';
import '../../core/audio/player.dart';
import '../../core/audio/system_audio.dart';
import '../../core/knowledge/knowledge.dart';
import '../../core/llm/llm_client.dart';
import '../../core/llm/prompts.dart';
import '../../core/platform/background.dart';
import '../../core/settings/settings_store.dart';
import '../../core/soniox/soniox_protocol.dart';
import '../../core/soniox/soniox_session.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../records/records_controller.dart';
import '../speech/speech_controller.dart';

/// idle：没有进行中的会议；paused：会议暂停，可以继续。
enum LiveStatus { idle, connecting, listening, paused, stopping }

/// 同一套录音识别被三个功能共用，各页面只显示属于自己的内容。
enum SessionKind {
  meeting('实时同传'),
  practice('对话练习'),
  system('手机声音转写');

  const SessionKind(this.label);

  final String label;
}

/// 断网时最多缓存这么多声音（约 5 分钟）。
const maxBufferBytes = sampleRate * 2 * 300;

/// 第几次重连前等多久。
final reconnectDelayProvider = Provider<Duration Function(int attempt)>(
  (ref) =>
      (attempt) => Duration(seconds: min(15, 1 << min(attempt, 4))),
);

/// 一段还没确认识别完的声音。
class _Chunk {
  _Chunk(this.start, this.bytes, this.at);

  /// 在整场录音里的字节位置。
  final int start;
  final Uint8List bytes;
  final DateTime at;

  int get end => start + bytes.length;
}

const languages = {
  'zh': '中文',
  'ja': '日语',
  'en': '英语',
  'ko': '韩语',
  'fr': '法语',
  'de': '德语',
  'es': '西班牙语',
  'ru': '俄语',
  'th': '泰语',
  'vi': '越南语',
};

/// 悬浮窗显示的最近三句（含正在说的），旧的在前。
List<Caption> latestCaptions(LiveState state) {
  final all = [...state.sentences, ?state.held, ?state.current];
  return [
    for (final s in all.skip(max(0, all.length - 3)))
      (
        header: [s.clockLabel, s.speakerLabel].where((part) => part.isNotEmpty).join('  '),
        original: s.original,
        translation: s.translation,
      ),
  ];
}

const levelCount = 40;
const fontSizes = [16.0, 19.0, 23.0];

class LiveState {
  const LiveState({
    this.status = LiveStatus.idle,
    this.elapsed = Duration.zero,
    this.levels = const [],
    this.sentences = const [],
    this.current,
    this.held,
    this.startedAt,
    this.error,
    this.needsKey = false,
    this.reconnecting = false,
    this.notice,
    this.languageA = 'ja',
    this.languageB = 'zh',
    this.translationOnly = false,
    this.fontIndex = 1,
    this.device,
    this.practice = false,
    this.system = false,
    this.errorKind = SessionKind.meeting,
  });

  final LiveStatus status;
  final Duration elapsed;

  /// 最近的音量，新的在末尾。
  final List<double> levels;
  final List<Sentence> sentences;
  final Sentence? current;

  /// 换了发言人、还在等译文的上一句。
  final Sentence? held;

  /// 这场内容第一次开始录音的时间。
  final DateTime? startedAt;

  /// 当前这场会议在记录列表里的编号。
  String? get recordId => startedAt?.microsecondsSinceEpoch.toString();
  final String? error;
  final bool needsKey;

  /// 录音中但网络断了，正在重连。
  final bool reconnecting;

  /// 没有在录音或切换状态。
  bool get resting => status == LiveStatus.idle || status == LiveStatus.paused;

  /// 不影响同传的提示（例如校对失败）。
  final String? notice;
  final String languageA;
  final String languageB;
  final bool translationOnly;
  final int fontIndex;

  /// 当前这场是对话练习。
  final bool practice;

  /// 当前这场转写的是手机播放的声音，不用麦克风。
  final bool system;

  /// 屏幕上的内容属于哪个功能。
  SessionKind get kind => practice
      ? SessionKind.practice
      : system
      ? SessionKind.system
      : SessionKind.meeting;

  /// [error] 是哪个功能的操作引起的。开始失败时内容还是上一场的，两者可能不同。
  final SessionKind errorKind;

  /// null 表示系统默认麦克风。
  final MicDevice? device;

  LiveState copyWith({
    LiveStatus? status,
    Duration? elapsed,
    List<double>? levels,
    List<Sentence>? sentences,
    Sentence? Function()? current,
    Sentence? Function()? held,
    DateTime? Function()? startedAt,
    String? Function()? error,
    bool? needsKey,
    bool? reconnecting,
    String? Function()? notice,
    String? languageA,
    String? languageB,
    bool? translationOnly,
    int? fontIndex,
    MicDevice? Function()? device,
    bool? practice,
    bool? system,
    SessionKind? errorKind,
  }) => LiveState(
    status: status ?? this.status,
    elapsed: elapsed ?? this.elapsed,
    levels: levels ?? this.levels,
    sentences: sentences ?? this.sentences,
    current: current != null ? current() : this.current,
    held: held != null ? held() : this.held,
    startedAt: startedAt != null ? startedAt() : this.startedAt,
    error: error != null ? error() : this.error,
    needsKey: needsKey ?? this.needsKey,
    reconnecting: reconnecting ?? this.reconnecting,
    notice: notice != null ? notice() : this.notice,
    languageA: languageA ?? this.languageA,
    languageB: languageB ?? this.languageB,
    translationOnly: translationOnly ?? this.translationOnly,
    fontIndex: fontIndex ?? this.fontIndex,
    device: device != null ? device() : this.device,
    practice: practice ?? this.practice,
    system: system ?? this.system,
    errorKind: errorKind ?? this.errorKind,
  );
}

class LiveController extends Notifier<LiveState> {
  late Mic _mic;

  /// 正在使用的声音来源：麦克风或手机播放的声音。
  late Mic _source;
  late Background _background;
  AppSettings _settings = const AppSettings();
  SpeechSession? _session;
  StreamSubscription<Uint8List>? _audio;
  StreamSubscription<Map<String, dynamic>>? _responses;
  Completer<void>? _finished;
  Timer? _retry;
  var _transcript = SonioxTranscript();
  var _audioBytes = 0;

  /// 还没确认识别完的声音，重连后从这里补发。
  final _buffer = Queue<_Chunk>();
  var _bufferBytes = 0;

  /// 本次连接收到的第一段声音在整场录音里的位置。
  var _streamStart = 0;

  /// 连接每换一次加一，用来忽略旧连接和过期的重连。
  var _epoch = 0;
  var _attempts = 0;

  /// 这场会议的声音保存出过错。后面的内容不再写，免得时间对不上。
  var _audioBroken = false;

  /// 这场会议里用户起的发言人名字。
  final _names = <String, String>{};

  /// 上次发给悬浮窗的字幕。
  List<Caption> _captions = const [];

  @override
  LiveState build() {
    _mic = ref.watch(micProvider);
    _source = _mic;
    _background = ref.watch(backgroundProvider);
    ref.onDispose(() {
      _epoch++;
      _retry?.cancel();
      _release().ignore();
    });
    listenSelf((_, next) => _showCaptions(next));
    return const LiveState();
  }

  void _showCaptions(LiveState next) {
    final captions = latestCaptions(next);
    if (listEquals(captions, _captions)) return;
    _captions = captions;
    // 字幕发不出去不影响同传
    _background.showCaptions(captions).catchError((Object _) {}).ignore();
  }

  /// 主按钮：开始、暂停、继续。
  Future<void> toggle() async {
    switch (state.status) {
      case LiveStatus.idle:
        await start();
      case LiveStatus.listening:
        await pause();
      case LiveStatus.paused:
        await resume();
      case LiveStatus.connecting || LiveStatus.stopping:
        break;
    }
  }

  /// 开始一场新的会议。[practice] 是对话练习，[system] 是转写手机播放的声音。
  Future<void> start({bool practice = false, bool system = false}) async {
    if (state.status == LiveStatus.idle) await _begin(fresh: true, practice: practice, system: system);
  }

  /// 继续暂停的会议。
  Future<void> resume() async {
    if (state.status == LiveStatus.paused) await _begin(fresh: false);
  }

  Future<void> _begin({required bool fresh, bool practice = false, bool system = false}) async {
    final before = state.status;
    final previous = (practice: state.practice, system: state.system);
    var replaced = false;
    // 会话类型要和“连接中”一起写入，否则授权期间各页面会认错这是哪种会话
    state = state.copyWith(
      status: LiveStatus.connecting,
      practice: fresh ? practice : null,
      system: fresh ? system : null,
      errorKind: !fresh
          ? state.kind
          : practice
          ? SessionKind.practice
          : system
          ? SessionKind.system
          : SessionKind.meeting,
      error: () => null,
      needsKey: false,
      notice: () => null,
    );
    try {
      _settings = await ref.read(settingsStoreProvider).load();
      if (_settings.apiKey.isEmpty) {
        state = state.copyWith(status: before, needsKey: true, error: () => '还没有填写语音服务 Key');
        return;
      }
      final useSystem = state.system;
      _source = useSystem ? ref.read(systemAudioProvider) : _mic;
      if (!await _source.hasPermission()) {
        final message = useSystem ? '没有获得声音采集授权' : '没有麦克风权限，请在系统设置里允许';
        state = state.copyWith(status: before, error: () => message);
        return;
      }
      // 正在回放的声音不能被录进去
      ref.read(playerProvider).stop().ignore();
      final session = await _connect();
      // 连上之后才清掉上一场，连不上时屏幕内容还在
      if (fresh) {
        replaced = true;
        _discardEmptyAudio();
        _audioBytes = 0;
        _audioBroken = false;
        _names.clear();
        state = state.copyWith(
          sentences: const [],
          current: () => null,
          held: () => null,
          elapsed: Duration.zero,
          startedAt: DateTime.now,
        );
      }
      _clearBuffer();
      _attempts = 0;
      _attach(session);
      final audio = await _source.start(useSystem ? null : state.device?.id);
      _audio = audio.listen(_onAudio, onError: (Object _) => _fail(useSystem ? '手机声音采集已停止' : '录音出错'));
      // 打开麦克风期间服务端可能已经返回错误
      if (state.status == LiveStatus.connecting) {
        state = state.copyWith(status: LiveStatus.listening);
        await _keepAlive(true);
      } else {
        await _release();
      }
    } catch (_) {
      const message = '连接失败，请检查网络、Key 和节点设置';
      // 连接都没建立起来：回到原来的状态，屏幕上的内容不动
      if (state.status == LiveStatus.connecting && _session == null) {
        state = state.copyWith(status: before, error: () => message);
      } else {
        await _fail(message, resting: before);
      }
    } finally {
      // 新会话没开起来时，屏幕上还是上一场，类型也要还原
      if (fresh && !replaced) state = state.copyWith(practice: previous.practice, system: previous.system);
    }
  }

  Future<SpeechSession> _connect() async {
    // 每次连接都重新读，暂停后改了勾选、继续时就生效
    final groups = await loadKnowledge(ref.read(knowledgeStoreProvider));
    return ref.read(sessionConnectorProvider)(
      apiKey: _settings.apiKey,
      region: _settings.region,
      languageA: state.languageA,
      languageB: state.languageB,
      context: sonioxContext(groups),
    );
  }

  Sentence _named(Sentence sentence) {
    final name = _names[sentence.speaker];
    return name == null ? sentence : sentence.withName(name);
  }

  /// 给发言人起名字，整场同步。
  void renameSpeaker(String speaker, String name) {
    _names[speaker] = name;
    state = state.copyWith(
      sentences: [for (final s in state.sentences) s.speaker == speaker ? s.withName(name) : s],
      current: () => state.current == null ? null : _named(state.current!),
      held: () => state.held == null ? null : _named(state.held!),
    );
    _persist();
  }

  /// 改名会换掉句子对象，所以不能只按对象本身查找。
  int _indexOf(Sentence sentence) => state.sentences.indexWhere(
    (s) =>
        identical(s, sentence) ||
        (s.speaker == sentence.speaker && s.at == sentence.at && s.original == sentence.original),
  );

  /// 接上一个新连接，并把缓存的声音补发过去。
  void _attach(SpeechSession session) {
    _streamStart = _buffer.isEmpty ? _audioBytes : _buffer.first.start;
    final speakers = state.sentences.map((s) => int.tryParse(s.speaker) ?? 0);
    _transcript = SonioxTranscript(
      offset: _duration(_streamStart),
      clock: _buffer.isEmpty ? DateTime.now() : _buffer.first.at,
      speakerBase: speakers.fold(0, max),
    );
    _session = session;
    _finished = Completer<void>();
    final epoch = ++_epoch;
    void lost() {
      if (epoch == _epoch) _lost();
    }

    _responses = session.responses.listen(
      (response) {
        if (epoch == _epoch) _onResponse(response);
      },
      onError: (Object _) => lost(),
      onDone: lost,
    );
    for (final chunk in _buffer) {
      session.sendAudio(chunk.bytes);
    }
  }

  /// 暂停：把已经说的识别完，保留这场会议。
  Future<void> pause() async {
    if (state.status != LiveStatus.listening) return;
    await _drain();
    if (state.status != LiveStatus.stopping) return;
    state = state.copyWith(status: LiveStatus.paused);
    _persist();
    await _keepAlive(false);
  }

  /// 结束这场会议。
  Future<void> stop() async {
    if (state.status == LiveStatus.listening) {
      await _drain();
    } else if (state.status != LiveStatus.paused) {
      return;
    }
    state = state.copyWith(status: LiveStatus.idle, error: () => null);
    _persist();
    _discardEmptyAudio();
    await _keepAlive(false);
  }

  /// 停止录音，等剩下的识别结果。
  Future<void> _drain() async {
    state = state.copyWith(status: LiveStatus.stopping, levels: const []);
    ref.read(speechProvider.notifier).stop();
    _retry?.cancel();
    // 断线中停止时，先记住说到一半的内容所在的旧连接
    final interrupted = state.reconnecting ? _transcript : null;
    try {
      await _source.stop();
      await _audio?.cancel();
      _audio = null;
      // 正在重连时再试最后一次，把缓存的声音识别掉
      if (_session == null && _buffer.isNotEmpty) {
        _epoch++;
        _attach(await _connect());
      }
      if (_session != null) {
        _session!.finish();
        await _finished?.future.timeout(const Duration(seconds: 10), onTimeout: () {});
      }
    } catch (_) {
      // 停止过程中的错误不影响保留已有内容
    }
    // 收到结束确认时缓存会清空，还有剩余说明这些声音没识别完
    final unsent = _bufferBytes;
    _epoch++;
    await _release();
    var rest = _transcript.flush();
    if (rest.isEmpty && unsent > 0 && interrupted != null) rest = interrupted.flush();
    _commit(rest);
    _clearBuffer();
    state = state.copyWith(
      reconnecting: false,
      notice: unsent == 0 ? null : () => '网络没恢复，最后约 ${_duration(unsent).inSeconds} 秒的声音没能识别',
    );
  }

  void _onAudio(Uint8List chunk) {
    final heard = Uint8List.fromList(chunk);
    // 正在朗读译文时送静音，免得朗读声又被识别翻译一遍
    final copy = ref.read(speechProvider).muting ? Uint8List(heard.length) : heard;
    _buffer.add(_Chunk(_audioBytes, copy, DateTime.now().subtract(_duration(copy.length))));
    _bufferBytes += copy.length;
    _audioBytes += copy.length;
    while (_bufferBytes > maxBufferBytes) {
      if (state.reconnecting) {
        // 要丢声音了，先把说到一半的内容保住
        _commit(_transcript.flush());
        state = state.copyWith(notice: () => '断网太久，超出缓存的声音会丢失');
      }
      _bufferBytes -= _buffer.removeFirst().bytes.length;
    }
    _session?.sendAudio(copy);
    _saveAudio(heard);
    final levels = [...state.levels, pcmLevel(heard)];
    state = state.copyWith(
      elapsed: _duration(_audioBytes),
      levels: levels.length > levelCount ? levels.sublist(levels.length - levelCount) : levels,
    );
  }

  void _saveAudio(Uint8List chunk) {
    final id = state.recordId;
    if (id == null || _audioBroken) return;
    ref.read(audioStoreProvider).append(id, chunk).catchError((Object _) {
      _audioBroken = true;
      if (ref.mounted) state = state.copyWith(notice: () => '录音保存失败，之后的内容无法回放');
    }).ignore();
  }

  /// 没有任何内容的会议不会进记录列表，它的声音也不用留。
  void _discardEmptyAudio() {
    final id = state.recordId;
    if (id != null && state.sentences.isEmpty) ref.read(audioStoreProvider).delete(id).ignore();
  }

  Duration _duration(int bytes) => Duration(milliseconds: bytes * 1000 ~/ (sampleRate * 2));

  void _clearBuffer() {
    _buffer.clear();
    _bufferBytes = 0;
  }

  /// 扔掉已经确认识别完的声音。
  void _trim(Map<String, dynamic> response) {
    final unfinished = _transcript.unfinished;
    // 有说到一半的句子时，从它的开头保留，重连后整句重新识别
    final ms = unfinished == null ? (response['final_audio_proc_ms'] as num?)?.toInt() : unfinished.startMs;
    if (ms == null) return;
    final done = _streamStart + ms * (sampleRate * 2 ~/ 1000);
    while (_buffer.isNotEmpty && _buffer.first.end <= done) {
      _bufferBytes -= _buffer.removeFirst().bytes.length;
    }
  }

  void _onResponse(Map<String, dynamic> response) {
    try {
      final done = _transcript.feed(response);
      final finished = response['finished'] == true;
      if (finished) done.addAll(_transcript.flush());
      _attempts = 0;
      _commit(done);
      _trim(response);
      if (finished) {
        _clearBuffer();
        _completeFinished();
      }
    } on SonioxException catch (e) {
      e.retryable ? _lost() : _fail('语音服务返回错误：${e.message}');
    }
  }

  /// 连接断了：继续录音，换一个连接补发。
  void _lost() {
    if (state.status == LiveStatus.stopping) {
      _completeFinished();
      return;
    }
    if (state.status != LiveStatus.listening) {
      _fail('连接已断开');
      return;
    }
    _epoch++;
    _closeSession().ignore();
    _transcript.dropPending();
    state = state.copyWith(reconnecting: true, current: () => _transcript.current, notice: () => '网络中断，正在重连，声音已缓存');
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    final epoch = _epoch;
    _retry?.cancel();
    _retry = Timer(ref.read(reconnectDelayProvider)(_attempts++), () async {
      if (epoch != _epoch) return;
      try {
        final session = await _connect();
        if (!ref.mounted || epoch != _epoch || state.status != LiveStatus.listening) {
          session.close().ignore();
          return;
        }
        // 说到一半的内容会随补发的声音重新识别
        _attach(session);
        state = state.copyWith(reconnecting: false, current: () => null, held: () => null, notice: () => null);
      } catch (_) {
        if (ref.mounted && epoch == _epoch) _scheduleReconnect();
      }
    });
  }

  Future<void> _keepAlive(bool on) async {
    try {
      on ? await _background.start() : await _background.stop();
    } catch (_) {
      if (on && ref.mounted) state = state.copyWith(notice: () => '后台录音没有开启，请保持 App 在前台');
    }
  }

  void _commit(List<Sentence> done) {
    state = state.copyWith(
      sentences: [...state.sentences, ...done.map(_named)],
      current: () => _transcript.current == null ? null : _named(_transcript.current!),
      held: () => _transcript.held == null ? null : _named(_transcript.held!),
    );
    if (done.isNotEmpty) _persist();
    for (final sentence in done) {
      // 只在正常同传时朗读，练习和收尾时不出声
      if (state.status == LiveStatus.listening && !state.practice && !state.system) {
        final target = _target(sentence, state.languageA, state.languageB);
        ref.read(speechProvider.notifier).say(sentence.translation, target).ignore();
      }
      _enrich(sentence, state.languageA, state.languageB).ignore();
    }
  }

  /// 把当前内容写进记录列表。
  void _persist() {
    final id = state.recordId;
    if (id == null || state.sentences.isEmpty) return;
    ref
        .read(recordsProvider.notifier)
        .saveTranscript(
          id: id,
          startedAt: state.startedAt!,
          duration: state.elapsed,
          sentences: state.sentences,
          practice: state.practice,
          system: state.system,
        )
        .catchError((Object _) {
          if (ref.mounted) state = state.copyWith(notice: () => '保存记录失败，请及时导出');
        })
        .ignore();
  }

  /// 一句话定稿后交给大模型：先校对，再标注口语和语法。
  Future<void> _enrich(Sentence sentence, String languageA, String languageB) async {
    // 练习时不校对：校对可能把学习者说错的地方改掉
    final corrected = state.practice ? sentence : await _correct(sentence, languageA, languageB);
    if (corrected != null) await _annotate(corrected, languageA, languageB);
  }

  /// 用大模型校对一句的原文和译文。任何失败都保留原内容。
  /// 返回这句话现在的版本；已经被清掉时返回 null。
  Future<Sentence?> _correct(Sentence sentence, String languageA, String languageB) async {
    if (sentence.original.isEmpty || sentence.translation.isEmpty) return sentence;
    try {
      final settings = await ref.read(settingsStoreProvider).load();
      if (!ref.mounted) return null;
      if (!settings.correction) return sentence;
      if (!settings.llmReady) {
        state = state.copyWith(notice: () => '翻译校对未生效：还没有填写大模型接口');
        return sentence;
      }
      final index = _indexOf(sentence);
      if (index < 0) return null;
      final request = correctionRequest(
        withKnowledge(settings, await loadKnowledge(ref.read(knowledgeStoreProvider))),
        sentence: sentence,
        context: state.sentences.sublist(index > 5 ? index - 5 : 0, index),
        targetLanguage: _target(sentence, languageA, languageB),
      );
      final reply = await ref.read(llmClientProvider).stream(settings, request).join();
      if (!ref.mounted) return null;
      final result = parseCorrection(reply, sentence);
      var current = sentence;
      if (result.original != sentence.original || result.translation != sentence.translation) {
        current = sentence.withCorrection(original: result.original, translation: result.translation);
      }
      if (!_replace(sentence, current)) return null; // 期间内容被清空
      return current;
    } catch (e) {
      if (!ref.mounted) return null;
      final reason = e is LlmException ? e.message : '未知错误';
      state = state.copyWith(notice: () => '翻译校对失败，已保留原内容：$reason');
      return sentence;
    }
  }

  /// 给这句话里的日语（原文或译文）加标注。
  Future<void> _annotate(Sentence sentence, String languageA, String languageB) async {
    final japanese = sentence.language == 'ja'
        ? sentence.original
        : _target(sentence, languageA, languageB) == 'ja'
        ? sentence.translation
        : '';
    if (japanese.isEmpty) return;
    try {
      final settings = await ref.read(settingsStoreProvider).load();
      if (!ref.mounted || !settings.annotate) return;
      if (!settings.llmReady) {
        state = state.copyWith(notice: () => '口语语法标注未生效：还没有填写大模型接口');
        return;
      }
      final reply = await ref.read(llmClientProvider).stream(settings, notesRequest(settings, japanese)).join();
      if (!ref.mounted) return;
      final notes = parseNotes(reply, japanese);
      if (notes.isNotEmpty) _replace(sentence, sentence.withNotes(notes));
    } catch (e) {
      if (!ref.mounted) return;
      final reason = e is LlmException ? e.message : '未知错误';
      state = state.copyWith(notice: () => '口语语法标注失败：$reason');
    }
  }

  String _target(Sentence sentence, String languageA, String languageB) =>
      sentence.language == languageB ? languageA : languageB;

  /// 用 [next] 换掉列表里的 [sentence] 并保存。找不到时返回 false。
  bool _replace(Sentence sentence, Sentence next) {
    final sentences = [...state.sentences];
    final at = _indexOf(sentence);
    if (at < 0) return false;
    sentences[at] = next.withName(sentences[at].name);
    state = state.copyWith(sentences: sentences, notice: () => null);
    _persist();
    return true;
  }

  void _completeFinished() {
    if (_finished?.isCompleted == false) _finished!.complete();
  }

  /// 无法自动恢复的错误：有内容时停在暂停状态，可以接着录。
  Future<void> _fail(String message, {LiveStatus resting = LiveStatus.idle}) async {
    if (state.resting) return;
    if (state.status == LiveStatus.stopping) {
      state = state.copyWith(error: () => message);
      _completeFinished();
      return;
    }
    _epoch++;
    _retry?.cancel();
    ref.read(speechProvider.notifier).stop();
    final remaining = _transcript.flush();
    _transcript = SonioxTranscript();
    _completeFinished();
    final keep = state.sentences.isNotEmpty || remaining.isNotEmpty;
    state = state.copyWith(
      status: keep ? LiveStatus.paused : resting,
      levels: const [],
      reconnecting: false,
      error: () => message,
      current: () => null,
      held: () => null,
    );
    _commit(remaining);
    _clearBuffer();
    _persist();
    await _release();
    await _keepAlive(false);
  }

  Future<void> _release() async {
    final audio = _audio;
    _audio = null;
    try {
      if (audio != null) {
        await _source.stop();
        await audio.cancel();
      }
    } catch (_) {
      // 释放资源失败无需打扰用户
    }
    await _closeSession();
  }

  Future<void> _closeSession() async {
    final responses = _responses, session = _session;
    _responses = null;
    _session = null;
    try {
      await responses?.cancel();
      await session?.close();
    } catch (_) {
      // 连接本来就可能已经坏了
    }
  }

  void setLanguages(String a, String b) {
    if (!state.resting) return;
    if (a == b) {
      // 选成相同语言时视为互换
      a == state.languageA ? a = state.languageB : b = state.languageA;
    }
    state = state.copyWith(languageA: a, languageB: b);
  }

  void swapLanguages() => setLanguages(state.languageB, state.languageA);

  void selectDevice(MicDevice? device) => state = state.copyWith(device: () => device);

  void toggleTranslationOnly() => state = state.copyWith(translationOnly: !state.translationOnly);

  void cycleFontSize() => state = state.copyWith(fontIndex: (state.fontIndex + 1) % fontSizes.length);

  void clear() {
    if (!state.resting) return;
    _audioBytes = 0;
    _names.clear();
    state = state.copyWith(
      status: LiveStatus.idle,
      sentences: const [],
      current: () => null,
      held: () => null,
      startedAt: () => null,
      practice: false,
      system: false,
      elapsed: Duration.zero,
      error: () => null,
      notice: () => null,
    );
  }
}

final liveProvider = NotifierProvider<LiveController, LiveState>(LiveController.new);
