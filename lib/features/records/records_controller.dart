import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/audio_store.dart';
import '../../core/media/media_store.dart';
import '../../core/records/meeting_record.dart';
import '../../core/soniox/soniox_transcript.dart';

/// 内存里的记录列表，改动按顺序写回磁盘。
class RecordsController extends Notifier<List<MeetingRecord>> {
  late RecordStore _store;
  Future<void> _writes = Future.value();

  /// 磁盘上的记录读完时完成。
  late Future<void> loaded;

  @override
  List<MeetingRecord> build() {
    _store = ref.watch(recordStoreProvider);
    loaded = _load();
    loaded.ignore();
    return const [];
  }

  Future<void> _load() async {
    final loaded = await _store.list();
    if (!ref.mounted) return;
    // 读取期间新写入的记录以内存为准
    final ids = {for (final record in state) record.id};
    state = _sorted([...state, ...loaded.where((r) => !ids.contains(r.id))]);
  }

  List<MeetingRecord> _sorted(List<MeetingRecord> records) =>
      records..sort((a, b) => b.startedAt.compareTo(a.startedAt));

  MeetingRecord? _find(String id) => state.where((r) => r.id == id).firstOrNull;

  Future<void> saveTranscript({
    required String id,
    required DateTime startedAt,
    required Duration duration,
    required List<Sentence> sentences,
    bool practice = false,
    bool system = false,
  }) {
    final record =
        _find(id)?.copyWith(duration: duration, sentences: sentences) ??
        MeetingRecord(
          id: id,
          startedAt: startedAt,
          duration: duration,
          sentences: sentences,
          practice: practice,
          system: system,
        );
    return _put(record);
  }

  Future<void> add(MeetingRecord record) => _put(record);

  Future<void> saveSentences(String id, List<Sentence> sentences) {
    final record = _find(id);
    if (record == null) return Future.value();
    return _put(record.copyWith(sentences: sentences));
  }

  Future<void> saveMinutes(String id, String minutes, String language) {
    final record = _find(id);
    if (record == null) return Future.value();
    return _put(record.copyWith(minutes: minutes, minutesLanguage: language));
  }

  Future<void> savePhrases(String id, String phrases) {
    final record = _find(id);
    if (record == null) return Future.value();
    return _put(record.copyWith(phrases: phrases));
  }

  Future<void> saveVocabulary(String id, String vocabulary) {
    final record = _find(id);
    if (record == null) return Future.value();
    return _put(record.copyWith(vocabulary: vocabulary));
  }

  /// 把这条记录里编号为 [speaker] 的发言人改名。
  Future<void> renameSpeaker(String id, String speaker, String name) {
    final record = _find(id);
    if (record == null) return Future.value();
    final sentences = [for (final s in record.sentences) s.speaker == speaker ? s.withName(name) : s];
    return _put(record.copyWith(sentences: sentences));
  }

  Future<void> saveReview(String id, String review) {
    final record = _find(id);
    if (record == null) return Future.value();
    return _put(record.copyWith(review: review));
  }

  Future<void> setMedia(String id, String media) {
    final record = _find(id);
    if (record == null) return Future.value();
    return _put(record.copyWith(media: media));
  }

  /// 只删下载的音视频，记录和字幕保留。
  Future<void> removeMedia(String id) async {
    final record = _find(id);
    if (record == null || record.media.isEmpty) return;
    await ref.read(mediaStoreProvider).delete(record.media);
    await _put(record.copyWith(media: ''));
  }

  Future<void> delete(String id) {
    final media = _find(id)?.media ?? '';
    final videos = ref.read(mediaStoreProvider);
    state = [...state.where((r) => r.id != id)];
    final audio = ref.read(audioStoreProvider);
    return _enqueue(() async {
      await _store.delete(id);
      await audio.delete(id);
      if (media.isNotEmpty) await videos.delete(media);
    });
  }

  Future<void> _put(MeetingRecord record) {
    state = _sorted([record, ...state.where((r) => r.id != record.id)]);
    return _enqueue(() => _store.save(record));
  }

  /// 串行写盘；某一次失败不影响后面的写入。
  Future<void> _enqueue(Future<void> Function() write) {
    final result = _writes.then((_) => write());
    _writes = result.catchError((Object _) {});
    return result;
  }
}

final recordsProvider = NotifierProvider<RecordsController, List<MeetingRecord>>(RecordsController.new);
