import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/audio/player.dart';
import '../../core/export/export_sheet.dart';
import '../../core/llm/prompts.dart';
import '../../core/records/meeting_record.dart';
import '../../core/theme.dart';
import '../live/live_controller.dart';
import '../live/transcript_view.dart';
import '../knowledge/knowledge_page.dart';
import '../knowledge/speaker_sheet.dart';
import '../phrases/phrases_controller.dart';
import '../practice/review_controller.dart';
import '../records/playback_controller.dart';
import '../records/records_controller.dart';
import '../records/records_page.dart';
import '../settings/settings_page.dart';
import '../study/study_page.dart';
import '../vocabulary/vocabulary_controller.dart';
import 'markdown_view.dart';
import 'minutes_controller.dart';

const _minutesLanguages = {'zh': '🇨🇳 中文', 'ja': '🇯🇵 日语', 'en': '🇺🇸 英语'};

/// 批改只在对话练习的记录里出现，所以排在最后。
enum _Tab { transcript, minutes, phrases, review }

/// 会议记录：原文、AI 纪要和实用日语三个标签页；对话练习多一个批改页。
class RecordPage extends ConsumerStatefulWidget {
  const RecordPage({super.key, required this.recordId, this.showReview = false});

  final String recordId;

  /// 打开时直接看批改。
  final bool showReview;

  @override
  ConsumerState<RecordPage> createState() => _RecordPageState();
}

class _RecordPageState extends ConsumerState<RecordPage> {
  _Tab? _chosen;
  late final Player _player;

  @override
  void initState() {
    super.initState();
    _player = ref.read(playerProvider);
  }

