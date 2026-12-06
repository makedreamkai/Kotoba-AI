import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/theme.dart';
import '../live/live_controller.dart';
import '../live/live_sheets.dart';
import '../live/transcript_view.dart';
import '../live/waveform.dart';
import '../minutes/record_page.dart';
import '../settings/settings_page.dart';
import 'review_controller.dart';

/// 两个人面对面练对话，结束后让大模型批改。录音和识别沿用实时同传。
class PracticePage extends ConsumerWidget {
  const PracticePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(liveProvider);
    final active = state.status != LiveStatus.idle;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('对话练习', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: active && !state.practice
                ? Center(
                    child: Text('${state.kind.label}还没结束，请先结束它再开始练习', style: const TextStyle(color: AppColors.hint)),
                  )
                : active || state.status == LiveStatus.connecting
                ? const _Session()
                : const _Intro(),
          ),
        ),
      ),
    );
  }
}

class _Error extends ConsumerWidget {
  const _Error();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final error = ref.watch(liveProvider.select((s) => s.errorKind == SessionKind.practice ? s.error : null));
    final needsKey = ref.watch(liveProvider.select((s) => s.needsKey));
    if (error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        children: [
          Text(
            error,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.errorText),
          ),
          if (needsKey)
            shad.OutlineButton(
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsPage())),
              child: const Text('去设置'),
            ),
        ],
      ),
    );
  }
}

class _Intro extends ConsumerWidget {
  const _Intro();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(liveProvider.select((s) => s.languageA));
    final b = ref.watch(liveProvider.select((s) => s.languageB));
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.forum_rounded, size: 64, color: AppColors.accent),
            const SizedBox(height: 18),
            const Text('两个人对话，结束后 AI 批改', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            const Text(
              '把手机放在两人中间，用日语对话。\n系统按声音区分发言人，结束后指出错误并给出正确说法。',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.hint, height: 1.7),
            ),
            const SizedBox(height: 18),
            shad.OutlineButton(
              onPressed: () => showLanguageSheet(context),
              leading: const Icon(Icons.translate_rounded),
              child: Text('$a ⇄ $b'),
            ),
            const SizedBox(height: 14),
            const _Error(),
            shad.PrimaryButton(
              onPressed: () => ref.read(liveProvider.notifier).start(practice: true),
              child: const Padding(padding: EdgeInsets.symmetric(horizontal: 24, vertical: 4), child: Text('开始对话')),
            ),
          ],
        ),
      ),
    );
  }
}

String _clock(Duration d) =>
    '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

class _Session extends ConsumerWidget {
  const _Session();

  Future<void> _finish(BuildContext context) async {
    // 停止后这个组件就换掉了，之后只能用这里先取到的对象
    final container = ProviderScope.containerOf(context, listen: false);
    final controller = container.read(liveProvider.notifier);
    final review = container.read(reviewProvider.notifier);
    final navigator = Navigator.of(context);
    final confirmed = await showConfirmDialog(context, title: '结束这次练习？', message: '结束后开始批改，不能接着录。', action: '结束');
    if (!confirmed) return;
    await controller.stop();
    final live = container.read(liveProvider);
    if (live.sentences.isEmpty) {
      if (navigator.mounted) showMessage(navigator.context, '没有识别到对话内容');
      return;
    }
    final id = live.recordId!;
    review.generate(id, live.sentences).ignore();
    navigator.pushReplacement(MaterialPageRoute<void>(builder: (_) => RecordPage(recordId: id, showReview: true)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(liveProvider);
    final controller = ref.read(liveProvider.notifier);
    final listening = state.status == LiveStatus.listening;
    final paused = state.status == LiveStatus.paused;
    final label = state.reconnecting
        ? '重连中'
        : switch (state.status) {
            LiveStatus.listening => '聆听中',
            LiveStatus.paused => '已暂停',
            LiveStatus.stopping => '处理中…',
            _ => '连接中…',
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (!listening && !paused) ...[
              const shad.CircularProgressIndicator(size: 16, strokeWidth: 2),
              const SizedBox(width: 8),
            ],
            Text('$label  ${_clock(state.elapsed)}', style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
        const SizedBox(height: 8),
        const _Error(),
        if (state.notice != null)
          Text(
            state.notice!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.hint, fontSize: 12),
          ),
        Expanded(
          child: GlassPanel(
            opacity: 0.8,
            child: TranscriptView(
              sentences: state.sentences,
              held: state.held,
              current: state.current,
              translationOnly: false,
              fontSize: fontSizes[state.fontIndex],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Waveform(levels: state.levels, height: 20),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: shad.OutlineButton(
                alignment: Alignment.center,
                onPressed: listening || paused ? controller.toggle : null,
                child: Text(paused ? '继续' : '暂停'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: shad.PrimaryButton(
                alignment: Alignment.center,
                onPressed: listening || paused ? () => _finish(context) : null,
                child: const Text('结束并批改'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
