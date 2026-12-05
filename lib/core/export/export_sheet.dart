import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'pdf_export.dart';
import 'share_file.dart';

/// 让用户选格式，然后把 Markdown 内容导出分享。
Future<void> showExportSheet(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required String Function(bool withTranscript) markdown,
  bool offerTranscript = false,
}) async {
  var withTranscript = offerTranscript;
  final messenger = ScaffoldMessenger.of(context);
  final buildPdf = ref.read(pdfBuilderProvider);
  final share = ref.read(fileSharerProvider);
  final extension = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (offerTranscript)
            StatefulBuilder(
              builder: (_, setState) => SwitchListTile(
                title: const Text('附上双语全文'),
                value: withTranscript,
                onChanged: (value) => setState(() => withTranscript = value),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.picture_as_pdf_rounded),
            title: const Text('PDF 文件'),
            onTap: () => Navigator.pop(context, 'pdf'),
          ),
          ListTile(
            leading: const Icon(Icons.description_rounded),
            title: const Text('Markdown 文件'),
            onTap: () => Navigator.pop(context, 'md'),
          ),
        ],
      ),
    ),
  );
  if (extension == null) return;
  final pdf = extension == 'pdf';
  try {
    final content = markdown(withTranscript);
    if (pdf) messenger.showSnackBar(const SnackBar(content: Text('正在生成 PDF…'), duration: Duration(seconds: 2)));
    final bytes = pdf ? await buildPdf(content) : utf8.encode(content);
    // 提示不要挡住后面的消息
    if (pdf) messenger.removeCurrentSnackBar();
    await share(exportFileName(title, DateTime.now(), extension), bytes, pdf ? 'application/pdf' : 'text/markdown');
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('导出失败，可以先用复制')));
  }
}
