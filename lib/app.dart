import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/platform/background.dart';
import 'core/theme.dart';
import 'features/live/caption_view.dart';
import 'features/live/live_page.dart';

class KotobaApp extends ConsumerWidget {
  const KotobaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inPip = ref.watch(backgroundProvider).inPip;
    return MaterialApp(
      title: 'Kotoba-AI',
      theme: appTheme,
      home: const LivePage(),
      builder: (context, child) => ValueListenableBuilder(
        valueListenable: inPip,
        builder: (context, pip, _) => Stack(
          fit: StackFit.expand,
          children: [
            // 悬浮窗很小：原来的页面按正常尺寸藏在后面，状态不丢
            Offstage(
              offstage: pip,
              child: OverflowBox(
                minWidth: pip ? 360 : null,
                maxWidth: pip ? 360 : null,
                minHeight: pip ? 740 : null,
                maxHeight: pip ? 740 : null,
                child: child,
              ),
            ),
            if (pip) const CaptionView(),
          ],
        ),
      ),
    );
  }
}
