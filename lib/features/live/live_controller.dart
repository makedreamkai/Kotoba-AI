import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/mic.dart';
import '../../core/llm/llm_client.dart';
import '../../core/llm/prompts.dart';
import '../../core/platform/background.dart';
import '../../core/settings/settings_store.dart';
import '../../core/soniox/soniox_protocol.dart';
import '../../core/soniox/soniox_session.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../records/records_controller.dart';

/// idle：没有进行中的会议；paused：会议暂停，可以继续。
enum LiveStatus { idle, connecting, listening, paused, stopping }

/// 断网时最多缓存这么多声音（约 5 分钟）。
const maxBufferBytes = sampleRate * 2 * 300;

/// 第几次重连前等多久。
final reconnectDelayProvider = Provider<Duration Function(int attempt)>(
  (ref) => (attempt) => Duration(seconds: min(15, 1 << min(attempt, 4))),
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
  }) =>
      LiveState(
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
      );
}

class LiveController extends Notifier<LiveState> {
  late Mic _mic;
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

  /// 上次发给悬浮窗的字幕。
  List<Caption> _captions = const [];

  @override
  LiveState build() {
    _mic = ref.watch(micProvider);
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

  /// 开始一场新的会议。
  Future<void> start() async {
    if (state.status == LiveStatus.idle) await _begin(fresh: true);
  }

  /// 继续暂停的会议。
  Future<void> resume() async {
    if (state.status == LiveStatus.paused) await _begin(fresh: false);
  }

  Future<void> _begin({required bool fresh}) async {
    final before = state.status;
    state = state.copyWith(status: LiveStatus.connecting, error: () => null, needsKey: false, notice: () => null);
    try {
      _settings = await ref.read(settingsStoreProvider).load();
      if (_settings.apiKey.isEmpty) {
        state = state.copyWith(status: before, needsKey: true, error: () => '还没有填写 Soniox Key');
        return;
      }
      if (!await _mic.hasPermission()) {
        state = state.copyWith(status: before, error: () => '没有麦克风权限，请在系统设置里允许');
        return;
      }
      final session = await _connect();
      // 连上之后才清掉上一场，连不上时屏幕内容还在
      if (fresh) {
        _audioBytes = 0;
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
      final audio = await _mic.start(state.device?.id);
      _audio = audio.listen(_onAudio, onError: (Object _) => _fail('录音出错'));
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
    }
  }

  Future<SpeechSession> _connect() => ref.read(sessionConnectorProvider)(
        apiKey: _settings.apiKey,
        region: _settings.region,
        languageA: state.languageA,
        languageB: state.languageB,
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
    await _keepAlive(false);
  }

  /// 停止录音，等剩下的识别结果。
  Future<void> _drain() async {
    state = state.copyWith(status: LiveStatus.stopping, levels: const []);
    _retry?.cancel();
    // 断线中停止时，先记住说到一半的内容所在的旧连接
    final interrupted = state.reconnecting ? _transcript : null;
    try {
      await _mic.stop();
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
    final copy = Uint8List.fromList(chunk);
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
    final levels = [...state.levels, pcmLevel(copy)];
    state = state.copyWith(
      elapsed: _duration(_audioBytes),
      levels: levels.length > levelCount ? levels.sublist(levels.length - levelCount) : levels,
    );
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
      e.retryable ? _lost() : _fail('Soniox 返回错误：${e.message}');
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
    state = state.copyWith(
      reconnecting: true,
      current: () => _transcript.current,
      notice: () => '网络中断，正在重连，声音已缓存',
    );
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
      sentences: [...state.sentences, ...done],
      current: () => _transcript.current,
      held: () => _transcript.held,
    );
    if (done.isNotEmpty) _persist();
    for (final sentence in done) {
      _correct(sentence, state.languageA, state.languageB).ignore();
    }
  }

  /// 把当前内容写进记录列表。
  void _persist() {
    final id = state.recordId;
    if (id == null || state.sentences.isEmpty) return;
    ref
        .read(recordsProvider.notifier)
        .saveTranscript(id: id, startedAt: state.startedAt!, duration: state.elapsed, sentences: state.sentences)
        .catchError((Object _) {
      if (ref.mounted) state = state.copyWith(notice: () => '保存记录失败，请及时导出');
    }).ignore();
  }

  /// 用大模型校对一句的原文和译文。任何失败都保留原内容。
  Future<void> _correct(Sentence sentence, String languageA, String languageB) async {
    if (sentence.original.isEmpty || sentence.translation.isEmpty) return;
    try {
      final settings = await ref.read(settingsStoreProvider).load();
      if (!ref.mounted || !settings.correction) return;
      if (!settings.llmReady) {
        state = state.copyWith(notice: () => '翻译校对未生效：还没有填写大模型接口');
        return;
      }
      final index = state.sentences.indexOf(sentence);
      if (index < 0) return;
      final request = correctionRequest(
        settings,
        sentence: sentence,
        context: state.sentences.sublist(index > 5 ? index - 5 : 0, index),
        targetLanguage: sentence.language == languageB ? languageA : languageB,
      );
      final reply = await ref.read(llmClientProvider).stream(settings, request).join();
      if (!ref.mounted) return;
      final result = parseCorrection(reply, sentence);
      final sentences = [...state.sentences];
      final at = sentences.indexOf(sentence);
      if (at < 0) return; // 期间内容被清空
      if (result.original != sentence.original || result.translation != sentence.translation) {
        sentences[at] = sentence.withCorrection(original: result.original, translation: result.translation);
      }
      state = state.copyWith(sentences: sentences, notice: () => null);
      _persist();
    } catch (e) {
      if (!ref.mounted) return;
      final reason = e is LlmException ? e.message : '未知错误';
      state = state.copyWith(notice: () => '翻译校对失败，已保留原内容：$reason');
    }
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
        await _mic.stop();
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
    state = state.copyWith(
      status: LiveStatus.idle,
      sentences: const [],
      current: () => null,
      held: () => null,
      startedAt: () => null,
      elapsed: Duration.zero,
      error: () => null,
      notice: () => null,
    );
  }
}

final liveProvider = NotifierProvider<LiveController, LiveState>(LiveController.new);
