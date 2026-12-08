import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba_ai/app.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import 'fakes.dart';

void main() {
  testWidgets('建词组、从资料提取、开会时点人名改发言人', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fakes = Fakes(settings: llmSettings)..llm.reply = (_) => Stream.value('田中|人名 たなか|\n見積もり||报价');
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const KotobaApp()));

    await tester.tap(find.byKey(const Key('knowledge_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建词组'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('group_name_field')), '客户');
    await tester.ensureVisible(find.byKey(const Key('material_field')));
    await tester.enterText(find.byKey(const Key('material_field')), '田中さんに見積もりを出す');
    await tester.ensureVisible(find.text('提取词条'));
    await tester.tap(find.text('提取词条'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(shad.PrimaryButton, '保存'));
    await tester.pumpAndSettle();

    expect(find.text('2 条'), findsOneWidget);
    expect(fakes.knowledge.groups.single.enabled, isTrue);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('start_button')));
    await tester.pump();
    fakes.session.incoming.add(response([token('はい', speaker: '1'), token('<end>', status: 'none')]));
    await tester.pump();
    await tester.tap(find.text('发言人 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(shad.OutlineButton, '田中'));
    await tester.pumpAndSettle();

    expect(find.text('田中'), findsOneWidget);
    expect(find.text('发言人 1'), findsNothing);
  });
}
