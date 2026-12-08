import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/export/export_sheet.dart';
import '../../core/llm/prompts.dart';
import '../../core/platform/background.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../../core/theme.dart';
import '../knowledge/knowledge_page.dart';
import '../knowledge/speaker_sheet.dart';
import '../cache/cache_page.dart';
import '../media/media_page.dart';
import '../minutes/record_page.dart';
import '../practice/practice_page.dart';
import '../records/records_page.dart';
import '../settings/settings_page.dart';
import '../speech/speech_sheet.dart';
import '../system_audio/system_audio_page.dart';
import 'live_controller.dart';
import 'live_sheets.dart';
import 'transcript_view.dart';
import 'waveform.dart';

/// 实时同传主界面：上面是状态，中间是转写内容，下面是悬浮操作台。
class LivePage extends ConsumerWidget {
  const LivePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // 转写内容从悬浮操作台下面滚过去
        extendBody: true,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(padding: EdgeInsets.fromLTRB(20, 8, 16, 0), child: _Header()),
              SizedBox(height: 12),
              Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: _StatusRow()),
              Expanded(child: _Transcript()),
            ],
          ),
        ),
        bottomNavigationBar: _Dock(),
      ),
    );
  }
}

void _openSettings(BuildContext context) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsPage()));
}

void _openRecord(BuildContext context, String recordId) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RecordPage(recordId: recordId)));
}

/// 打开对话练习或手机声音转写。
void _openFeature(BuildContext context, SessionKind kind) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => kind == SessionKind.practice ? const PracticePage() : const SystemAudioPage(),
    ),
  );
}

/// 另一个功能的会话正在进行时返回它；主页这时只提供回去的入口，不能操作它。
SessionKind? _elsewhere(LiveState state) =>
    state.kind != SessionKind.meeting && state.status != LiveStatus.idle ? state.kind : null;

void _openRecords(BuildContext context) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RecordsPage()));
}

Future<void> _copyChat(BuildContext context, List<Sentence> sentences) async {
  await Clipboard.setData(ClipboardData(text: exportChat(sentences, date: DateTime.now())));
  if (context.mounted) showMessage(context, '已复制');
}

String _formatElapsed(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Expanded(
        child: Text(
          'Kotoba-AI',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.ink),
        ),
      ),
      GlassIconButton(
        key: const Key('system_audio_button'),
        tooltip: '手机声音转写',
        icon: Icons.phonelink_ring_rounded,
        onPressed: () => _openFeature(context, SessionKind.system),
      ),
      const SizedBox(width: 8),
      GlassIconButton(
        key: const Key('practice_button'),
        tooltip: '对话练习',
        icon: Icons.forum_rounded,
        onPressed: () => _openFeature(context, SessionKind.practice),
      ),
      const SizedBox(width: 8),
      GlassIconButton(
        key: const Key('media_button'),
        tooltip: '播客和视频',
        icon: Icons.podcasts_rounded,
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MediaPage())),
      ),
      const SizedBox(width: 8),
      GlassIconButton(
        key: const Key('history_button'),
        tooltip: '记录列表',
        icon: Icons.history_rounded,
        onPressed: () => _openRecords(context),
      ),
    ],
  );
}

/// 状态居中，两边是两种译文语言各自的播报开关。
class _StatusRow extends ConsumerWidget {
  const _StatusRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(liveProvider.select((s) => s.languageA));
    final b = ref.watch(liveProvider.select((s) => s.languageB));
    return Row(
      children: [
        Expanded(
          child: Align(alignment: Alignment.centerLeft, child: SpeakButton(a)),
        ),
        const _StatusCapsule(),
        Expanded(
          child: Align(alignment: Alignment.centerRight, child: SpeakButton(b)),
        ),
      ],
    );
  }
}

/// 连接状态和计时。
class _StatusCapsule extends ConsumerWidget {
  const _StatusCapsule();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mine = ref.watch(liveProvider.select((s) => s.kind == SessionKind.meeting));
    final status = mine ? ref.watch(liveProvider.select((s) => s.status)) : LiveStatus.idle;
    final reconnecting = mine && ref.watch(liveProvider.select((s) => s.reconnecting));
    final elapsed = mine ? ref.watch(liveProvider.select((s) => s.elapsed)) : Duration.zero;
    final (label, color) = reconnecting
        ? ('重连中', AppColors.waiting)
        : switch (status) {
            LiveStatus.idle => ('未连接', AppColors.tick),
            LiveStatus.connecting => ('连接中…', AppColors.waiting),
            LiveStatus.listening => ('聆听中', AppColors.go),
            LiveStatus.paused => ('已暂停', AppColors.waiting),
            LiveStatus.stopping => ('处理中…', AppColors.waiting),
          };
    return GlassPanel(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink),
            ),
            const SizedBox(width: 12),
            Text(
              _formatElapsed(elapsed),
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.original,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 停止前确认一次，确认后进入会议记录。
Future<void> _confirmStop(BuildContext context, WidgetRef ref) async {
  final controller = ref.read(liveProvider.notifier);
  final confirmed = await showConfirmDialog(context, title: '结束本次会议？', message: '结束后不能接着录。只是想休息一下可以用暂停。', action: '结束');
  if (!confirmed) return;
  await controller.stop();
  if (!context.mounted) return;
  final live = ref.read(liveProvider);
  if (live.sentences.isNotEmpty) _openRecord(context, live.recordId!);
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.tooltip,
    required this.size,
    required this.color,
    this.onTap,
    required this.child,
  });

  final String tooltip;
  final double size;
  final Color color;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: color,
      shape: const CircleBorder(side: BorderSide(color: Color(0x80FFFFFF), width: 2)),
      elevation: 3,
      shadowColor: color.withValues(alpha: 0.5),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox.square(
          dimension: size,
          child: Center(child: child),
        ),
      ),
    ),
  );
}

