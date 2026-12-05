import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:kotoba_ai/core/export/pdf_export.dart';

void main() {
  test('按 Markdown 分出标题、列表、加粗和正文', () {
    final blocks = parseMarkdown('# 会议纪要\n\n## 摘要\n- 下周**发版**\n* 另一项\n原文  \n**译文**\n---\n1. 编号项');

    expect(blocks.map((b) => (b.kind, b.text)).toList(), [
      (BlockKind.title, '会议纪要'),
      (BlockKind.heading, '摘要'),
      (BlockKind.bullet, '下周发版'),
      (BlockKind.bullet, '另一项'),
      (BlockKind.text, '原文'),
      (BlockKind.strong, '译文'),
      (BlockKind.rule, ''),
      (BlockKind.text, '1. 编号项'),
    ]);
  });

  test('用内嵌字体生成中日文 PDF，长会议也能分页', () async {
    final fonts = PdfFontData(
      chinese: await File('assets/fonts/NotoSansSC-Regular.ttf').readAsBytes(),
      japanese: await File('assets/fonts/NotoSansJP-Regular.ttf').readAsBytes(),
    );
    final markdown = StringBuffer('# 聊天记录\n');
    for (var i = 0; i < 400; i++) {
      markdown.write('\n来週の月曜日にリリースする予定です。駅の込み具合も確認します。  \n**计划下周一发布，也会确认车站的拥挤情况。**\n');
    }
    // 一段超过一页的长文字
    markdown.write('\n${'这是一段没有任何换行的很长的内容。' * 300}\n');

    final bytes = await buildPdf(markdown.toString(), fonts);

    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    // 只嵌入用到的字形，不会把整套字体塞进文件
    expect(bytes.length, lessThan(3 * 1024 * 1024));
    final sample = Platform.environment['PDF_SAMPLE'];
    if (sample != null) await File(sample).writeAsBytes(bytes);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
