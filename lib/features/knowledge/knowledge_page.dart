import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/knowledge/knowledge.dart';
import '../../core/llm/llm_client.dart';
import '../../core/llm/prompts.dart';
import '../../core/settings/settings_store.dart';
import '../../core/theme.dart';
import '../records/records_controller.dart';

/// 知识库的词组列表：开关决定开会时用哪些。
/// [material] 非空时，打开某个词组会带上这份资料等待提取。
class KnowledgePage extends ConsumerStatefulWidget {
  const KnowledgePage({super.key, this.material = ''});

  final String material;

  @override
  ConsumerState<KnowledgePage> createState() => _KnowledgePageState();
}

class _KnowledgePageState extends ConsumerState<KnowledgePage> {
  /// null 表示还没读到；读失败时不允许修改，免得覆盖掉原有内容。
  List<KnowledgeGroup>? _groups;
  var _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final groups = await ref.read(knowledgeStoreProvider).load();
      if (mounted) setState(() => _groups = groups);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _save(List<KnowledgeGroup> groups) async {
    setState(() => _groups = groups);
    try {
      await ref.read(knowledgeStoreProvider).save(groups);
    } catch (_) {
      if (mounted) showMessage(context, '保存失败');
    }
  }

  Future<void> _edit(KnowledgeGroup group) async {
    final result = await Navigator.of(context).push(
      MaterialPageRoute<({KnowledgeGroup? group})>(
        builder: (_) => _GroupPage(group, material: widget.material),
      ),
    );
    if (result == null || !mounted) return;
    final saved = result.group;
    final groups = _groups!;
    final exists = groups.any((g) => g.id == group.id);
    await _save([
      for (final g in groups)
        if (g.id != group.id) g else ?saved,
      if (!exists) ?saved,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('知识库', style: TextStyle(fontWeight: FontWeight.w800))),
        body: _failed
            ? const Center(child: Text('知识库读取失败', style: TextStyle(color: AppColors.errorText)))
            : groups == null
            ? const Center(child: shad.CircularProgressIndicator(size: 28))
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
                    child: Text(
                      '打开开关的词组会用于语音识别和翻译。会议中改动后，暂停再继续才对识别生效。',
                      style: TextStyle(color: AppColors.hint, fontSize: 12),
                    ),
                  ),
                  for (final group in groups)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: GlassPanel(
                        opacity: 0.8,
                        child: ListTile(
                          title: Text(group.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('${group.entries.length} 条'),
                          onTap: () => _edit(group),
                          trailing: shad.Switch(
                            value: group.enabled,
                            onChanged: (value) => _save([
                              for (final g in groups) g.id == group.id ? g.copyWith(enabled: value) : g,
                            ]),
                          ),
                        ),
                      ),
                    ),
                  shad.PrimaryButton(
                    alignment: Alignment.center,
                    leading: const Icon(Icons.add_rounded),
                    onPressed: () => _edit(
                      KnowledgeGroup(id: '${DateTime.now().microsecondsSinceEpoch}', name: '', enabled: true),
                    ),
                    child: const Text('新建词组'),
                  ),
                ],
              ),
      ),
    );
  }
}

/// 编辑一个词组。返回 null 表示没改，group 为 null 表示删除。
class _GroupPage extends ConsumerStatefulWidget {
  const _GroupPage(this.group, {required this.material});

  final KnowledgeGroup group;
  final String material;

  @override
  ConsumerState<_GroupPage> createState() => _GroupPageState();
}

class _GroupPageState extends ConsumerState<_GroupPage> {
  late final _name = TextEditingController(text: widget.group.name);
  late final _entries = TextEditingController(text: formatEntries(widget.group.entries));
  late final _material = TextEditingController(text: widget.material);
  var _extracting = false;

  @override
  void dispose() {
    _name.dispose();
    _entries.dispose();
    _material.dispose();
    super.dispose();
  }

  Future<void> _pickRecord() async {
    final records = ref.read(recordsProvider);
    final text = await showGlassSheet<String>(
      context,
      (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          children: [
            if (records.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('还没有会议记录')),
            for (final record in records)
              SheetOption(
                label: record.title,
                onPressed: () => Navigator.pop(sheet, record.sentences.map((s) => s.original).join('\n')),
              ),
          ],
        ),
      ),
    );
    if (text != null && mounted) _material.text = text;
  }

  /// 提取结果接在词条后面，用户删改后再保存。
  Future<void> _extract() async {
    final material = _material.text.trim();
    if (material.isEmpty) return;
    setState(() => _extracting = true);
    String? message;
    try {
      final settings = await ref.read(settingsStoreProvider).load();
      if (!settings.llmReady) {
        message = '还没有填写大模型接口';
      } else {
        final reply = await ref.read(llmClientProvider).stream(settings, termsRequest(settings, material)).join();
        if (!mounted) return;
        final before = parseEntries(_entries.text);
        final merged = parseEntries('${_entries.text}\n$reply');
        _entries.text = formatEntries(merged);
        message = '新增 ${merged.length - before.length} 条，检查后保存';
      }
    } catch (e) {
      message = e is LlmException ? e.message : '提取失败';
    }
    if (!mounted) return;
    setState(() => _extracting = false);
    showMessage(context, message);
  }

  void _save() {
    final name = _name.text.trim();
    Navigator.pop(context, (
      group: widget.group.copyWith(name: name.isEmpty ? '未命名' : name, entries: parseEntries(_entries.text)),
    ));
  }

  Future<void> _delete() async {
    final confirmed = await showConfirmDialog(context, title: '删除这个词组？', message: '删除后不能恢复。', action: '删除');
    if (confirmed && mounted) Navigator.pop(context, (group: null));
  }

  @override
  Widget build(BuildContext context) => AppBackground(
    child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('编辑词组', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [AppIconButton(tooltip: '删除词组', icon: Icons.delete_outline_rounded, onPressed: _delete)],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        children: [
          shad.TextField(key: const Key('group_name_field'), controller: _name, placeholder: const Text('词组名称')),
          const SizedBox(height: 12),
          const Text('词条：一行一条，原词|读音或备注|固定译法（后两项可省略，人名在备注里写“人名”）'),
          const SizedBox(height: 6),
          shad.TextField(
            key: const Key('group_entries_field'),
            controller: _entries,
            minLines: 6,
            maxLines: 14,
            autocorrect: false,
            placeholder: const Text('田中|人名 たなか\n見積もり||报价'),
          ),
          const SizedBox(height: 16),
          const Text('让大模型从资料里提取（粘贴议程、资料，或选一场会议记录）'),
          const SizedBox(height: 6),
          shad.TextField(key: const Key('material_field'), controller: _material, minLines: 3, maxLines: 8),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              shad.OutlineButton(onPressed: _pickRecord, child: const Text('选会议记录')),
              shad.OutlineButton(
                onPressed: _extracting ? null : _extract,
                child: Text(_extracting ? '正在提取…' : '提取词条'),
              ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: shad.PrimaryButton(alignment: Alignment.center, onPressed: _save, child: const Text('保存')),
        ),
      ),
    ),
  );
}
