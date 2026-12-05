import 'package:material_ui/material_ui.dart';

import '../../core/export/pdf_export.dart';
import '../../core/theme.dart';

/// 把 Markdown 排成标题、列表、表格和段落。
class MarkdownView extends StatelessWidget {
  const MarkdownView(this.markdown, {super.key});

  final String markdown;

  /// `**加粗**` 部分用粗体。
  TextSpan _inline(String raw) {
    final parts = raw.split('**');
    return TextSpan(children: [
      for (final (i, part) in parts.indexed)
        if (part.isNotEmpty)
          TextSpan(text: part, style: i.isOdd ? const TextStyle(fontWeight: FontWeight.w700) : null),
    ]);
  }

  Widget _text(String raw, {double size = 16, FontWeight? weight}) => Text.rich(
        _inline(raw),
        style: TextStyle(fontSize: size, height: 1.6, fontWeight: weight, color: AppColors.ink),
      );

  Widget _headline(MarkdownBlock block, double size) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _text(block.raw, size: size, weight: FontWeight.w800),
            const Divider(height: 14, color: AppColors.line),
          ],
        ),
      );

  Widget _bullet(MarkdownBlock block, String mark, double indent) => Padding(
        padding: EdgeInsets.only(left: indent, bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 18, child: Text(mark, style: const TextStyle(fontSize: 16, height: 1.6))),
            Expanded(child: _text(block.raw)),
          ],
        ),
      );

  Widget _table(String raw) {
    final rows = tableCells(raw);
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Table(
        border: TableBorder.all(color: AppColors.line),
        children: [
          for (final (i, row) in rows.indexed)
            TableRow(
              decoration: i == 0 ? const BoxDecoration(color: AppColors.chip) : null,
              children: [
                for (final cell in row)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: _text(cell, size: 13, weight: i == 0 ? FontWeight.w700 : null),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final block in parseMarkdown(markdown))
              switch (block.kind) {
                BlockKind.title => _headline(block, 23),
                BlockKind.heading => _headline(block, 19),
                BlockKind.bullet => _bullet(block, '•', 6),
                BlockKind.subBullet => _bullet(block, '◦', 26),
                BlockKind.rule => const Divider(height: 24, color: AppColors.line),
                BlockKind.table => _table(block.raw),
                BlockKind.strong || BlockKind.text => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _text(block.raw),
                  ),
              },
          ],
        ),
      );
}
