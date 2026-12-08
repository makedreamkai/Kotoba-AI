import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../settings/settings_store.dart';

class KnowledgeEntry {
  const KnowledgeEntry(this.term, {this.note = '', this.translation = ''});

  /// 原词。
  final String term;

  /// 读音或备注；人名带“人名”两个字。
  final String note;

  /// 固定译法。
  final String translation;
}

class KnowledgeGroup {
  const KnowledgeGroup({required this.id, required this.name, this.enabled = false, this.entries = const []});

  final String id;
  final String name;

  /// 开会时是否使用。
  final bool enabled;
  final List<KnowledgeEntry> entries;

  KnowledgeGroup copyWith({String? name, bool? enabled, List<KnowledgeEntry>? entries}) => KnowledgeGroup(
    id: id,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    entries: entries ?? this.entries,
  );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'enabled': enabled, 'entries': formatEntries(entries)};

  factory KnowledgeGroup.fromJson(Map<String, dynamic> json) => KnowledgeGroup(
    id: json['id'] as String,
    name: json['name'] as String,
    enabled: json['enabled'] as bool? ?? false,
    entries: parseEntries(json['entries'] as String? ?? ''),
  );
}

/// 一行一条：原词|读音或备注|固定译法，后两项可省略。重复的原词只留第一条。
List<KnowledgeEntry> parseEntries(String text) {
  final entries = <String, KnowledgeEntry>{};
  for (final line in text.split('\n')) {
    final parts = line.replaceFirst(RegExp(r'^\s*[-*]\s+'), '').split(RegExp('[|｜]')).map((p) => p.trim()).toList();
    if (parts.first.isEmpty) continue;
    entries.putIfAbsent(
      parts.first,
      () => KnowledgeEntry(
        parts.first,
        note: parts.length > 1 ? parts[1] : '',
        translation: parts.length > 2 ? parts[2] : '',
      ),
    );
  }
  return entries.values.toList();
}

String formatEntries(List<KnowledgeEntry> entries) => entries
    .map((e) => e.note.isEmpty && e.translation.isEmpty ? e.term : '${e.term}|${e.note}|${e.translation}')
    .join('\n');

Iterable<KnowledgeEntry> enabledEntries(List<KnowledgeGroup> groups) =>
    groups.where((g) => g.enabled).expand((g) => g.entries);

/// Soniox 的上下文上限约 1 万字符，这里留出余量。
const maxContextChars = 6000;

/// 给语音识别的上下文；没有勾选任何词时为 null。
Map<String, dynamic>? sonioxContext(List<KnowledgeGroup> groups) {
  final terms = <String>{};
  final translations = <String, String>{};
  var size = 0;
  for (final entry in enabledEntries(groups)) {
    if (terms.contains(entry.term)) continue;
    size += entry.term.length + (entry.translation.isEmpty ? 0 : entry.term.length + entry.translation.length);
    if (size > maxContextChars) break;
    terms.add(entry.term);
    if (entry.translation.isNotEmpty) translations[entry.term] = entry.translation;
  }
  if (terms.isEmpty) return null;
  return {
    'terms': terms.toList(),
    if (translations.isNotEmpty)
      'translation_terms': [
        for (final MapEntry(:key, :value) in translations.entries) {'source': key, 'target': value},
      ],
  };
}

/// 把勾选的知识库并进大模型用的术语表。
AppSettings withKnowledge(AppSettings settings, List<KnowledgeGroup> groups) {
  final entries = enabledEntries(groups).toList();
  if (entries.isEmpty) return settings;
  return settings.copyWith(glossary: [settings.glossary.trim(), formatEntries(entries)].join('\n').trim());
}

abstract class KnowledgeStore {
  Future<List<KnowledgeGroup>> load();
  Future<void> save(List<KnowledgeGroup> groups);
}

/// 全部词组存在本设备的一个 JSON 文件里。
class FileKnowledgeStore implements KnowledgeStore {
  Future<File> _file() async => File('${(await getApplicationDocumentsDirectory()).path}/knowledge.json');

  @override
  Future<List<KnowledgeGroup>> load() async {
    final file = await _file();
    if (!await file.exists()) return const [];
    final list = (jsonDecode(await file.readAsString()) as List).cast<Map<String, dynamic>>();
    return [for (final json in list) KnowledgeGroup.fromJson(json)];
  }

  @override
  Future<void> save(List<KnowledgeGroup> groups) async {
    final file = await _file();
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode([for (final g in groups) g.toJson()]), flush: true);
    await temporary.rename(file.path);
  }
}

final knowledgeStoreProvider = Provider<KnowledgeStore>((ref) => FileKnowledgeStore());

/// 开会和生成时读知识库；读不出来不能影响主流程。
Future<List<KnowledgeGroup>> loadKnowledge(KnowledgeStore store) async {
  try {
    return await store.load();
  } catch (_) {
    return const [];
  }
}
