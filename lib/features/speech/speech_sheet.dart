import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/speech/speech_prefs.dart';
import '../../core/theme.dart';
import '../live/live_controller.dart';
import 'speech_controller.dart';
import 'voice_clone_page.dart';

/// 试听和声音克隆示例用的句子。
const sampleSentences = {
  'zh': '你好，很高兴认识你。今天的会议现在开始。',
  'ja': 'こんにちは、お会いできてうれしいです。それでは会議を始めます。',
  'en': 'Hello, nice to meet you. Let us start today\'s meeting.',
};

String sampleSentence(String language) => sampleSentences[language] ?? sampleSentences['en']!;

const _delays = [0, 1, 2];

/// 某种译文语言的播报开关，点开是它的设置。
class SpeakButton extends ConsumerWidget {
  const SpeakButton(this.language, {super.key});

  final String language;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(speechProvider.select((s) => s.prefs.of(language).enabled));
    final name = languages[language] ?? language;
    return Tooltip(
      message: '$name播报',
      child: GlassPanel(
        opacity: on ? 0.95 : 0.6,
        child: InkWell(
          key: Key('speak_$language'),
          onTap: () => showSpeechSheet(context, language),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                  size: 17,
                  color: on ? AppColors.accent : AppColors.hint,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: on ? AppColors.ink : AppColors.hint,
                    ),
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

Future<void> showSpeechSheet(BuildContext context, String language) =>
    showGlassSheet<void>(context, (_) => _SpeechSheet(language), tall: true);

class _SpeechSheet extends ConsumerWidget {
  const _SpeechSheet(this.language);

  final String language;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(speechProvider.notifier);
    final confirmed = await showConfirmDialog(
      context,
      title: '删除我的声音？',
      message: '删除后需要重新录音才能再次使用。',
      action: '删除',
      destructive: true,
    );
    if (confirmed) await controller.deleteClone();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speech = ref.watch(speechProvider);
    final controller = ref.read(speechProvider.notifier);
    final prefs = speech.prefs.of(language);
    final clone = speech.prefs.cloneId;
    final name = languages[language] ?? language;
    final voices = {if (clone.isNotEmpty) clone: '我的声音', ...builtInVoices};
    Widget voiceName(String id) => Text(voices[id] ?? id);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('$name播报', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 14),
            _SwitchRow(
              title: '开始播报',
              hint: '只朗读翻译成$name的内容',
              switchKey: const Key('speak_switch'),
              value: prefs.enabled,
              onChanged: (on) => controller.setLanguage(language, (v) => v.copyWith(enabled: on)),
            ),
            const SizedBox(height: 16),
            const _Label('选择音色'),
            shad.Select<String>(
              value: prefs.voice,
              // 手机上也在原地展开
              adaptiveOverlay: false,
              popupConstraints: const BoxConstraints(maxHeight: 280),
              onChanged: (voice) {
                if (voice != null) controller.setLanguage(language, (v) => v.copyWith(voice: voice));
              },
              itemBuilder: (_, id) => voiceName(id),
              popup: (_) => shad.SelectPopup<String>(
                items: shad.SelectItemList(
                  children: [for (final id in voices.keys) shad.SelectItemButton(value: id, child: voiceName(id))],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: shad.OutlineButton(
                    alignment: Alignment.center,
                    leading: const Icon(Icons.record_voice_over_rounded),
                    onPressed: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VoiceClonePage())),
                    child: Text(clone.isEmpty ? '声音克隆' : '重新克隆'),
                  ),
                ),
                if (clone.isNotEmpty)
                  AppIconButton(
                    key: const Key('clone_delete'),
                    tooltip: '删除我的声音',
                    icon: Icons.delete_outline_rounded,
                    onPressed: () => _delete(context, ref),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const _Label('播报延迟'),
            shad.Tabs(
              expand: true,
              index: _delays.indexOf(prefs.delaySeconds).clamp(0, _delays.length - 1),
              onChanged: (i) => controller.setLanguage(language, (v) => v.copyWith(delaySeconds: _delays[i])),
              children: [for (final seconds in _delays) shad.TabItem(child: Text('$seconds 秒'))],
            ),
            const SizedBox(height: 16),
            const _Label('音量'),
            Slider(
              value: prefs.volume,
              onChanged: (volume) => controller.setLanguage(language, (v) => v.copyWith(volume: volume)),
            ),
            _SwitchRow(
              title: '播报时暂停收音',
              hint: '避免朗读声被再次识别；戴耳机时可以关掉',
              switchKey: const Key('mute_switch'),
              value: speech.prefs.muteWhileSpeaking,
              onChanged: (on) => controller.update((p) => p.copyWith(muteWhileSpeaking: on)),
            ),
            if (speech.message != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(speech.message!, style: const TextStyle(color: AppColors.errorText)),
              ),
            const SizedBox(height: 14),
            shad.PrimaryButton(
              alignment: Alignment.center,
              leading: const Icon(Icons.play_arrow_rounded),
              onPressed: speech.speaking || speech.previewing
                  ? null
                  : () => controller.preview(sampleSentence(language), language),
              child: Text(speech.previewLabel('试听')),
            ),
          ],
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink),
    ),
  );
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.hint,
    required this.switchKey,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String hint;
  final Key switchKey;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink),
            ),
            const SizedBox(height: 2),
            Text(hint, style: const TextStyle(color: AppColors.hint, fontSize: 12)),
          ],
        ),
      ),
      const SizedBox(width: 12),
      shad.Switch(key: switchKey, value: value, onChanged: onChanged),
    ],
  );
}
