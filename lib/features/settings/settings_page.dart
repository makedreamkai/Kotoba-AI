import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/settings/settings_store.dart';
import '../../core/theme.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _key = TextEditingController();
  final _llmUrl = TextEditingController();
  final _llmKey = TextEditingController();
  final _minutesModel = TextEditingController();
  final _correctionModel = TextEditingController();
  final _glossary = TextEditingController();
  var _settings = const AppSettings();
  var _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var settings = const AppSettings();
    try {
      settings = await ref.read(settingsStoreProvider).load();
    } catch (_) {
      // 读取失败时让用户重新填写
    }
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _key.text = settings.apiKey;
      _llmUrl.text = settings.llmBaseUrl;
      _llmKey.text = settings.llmKey;
      _minutesModel.text = settings.minutesModel;
      _correctionModel.text = settings.correctionModel;
      _glossary.text = settings.glossary;
      _loading = false;
    });
  }

  Future<void> _save() async {
    String or(TextEditingController field, String fallback) => field.text.trim().isEmpty ? fallback : field.text.trim();
    try {
      await ref
          .read(settingsStoreProvider)
          .save(
            _settings.copyWith(
              apiKey: _key.text.trim(),
              llmBaseUrl: _llmUrl.text.trim(),
              llmKey: _llmKey.text.trim(),
              minutesModel: or(_minutesModel, defaultMinutesModel),
              correctionModel: or(_correctionModel, defaultCorrectionModel),
              glossary: _glossary.text.trim(),
            ),
          );
    } catch (_) {
      if (!mounted) return;
      showMessage(context, '保存失败');
      return;
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    for (final field in [_key, _llmUrl, _llmKey, _minutesModel, _correctionModel, _glossary]) {
      field.dispose();
    }
    super.dispose();
  }

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: GlassPanel(
      opacity: 0.8,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    ),
  );

  /// 两项里选一项。
  Widget _choice(Map<String, String> options, String selected, ValueChanged<String> onChanged) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: shad.Tabs(
      expand: true,
      index: options.keys.toList().indexOf(selected).clamp(0, options.length - 1),
      onChanged: (i) => onChanged(options.keys.elementAt(i)),
      children: [for (final label in options.values) shad.TabItem(child: Text(label))],
    ),
  );

  Widget _field(
    String key,
    String label,
    TextEditingController controller, {
    String? helper,
    String? hint,
    int lines = 1,
  }) => _Labeled(
    label: label,
    helper: helper,
    child: shad.TextField(
      key: Key(key),
      controller: controller,
      minLines: lines,
      maxLines: lines == 1 ? 1 : 8,
      autocorrect: false,
      enableSuggestions: false,
      placeholder: hint == null ? null : Text(hint),
    ),
  );

  /// 密钥输入框，默认遮住内容。
  Widget _secret(String key, String label, TextEditingController controller) => _Labeled(
    label: label,
    helper: '只加密保存在本设备上',
    child: shad.TextField(
      key: Key(key),
      controller: controller,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      features: const [shad.InputFeature.passwordToggle()],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('设置', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
        body: _loading
            ? const Center(child: shad.CircularProgressIndicator(size: 28))
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _section('实时识别和翻译（Soniox）', [
                      _secret('api_key_field', 'Soniox API Key', _key),
                      const Text('服务节点（要和 Key 所在项目的区域一致）'),
                      const SizedBox(height: 8),
                      _choice(
                        const {'': '默认（美国）', 'jp': '日本'},
                        _settings.region,
                        (value) => setState(() => _settings = _settings.copyWith(region: value)),
                      ),
                    ]),
                    _section('大模型（会议纪要和翻译校对）', [
                      _choice(
                        const {'openai': 'OpenAI 兼容', 'anthropic': 'Anthropic'},
                        _settings.llmFormat,
                        (value) => setState(() => _settings = _settings.copyWith(llmFormat: value)),
                      ),
                      _field('llm_url_field', '接口地址', _llmUrl, hint: 'https://…', helper: '见聚合平台的接口文档'),
                      _secret('llm_key_field', '大模型 API Key', _llmKey),
                      _field('minutes_model_field', '纪要模型', _minutesModel, helper: '名称以聚合平台为准'),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('实时翻译校对', style: TextStyle(fontWeight: FontWeight.w600)),
                                  SizedBox(height: 2),
                                  Text(
                                    '每句话说完后校对原文识别错误和译文，会产生费用',
                                    style: TextStyle(color: AppColors.hint, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            shad.Switch(
                              key: const Key('correction_switch'),
                              value: _settings.correction,
                              onChanged: (value) => setState(() => _settings = _settings.copyWith(correction: value)),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('口语和语法标注', style: TextStyle(fontWeight: FontWeight.w600)),
                                  SizedBox(height: 2),
                                  Text('给每句日语标出高频口语和语法点，会产生费用', style: TextStyle(color: AppColors.hint, fontSize: 12)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            shad.Switch(
                              key: const Key('annotate_switch'),
                              value: _settings.annotate,
                              onChanged: (value) => setState(() => _settings = _settings.copyWith(annotate: value)),
                            ),
                          ],
                        ),
                      ),
                      _field('correction_model_field', '校对和标注模型', _correctionModel),
                      _field('glossary_field', '术语表', _glossary, lines: 3, hint: '一行一条，例如：田中=田中部长'),
                    ]),
                  ],
                ),
              ),
        bottomNavigationBar: _loading
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: shad.PrimaryButton(
                    alignment: Alignment.center,
                    onPressed: _save,
                    child: const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('保存')),
                  ),
                ),
              ),
      ),
    );
  }
}

/// 带标题和说明的表单项。
class _Labeled extends StatelessWidget {
  const _Labeled({required this.label, required this.child, this.helper});

  final String label;
  final String? helper;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        child,
        if (helper != null) ...[
          const SizedBox(height: 4),
          Text(helper!, style: const TextStyle(color: AppColors.hint, fontSize: 12)),
        ],
      ],
    ),
  );
}
