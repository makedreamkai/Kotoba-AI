import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/knowledge/knowledge.dart';
import '../../core/media/bilibili.dart';
import '../../core/media/media_store.dart';
import '../../core/media/video.dart';
import '../../core/podcast/podcast.dart';
import '../../core/records/meeting_record.dart';
import '../../core/settings/settings_store.dart';
import '../../core/soniox/soniox_files.dart';
import '../live/live_controller.dart';
import '../records/records_controller.dart';

/// 改版前生成的记录没有记来源，节目标题常重复，要时长也对得上。
bool isEpisode(MeetingRecord record, Episode episode) {
  if (record.source.isNotEmpty) return record.source == episode.audioUrl;
  final length = episode.duration;
  return length != null &&
      record.media.isNotEmpty &&
      record.name == episode.title &&
      (record.duration - length).inSeconds.abs() <= 30;
}

class ImportState {
  const ImportState({this.step, this.progress, this.error});

  /// 正在做什么，null 表示空闲。
  final String? step;
  final double? progress;
  final String? error;
}

/// 下载视频、整段转写、存成记录。放在这里做，离开页面不会中断。
class ImportController extends Notifier<ImportState> {
  @override
  ImportState build() => const ImportState();

  /// 导入 YouTube 或 B 站视频。返回新记录的编号，失败或正忙时返回 null。
  Future<String?> import(String url) => _run(
    source: videoLink(url) == null ? '' : videoKey(videoLink(url)!),
    reading: '正在读取视频…',
    downloading: '正在下载视频…',
    failed: '读取视频失败，请检查链接和网络',
    fetch: (target, onProgress) async {
      final link = videoLink(url);
      if (link == null) throw const TranscribeException('目前只支持 YouTube 和 B 站链接');
      final downloader = ref.read(isBilibili(link) ? bilibiliDownloaderProvider : videoDownloaderProvider);
      return downloader.download(link, target, onProgress);
    },
  );

  /// 导入播客的一集。返回值同上。
  Future<String?> importEpisode(Episode episode) => _run(
    source: episode.audioUrl,
    legacy: (record) => isEpisode(record, episode),
    reading: '正在连接…',
    downloading: '正在下载音频…',
    failed: '下载节目失败，请检查网络',
    fetch: (target, onProgress) async {
      final path = Uri.parse(episode.audioUrl).path;
      final extension = RegExp(r'\.(mp3|m4a|mp4|aac|ogg|wav|flac)$', caseSensitive: false).firstMatch(path)?.group(1);
      await ref
          .read(podcastServiceProvider)
          .download(episode.audioUrl, target(extension?.toLowerCase() ?? 'mp3'), onProgress);
      return episode.title;
    },
  );

  /// [fetch] 把媒体下载到 target 给的文件里，返回标题。
  /// 生成过的直接返回；本机文件清掉了就只重新下载，不再转写。
  Future<String?> _run({
    required String source,
    bool Function(MeetingRecord)? legacy,
    required String reading,
    required String downloading,
    required String failed,
    required Future<String> Function(File Function(String) target, void Function(double) onProgress) fetch,
  }) async {
    if (state.step != null) return null;
    state = ImportState(step: reading);
    final media = ref.read(mediaStoreProvider);
    var name = '';
    try {
      final records = ref.read(recordsProvider.notifier);
      await records.loaded;
      final done = ref
          .read(recordsProvider)
          .where((r) => (source.isNotEmpty && r.source == source) || (legacy?.call(r) ?? false))
          .firstOrNull;
      if (done != null && done.media.isNotEmpty && (await media.list()).containsKey(done.media)) {
        state = const ImportState();
        return done.id;
      }
      final settings = await ref.read(settingsStoreProvider).load();
      if (done == null && settings.apiKey.isEmpty) throw const TranscribeException('还没有填写语音服务 Key');
      final now = DateTime.now();
      final id = done?.id ?? '${now.microsecondsSinceEpoch}';
      final directory = (await media.file('$id.mp4')).parent.path;
      File target(String extension) {
        name = '$id.$extension';
        return File('$directory/$name');
      }

      var percent = -1;
      final title = await fetch(target, (value) {
        // 进度变一个百分点才刷新界面
        if ((value * 100).floor() == percent) return;
        percent = (value * 100).floor();
        state = ImportState(step: downloading, progress: value);
      });
      if (done != null) {
        await records.setMedia(done.id, name);
        state = const ImportState();
        return done.id;
      }
      state = const ImportState(step: '正在转写和翻译，时间长的要等几分钟…');
      final live = ref.read(liveProvider);
      final tokens = await ref
          .read(transcriberProvider)
          .transcribe(
            apiKey: settings.apiKey,
            region: settings.region,
            file: await media.file(name),
            languageA: live.languageA,
            languageB: live.languageB,
            context: sonioxContext(await loadKnowledge(ref.read(knowledgeStoreProvider))),
          );
      final sentences = sentencesFromTokens(tokens);
      if (sentences.isEmpty) throw const TranscribeException('没有识别出任何内容');
      await ref
          .read(recordsProvider.notifier)
          .add(
            MeetingRecord(
              id: id,
              startedAt: now,
              duration: sentences.last.end ?? sentences.last.start ?? Duration.zero,
              sentences: sentences,
              name: title,
              media: name,
              source: source,
              system: true,
            ),
          );
      state = const ImportState();
      return id;
    } catch (e) {
      if (name.isNotEmpty) await media.delete(name).catchError((Object _) {});
      state = ImportState(error: e is TranscribeException ? e.message : failed);
      return null;
    }
  }
}

final importProvider = NotifierProvider<ImportController, ImportState>(ImportController.new);
