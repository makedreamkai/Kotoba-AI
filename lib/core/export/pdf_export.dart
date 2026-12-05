import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

enum BlockKind { title, heading, bullet, subBullet, strong, text, rule, table }

/// [text] 去掉了加粗符号，[raw] 保留。表格的内容是多行原文，用 [tableCells] 拆开。
typedef MarkdownBlock = ({BlockKind kind, String text, String raw});

MarkdownBlock _block(BlockKind kind, String raw) => (kind: kind, text: raw.replaceAll('**', ''), raw: raw);

/// 只处理纪要、聊天记录和实用日语里会出现的几种写法。
List<MarkdownBlock> parseMarkdown(String markdown) {
  final blocks = <MarkdownBlock>[];
  final table = <String>[];
  void endTable() {
    if (table.isEmpty) return;
    blocks.add(_block(BlockKind.table, table.join('\n')));
    table.clear();
  }

  for (final source in markdown.split('\n')) {
    var line = source.trim();
    if (line.startsWith('|')) {
      table.add(line);
      continue;
    }
    endTable();
    // 模型有时会用代码块把整篇包起来
    if (line.isEmpty || line.startsWith('```')) continue;
    if (RegExp(r'^(-{3,}|\*{3,})$').hasMatch(line)) {
      blocks.add(_block(BlockKind.rule, ''));
      continue;
    }
    var kind = BlockKind.text;
    final heading = RegExp(r'^(#{1,6})\s+').firstMatch(line);
    final bullet = RegExp(r'^[-*+]\s+').firstMatch(line);
    if (heading != null) {
      kind = heading[1]!.length == 1 ? BlockKind.title : BlockKind.heading;
      line = line.substring(heading.end);
    } else if (bullet != null) {
      kind = source.startsWith('  ') || source.startsWith('\t') ? BlockKind.subBullet : BlockKind.bullet;
      line = line.substring(bullet.end);
    } else if (line.startsWith('**') && line.endsWith('**') && line.length > 4) {
      kind = BlockKind.strong;
    }
    blocks.add(_block(kind, line));
  }
  endTable();
  return blocks;
}

/// 表格的各行各列，第一行是表头；列数以表头为准。
List<List<String>> tableCells(String raw) {
  final rows = [
    for (final line in raw.split('\n'))
      if (!(line.contains('-') && RegExp(r'^[|\s:-]+$').hasMatch(line)))
        line.replaceAll(RegExp(r'^\||\|$'), '').split('|').map((cell) => cell.trim()).toList(),
  ];
  if (rows.isEmpty) return rows;
  final width = rows.first.length;
  return [
    for (final row in rows) [for (var i = 0; i < width; i++) i < row.length ? row[i] : ''],
  ];
}

/// 内嵌字体没有彩色表情：常用的换成同形符号，其余去掉。
String pdfText(String value) => value
    .replaceAll('⭐', '★')
    .replaceAll('🔸', '◆')
    .replaceAll(RegExp(r'[\u{1F000}-\u{1FAFF}\u{FE0F}]', unicode: true), '');

class PdfFontData {
  const PdfFontData({required this.chinese, required this.japanese});

  final Uint8List chinese;
  final Uint8List japanese;
}

/// 带假名的行用日文字体，其余用中文字体，缺的字互相补。
Future<Uint8List> buildPdf(String markdown, PdfFontData data) {
  final chinese = pw.Font.ttf(ByteData.sublistView(data.chinese));
  final japanese = pw.Font.ttf(ByteData.sublistView(data.japanese));
  final kana = RegExp(r'[぀-ヿ]');
  const ink = PdfColor.fromInt(0xff17181c);
  const grey = PdfColor.fromInt(0xff6b6e76);

  pw.Widget text(String value, {double size = 11, PdfColor color = ink}) {
    final isJapanese = kana.hasMatch(value);
    // 直接放在 MultiPage 里并允许跨页，超长段落才不会报错
    return pw.Text(
      pdfText(value),
      overflow: pw.TextOverflow.span,
      style: pw.TextStyle(
        font: isJapanese ? japanese : chinese,
        fontFallback: [isJapanese ? chinese : japanese],
        fontSize: size,
        color: color,
        lineSpacing: 3,
      ),
    );
  }

  pw.Widget table(String raw) {
    final rows = tableCells(raw);
    if (rows.isEmpty) return pw.SizedBox();
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      children: [
        for (final (i, row) in rows.indexed)
          pw.TableRow(
            repeat: i == 0,
            decoration: i == 0 ? const pw.BoxDecoration(color: PdfColors.grey200) : null,
            children: [
              for (final cell in row)
                pw.Padding(padding: const pw.EdgeInsets.all(6), child: text(cell.replaceAll('**', ''), size: 10)),
            ],
          ),
      ],
    );
  }

  final document = pw.Document();
  document.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(48),
    maxPages: 1000,
    footer: (context) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: text('${context.pageNumber} / ${context.pagesCount}', size: 9, color: grey),
    ),
    build: (_) => [
      for (final block in parseMarkdown(markdown)) ...switch (block.kind) {
        BlockKind.title => [text(block.text, size: 20), pw.Divider(color: grey, thickness: 0.5)],
        BlockKind.heading => [pw.SizedBox(height: 10), text(block.text, size: 15), pw.SizedBox(height: 6)],
        BlockKind.bullet => [text('•  ${block.text}'), pw.SizedBox(height: 4)],
        BlockKind.subBullet => [
            pw.Padding(padding: const pw.EdgeInsets.only(left: 18), child: text('◦  ${block.text}', color: grey)),
            pw.SizedBox(height: 4),
          ],
        BlockKind.rule => [pw.Divider(color: PdfColors.grey300, thickness: 0.5, height: 20)],
        BlockKind.table => [table(block.raw), pw.SizedBox(height: 8)],
        BlockKind.strong => [text(block.text, size: 12), pw.SizedBox(height: 10)],
        BlockKind.text => [text(block.text, color: grey), pw.SizedBox(height: 3)],
      },
    ],
  ));
  return document.save();
}

typedef PdfBuilder = Future<Uint8List> Function(String markdown);

Future<Uint8List> _buildInBackground(String markdown, PdfFontData fonts) =>
    Isolate.run(() => buildPdf(markdown, fonts));

Future<Uint8List> _loadAndBuild(String markdown) async {
  Future<Uint8List> font(String name) async =>
      Uint8List.sublistView(await rootBundle.load('assets/fonts/$name-Regular.ttf'));
  return _buildInBackground(markdown, PdfFontData(chinese: await font('NotoSansSC'), japanese: await font('NotoSansJP')));
}

final pdfBuilderProvider = Provider<PdfBuilder>((ref) => _loadAndBuild);
