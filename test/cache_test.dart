import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba_ai/app.dart';
import 'package:kotoba_ai/core/records/meeting_record.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  testWidgets('清理缓存：勾选后删掉文件，字幕记录保留', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fakes = Fakes();
    fakes.records.saved['a'] = MeetingRecord(
      id: 'a',
      startedAt: DateTime(2026, 12, 1),
      duration: Duration.zero,
      sentences: const [],
      name: '第1回',
      media: 'a.mp3',
    );
    fakes.records.saved['b'] = MeetingRecord(
      id: 'b',
      startedAt: DateTime(2026, 12, 2),
      duration: Duration.zero,
      sentences: const [],
      name: '周会',
    );
    fakes.media.sizes.addAll({'a.mp3': 3 * 1024 * 1024, 'x.mp4': 1024 * 1024});
    await fakes.audio.append('b', Uint8List(2 * 1024 * 1024));
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));
    await tester.pump();

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清理缓存'));
    await tester.pumpAndSettle();

    expect(find.text('共占用 6.0 MB'), findsOneWidget);
    expect(find.text('第1回'), findsOneWidget);
    expect(find.text('周会'), findsOneWidget);
    expect(find.text('未完成的下载'), findsOneWidget);

    await tester.tap(find.text('第1回'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除所选（3.0 MB）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(fakes.media.deleted, ['a.mp3']);
    expect(fakes.records.saved['a']!.media, '');
    expect(fakes.audio.files, contains('b'));
    expect(find.text('第1回'), findsNothing);
    expect(find.text('共占用 3.0 MB'), findsOneWidget);
  });
}
