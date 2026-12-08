import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/podcast/podcast.dart';
import '../../core/theme.dart';
import 'podcast_detail_page.dart';
import 'widgets.dart';

export 'widgets.dart' show PodcastCover;

/// 影音学习：播客和视频链接。
class MediaPage extends ConsumerStatefulWidget {
  const MediaPage({super.key});

  @override
  ConsumerState<MediaPage> createState() => _MediaPageState();
}

class _MediaPageState extends ConsumerState<MediaPage> {
  final _term = TextEditingController();
  final _url = TextEditingController();
  late Future<List<Podcast>> _found = ref.read(podcastServiceProvider).search('日本語');
  var _video = false;

  @override
  void dispose() {
    _term.dispose();
    _url.dispose();
    super.dispose();
  }

  void _search() {
    // 搜索框空着时重新列出默认内容
    final term = _term.text.trim();
    setState(() {
      _found = ref.read(podcastServiceProvider).search(term.isEmpty ? '日本語' : term);
    });
  }

  @override
  Widget build(BuildContext context) {
    Widget tab(String label, bool video) {
      void select() => setState(() => _video = video);
      return Expanded(
        child: _video == video
            ? shad.PrimaryButton(alignment: Alignment.center, onPressed: select, child: Text(label))
            : shad.GhostButton(alignment: Alignment.center, onPressed: select, child: Text(label)),
      );
    }

    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('播客和视频', style: TextStyle(fontWeight: FontWeight.w800))),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: GlassPanel(
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Row(children: [tab('播客', false), tab('视频链接', true)]),
                ),
              ),
            ),
            Expanded(child: _video ? _videoTab() : _podcastTab()),
          ],
        ),
      ),
    );
  }

  Widget _podcastTab() => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: shad.TextField(
                key: const Key('podcast_search_field'),
                controller: _term,
                textInputAction: TextInputAction.search,
                placeholder: const Text('搜索播客，例如 ニュース'),
                onSubmitted: (_) => _search(),
              ),
            ),
            const SizedBox(width: 8),
            AppIconButton(tooltip: '搜索', icon: Icons.search_rounded, onPressed: _search),
          ],
        ),
      ),
      Expanded(
        child: Loaded(
          future: _found,
          empty: '没有找到播客',
          retry: _search,
          builder: (podcasts) => ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            itemCount: podcasts.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, i) => _card(podcasts[i]),
          ),
        ),
      ),
    ],
  );

  Widget _card(Podcast podcast) => GlassPanel(
    opacity: 0.7,
    child: InkWell(
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => PodcastDetailPage(podcast))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    podcast.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    podcast.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.hint, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            PodcastCover(podcast.cover, size: 72),
          ],
        ),
      ),
    ),
  );

  Widget _videoTab() => ListView(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
    children: [
      GlassPanel(
        opacity: 0.7,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              shad.TextField(
                key: const Key('video_url_field'),
                controller: _url,
                autocorrect: false,
                placeholder: const Text('粘贴 YouTube 或 B 站视频链接'),
              ),
              const SizedBox(height: 12),
              GenerateButton(url: _url),
              const SizedBox(height: 12),
              const ImportProgress(),
              const Text(
                '视频会下载到手机，并上传转写，预计费用约每 10 分钟 \$0.02。仅供个人学习使用。',
                style: TextStyle(color: AppColors.hint, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}