/// 底部悬浮操作台：语言和显示选项、声纹、麦克风和录音按钮。
class _Dock extends ConsumerWidget {
  const _Dock();

  @override
  Widget build(BuildContext context, WidgetRef ref) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: GlassPanel(
        radius: BorderRadius.circular(32),
        opacity: 0.94,
        child: const Padding(
          padding: EdgeInsets.fromLTRB(14, 12, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_Options(), SizedBox(height: 10), _Levels(), SizedBox(height: 10), _Controls()],
          ),
        ),
      ),
    ),
  );
}

class _Levels extends ConsumerWidget {
  const _Levels();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Waveform(
    levels: ref.watch(liveProvider.select((s) => s.kind == SessionKind.meeting ? s.levels : const <double>[])),
    height: 20,
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.onTap, required this.icon, required this.label});

  final VoidCallback? onTap;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.chip,
    shape: const StadiumBorder(),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(11, 10, 13, 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: AppColors.accent),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Options extends ConsumerWidget {
  const _Options();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(liveProvider);
    final controller = ref.read(liveProvider.notifier);
    final resting = state.resting && _elsewhere(state) == null;
    final mine = state.kind == SessionKind.meeting;
    final background = ref.watch(backgroundProvider);

    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: _Pill(
              onTap: resting ? () => showLanguageSheet(context) : null,
              icon: Icons.translate_rounded,
              label: '${state.languageA} ⇄ ${state.languageB}',
            ),
          ),
        ),
        AppIconButton(
          key: const Key('knowledge_button'),
          tooltip: '知识库',
          icon: Icons.menu_book_rounded,
          onPressed: () =>
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const KnowledgePage())),
        ),
        AppIconButton(tooltip: '字号', icon: Icons.format_size_rounded, onPressed: controller.cycleFontSize),
        AppIconButton(
          key: const Key('translation_only_button'),
          tooltip: state.translationOnly ? '显示原文和译文' : '仅看译文',
          onPressed: controller.toggleTranslationOnly,
          color: state.translationOnly ? AppColors.accent : null,
          icon: state.translationOnly ? Icons.subtitles_off_rounded : Icons.subtitles_rounded,
        ),
        if (background.supportsPip && mine && state.status == LiveStatus.listening)
          AppIconButton(
            tooltip: '悬浮窗',
            onPressed: () => background.enterPip().ignore(),
            icon: Icons.picture_in_picture_alt_rounded,
          ),
        AppIconButton(tooltip: '更多', icon: Icons.more_horiz_rounded, onPressed: () => _showMore(context, ref)),
      ],
    );
  }

  /// 更多操作。选中后先关掉弹窗，再用 [context] 打开页面或下一个弹窗。
  Future<void> _showMore(BuildContext context, WidgetRef ref) async {
    final state = ref.read(liveProvider);
    final controller = ref.read(liveProvider.notifier);
    final resting = state.resting && _elsewhere(state) == null;
    final hasChat = resting && state.kind == SessionKind.meeting && state.sentences.isNotEmpty;
    final action = await showGlassSheet<VoidCallback>(context, (sheet) {
      Widget item(IconData icon, String label, VoidCallback action, {bool enabled = true}) =>
          SheetOption(icon: icon, label: label, onPressed: enabled ? () => Navigator.pop(sheet, action) : null);
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          children: [
            item(Icons.summarize_rounded, '本次会议记录', () => _openRecord(context, state.recordId!), enabled: hasChat),
            item(
              Icons.download_rounded,
              '导出聊天记录',
              () => showExportSheet(
                context,
                ref,
                title: '聊天记录',
                markdown: (_) => exportChat(state.sentences, date: DateTime.now()),
              ),
              enabled: hasChat,
            ),
            item(Icons.copy_rounded, '复制聊天记录', () => _copyChat(context, state.sentences), enabled: hasChat),
            item(Icons.add_rounded, '开始新会议', controller.clear, enabled: resting),
            item(
              Icons.cleaning_services_rounded,
              '清理缓存',
              () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CachePage())),
            ),
            item(Icons.settings_rounded, '设置', () => _openSettings(context)),
          ],
        ),
      );
    });
    if (context.mounted) action?.call();
  }
}

