import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../japanese/words.dart';
import '../soniox/soniox_transcript.dart';

/// 一场会议的记录：转写内容、纪要和实用日语。
class MeetingRecord {
  const MeetingRecord({
    required this.id,
    required this.startedAt,
    required this.duration,
    required this.sentences,
    this.minutes = '',
    this.minutesLanguage = 'zh',
    this.phrases = '',
    this.practice = false,
    this.review = '',
    this.system = false,
    this.vocabulary = '',
    this.name = '',
    this.source = '',
    this.media = '',
  });

  /// 导入视频的标题。
  final String name;

  /// 导入来源，同一个视频或节目再点时认出来。

  final String source;


  /// 导入视频在本机的文件名。
  final String media;

  /// 难点词汇和搭配。
  final String vocabulary;

  final String id;
  final DateTime startedAt;
  final Duration duration;
  final List<Sentence> sentences;
  final String minutes;
  final String minutesLanguage;
  final String phrases;

  /// 是不是对话练习。
  final bool practice;

  /// 对练习对话的批改。
  final String review;

  /// 是不是转写的手机播放声音。
  final bool system;

  /// 用第一句话当标题。
  String get title {
    if (name.isNotEmpty) return name;
    if (sentences.isEmpty) return '空白记录';
    final first = sentences.first;
    final text = first.translation.isNotEmpty ? first.translation : first.original;
    final title = text.length > 24 ? '${text.substring(0, 24)}…' : text;
    if (practice) return '练习 · $title';
    return system ? '手机声音 · $title' : title;
  }

  MeetingRecord copyWith({
    Duration? duration,
    List<Sentence>? sentences,
    String? minutes,
    String? minutesLanguage,
    String? phrases,
    String? review,
    String? vocabulary,
    String? media,
  }) => MeetingRecord(
    id: id,
    startedAt: startedAt,
    duration: duration ?? this.duration,
    sentences: sentences ?? this.sentences,
    minutes: minutes ?? this.minutes,
    minutesLanguage: minutesLanguage ?? this.minutesLanguage,
    phrases: phrases ?? this.phrases,
    practice: practice,
    review: review ?? this.review,
    system: system,
    vocabulary: vocabulary ?? this.vocabulary,
    name: name,
    media: media ?? this.media,
    source: source,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'startedAt': startedAt.toIso8601String(),
    'durationMs': duration.inMilliseconds,
    'sentences': [
      for (final s in sentences)
        {
          'language': s.language,
          'original': s.original,
          'translation': s.translation,
          'corrected': s.corrected,
          'recognized': s.recognized,
          'speaker': s.speaker,
          if (s.name.isNotEmpty) 'name': s.name,
          if (s.words.isNotEmpty) 'words': [for (final w in s.words) [w.text, w.reading, w.pos]],
          if (s.marks.isNotEmpty) 'marks': [for (final (at, ms) in s.marks) [at, ms]],
          'startMs': s.start?.inMilliseconds,
          'endMs': s.end?.inMilliseconds,
          'at': s.at?.toIso8601String(),
          if (s.notes.isNotEmpty)
            'notes': [
              for (final n in s.notes) {'kind': n.kind, 'text': n.text, 'explanation': n.explanation},
            ],
        },
    ],
    'minutes': minutes,
    'minutesLanguage': minutesLanguage,
    'phrases': phrases,
    'practice': practice,
    'review': review,
    'system': system,
    'vocabulary': vocabulary,
    'name': name,
    'media': media,
    'source': source,
  };

  factory MeetingRecord.fromJson(Map<String, dynamic> json) => MeetingRecord(
    id: json['id'] as String,
    startedAt: DateTime.parse(json['startedAt'] as String),
    duration: Duration(milliseconds: json['durationMs'] as int),
    sentences: [
      for (final s in (json['sentences'] as List).cast<Map<String, dynamic>>())
        Sentence(
          language: s['language'] as String,
          original: s['original'] as String,
          translation: s['translation'] as String,
          corrected: s['corrected'] as bool? ?? false,
          recognized: s['recognized'] as String? ?? '',
          speaker: s['speaker'] as String? ?? '',
          name: s['name'] as String? ?? '',
          words: [
            for (final w in (s['words'] as List? ?? const []).cast<List>())
              Word(w[0] as String, w[1] as String, w[2] as String),
          ],
          marks: [for (final m in (s['marks'] as List? ?? const []).cast<List>()) (m[0] as int, m[1] as int)],
          start: s['startMs'] == null ? null : Duration(milliseconds: s['startMs'] as int),
          end: s['endMs'] == null ? null : Duration(milliseconds: s['endMs'] as int),
          at: s['at'] == null ? null : DateTime.parse(s['at'] as String),
          notes: [
            for (final n in (s['notes'] as List? ?? const []).cast<Map<String, dynamic>>())
              SentenceNote(
                kind: n['kind'] as String,
                text: n['text'] as String,
                explanation: n['explanation'] as String,
              ),
          ],
        ),
    ],
    minutes: json['minutes'] as String? ?? '',
    minutesLanguage: json['minutesLanguage'] as String? ?? 'zh',
    phrases: json['phrases'] as String? ?? '',
    practice: json['practice'] as bool? ?? false,
    review: json['review'] as String? ?? '',
    system: json['system'] as bool? ?? false,
    vocabulary: json['vocabulary'] as String? ?? '',
    name: json['name'] as String? ?? '',
    media: json['media'] as String? ?? '',
    source: json['source'] as String? ?? '',
  );
}

abstract class RecordStore {
  /// 全部记录，新的在前。
  Future<List<MeetingRecord>> list();
  Future<void> save(MeetingRecord record);
  Future<void> delete(String id);
}

/// 每条记录一个 JSON 文件，只存在本设备上。
class FileRecordStore implements RecordStore {
  FileRecordStore(this._directory);

  final Future<Directory> Function() _directory;

  Future<File> _file(String id) async => File('${(await _directory()).path}/$id.json');

  @override
  Future<List<MeetingRecord>> list() async {
    final directory = await _directory();
    if (!await directory.exists()) return [];
    final records = <MeetingRecord>[];
    await for (final entry in directory.list()) {
      if (entry is! File || !entry.path.endsWith('.json')) continue;
      try {
        records.add(MeetingRecord.fromJson(jsonDecode(await entry.readAsString()) as Map<String, dynamic>));
      } catch (_) {
        // 损坏的文件跳过，保留在原处
      }
    }
    return records..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  }

  @override
  Future<void> save(MeetingRecord record) async {
    final file = await _file(record.id);
    await file.parent.create(recursive: true);
    // 先写临时文件再改名，中途被杀掉也不会弄坏原记录
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(record.toJson()), flush: true);
    await temporary.rename(file.path);
  }

  @override
  Future<void> delete(String id) async {
    final file = await _file(id);
    if (await file.exists()) await file.delete();
  }
}

final recordStoreProvider = Provider<RecordStore>(
  (ref) => FileRecordStore(() async => Directory('${(await getApplicationDocumentsDirectory()).path}/records')),
);
