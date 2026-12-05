import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/export/export_sheet.dart';
import '../../core/llm/prompts.dart';
import '../../core/platform/background.dart';
import '../../core/soniox/soniox_protocol.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../../core/theme.dart';
import '../minutes/record_page.dart';
import '../records/records_page.dart';
import '../settings/settings_page.dart';
import 'live_controller.dart';
import 'live_sheets.dart';
import 'transcript_view.dart';
import 'waveform.dart';

/// 实时同传主界面。
class LivePage extends ConsumerWidget {
  const LivePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: const [
              _Header(),
              SizedBox(height: 16),
              _Controls(),
              SizedBox(height: 16),
              Expanded(child: _TranscriptCard()),
            ],
          ),
        ),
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

void _openRecords(BuildContext context) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RecordsPage()));
}

void _showMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

Future<void> _copyChat(BuildContext context, List<Sentence> sentences) async {
  await Clipboard.setData(ClipboardData(text: exportChat(sentences, date: DateTime.now())));
  if (context.mounted) _showMessage(context, '已复制');
}

String _formatElapsed(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

class _Header extends ConsumerWidget {
  const _Header();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final elapsed = ref.watch(liveProvider.select((s) => s.elapsed));
    final levels = ref.watch(liveProvider.select((s) => s.levels));
    return Row(
      children: [
        const Text('Kotoba-AI', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: AppColors.ink)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            children: [
              Text(
                _formatElapsed(elapsed),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 4),
              Waveform(levels: levels, height: 22),
            ],
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          key: const Key('history_button'),
          tooltip: '记录列表',
          visualDensity: VisualDensity.compact,
          onPressed: () => _openRecords(context),
          icon: const Icon(Icons.history_rounded, color: AppColors.ink),
        ),
        IconButton(
          key: const Key('settings_button'),
          visualDensity: VisualDensity.compact,
          tooltip: '设置',
          onPressed: () => _openSettings(context),
          icon: const Icon(Icons.settings_rounded, color: AppColors.ink),
        ),
      ],
    );
  }
}

/// 停止前确认一次，确认后进入会议记录。
Future<void> _confirmStop(BuildContext context, WidgetRef ref) async {
  final controller = ref.read(liveProvider.notifier);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('结束本次会议？'),
      content: const Text('结束后不能接着录。只是想休息一下可以用暂停。'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('结束')),
      ],
    ),
  );
  if (confirmed != true) return;
  await controller.stop();
  if (!context.mounted) return;
  final live = ref.read(liveProvider);
  if (live.sentences.isNotEmpty) _openRecord(context, live.recordId!);
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({super.key, required this.tooltip, required this.onTap, required this.child});

  final String tooltip;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: RaisedTile(
          onTap: onTap,
          padding: EdgeInsets.zero,
          child: SizedBox.square(dimension: 60, child: Center(child: child)),
        ),
      );
}

class _Controls extends ConsumerWidget {
  const _Controls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(liveProvider.select((s) => s.status));
    final reconnecting = ref.watch(liveProvider.select((s) => s.reconnecting));
    final device = ref.watch(liveProvider.select((s) => s.device));
    final level = ref.watch(liveProvider.select((s) => s.levels.isEmpty ? 0.0 : s.levels.last));
    final controller = ref.read(liveProvider.notifier);
    final busy = status == LiveStatus.connecting || status == LiveStatus.stopping;
    final session = status == LiveStatus.listening || status == LiveStatus.paused;
    final resting = status == LiveStatus.idle || status == LiveStatus.paused;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: session ? 112 : 142,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RaisedTile(
                onTap: resting ? () => showMicSheet(context, ref) : null,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        device?.label ?? '麦克风声音',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded, size: 18),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              LevelBar(level: level),
            ],
          ),
        ),
        const SizedBox(width: 10),
        _ControlButton(
          key: const Key('start_button'),
          tooltip: switch (status) {
            LiveStatus.listening => '暂停',
            LiveStatus.paused => '继续',
            _ => '开始',
          },
          onTap: busy ? null : controller.toggle,
          child: busy
              ? const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
              : status == LiveStatus.listening
                  ? const Icon(Icons.pause_rounded, size: 34, color: AppColors.ink)
                  : const Icon(Icons.play_arrow_rounded, size: 38, color: AppColors.go),
        ),
        if (session) ...[
          const SizedBox(width: 8),
          _ControlButton(
            key: const Key('stop_button'),
            tooltip: '停止',
            onTap: () => _confirmStop(context, ref),
            child: const Icon(Icons.stop_rounded, size: 34, color: AppColors.accent),
          ),
        ],
        const SizedBox(width: 8),
        Expanded(
          child: Align(alignment: Alignment.centerRight, child: _StatusPill(status: status, reconnecting: reconnecting)),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status, required this.reconnecting});

  final LiveStatus status;
  final bool reconnecting;

  @override
  Widget build(BuildContext context) {
    final (label, color) = reconnecting
        ? ('重连中', Colors.amber)
        : switch (status) {
            LiveStatus.idle => ('未连接', Colors.white54),
            LiveStatus.connecting => ('连接中…', Colors.amber),
            LiveStatus.listening => ('聆听中', AppColors.go),
            LiveStatus.paused => ('已暂停', Colors.amber),
            LiveStatus.stopping => ('处理中…', Colors.amber),
          };
    final texts = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
        ),
        Text('实时同传', maxLines: 1, overflow: TextOverflow.clip, style: TextStyle(color: color, fontSize: 11)),
      ],
    );
    return LayoutBuilder(
      builder: (_, constraints) {
        // 暂停和停止两个按钮都在时位置变窄，只留文字
        final wide = constraints.maxWidth >= 120;
        return Container(
          height: 60,
          padding: wide ? const EdgeInsets.fromLTRB(5, 4, 14, 4) : const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(wide ? 30 : 16)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (wide) ...[
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: color == Colors.white54 ? AppColors.line : color, width: 3),
                  ),
                  child: const Icon(Icons.translate_rounded, color: AppColors.ink),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(child: texts),
            ],
          ),
        );
      },
    );
  }
}

