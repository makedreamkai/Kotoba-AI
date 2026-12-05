import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'live_controller.dart';
import '../../core/audio/mic.dart';

/// 选择互译的两种语言。
void showLanguageSheet(BuildContext context) {
  showModalBottomSheet<void>(context: context, showDragHandle: true, builder: (_) => const _LanguageSheet());
}

class _LanguageSheet extends ConsumerWidget {
  const _LanguageSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(liveProvider);
    final controller = ref.read(liveProvider.notifier);

    Widget picker(String value, ValueChanged<String> onChanged) => Expanded(
          child: DropdownButton<String>(
            isExpanded: true,
            value: value,
            items: [
              for (final entry in languages.entries)
                DropdownMenuItem(value: entry.key, child: Text('${entry.value} (${entry.key})')),
            ],
            onChanged: (v) => onChanged(v!),
          ),
        );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('互译语言', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Row(
              children: [
                picker(state.languageA, (v) => controller.setLanguages(v, state.languageB)),
                IconButton(
                  key: const Key('swap_languages'),
                  tooltip: '互换',
                  onPressed: controller.swapLanguages,
                  icon: const Icon(Icons.swap_horiz_rounded),
                ),
                picker(state.languageB, (v) => controller.setLanguages(state.languageA, v)),
              ],
            ),
            const SizedBox(height: 8),
            const Text('两种语言会自动识别，说哪种就翻成另一种。'),
          ],
        ),
      ),
    );
  }
}

/// 选择麦克风。
Future<void> showMicSheet(BuildContext context, WidgetRef ref) async {
  var devices = const <MicDevice>[];
  try {
    devices = await ref.read(micProvider).devices();
  } catch (_) {
    // 取不到列表时只提供系统默认
  }
  if (!context.mounted) return;
  final selected = ref.read(liveProvider).device?.id;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      Widget option(String label, MicDevice? device) => ListTile(
            title: Text(label),
            trailing: device?.id == selected ? const Icon(Icons.check_rounded) : null,
            onTap: () {
              ref.read(liveProvider.notifier).selectDevice(device);
              Navigator.pop(sheetContext);
            },
          );
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [option('系统默认麦克风', null), for (final d in devices) option(d.label, d)],
        ),
      );
    },
  );
}
