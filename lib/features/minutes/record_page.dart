import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/export/export_sheet.dart';
import '../../core/llm/prompts.dart';
import '../../core/records/meeting_record.dart';
import '../../core/theme.dart';
import '../live/live_controller.dart';
import '../live/transcript_view.dart';
import '../phrases/phrases_controller.dart';
import '../records/records_controller.dart';
import '../records/records_page.dart';
import '../settings/settings_page.dart';
import 'markdown_view.dart';
import 'minutes_controller.dart';

const _minutesLanguages = {'zh': '🇨🇳 中文', 'ja': '🇯🇵 日语', 'en': '🇺🇸 英语'};

enum _Tab { transcript, minutes, phrases }

/// 会议记录：原文、AI 纪要和实用日语三个标签页。
class RecordPage extends ConsumerStatefulWidget {
  const RecordPage({super.key, required this.recordId});

  final String recordId;

  @override
  ConsumerState<RecordPage> createState() => _RecordPageState();
}

class _RecordPageState extends ConsumerState<RecordPage> {
  var _tab = _Tab.minutes;

  @override
  Widget build(BuildContext context) {
    final record = ref.watch(recordsProvider.select((all) => all.where((r) => r.id == widget.recordId).firstOrNull));
    return Scaffold(
      appBar: AppBar(
        title: const Text('会议记录', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: '关闭',
            onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _ListButton(
                    onTap: () => Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute<void>(builder: (_) => const RecordsPage()),
                      (route) => route.isFirst,
                    ),
                  ),
                  const Spacer(),
                  _Tabs(selected: _tab, onChanged: (value) => setState(() => _tab = value)),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  clipBehavior: Clip.antiAlias,
                  child: record == null
                      ? const Center(child: Text('这条记录已经删除', style: TextStyle(color: AppColors.hint)))
                      : switch (_tab) {
                          _Tab.transcript => _TranscriptTab(record),
                          _Tab.minutes => _MinutesTab(record),
                          _Tab.phrases => _PhrasesTab(record),
                        },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListButton extends StatelessWidget {
  const _ListButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => RaisedTile(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.menu_rounded, size: 20),
            SizedBox(width: 6),
            Text('记录列表', style: TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
      );
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.selected, required this.onChanged});

  final _Tab selected;
  final ValueChanged<_Tab> onChanged;

  Widget _item(_Tab tab, IconData icon, String label) {
    final active = tab == selected;
    return Material(
      key: Key('tab_${tab.name}'),
      color: active ? Colors.white : Colors.transparent,
      elevation: active ? 1.5 : 0,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => onChanged(tab),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: active ? AppColors.accent : AppColors.ink),
              if (active) ...[
                const SizedBox(width: 6),
                Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: AppColors.chip, borderRadius: BorderRadius.circular(13)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _item(_Tab.transcript, Icons.article_rounded, '原文'),
            _item(_Tab.minutes, Icons.auto_awesome_rounded, 'AI纪要'),
            _item(_Tab.phrases, Icons.school_rounded, '实用日语'),
          ],
        ),
      );
}

Widget _cardHeader(List<Widget> children) => Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 6, 8),
          child: SizedBox(height: 48, child: Row(children: children)),
        ),
        const Divider(height: 1, indent: 16, endIndent: 16, color: AppColors.line),
      ],
    );

Future<void> _copy(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制')));
}

class _TranscriptTab extends ConsumerWidget {
  const _TranscriptTab(this.record);

  final MeetingRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fontIndex = ref.watch(liveProvider.select((s) => s.fontIndex));
    final sentences = record.sentences;
    String chat() => exportChat(sentences, date: record.startedAt);

    return Column(
      children: [
        _cardHeader([
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  record.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  recordSubtitle(record),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.hint, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '导出聊天记录',
            onPressed: sentences.isEmpty
                ? null
                : () => showExportSheet(context, ref, title: '聊天记录', markdown: (_) => chat()),
            icon: const Icon(Icons.download_rounded),
          ),
          IconButton(
            tooltip: '复制聊天记录',
            onPressed: sentences.isEmpty ? null : () => _copy(context, chat()),
            icon: const Icon(Icons.copy_rounded),
          ),
        ]),
        Expanded(
          child: TranscriptView(
            sentences: sentences,
            held: null,
            current: null,
            translationOnly: false,
            fontSize: fontSizes[fontIndex],
          ),
        ),
      ],
    );
  }
}

class _MinutesTab extends ConsumerWidget {
  const _MinutesTab(this.record);

  final MeetingRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sentences = record.sentences;
    final state = ref.watch(minutesProvider);
    final controller = ref.read(minutesProvider.notifier);
    // 正在生成或刚出错的是这条记录时看实时状态，否则看已经保存的纪要
    final active = state.recordId == record.id;
    final generating = active && state.generating;
    final error = active ? state.error : null;
    final text = active && (state.generating || state.text.isNotEmpty) ? state.text : record.minutes;
    final language = active || record.minutes.isEmpty ? state.language : record.minutesLanguage;
    final ready = !generating && error == null && text.isNotEmpty;
    String markdown(bool withTranscript) =>
        exportMarkdown(text, sentences, includeTranscript: withTranscript, date: record.startedAt);
    void generate([String? to]) => controller.generate(record.id, sentences, language: to ?? language);

