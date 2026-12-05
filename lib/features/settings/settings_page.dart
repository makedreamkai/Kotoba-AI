import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/settings/settings_store.dart';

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
    String or(TextEditingController field, String fallback) =>
        field.text.trim().isEmpty ? fallback : field.text.trim();
    try {
      await ref.read(settingsStoreProvider).save(_settings.copyWith(
            apiKey: _key.text.trim(),
            llmBaseUrl: _llmUrl.text.trim(),
            llmKey: _llmKey.text.trim(),
            minutesModel: or(_minutesModel, defaultMinutesModel),
            correctionModel: or(_correctionModel, defaultCorrectionModel),
            glossary: _glossary.text.trim(),
          ));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('保存失败')));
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

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.only(top: 28, bottom: 14),
        child: Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      );

  Widget _field(String key, String label, TextEditingController controller, {String? helper, String? hint, int lines = 1}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: TextField(
          key: Key(key),
          controller: controller,
          minLines: lines,
          maxLines: lines == 1 ? 1 : 8,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: label,
            helperText: helper,
            hintText: hint,
            alignLabelWithHint: true,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _title('实时识别和翻译（Soniox）'),
                  _SecretField(fieldKey: 'api_key_field', label: 'Soniox API Key', controller: _key),
                  const Text('服务节点（要和 Key 所在项目的区域一致）'),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: '', label: Text('默认（美国）')),
                      ButtonSegment(value: 'jp', label: Text('日本')),
                    ],
                    selected: {_settings.region},
                    onSelectionChanged: (value) =>
                        setState(() => _settings = _settings.copyWith(region: value.single)),
                  ),
                  _title('大模型（会议纪要和翻译校对）'),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'openai', label: Text('OpenAI 兼容')),
                      ButtonSegment(value: 'anthropic', label: Text('Anthropic')),
                    ],
                    selected: {_settings.llmFormat},
                    onSelectionChanged: (value) =>
                        setState(() => _settings = _settings.copyWith(llmFormat: value.single)),
                  ),
                  const SizedBox(height: 16),
                  _field('llm_url_field', '接口地址', _llmUrl, hint: 'https://…', helper: '见聚合平台的接口文档'),
                  _SecretField(fieldKey: 'llm_key_field', label: '大模型 API Key', controller: _llmKey),
                  _field('minutes_model_field', '纪要模型', _minutesModel, helper: '名称以聚合平台为准'),
                  SwitchListTile(
                    key: const Key('correction_switch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('实时翻译校对'),
                    subtitle: const Text('每句话说完后校对原文识别错误和译文，会产生费用'),
                    value: _settings.correction,
                    onChanged: (value) => setState(() => _settings = _settings.copyWith(correction: value)),
                  ),
                  const SizedBox(height: 8),
                  _field('correction_model_field', '校对模型', _correctionModel),
                  _field('glossary_field', '术语表', _glossary, lines: 3, hint: '一行一条，例如：田中=田中部长'),
                ],
              ),
            ),
      bottomNavigationBar: _loading
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: FilledButton(onPressed: _save, child: const Text('保存')),
              ),
            ),
    );
  }
}

class _SecretField extends StatefulWidget {
  const _SecretField({required this.fieldKey, required this.label, required this.controller});

  final String fieldKey;
  final String label;
  final TextEditingController controller;

  @override
  State<_SecretField> createState() => _SecretFieldState();
}

class _SecretFieldState extends State<_SecretField> {
  var _obscure = true;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: TextField(
          key: Key(widget.fieldKey),
          controller: widget.controller,
          obscureText: _obscure,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: widget.label,
            helperText: '只加密保存在本设备上',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              onPressed: () => setState(() => _obscure = !_obscure),
              icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded),
            ),
          ),
        ),
      );
}
