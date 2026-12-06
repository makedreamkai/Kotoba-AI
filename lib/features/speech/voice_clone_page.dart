import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/audio/player.dart';
import '../../core/theme.dart';
import '../live/waveform.dart';
import 'speech_controller.dart';
import 'speech_sheet.dart';
import 'voice_clone_controller.dart';

const _languageNames = {'zh': '中文', 'ja': '日语'};

/// 让用户照着读的文字，读完大约 15～25 秒。
const _passages = {
  'zh': '今天天气很好，我们一起去公园散步吧。路边的花开了，空气里有淡淡的香味。走累了可以找个地方坐下来，喝一杯热茶，聊聊最近发生的事情。如果时间还早，回来的时候顺便去书店看看有没有新书。',
  'ja':
      '今日はとてもいい天気ですから、一緒に公園を散歩しませんか。道のそばには花が咲いていて、いい香りがします。疲れたら、どこかに座って温かいお茶を飲みながら、最近のことを話しましょう。時間があれば、帰りに本屋にも寄りたいです。',
};

/// 声音克隆：说明 → 朗读录音 → 生成 → 试听确认。
class VoiceClonePage extends ConsumerStatefulWidget {
  const VoiceClonePage({super.key});

  @override
  ConsumerState<VoiceClonePage> createState() => _VoiceClonePageState();
}

class _VoiceClonePageState extends ConsumerState<VoiceClonePage> {
  late final Player _player;
  var _language = 'zh';

  @override
  void initState() {
    super.initState();
    _player = ref.read(playerProvider);
  }

  @override
  void dispose() {
    _player.stop().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(voiceCloneProvider);
    final title = switch (state.step) {
      CloneStep.intro => '声音克隆',
      CloneStep.record || CloneStep.creating => '录制声音',
      CloneStep.ready => '确认声音',
    };
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: switch (state.step) {
              CloneStep.intro => _intro(),
              CloneStep.record => _record(state),
              CloneStep.creating => const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    shad.CircularProgressIndicator(size: 36, strokeWidth: 3),
                    SizedBox(height: 16),
                    Text('正在生成音色…', style: TextStyle(color: AppColors.hint)),
                  ],
                ),
              ),
              CloneStep.ready => _ready(),
            },
          ),
        ),
      ),
    );
  }

  Widget _buttons(String left, VoidCallback? onLeft, String right, VoidCallback? onRight) => Row(
    children: [
      Expanded(
        child: shad.OutlineButton(alignment: Alignment.center, onPressed: onLeft, child: Text(left)),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: shad.PrimaryButton(alignment: Alignment.center, onPressed: onRight, child: Text(right)),
      ),
    ],
  );

  Widget _languageTabs() => shad.Tabs(
    expand: true,
    index: _languageNames.keys.toList().indexOf(_language),
    onChanged: (i) {
      _player.stop().ignore();
      setState(() => _language = _languageNames.keys.elementAt(i));
    },
    children: [for (final name in _languageNames.values) shad.TabItem(child: Text(name))],
  );

  Widget _text(String label, String text) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        label,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink),
      ),
      const SizedBox(height: 6),
      _languageTabs(),
      const SizedBox(height: 12),
      GlassPanel(
        opacity: 0.9,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Text(text, style: const TextStyle(fontSize: 18, height: 1.8, color: AppColors.ink)),
        ),
      ),
    ],
  );

  Widget _intro() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Expanded(
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.record_voice_over_rounded, size: 64, color: AppColors.accent),
                SizedBox(height: 18),
                Text('用你的声音朗读译文', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                SizedBox(height: 10),
                Text(
                  '朗读一段话（$minSampleSeconds～$maxSampleSeconds 秒），生成和你声音接近的音色。\n'
                  '录音会上传到 Soniox 处理。请只录自己的声音。',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.hint, height: 1.7),
                ),
              ],
            ),
          ),
        ),
      ),
      _buttons('取消', () => Navigator.of(context).pop(), '确认', ref.read(voiceCloneProvider.notifier).begin),
    ],
  );

  Widget _record(VoiceCloneState state) {
    final clone = ref.read(voiceCloneProvider.notifier);
    final recorded = !state.recording && state.bytes > 0;
    final hint = state.recording
        ? '正在录音，读完后点按钮停止'
        : state.bytes == 0
        ? '点击开始录音，请在安静的环境里朗读上面的文字'
        : state.longEnough
        ? '可以回放检查，满意后点下一步'
        : '录得太短，至少需要 $minSampleSeconds 秒';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: SingleChildScrollView(child: _text('朗读文本', _passages[_language]!))),
        const SizedBox(height: 12),
        Waveform(levels: state.levels, height: 28),
        const SizedBox(height: 6),
        Text(
          '${state.seconds} / $maxSampleSeconds 秒',
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.hint, fontSize: 12),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIconButton(
              key: const Key('clone_play'),
              tooltip: '回放',
              icon: Icons.play_arrow_rounded,
              onPressed: recorded ? () => clone.playSample() : null,
            ),
            const SizedBox(width: 20),
            Material(
              color: state.recording ? AppColors.stop : AppColors.accent,
              shape: const CircleBorder(),
              child: InkWell(
                key: const Key('clone_record'),
                customBorder: const CircleBorder(),
                onTap: () => clone.toggleRecording(),
                child: SizedBox.square(
                  dimension: 68,
                  child: Icon(state.recording ? Icons.stop_rounded : Icons.mic_rounded, size: 32, color: Colors.white),
                ),
              ),
            ),
            const SizedBox(width: 20),
            AppIconButton(
              key: const Key('clone_redo'),
              tooltip: '重录',
              icon: Icons.replay_rounded,
              onPressed: recorded ? () => clone.redo() : null,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          state.error ?? hint,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.errorText, fontSize: 13),
        ),
        const SizedBox(height: 12),
        _buttons(
          '返回',
          () => Navigator.of(context).pop(),
          '下一步',
          !state.recording && state.longEnough ? () => clone.create() : null,
        ),
      ],
    );
  }

  Widget _ready() {
    final clone = ref.read(voiceCloneProvider.notifier);
    final speech = ref.watch(speechProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.check_circle_rounded, size: 56, color: AppColors.go),
                const SizedBox(height: 10),
                const Text(
                  '声音克隆已就绪',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 20),
                _text('示例语音', sampleSentence(_language)),
                const SizedBox(height: 16),
                Center(
                  child: shad.OutlineButton(
                    key: const Key('clone_preview'),
                    leading: const Icon(Icons.play_arrow_rounded),
                    onPressed: speech.speaking || speech.previewing
                        ? null
                        : () => ref
                              .read(speechProvider.notifier)
                              .preview(sampleSentence(_language), _language, voice: clone.pendingVoice),
                    child: Text(speech.previewLabel('播放')),
                  ),
                ),
                if (speech.message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      speech.message!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.errorText),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _buttons('重新录制', () => clone.redo(), '确认', () async {
          final navigator = Navigator.of(context);
          await clone.confirm();
          if (mounted) navigator.pop();
        }),
      ],
    );
  }
}
