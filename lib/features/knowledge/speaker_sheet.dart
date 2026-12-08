import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/knowledge/knowledge.dart';
import '../../core/soniox/soniox_transcript.dart';
import '../../core/theme.dart';

/// 给发言人改名。已勾选知识库里的人名可以直接点。
Future<void> renameSpeaker(BuildContext context, WidgetRef ref, Sentence sentence, ValueChanged<String> onName) async {
  final groups = await loadKnowledge(ref.read(knowledgeStoreProvider));
  if (!context.mounted) return;
  final people = {for (final e in enabledEntries(groups)) if (e.note.contains('人名')) e.term};
  final name = await showGlassSheet<String>(context, (_) => _SpeakerSheet(sentence, people));
  if (name != null) onName(name);
}

class _SpeakerSheet extends StatefulWidget {
  const _SpeakerSheet(this.sentence, this.people);

  final Sentence sentence;
  final Set<String> people;

  @override
  State<_SpeakerSheet> createState() => _SpeakerSheetState();
}

class _SpeakerSheetState extends State<_SpeakerSheet> {
  late final _name = TextEditingController(text: widget.sentence.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done(String name) => Navigator.pop(context, name.trim());

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      // 让开键盘
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('发言人 ${widget.sentence.speaker} 是谁', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          if (widget.people.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final person in widget.people)
                  shad.OutlineButton(onPressed: () => _done(person), child: Text(person)),
              ],
            ),
            const SizedBox(height: 12),
          ],
          shad.TextField(
            key: const Key('speaker_name_field'),
            controller: _name,
            placeholder: const Text('输入姓名，留空恢复编号'),
            onSubmitted: _done,
          ),
          const SizedBox(height: 12),
          shad.PrimaryButton(alignment: Alignment.center, onPressed: () => _done(_name.text), child: const Text('确定')),
        ],
      ),
    ),
  );
}
