import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/audio/system_audio.dart';
import '../../core/theme.dart';
import '../live/live_controller.dart';
import '../live/live_sheets.dart';
import '../live/transcript_view.dart';
import '../live/waveform.dart';
import '../minutes/record_page.dart';
import '../settings/settings_page.dart';

/// 采集到这么久还是全静音时提示用户。
const _silentAfter = Duration(seconds: 8);

/// 弹出 iOS 的屏幕直播面板。调用方的组件这时可能已经换掉，所以传入页面导航器。
Future<void> _openPicker(NavigatorState navigator, SystemAudio source) async {
  try {
    await source.showBroadcastPicker();
  } catch (_) {
    if (navigator.mounted) showMessage(navigator.context, '打不开屏幕直播面板，请确认安装包里带有直播扩展');
  }
}

/// 转写手机自己正在播放的声音（视频、课程、直播），不使用麦克风。
class SystemAudioPage extends ConsumerWidget {
  const SystemAudioPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(liveProvider);
    final active = state.status != LiveStatus.idle;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('手机声音转写', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: active && !state.system
                ? Center(
                    child: Text('${state.kind.label}还没结束，请先结束它', style: const TextStyle(color: AppColors.hint)),
                  )
                : active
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
    final error = ref.watch(liveProvider.select((s) => s.errorKind == SessionKind.system ? s.error : null));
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
    final broadcast = ref.watch(systemAudioProvider).needsBroadcast;
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.phonelink_ring_rounded, size: 64, color: AppColors.accent),
            const SizedBox(height: 18),
            const Text('转写手机正在播放的声音', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            Text(
              broadcast
                  ? '不使用麦克风。点开始后，在系统面板里选择开始直播，\n再切到视频等应用播放。\n部分应用的声音无法采集。'
                  : '不使用麦克风。点开始并同意系统授权后，\n切到视频等应用播放即可。\n通话和禁止采集的应用没有声音。',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.hint, height: 1.7),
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
              onPressed: () async {
                final source = ref.read(systemAudioProvider);
                final container = ProviderScope.containerOf(context, listen: false);
                final navigator = Navigator.of(context);
                await container.read(liveProvider.notifier).start(system: true);
                if (source.needsBroadcast && container.read(liveProvider).status == LiveStatus.listening) {
                  await _openPicker(navigator, source);
                }
              },
              child: const Padding(padding: EdgeInsets.symmetric(horizontal: 24, vertical: 4), child: Text('开始采集')),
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

  Future<void> _toggle(BuildContext context) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final navigator = Navigator.of(context);
    final source = container.read(systemAudioProvider);
    final resuming = container.read(liveProvider).status == LiveStatus.paused;
    await container.read(liveProvider.notifier).toggle();
    // 暂停会结束屏幕直播，继续时要重新开始
    if (resuming && source.needsBroadcast && container.read(liveProvider).status == LiveStatus.listening) {
      await _openPicker(navigator, source);
    }
  }

  Future<void> _finish(BuildContext context) async {
    // 停止后这个组件就换掉了，之后只能用这里先取到的对象
    final container = ProviderScope.containerOf(context, listen: false);
    final navigator = Navigator.of(context);
    final confirmed = await showConfirmDialog(context, title: '结束这次转写？', message: '结束后不能接着采集。', action: '结束');
    if (!confirmed) return;
    await container.read(liveProvider.notifier).stop();
    final live = container.read(liveProvider);
    if (live.sentences.isEmpty) return;
    navigator.pushReplacement(MaterialPageRoute<void>(builder: (_) => RecordPage(recordId: live.recordId!)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(liveProvider);
    final source = ref.watch(systemAudioProvider);
    final listening = state.status == LiveStatus.listening;
    final paused = state.status == LiveStatus.paused;
    final label = state.reconnecting
        ? '重连中'
        : switch (state.status) {
            LiveStatus.listening => '采集中',
            LiveStatus.paused => '已暂停',
            LiveStatus.stopping => '处理中…',
            _ => '连接中…',
          };
    final silent =
        listening &&
        state.sentences.isEmpty &&
        state.current == null &&
        state.elapsed >= _silentAfter &&
        state.levels.every((level) => level < 0.01);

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
        if (silent)
          const Text(
            '还没有收到声音。请确认视频正在播放、媒体音量不是 0；有些应用禁止采集。',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.errorText, fontSize: 12),
          ),
        // iOS 的直播由用户在系统面板里开关，应用不知道当前开没开，所以入口一直留着
        if (listening && source.needsBroadcast)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Center(
              child: shad.OutlineButton(
                onPressed: () => _openPicker(Navigator.of(context), source),
                leading: const Icon(Icons.cast_rounded),
                child: const Text('屏幕直播'),
              ),
            ),
          ),
        Expanded(
          child: GlassPanel(
            opacity: 0.8,
            child: TranscriptView(
              sentences: state.sentences,
              held: state.held,
              current: state.current,
              translationOnly: state.translationOnly,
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
                onPressed: listening || paused ? () => _toggle(context) : null,
                child: Text(paused ? '继续' : '暂停'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: shad.PrimaryButton(
                alignment: Alignment.center,
                onPressed: listening || paused ? () => _finish(context) : null,
                child: const Text('结束'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
