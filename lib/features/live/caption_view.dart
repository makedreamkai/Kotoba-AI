import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/background.dart';
import 'live_controller.dart';

/// 悬浮窗里的字幕：黑底，只显示最近几句，新内容在最下面。
class CaptionView extends ConsumerWidget {
  const CaptionView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = latestCaptions(ref.watch(liveProvider)).reversed.toList();
    return Material(
      color: Colors.black,
      child: latest.isEmpty
          ? const Center(
              child: Text('等待说话…', style: TextStyle(color: Colors.white54, fontSize: 12)),
            )
          : ListView.builder(
              reverse: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
              itemCount: latest.length,
              itemBuilder: (_, i) => _item(latest[i]),
            ),
    );
  }

  Widget _item(Caption caption) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (caption.header.isNotEmpty)
            Text(caption.header, style: const TextStyle(color: Colors.white54, fontSize: 9)),
          if (caption.original.isNotEmpty)
            Text(caption.original, style: const TextStyle(color: Colors.white70, fontSize: 11)),
          if (caption.translation.isNotEmpty)
            Text(
              caption.translation,
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
            ),
        ],
      ),
    );
  }
}
