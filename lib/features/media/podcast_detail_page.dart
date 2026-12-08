import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/podcast/podcast.dart';
import '../../core/theme.dart';
import '../import/import_controller.dart';
import '../records/records_controller.dart';
import '../study/study_page.dart';
import 'episode_sheet.dart';
import 'widgets.dart';

/// 一个播客：封面和节目列表，点一集生成字幕。
class PodcastDetailPage extends ConsumerStatefulWidget {
  const PodcastDetailPage(this.podcast, {super.key});

  final Podcast podcast;

  @override
  ConsumerState<PodcastDetailPage> createState() => _PodcastDetailPageState();
}

class _PodcastDetailPageState extends ConsumerState<PodcastDetailPage> {
  late Future<List<Episode>> _episodes = ref.read(podcastServiceProvider).episodes(widget.podcast.feedUrl);

  Future<void> _transcribe(Episode episode) async {
    // 生成过的不用再确认费用
    if (!ref.read(recordsProvider).any((r) => isEpisode(r, episode))) {
      final confirmed = await showEpisodeSheet(context, widget.podcast, episode);
      if (!confirmed || !mounted) return;
    }
    final id = await ref.read(importProvider.notifier).importEpisode(episode);
    if (id != null && mounted) {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StudyPage(recordId: id)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final records = ref.watch(recordsProvider);
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(),
        body: Column(
          children: [
            _header(),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: ImportProgress()),
            Expanded(
              child: Loaded(
                future: _episodes,
                empty: '这个播客没有可下载的节目',
                retry: () => setState(() {
                  _episodes = ref.read(podcastServiceProvider).episodes(widget.podcast.feedUrl);
                }),
                builder: (episodes) => ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: episodes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, i) => _card(episodes[i], records.any((r) => isEpisode(r, episodes[i]))),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    child: Row(
      children: [
        PodcastCover(widget.podcast.cover, key: const Key('podcast_header_cover'), size: 112),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.podcast.name,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink),
              ),
              const SizedBox(height: 6),
              Text(
                widget.podcast.author,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.hint, fontSize: 13),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _card(Episode episode, bool done) => GlassPanel(
    opacity: 0.7,
    child: ListTile(
      title: Text(
        episode.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
      ),
      subtitle: episode.info.isEmpty
          ? null
          : Text(episode.info, style: const TextStyle(color: AppColors.hint, fontSize: 12)),
      trailing: done
          ? const Text('已生成', style: TextStyle(color: AppColors.success, fontSize: 12))
          : null,
      onTap: () => _transcribe(episode),
    ),
  );
}
