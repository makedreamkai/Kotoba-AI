import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/podcast/podcast.dart';
import '../../core/theme.dart';
import 'widgets.dart';

/// 整段转写每小时的美元价格。
const _pricePerHour = 0.10;

/// 生成字幕前确认：这一集的时长和预计费用。点开始返回 true。
Future<bool> showEpisodeSheet(BuildContext context, Podcast podcast, Episode episode) async {
  final duration = episode.duration;
  String two(int n) => n.toString().padLeft(2, '0');
  final length = duration == null
      ? '未知'
      : '${duration.inHours > 0 ? '${duration.inHours}:' : ''}'
            '${two(duration.inMinutes % 60)}:${two(duration.inSeconds % 60)}';
  final cost = duration == null ? '按时长' : '≈ \$${(duration.inSeconds / 3600 * _pricePerHour).toStringAsFixed(2)}';

  Widget figure(String label, String value) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(color: AppColors.chip, borderRadius: BorderRadius.circular(16)),
      child: Column(
        children: [
          Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink)),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 12, color: AppColors.hint)),
        ],
      ),
    ),
  );

  final confirmed = await showGlassSheet<bool>(
    context,
    (sheet) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                PodcastCover(podcast.cover, size: 64),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    episode.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(children: [figure('时长', length), const SizedBox(width: 10), figure('预计转写费用', cost)]),
            const SizedBox(height: 12),
            const Text(
              '音频下载到手机后上传生成字幕。下载的文件可在“更多 → 清理缓存”里删除。',
              style: TextStyle(fontSize: 12, color: AppColors.hint),
            ),
            const SizedBox(height: 16),
            shad.PrimaryButton(
              alignment: Alignment.center,
              onPressed: () => Navigator.pop(sheet, true),
              child: const Text('开始生成'),
            ),
            const SizedBox(height: 6),
            shad.GhostButton(
              alignment: Alignment.center,
              onPressed: () => Navigator.pop(sheet, false),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    ),
    tall: true,
  );
  return confirmed ?? false;
}