class _TranscriptCard extends ConsumerWidget {
  const _TranscriptCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(liveProvider);
    final controller = ref.read(liveProvider.notifier);
    final resting = state.resting;
    final background = ref.watch(backgroundProvider);

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Material(
                      color: AppColors.chip,
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: resting ? () => showLanguageSheet(context) : null,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  '${state.languageA} ⇄ ${state.languageB}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.chevron_right_rounded, size: 20),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '字号',
                  onPressed: controller.cycleFontSize,
                  icon: const Icon(Icons.format_size_rounded),
                ),
                IconButton(
                  key: const Key('translation_only_button'),
                  visualDensity: VisualDensity.compact,
                  tooltip: state.translationOnly ? '显示原文和译文' : '仅看译文',
                  onPressed: controller.toggleTranslationOnly,
                  color: state.translationOnly ? AppColors.accent : null,
                  icon: Icon(state.translationOnly ? Icons.subtitles_off_rounded : Icons.subtitles_rounded),
                ),
                if (background.supportsPip && state.status == LiveStatus.listening)
                  IconButton(
                    tooltip: '悬浮窗',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => background.enterPip().ignore(),
                    icon: const Icon(Icons.picture_in_picture_alt_rounded),
                  ),
                PopupMenuButton<VoidCallback>(
                  icon: const Icon(Icons.more_horiz_rounded),
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: () => _openRecord(context, state.recordId!),
                      enabled: resting && state.sentences.isNotEmpty,
                      child: const Text('本次会议记录'),
                    ),
                    PopupMenuItem(
                      value: () => showExportSheet(
                        context,
                        ref,
                        title: '聊天记录',
                        markdown: (_) => exportChat(state.sentences, date: DateTime.now()),
                      ),
                      enabled: resting && state.sentences.isNotEmpty,
                      child: const Text('导出聊天记录'),
                    ),
                    PopupMenuItem(
                      value: () => _copyChat(context, state.sentences),
                      enabled: resting && state.sentences.isNotEmpty,
                      child: const Text('复制聊天记录'),
                    ),
                    PopupMenuItem(value: controller.clear, enabled: resting, child: const Text('开始新会议')),
                    PopupMenuItem(value: () => _openSettings(context), child: const Text('设置')),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1, indent: 14, endIndent: 14, color: AppColors.line),
          if (state.error != null)
            Container(
              margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
              decoration: BoxDecoration(color: AppColors.errorBackground, borderRadius: BorderRadius.circular(10)),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(state.error!, style: const TextStyle(color: AppColors.errorText)),
                    ),
                  ),
                  if (state.needsKey) TextButton(onPressed: () => _openSettings(context), child: const Text('去设置')),
                ],
              ),
            ),
          if (state.notice != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
              child: Text(
                state.notice!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.hint, fontSize: 12),
              ),
            ),
          Expanded(
            child: state.sentences.isEmpty && state.current == null && state.held == null
                ? const Padding(
                    padding: EdgeInsets.all(18),
                    child: Text(
                      '原文 / 译文\n当前模型：$sonioxModel',
                      style: TextStyle(color: AppColors.hint, fontSize: 17, height: 1.8),
                    ),
                  )
                : TranscriptView(
                    sentences: state.sentences,
                    held: state.held,
                    current: state.current,
                    translationOnly: state.translationOnly,
                    fontSize: fontSizes[state.fontIndex],
                  ),
          ),
        ],
      ),
    );
  }
}