/// 录音按钮固定在正中，左边选麦克风，右边是停止。
class _Controls extends ConsumerWidget {
  const _Controls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final elsewhere = ref.watch(liveProvider.select(_elsewhere));
    final status = ref.watch(liveProvider.select((s) => s.kind == SessionKind.meeting ? s.status : LiveStatus.idle));
    final device = ref.watch(liveProvider.select((s) => s.device));
    final controller = ref.read(liveProvider.notifier);
    final busy = status == LiveStatus.connecting || status == LiveStatus.stopping;
    final session = status == LiveStatus.listening || status == LiveStatus.paused;
    final resting = elsewhere == null && (status == LiveStatus.idle || status == LiveStatus.paused);

    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: _Pill(
              onTap: resting ? () => showMicSheet(context, ref) : null,
              icon: Icons.mic_rounded,
              label: device?.label ?? '麦克风声音',
            ),
          ),
        ),
        const SizedBox(width: 8),
        _RoundButton(
          key: const Key('start_button'),
          tooltip: elsewhere != null
              ? '回到${elsewhere.label}'
              : switch (status) {
                  LiveStatus.listening => '暂停',
                  LiveStatus.paused => '继续',
                  _ => '开始',
                },
          size: 72,
          color: AppColors.accent,
          onTap: elsewhere != null
              ? () => _openFeature(context, elsewhere)
              : busy
              ? null
              : controller.toggle,
          child: busy
              ? const shad.CircularProgressIndicator(size: 26, strokeWidth: 2.5, color: Colors.white)
              : Icon(
                  elsewhere != null
                      ? Icons.arrow_forward_rounded
                      : status == LiveStatus.listening
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  size: 40,
                  color: Colors.white,
                ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: session
              ? Center(
                  child: _RoundButton(
                    key: const Key('stop_button'),
                    tooltip: '停止',
                    size: 52,
                    color: AppColors.stop,
                    onTap: () => _confirmStop(context, ref),
                    child: const Icon(Icons.stop_rounded, size: 28, color: Colors.white),
                  ),
                )
              : const SizedBox(),
        ),
      ],
    );
  }
}

class _Transcript extends ConsumerWidget {
  const _Transcript();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(liveProvider);
    // 操作台占住的高度
    final inset = MediaQuery.paddingOf(context).bottom;
    final mine = state.kind == SessionKind.meeting;
    final elsewhere = _elsewhere(state);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.error != null && state.errorKind == SessionKind.meeting)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
            decoration: BoxDecoration(color: AppColors.errorBackground, borderRadius: BorderRadius.circular(18)),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(state.error!, style: const TextStyle(color: AppColors.errorText)),
                  ),
                ),
                if (state.needsKey)
                  shad.OutlineButton(onPressed: () => _openSettings(context), child: const Text('去设置')),
              ],
            ),
          ),
        if (mine && state.notice != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
            child: Text(
              state.notice!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.hint, fontSize: 12),
            ),
          ),
        Expanded(
          child: elsewhere != null
              ? Padding(
                  padding: EdgeInsets.only(bottom: inset),
                  child: _Elsewhere(kind: elsewhere, paused: state.status == LiveStatus.paused),
                )
              : !mine || (state.sentences.isEmpty && state.current == null && state.held == null)
              ? Padding(
                  padding: EdgeInsets.only(bottom: inset),
                  child: const Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.graphic_eq_rounded, size: 48, color: AppColors.tick),
                          SizedBox(height: 12),
                          Text(
                            '原文 / 译文',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.hint, fontSize: 15, height: 1.8),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : TranscriptView(
                  sentences: state.sentences,
                  held: state.held,
                  current: state.current,
                  translationOnly: state.translationOnly,
                  fontSize: fontSizes[state.fontIndex],
                  bottomInset: inset,
                  onRename: (sentence) => renameSpeaker(
                    context,
                    ref,
                    sentence,
                    (name) => ref.read(liveProvider.notifier).renameSpeaker(sentence.speaker, name),
                  ),
                ),
        ),
      ],
    );
  }
}

/// 主页在别的功能录音时显示的内容。
class _Elsewhere extends StatelessWidget {
  const _Elsewhere({required this.kind, required this.paused});

  final SessionKind kind;
  final bool paused;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            kind == SessionKind.practice ? Icons.forum_rounded : Icons.phonelink_ring_rounded,
            size: 48,
            color: AppColors.accent,
          ),
          const SizedBox(height: 12),
          Text(
            '${kind.label}${paused ? '已暂停' : '进行中'}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink),
          ),
          const SizedBox(height: 6),
          const Text('结束后才能开始实时同传', style: TextStyle(color: AppColors.hint, fontSize: 13)),
          const SizedBox(height: 16),
          shad.PrimaryButton(onPressed: () => _openFeature(context, kind), child: Text('回到${kind.label}')),
        ],
      ),
    ),
  );
}
