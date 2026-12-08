import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/export/share_file.dart';
import '../../core/japanese/words.dart';
import '../../core/media/media_store.dart';
import '../../core/media/video.dart';
import '../../core/records/meeting_record.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../../core/theme.dart';
import '../records/records_controller.dart';
import 'study_controller.dart';
import 'word_line.dart';
import 'word_sheet.dart';

/// 手指离开后多久恢复跟随播放位置。
const _resumeAfter = Duration(seconds: 8);

/// 学习字幕：假名、罗马音、按词性着色，下面是译文；有视频时跟着播放走。
class StudyPage extends ConsumerStatefulWidget {
  const StudyPage({super.key, required this.recordId});

  final String recordId;

  @override
  ConsumerState<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends ConsumerState<StudyPage> {
  VideoPlayback? _video;
  String? _videoError;
  final _scroll = ScrollController();
  final _activeKey = GlobalKey();
  var _active = -1;
  var _touching = false;

  /// 计时期间不自动滚动。
  Timer? _resume;

  MeetingRecord? get _record => ref.read(recordsProvider).where((r) => r.id == widget.recordId).firstOrNull;

  @override
  void initState() {
    super.initState();
    _openVideo();
    // 上次分词失败的，重新打开时再试
    final study = ref.read(studyProvider.notifier);
    Future(study.retry);
  }

  Future<void> _openVideo() async {
    final media = _record?.media ?? '';
    if (media.isEmpty) return;
    final video = ref.read(videoPlaybackProvider)();
    try {
      await video.open(await ref.read(mediaStoreProvider).file(media));
    } catch (_) {
      await video.dispose();
      if (mounted) setState(() => _videoError = '视频打不开，只显示字幕');
      return;
    }
    if (!mounted) return video.dispose();
    video.position.addListener(_follow);
    setState(() => _video = video);
  }

  @override
  void dispose() {
    _video?.position.removeListener(_follow);
    _video?.dispose();
    _resume?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// 播放位置换到下一句时高亮并滚过去。
  void _follow() {
    final sentences = _record?.sentences ?? const [];
    final position = _video!.position.value;
    final active = sentences.lastIndexWhere((s) => s.start != null && s.start! <= position);
    if (active == _active) return;
    setState(() => _active = active);
    if (_touching || _resume?.isActive == true || active < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(active, sentences.length));
  }

  void _reveal(int index, int count, {bool estimated = false}) {
    if (!mounted || !_scroll.hasClients || _touching) return;
    final target = _activeKey.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(target, alignment: 0.3, duration: const Duration(milliseconds: 250));
    } else if (!estimated) {
      // 列表是懒加载的，离得远时先按比例跳到附近
      _scroll.jumpTo(_scroll.position.maxScrollExtent * index / count);
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(index, count, estimated: true));
    }
  }

  void _released() {
    _touching = false;
    _resume?.cancel();
    _resume = Timer(_resumeAfter, () {});
  }

  /// 看解释时先暂停，关掉后接着播。
  Future<void> _explain(Word word, Sentence sentence) async {
    final video = _video;
    final playing = video?.playing.value ?? false;
    if (playing) await video!.toggle();
    if (!mounted) return;
    await showWordSheet(context, word, sentence.original);
    if (playing && mounted && !video!.playing.value) await video.toggle();
  }

  /// 整篇原文和译文存成文本分享出去。
  Future<void> _exportText(MeetingRecord record) async {
    final text = StringBuffer(record.title)..writeln();
    for (final sentence in record.sentences) {
      final header = [if (sentence.timeLabel.isNotEmpty) '[${sentence.timeLabel}]', sentence.speakerLabel]
          .where((part) => part.isNotEmpty)
          .join(' ');
      text.writeln();
      if (header.isNotEmpty) text.writeln(header);
      text.writeln(sentence.original);
      if (sentence.translation.isNotEmpty) text.writeln(sentence.translation);
    }
    // 标题里的斜杠等不能进文件名
    final title = record.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ');
    try {
      await ref.read(fileSharerProvider)(
        exportFileName(title, record.startedAt, 'txt'),
        utf8.encode(text.toString()),
        'text/plain',
      );
    } catch (_) {
      if (mounted) showMessage(context, '导出失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final record = ref.watch(recordsProvider.select((all) => all.where((r) => r.id == widget.recordId).firstOrNull));
    final error = ref.watch(studyProvider);
    final video = _video;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(record?.title ?? '字幕', maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            if (record != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: AppIconButton(
                  tooltip: '导出 TXT',
                  icon: Icons.description_rounded,
                  onPressed: () => _exportText(record),
                ),
              ),
          ],
        ),
        floatingActionButton: video == null
            ? null
            : ValueListenableBuilder(
                valueListenable: video.playing,
                builder: (_, playing, _) => FloatingActionButton(
                  tooltip: playing ? '暂停' : '播放',
                  backgroundColor: AppColors.accent,
                  foregroundColor: Colors.white,
                  onPressed: video.toggle,
                  child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                ),
              ),
        body: record == null
            ? const Center(
                child: Text('这条记录已经删除', style: TextStyle(color: AppColors.hint)),
              )
            : Column(
                children: [
                  if (video != null) video.view(),
                  if (_videoError != null) Text(_videoError!, style: const TextStyle(color: AppColors.errorText)),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(error, style: const TextStyle(color: AppColors.errorText, fontSize: 12)),
                          ),
                          shad.OutlineButton(
                            onPressed: ref.read(studyProvider.notifier).retry,
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: Listener(
                      onPointerDown: (_) {
                        _touching = true;
                        _resume?.cancel();
                      },
                      onPointerUp: (_) => _released(),
                      onPointerCancel: (_) => _released(),
                      child: ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 96),
                        itemCount: record.sentences.length,
                        itemBuilder: (_, i) => _card(record, i),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _card(MeetingRecord record, int index) {
    final sentence = record.sentences[index];
    if (sentence.language == 'ja' && sentence.words.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(studyProvider.notifier).annotate(widget.recordId, index);
      });
    }
    final active = index == _active;
    final start = sentence.start;
    final video = _video;
    return Padding(
      key: active ? _activeKey : null,
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: active ? AppColors.chip : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: video == null || start == null ? null : () => video.seek(start),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (active && video != null)
                  ValueListenableBuilder(
                    valueListenable: video.position,
                    builder: (_, position, _) =>
                        WordLine(sentence, position: position, onWord: (word) => _explain(word, sentence)),
                  )
                else
                  WordLine(sentence, onWord: (word) => _explain(word, sentence)),
                if (sentence.translation.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(sentence.translation, style: const TextStyle(fontSize: 15, color: AppColors.original)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
