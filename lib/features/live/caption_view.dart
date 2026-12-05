import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/soniox/soniox_transcript.dart';
import 'live_controller.dart';

/// 悬浮窗里的字幕：黑底，只显示最近几句，新内容在最下面。
class CaptionView extends ConsumerWidget {
  const CaptionView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(liveProvider);
    final latest = [...state.sentences, ?state.held, ?state.current].reversed.take(3).toList();
    return Material(
      color: Colors.black,
      child: latest.isEmpty
          ? const Center(child: Text('等待说话…', style: TextStyle(color: Colors.white54, fontSize: 12)))
          : ListView.builder(
              reverse: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
              itemCount: latest.length,
              itemBuilder: (_, i) => _item(latest[i]),
            ),
    );
  }

  Widget _item(Sentence sentence) {
    final header = [sentence.clockLabel, sentence.speakerLabel].where((part) => part.isNotEmpty).join('  ');
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header.isNotEmpty) Text(header, style: const TextStyle(color: Colors.white54, fontSize: 9)),
          if (sentence.original.isNotEmpty)
            Text(sentence.original, style: const TextStyle(color: Colors.white70, fontSize: 11)),
          if (sentence.translation.isNotEmpty)
            Text(
              sentence.translation,
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
            ),
        ],
      ),
    );
  }
}
