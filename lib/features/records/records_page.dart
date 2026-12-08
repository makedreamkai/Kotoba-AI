import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/records/meeting_record.dart';
import '../../core/theme.dart';
import '../media/media_page.dart';
import '../live/live_controller.dart';
import '../minutes/record_page.dart';
import 'records_controller.dart';

/// 例如 `12月5日 17:25 · 2 分钟`。
String recordSubtitle(MeetingRecord record) {
  final time = record.startedAt;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${time.month}月${time.day}日 ${two(time.hour)}:${two(time.minute)}'
      ' · ${(record.duration.inSeconds / 60).ceil()} 分钟';
}

/// 记录列表。
class RecordsPage extends ConsumerWidget {
  const RecordsPage({super.key});

  Future<void> _delete(BuildContext context, WidgetRef ref, MeetingRecord record) async {
    // 记录删掉后这一行就没了，提示挂在导航器上
    final navigator = Navigator.of(context, rootNavigator: true).context;
    final records = ref.read(recordsProvider.notifier);
    final live = ref.read(liveProvider.notifier);
    final isLive = ref.read(liveProvider).recordId == record.id;
    if (isLive && ref.read(liveProvider).status != LiveStatus.idle) {
      showMessage(context, '这场会议还没结束，停止后才能删除');
      return;
    }
    final confirmed = await showConfirmDialog(
      context,
      title: '删除这条记录？',
      message: '“${record.title}”的原文、译文、纪要和实用日语都会删除，无法恢复。',
      action: '删除',
      destructive: true,
    );
    if (!confirmed) return;
    // 删的是当前这场时，同传界面一起清空，避免又被存回去
    if (isLive) live.clear();
    try {
      await records.delete(record.id);
    } catch (_) {
      if (navigator.mounted) showMessage(navigator, '删除失败');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(recordsProvider);
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('记录列表', style: TextStyle(fontWeight: FontWeight.w800)),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: AppIconButton(
                tooltip: '播客和视频',
                icon: Icons.podcasts_rounded,
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MediaPage())),
              ),
            ),
          ],
        ),
        body: records.isEmpty
            ? const Center(
                child: Text('还没有记录', style: TextStyle(color: AppColors.hint, fontSize: 16)),
              )
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                itemCount: records.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, i) {
                  final record = records[i];
                  return GlassPanel(
                    opacity: 0.7,
                    child: ListTile(
                      contentPadding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                      onTap: () =>
                          Navigator.of(context)
                              .push(MaterialPageRoute<void>(builder: (_) => RecordPage(recordId: record.id))),
                      title: Text(
                        record.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Row(
                        children: [
                          Flexible(
                            child: Text(
                              recordSubtitle(record),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: AppColors.hint, fontSize: 12),
                            ),
                          ),
                          if (record.minutes.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            const Icon(Icons.summarize_rounded, size: 14, color: AppColors.accent),
                          ],
                        ],
                      ),
                      trailing: AppIconButton(
                        tooltip: '删除',
                        onPressed: () => _delete(context, ref, record),
                        icon: Icons.delete_outline_rounded,
                        color: AppColors.hint,
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}
