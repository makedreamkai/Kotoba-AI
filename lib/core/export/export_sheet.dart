import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../theme.dart';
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
  // 导出途中页面可能关掉，提示挂在导航器上
  final navigator = Navigator.of(context, rootNavigator: true).context;
  final buildPdf = ref.read(pdfBuilderProvider);
  final share = ref.read(fileSharerProvider);
  final extension = await showGlassSheet<String>(context, (context) {
    Widget format(IconData icon, String label, String extension) => shad.OutlineButton(
      alignment: Alignment.centerLeft,
      leading: Icon(icon, color: AppColors.accent),
      onPressed: () => Navigator.pop(context, extension),
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(label)),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (offerTranscript)
              StatefulBuilder(
                builder: (_, setState) => Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Row(
                    children: [
                      const Expanded(child: Text('附上双语全文')),
                      shad.Switch(value: withTranscript, onChanged: (value) => setState(() => withTranscript = value)),
                    ],
                  ),
                ),
              ),
            format(Icons.picture_as_pdf_rounded, 'PDF 文件', 'pdf'),
            const SizedBox(height: 10),
            format(Icons.description_rounded, 'Markdown 文件', 'md'),
          ],
        ),
      ),
    );
  });
  if (extension == null) return;
  final pdf = extension == 'pdf';
  try {
    final content = markdown(withTranscript);
    if (pdf && navigator.mounted) showMessage(navigator, '正在生成 PDF…', duration: const Duration(seconds: 2));
    final bytes = pdf ? await buildPdf(content) : utf8.encode(content);
    await share(exportFileName(title, DateTime.now(), extension), bytes, pdf ? 'application/pdf' : 'text/markdown');
  } catch (_) {
    if (navigator.mounted) showMessage(navigator, '导出失败，可以先用复制');
  }
}
