import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';

import 'package:kotoba_ai/core/export/pdf_export.dart';
import 'package:kotoba_ai/core/llm/prompts.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';
import 'package:kotoba_ai/features/phrases/phrases_controller.dart';
import 'package:kotoba_ai/features/records/records_controller.dart';

import 'fakes.dart';

const template = '''
## 1. いつもより

* 比平时……

**⭐例子：**

* 今日、いつもより忙しいね。

  * 今天比平时忙啊。

---

### 🔸「いつもより」和「いつも以上に」

| 表达     | 意思      | 语感              |
| ------ | ------- | --------------- |
| いつもより  | 比平时……   | 单纯比较            |
| いつも以上に | 比平时**更加**…… | 程度明显 |
''';

void main() {
  const sentences = [Sentence(language: 'ja', original: '今日、いつもより忙しいね', translation: '今天比平时忙啊')];

  test('提取请求带上对话和笔记模板', () {
    final request = phrasesRequest(llmSettings, sentences: sentences);

    expect(request.model, llmSettings.minutesModel);
    expect(request.user, contains('今日、いつもより忙しいね'));
    expect(request.system, allOf(contains('## 1.'), contains('**⭐例子：**'), contains('| 表达 | 意思 | 语感 |')));
  });

  test('模板里的缩进例句、分隔线和对比表能识别', () {
    final blocks = parseMarkdown('```markdown\n$template```');

    expect(blocks.map((b) => b.kind), [
      BlockKind.heading,
      BlockKind.bullet,
      BlockKind.strong,
      BlockKind.bullet,
      BlockKind.subBullet,
      BlockKind.rule,
      BlockKind.heading,
      BlockKind.table,
    ]);
    expect(tableCells(blocks.last.raw), [
      ['表达', '意思', '语感'],
      ['いつもより', '比平时……', '单纯比较'],
      ['いつも以上に', '比平时**更加**……', '程度明显'],
    ]);
  });

  test('缺列的表格补齐，避免排版出错', () {
    expect(tableCells('| a | b |\n|---|---|\n| 1 |\n| 1 | 2 | 3 |'), [
      ['a', 'b'],
      ['1', ''],
      ['1', '2'],
    ]);
  });

  test('PDF 里的符号换成字体里有的字形', () async {
    final safe = pdfText('⭐例子 🔸「いつもより」😀 • ◦');
    expect(safe, '★例子 ◆「いつもより」 • ◦');

    for (final name in ['NotoSansSC', 'NotoSansJP']) {
      final bytes = await File('assets/fonts/$name-Regular.ttf').readAsBytes();
      final glyphs = TtfParser(ByteData.sublistView(bytes)).charToGlyphIndexMap;
      for (final rune in '★◆•◦'.runes) {
        expect(glyphs.containsKey(rune), isTrue, reason: '$name ${String.fromCharCode(rune)}');
      }
    }
  });

  test('按模板生成 PDF', () async {
    final fonts = PdfFontData(
      chinese: await File('assets/fonts/NotoSansSC-Regular.ttf').readAsBytes(),
      japanese: await File('assets/fonts/NotoSansJP-Regular.ttf').readAsBytes(),
    );
    final markdown = exportPhrases(List.filled(20, template).join('\n'), date: DateTime(2026, 12, 5, 9, 7));

    final bytes = await buildPdf(markdown, fonts);

    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    final sample = Platform.environment['PDF_SAMPLE'];
    if (sample != null) await File(sample).writeAsBytes(bytes);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('提取结果存进记录，纪要不受影响', () async {
    final fakes = Fakes(settings: llmSettings)..llm.reply = (_) => Stream.value(template);
    final container = ProviderContainer(overrides: fakes.overrides);
    addTearDown(container.dispose);
    final records = container.read(recordsProvider.notifier);
    await records.saveTranscript(id: 'r1', startedAt: DateTime(2026), duration: Duration.zero, sentences: sentences);
    await records.saveMinutes('r1', '## 摘要', 'zh');

    await container.read(phrasesProvider.notifier).generate('r1', sentences);
    await pumpEventQueue();

    final saved = fakes.records.saved['r1']!;
    expect((saved.phrases, saved.minutes), (template, '## 摘要'));
    expect(MeetingRecord.fromJson(saved.toJson()).phrases, template);
  });

  test('旧记录没有实用日语字段也能读', () {
    final json = MeetingRecord(id: '1', startedAt: DateTime(2026), duration: Duration.zero, sentences: sentences)
        .toJson()
      ..remove('phrases');

    expect(MeetingRecord.fromJson(json).phrases, '');
  });
}