    return Column(
      children: [
        _cardHeader([
          const Icon(Icons.auto_awesome_rounded, color: AppColors.accent, size: 20),
          const SizedBox(width: 6),
          Expanded(
            child: Row(
              children: [
                const Flexible(
                  child: Text(
                    'AI会议纪要',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<String>(
                  tooltip: '纪要语言',
                  enabled: !generating,
                  onSelected: (to) {
                    if (to == language) return;
                    // 已经生成过就按新语言重新生成
                    text.isNotEmpty ? generate(to) : controller.setLanguage(to);
                  },
                  itemBuilder: (_) => [
                    for (final MapEntry(:key, :value) in _minutesLanguages.entries)
                      PopupMenuItem(value: key, child: Text(value)),
                  ],
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(8, 8, 2, 8),
                    decoration: BoxDecoration(color: AppColors.chip, borderRadius: BorderRadius.circular(10)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_minutesLanguages[language]!, style: const TextStyle(fontSize: 13)),
                        const Icon(Icons.chevron_right_rounded, size: 18),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (ready) ...[
            IconButton(
              tooltip: '导出纪要',
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  showExportSheet(context, ref, title: '会议纪要', markdown: markdown, offerTranscript: true),
              icon: const Icon(Icons.download_rounded),
            ),
            IconButton(
              tooltip: '复制纪要',
              visualDensity: VisualDensity.compact,
              onPressed: () => _copy(context, markdown(false)),
              icon: const Icon(Icons.copy_rounded),
            ),
          ],
        ]),
        Expanded(
          child: generating || error != null || text.isNotEmpty
              ? _Result(
                  text: text,
                  progress: '正在生成纪要…',
                  generating: generating,
                  error: error,
                  needsSettings: active && state.needsSettings,
                  onRegenerate: generate,
                  // 回到开始状态，让用户重新点生成
                  onSettingsClosed: () => controller.setLanguage(language),
                )
              : _Start(
                  icon: Icons.auto_awesome_rounded,
                  title: 'AI自动总结会议纪要',
                  action: '开始总结',
                  onStart: sentences.isEmpty ? null : generate,
                ),
        ),
      ],
    );
  }
}

class _PhrasesTab extends ConsumerWidget {
  const _PhrasesTab(this.record);

  final MeetingRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sentences = record.sentences;
    final hasJapanese = sentences.any((s) => s.language == 'ja' && s.original.isNotEmpty);
    final state = ref.watch(phrasesProvider);
    final controller = ref.read(phrasesProvider.notifier);
    final active = state.recordId == record.id;
    final generating = active && state.generating;
    final error = active ? state.error : null;
    final text = active && (state.generating || state.text.isNotEmpty) ? state.text : record.phrases;
    final ready = !generating && error == null && text.isNotEmpty;
    String markdown() => exportPhrases(text, date: record.startedAt);
    void generate() => controller.generate(record.id, sentences);

    return Column(
      children: [
        _cardHeader([
          const Icon(Icons.school_rounded, color: AppColors.accent, size: 20),
          const SizedBox(width: 6),
          const Expanded(child: Text('实用日语', style: TextStyle(fontWeight: FontWeight.w700))),
          if (ready) ...[
            IconButton(
              tooltip: '导出实用日语',
              onPressed: () => showExportSheet(context, ref, title: '实用日语', markdown: (_) => markdown()),
              icon: const Icon(Icons.download_rounded),
            ),
            IconButton(
              tooltip: '复制实用日语',
              onPressed: () => _copy(context, markdown()),
              icon: const Icon(Icons.copy_rounded),
            ),
          ],
        ]),
        Expanded(
          child: generating || error != null || text.isNotEmpty
              ? _Result(
                  text: text,
                  progress: '正在提取实用日语…',
                  generating: generating,
                  error: error,
                  needsSettings: active && state.needsSettings,
                  onRegenerate: generate,
                  onSettingsClosed: () => controller.setLanguage(state.language),
                )
              : _Start(
                  icon: Icons.school_rounded,
                  title: hasJapanese ? '从对话里提取实用日语' : '这条记录里没有日语对话',
                  action: '开始提取',
                  onStart: hasJapanese ? generate : null,
                ),
        ),
      ],
    );
  }
}

class _Start extends StatelessWidget {
  const _Start({required this.icon, required this.title, required this.action, required this.onStart});

  final IconData icon;
  final String title;
  final String action;
  final VoidCallback? onStart;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 72, color: AppColors.ink),
            const SizedBox(height: 24),
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 22),
            FilledButton(
              onPressed: onStart,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: Text(action, style: const TextStyle(fontSize: 16)),
            ),
          ],
        ),
      );
}

class _Result extends StatelessWidget {
  const _Result({
    required this.text,
    required this.progress,
    required this.generating,
    required this.error,
    required this.needsSettings,
    required this.onRegenerate,
    required this.onSettingsClosed,
  });

  final String text;
  final String progress;
  final bool generating;
  final String? error;
  final bool needsSettings;
  final VoidCallback onRegenerate;
  final VoidCallback onSettingsClosed;

  Future<void> _openSettings(BuildContext context) async {
    // 设置页打开期间本组件可能重建，先把回调取出来
    final closed = onSettingsClosed;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsPage()));
    closed();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null) ...[
              Text(error!, style: const TextStyle(color: AppColors.errorText)),
              if (needsSettings)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: () => _openSettings(context), child: const Text('去设置')),
                ),
              const SizedBox(height: 12),
            ],
            if (generating) ...[
              const LinearProgressIndicator(color: AppColors.accent),
              const SizedBox(height: 12),
              if (text.isEmpty) Text(progress, style: const TextStyle(color: AppColors.hint)),
            ],
            if (text.isNotEmpty) MarkdownView(text),
            if (!generating)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: onRegenerate,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('重新生成'),
                ),
              ),
          ],
        ),
      );
}