  @override
  void dispose() {
    // 离开页面就不再回放
    _player.stop().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final record = ref.watch(recordsProvider.select((all) => all.where((r) => r.id == widget.recordId).firstOrNull));
    final practice = record?.practice ?? widget.showReview;
    final tab = _chosen ?? (practice ? _Tab.review : _Tab.minutes);
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('会议记录', style: TextStyle(fontWeight: FontWeight.w800)),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: AppIconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
                icon: Icons.close_rounded,
              ),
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
                    _Tabs(selected: tab, practice: practice, onChanged: (value) => setState(() => _chosen = value)),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: GlassPanel(
                    opacity: 0.78,
                    child: record == null
                        ? const Center(
                            child: Text('这条记录已经删除', style: TextStyle(color: AppColors.hint)),
                          )
                        : switch (tab) {
                            _Tab.transcript => _TranscriptTab(record),
                            _Tab.minutes => _MinutesTab(record),
                            _Tab.phrases => _StudyTab(record),
                            _Tab.review => _ReviewTab(record),
                          },
                  ),
                ),
              ],
            ),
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
  Widget build(BuildContext context) =>
      shad.OutlineButton(onPressed: onTap, leading: const Icon(Icons.menu_rounded), child: const Text('记录列表'));
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.selected, required this.practice, required this.onChanged});

  final _Tab selected;
  final bool practice;
  final ValueChanged<_Tab> onChanged;

  shad.TabItem _item(_Tab tab, IconData icon, String label) {
    final active = tab == selected;
    return shad.TabItem(
      child: Row(
        key: Key('tab_${tab.name}'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20, color: active ? AppColors.accent : AppColors.ink),
          if (active) ...[const SizedBox(width: 6), Text(label)],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => shad.Tabs(
    index: selected.index,
    onChanged: (i) => onChanged(_Tab.values[i]),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    children: [
      _item(_Tab.transcript, Icons.article_rounded, '原文'),
      _item(_Tab.minutes, Icons.summarize_rounded, 'AI纪要'),
      _item(_Tab.phrases, Icons.school_rounded, '实用日语'),
      if (practice) _item(_Tab.review, Icons.spellcheck_rounded, '批改'),
    ],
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
  if (context.mounted) showMessage(context, '已复制');
}

class _TranscriptTab extends ConsumerWidget {
  const _TranscriptTab(this.record);

  final MeetingRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fontIndex = ref.watch(liveProvider.select((s) => s.fontIndex));
    final sentences = record.sentences;
    String chat() => exportChat(sentences, date: record.startedAt);
    final playback = ref.watch(playbackProvider);
    final mine = playback.recordId == record.id;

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
          AppIconButton(
            tooltip: '字幕学习',
            onPressed: sentences.isEmpty
                ? null
                : () => Navigator.of(
                    context,
                  ).push(MaterialPageRoute<void>(builder: (_) => StudyPage(recordId: record.id))),
            icon: Icons.closed_caption_rounded,
          ),
          AppIconButton(
            tooltip: '导出聊天记录',
            onPressed: sentences.isEmpty
                ? null
                : () => showExportSheet(context, ref, title: '聊天记录', markdown: (_) => chat()),
            icon: Icons.download_rounded,
          ),
        ]),
        if (mine && playback.message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(playback.message!, style: const TextStyle(color: AppColors.errorText, fontSize: 12)),
          ),
        Expanded(
          child: TranscriptView(
            sentences: sentences,
            held: null,
            current: null,
            translationOnly: false,
            fontSize: fontSizes[fontIndex],
            playing: mine ? playback.index : null,
            onPlay: (index) => ref.read(playbackProvider.notifier).toggle(record, index),
            onCopy: (text) => _copy(context, text),
            onRename: (sentence) => renameSpeaker(context, ref, sentence, (name) {
              // 还是屏幕上这场会议时要走 live，否则它下次保存会把名字盖掉
              final live = ref.read(liveProvider);
              live.recordId == record.id
                  ? ref.read(liveProvider.notifier).renameSpeaker(sentence.speaker, name)
                  : ref.read(recordsProvider.notifier).renameSpeaker(record.id, sentence.speaker, name).ignore();
            }),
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
          const Icon(Icons.summarize_rounded, color: AppColors.accent, size: 20),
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
                Tooltip(
                  message: '纪要语言',
                  child: shad.Select<String>(
                    value: language,
                    adaptiveOverlay: false,
                    constraints: const BoxConstraints(minWidth: 118),
                    // 弹出列表比按钮宽，选项不折行
                    popupConstraints: const BoxConstraints(minWidth: 168, maxWidth: 168, maxHeight: 240),
                    overlayConfiguration: const shad.PopoverConfiguration(alignment: Alignment.topCenter),
                    onChanged: generating
                        ? null
                        : (to) {
                            if (to == null || to == language) return;
                            // 已经生成过就按新语言重新生成
                            text.isNotEmpty ? generate(to) : controller.setLanguage(to);
                          },
                    itemBuilder: (_, code) => Text(_minutesLanguages[code]!, style: const TextStyle(fontSize: 13)),
                    popup: (_) => shad.SelectPopup<String>(
                      items: shad.SelectItemList(
                        children: [
                          for (final MapEntry(:key, :value) in _minutesLanguages.entries)
                            shad.SelectItemButton(value: key, child: Text(value)),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (ready) ...[
            AppIconButton(
              tooltip: '导出纪要',
              onPressed: () => showExportSheet(context, ref, title: '会议纪要', markdown: markdown, offerTranscript: true),
              icon: Icons.download_rounded,
            ),
            AppIconButton(tooltip: '复制纪要', onPressed: () => _copy(context, markdown(false)), icon: Icons.copy_rounded),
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
                  icon: Icons.summarize_rounded,
                  title: 'AI自动总结会议纪要',
                  action: '开始总结',
                  onStart: sentences.isEmpty ? null : generate,
                ),
        ),
      ],
    );
  }
}

/// 学习内容：表达讲解和难点词汇两个版本。
class _StudyTab extends StatefulWidget {
  const _StudyTab(this.record);

  final MeetingRecord record;

  @override
  State<_StudyTab> createState() => _StudyTabState();
}

class _StudyTabState extends State<_StudyTab> {
  var _index = 0;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        child: shad.Tabs(
          expand: true,
          index: _index,
          onChanged: (i) => setState(() => _index = i),
          children: const [
            shad.TabItem(child: Text('表达讲解')),
            shad.TabItem(child: Text('难点词汇')),
          ],
        ),
      ),
      Expanded(child: _index == 0 ? _PhrasesTab(widget.record) : _VocabularyTab(widget.record)),
    ],
  );
}

class _VocabularyTab extends ConsumerWidget {
  const _VocabularyTab(this.record);

  final MeetingRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sentences = record.sentences;
    final hasJapanese = sentences.any((s) => s.language == 'ja' && s.original.isNotEmpty);
    final state = ref.watch(vocabularyProvider);
    final controller = ref.read(vocabularyProvider.notifier);
    final active = state.recordId == record.id;
    final generating = active && state.generating;
    final error = active ? state.error : null;
    final text = active && (state.generating || state.text.isNotEmpty) ? state.text : record.vocabulary;
    final ready = !generating && error == null && text.isNotEmpty;
    String markdown() => exportVocabulary(text, date: record.startedAt);
    void generate() => controller.generate(record.id, sentences);

    return Column(
      children: [
        _cardHeader([
          const Icon(Icons.abc_rounded, color: AppColors.accent, size: 24),
          const SizedBox(width: 6),
          const Expanded(
            child: Text('难点词汇', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          if (ready) ...[
            AppIconButton(
              tooltip: '存入知识库',
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => KnowledgePage(material: text))),
              icon: Icons.library_add_rounded,
            ),
            AppIconButton(
              tooltip: '导出难点词汇',
              onPressed: () => showExportSheet(context, ref, title: '难点词汇', markdown: (_) => markdown()),
              icon: Icons.download_rounded,
            ),
            AppIconButton(tooltip: '复制难点词汇', onPressed: () => _copy(context, markdown()), icon: Icons.copy_rounded),
          ],
        ]),
        Expanded(
          child: generating || error != null || text.isNotEmpty
              ? _Result(
                  text: text,
                  progress: '正在整理难点词汇…',
                  generating: generating,
                  error: error,
                  needsSettings: active && state.needsSettings,
                  onRegenerate: generate,
                  onSettingsClosed: () => controller.setLanguage(state.language),
                )
              : _Start(
                  icon: Icons.abc_rounded,
                  title: hasJapanese ? '整理难点词汇和搭配' : '这条记录里没有日语对话',
                  action: '开始整理',
                  onStart: hasJapanese ? generate : null,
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
    // 一批装满了，说明可能还有没列出来的
    final exhausted = active && state.exhausted;
    final canContinue = !exhausted && phraseTitles(text).length >= phrasesPerBatch;

    return Column(
      children: [
        _cardHeader([
          const Icon(Icons.school_rounded, color: AppColors.accent, size: 20),
          const SizedBox(width: 6),
          const Expanded(
            child: Text('实用日语', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          if (ready) ...[
            AppIconButton(
              tooltip: '导出实用日语',
              onPressed: () => showExportSheet(context, ref, title: '实用日语', markdown: (_) => markdown()),
              icon: Icons.download_rounded,
            ),
            AppIconButton(tooltip: '复制实用日语', onPressed: () => _copy(context, markdown()), icon: Icons.copy_rounded),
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
                  note: exhausted ? '没有更多可以提取的表达了' : null,
                  onMore: canContinue ? () => controller.more(record.id, sentences, text) : null,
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

class _ReviewTab extends ConsumerWidget {
  const _ReviewTab(this.record);

  final MeetingRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sentences = record.sentences;
    final state = ref.watch(reviewProvider);
    final controller = ref.read(reviewProvider.notifier);
    final active = state.recordId == record.id;
    final generating = active && state.generating;
    final error = active ? state.error : null;
    final text = active && (state.generating || state.text.isNotEmpty) ? state.text : record.review;
    final ready = !generating && error == null && text.isNotEmpty;
    String markdown() => exportReview(text, date: record.startedAt);
    void generate() => controller.generate(record.id, sentences);

    return Column(
      children: [
        _cardHeader([
          const Icon(Icons.spellcheck_rounded, color: AppColors.accent, size: 20),
          const SizedBox(width: 6),
          const Expanded(
            child: Text('对话批改', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          if (ready) ...[
            AppIconButton(
              tooltip: '导出批改',
              onPressed: () => showExportSheet(context, ref, title: '对话批改', markdown: (_) => markdown()),
              icon: Icons.download_rounded,
            ),
            AppIconButton(tooltip: '复制批改', onPressed: () => _copy(context, markdown()), icon: Icons.copy_rounded),
          ],
        ]),
        Expanded(
          child: generating || error != null || text.isNotEmpty
              ? _Result(
                  text: text,
                  progress: '正在批改对话…',
                  generating: generating,
                  error: error,
                  needsSettings: active && state.needsSettings,
                  onRegenerate: generate,
                  onSettingsClosed: () => controller.setLanguage(state.language),
                )
              : _Start(
                  icon: Icons.spellcheck_rounded,
                  title: '让 AI 批改这段对话',
                  action: '开始批改',
                  onStart: sentences.isEmpty ? null : generate,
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
        Container(
          width: 108,
          height: 108,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: AppColors.backdrop),
          ),
          child: Icon(icon, size: 52, color: AppColors.accent),
        ),
        const SizedBox(height: 24),
        Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        const SizedBox(height: 22),
        shad.PrimaryButton(
          onPressed: onStart,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4), child: Text(action)),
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
    this.note,
    this.onMore,
  });

  final String? note;

  /// 非空时底部显示「继续提取」。
  final VoidCallback? onMore;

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
              child: shad.OutlineButton(onPressed: () => _openSettings(context), child: const Text('去设置')),
            ),
          const SizedBox(height: 12),
        ],
        if (generating) ...[
          const shad.LinearProgressIndicator(),
          const SizedBox(height: 12),
          if (text.isEmpty) Text(progress, style: const TextStyle(color: AppColors.hint)),
        ],
        if (text.isNotEmpty) MarkdownView(text),
        if (note != null) Text(note!, style: const TextStyle(color: AppColors.hint)),
        if (!generating)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                if (onMore != null)
                  shad.PrimaryButton(
                    onPressed: onMore,
                    leading: const Icon(Icons.add_rounded),
                    child: const Text('继续提取'),
                  ),
                shad.OutlineButton(
                  onPressed: onRegenerate,
                  leading: const Icon(Icons.refresh_rounded),
                  child: const Text('重新生成'),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
