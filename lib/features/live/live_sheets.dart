import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import 'live_controller.dart';
import '../../core/audio/mic.dart';
import '../../core/theme.dart';

/// 选择互译的两种语言。
void showLanguageSheet(BuildContext context) {
  showGlassSheet<void>(context, (_) => const _LanguageSheet());
}

class _LanguageSheet extends ConsumerWidget {
  const _LanguageSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(liveProvider);
    final controller = ref.read(liveProvider.notifier);

    Widget picker(String value, ValueChanged<String> onChanged) {
      Text label(String code) => Text('${languages[code]} ($code)', maxLines: 1, overflow: TextOverflow.ellipsis);
      return Expanded(
        child: shad.Select<String>(
          value: value,
          // 手机上也在原地展开
          adaptiveOverlay: false,
          popupConstraints: const BoxConstraints(maxHeight: 320),
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
          itemBuilder: (_, code) => label(code),
          popup: (_) => shad.SelectPopup<String>(
            items: shad.SelectItemList(
              children: [for (final code in languages.keys) shad.SelectItemButton(value: code, child: label(code))],
            ),
          ),
        ),
      );
    }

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
                const SizedBox(width: 6),
                AppIconButton(
                  key: const Key('swap_languages'),
                  tooltip: '互换',
                  onPressed: controller.swapLanguages,
                  icon: Icons.swap_horiz_rounded,
                ),
                const SizedBox(width: 6),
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
  await showGlassSheet<void>(context, (sheetContext) {
    Widget option(String label, MicDevice? device) => SheetOption(
      label: label,
      selected: device?.id == selected,
      onPressed: () {
        ref.read(liveProvider.notifier).selectDevice(device);
        Navigator.pop(sheetContext);
      },
    );
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        children: [option('系统默认麦克风', null), for (final d in devices) option(d.label, d)],
      ),
    );
  });
}
