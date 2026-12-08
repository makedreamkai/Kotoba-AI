import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/audio/audio_store.dart';
import '../../core/media/media_store.dart';
import '../../core/records/meeting_record.dart';
import '../../core/theme.dart';
import '../import/import_controller.dart';
import '../live/live_controller.dart';
import '../records/records_controller.dart';

String _size(int bytes) => '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

/// 一个可以删掉的本机文件。
class _Item {
  const _Item({required this.key, required this.title, required this.kind, required this.bytes, required this.delete});

  final String key;
  final String title;
  final String kind;
  final int bytes;
  final Future<void> Function() delete;
}

/// 删掉下载的音视频和会议录音，释放手机空间。文字记录保留。
class CachePage extends ConsumerStatefulWidget {
  const CachePage({super.key});

  @override
  ConsumerState<CachePage> createState() => _CachePageState();
}

class _CachePageState extends ConsumerState<CachePage> {
  List<_Item>? _items;
  final _selected = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final media = ref.read(mediaStoreProvider);
    final audio = ref.read(audioStoreProvider);
    final records = ref.read(recordsProvider.notifier);
    final live = ref.read(liveProvider);
    // 记录没读完时，它们的文件会被当成没人用的
    await records.loaded;
    if (!mounted) return;
    final all = ref.read(recordsProvider);
    final files = await media.list();
    final items = <_Item>[];
    for (final MeetingRecord record in all) {
      final bytes = files.remove(record.media);
      if (bytes != null) {
        items.add(
          _Item(
            key: record.media,
            title: record.title,
            kind: '下载的音视频',
            bytes: bytes,
            delete: () => records.removeMedia(record.id),
          ),
        );
      }
      // 正在进行的会议还在写录音
      if (live.recordId == record.id && live.status != LiveStatus.idle) continue;
      final recorded = await audio.length(record.id);
      if (recorded > 0) {
        items.add(
          _Item(
            key: '${record.id}.pcm',
            title: record.title,
            kind: '会议录音',
            bytes: recorded,
            delete: () => audio.delete(record.id),
          ),
        );
      }
    }
    // 剩下的文件没有记录用它；导入进行中时可能正在下载
    if (ref.read(importProvider).step == null) {
      for (final MapEntry(key: name, value: bytes) in files.entries) {
        items.add(_Item(key: name, title: '未完成的下载', kind: name, bytes: bytes, delete: () => media.delete(name)));
      }
    }
    items.sort((a, b) => b.bytes.compareTo(a.bytes));
    if (mounted) setState(() => _items = items);
  }

  Future<void> _delete(List<_Item> chosen) async {
    final recordings = chosen.any((item) => item.kind == '会议录音');
    final confirmed = await showConfirmDialog(
      context,
      title: '删除 ${chosen.length} 个文件？',
      message: recordings ? '文字记录会保留。会议录音删掉后无法恢复，也不能再回放。' : '文字和字幕会保留。以后要播放需要重新导入。',
      action: '删除',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      for (final item in chosen) {
        await item.delete();
      }
    } catch (_) {
      if (mounted) showMessage(context, '有文件删除失败');
    }
    if (!mounted) return;
    _selected.clear();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final chosen = [...?items?.where((item) => _selected.contains(item.key))];
    int total(Iterable<_Item> list) => list.fold(0, (sum, item) => sum + item.bytes);
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('清理缓存', style: TextStyle(fontWeight: FontWeight.w800))),
        body: items == null
            ? const Center(child: shad.CircularProgressIndicator())
            : items.isEmpty
            ? const Center(child: Text('没有可清理的文件', style: TextStyle(color: AppColors.hint)))
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  Text('共占用 ${_size(total(items))}', style: const TextStyle(color: AppColors.hint)),
                  const SizedBox(height: 10),
                  for (final item in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: GlassPanel(
                        opacity: 0.7,
                        child: CheckboxListTile(
                          value: _selected.contains(item.key),
                          onChanged: (value) => setState(() {
                            value! ? _selected.add(item.key) : _selected.remove(item.key);
                          }),
                          activeColor: AppColors.accent,
                          title: Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                          subtitle: Text(
                            '${item.kind} · ${_size(item.bytes)}',
                            style: const TextStyle(color: AppColors.hint, fontSize: 12),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
        bottomNavigationBar: items == null || items.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: shad.PrimaryButton(
                    alignment: Alignment.center,
                    onPressed: chosen.isEmpty ? null : () => _delete(chosen),
                    child: Text(chosen.isEmpty ? '选择要删除的文件' : '删除所选（${_size(total(chosen))}）'),
                  ),
                ),
              ),
      ),
    );
  }
}
