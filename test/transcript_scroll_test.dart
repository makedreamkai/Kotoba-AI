import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba_ai/core/soniox/soniox_transcript.dart';
import 'package:kotoba_ai/features/live/transcript_view.dart';
import 'package:material_ui/material_ui.dart';

final _sentences = [for (var i = 0; i < 30; i++) Sentence(language: 'ja', original: '第$i句', translation: '译文$i')];

Widget _view(String current) => MaterialApp(
  home: Scaffold(
    body: TranscriptView(
      sentences: _sentences,
      held: null,
      current: Sentence(language: 'ja', original: current, translation: ''),
      translationOnly: false,
      fontSize: 18,
    ),
  ),
);

ScrollPosition _position(WidgetTester tester) => tester.state<ScrollableState>(find.byType(Scrollable)).position;

/// 停在最新一句上，相当于一直在跟随。列表是懒加载的，多跳几次才能到真正的底部。
Future<void> _toBottom(WidgetTester tester) async {
  await tester.pumpWidget(_view('a'));
  for (var i = 0; i < 3; i++) {
    _position(tester).jumpTo(_position(tester).maxScrollExtent);
    await tester.pump();
  }
}

void main() {
  testWidgets('手指正在往上拖时，新识别结果不把列表拉回底部', (tester) async {
    await _toBottom(tester);
    final bottom = _position(tester).pixels;

    final gesture = await tester.startGesture(tester.getCenter(find.byType(ListView)));
    // 每次只挪一点，中间不断有新结果
    for (var i = 0; i < 12; i++) {
      await gesture.moveBy(const Offset(0, 15));
      await tester.pump();
      await tester.pumpWidget(_view('ab$i'));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(_position(tester).pixels, lessThan(bottom - 100));
  });

  testWidgets('往上翻后一段时间不操作，回到最新内容继续跟随', (tester) async {
    await _toBottom(tester);
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_view('新的一句'));
    await tester.pump(const Duration(seconds: 7));
    expect(_position(tester).extentAfter, greaterThan(100), reason: '还没到时间');

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(_position(tester).extentAfter, lessThan(1));
  });

  testWidgets('没有新内容时停留在翻到的位置', (tester) async {
    await _toBottom(tester);
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pumpAndSettle();
    final reading = _position(tester).pixels;

    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, reading);
  });

  testWidgets('翻回底部后继续跟随新内容', (tester) async {
    await _toBottom(tester);
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_view('很长的一句话' * 30));
    await tester.pumpAndSettle();

    expect(_position(tester).extentAfter, lessThan(1));
  });
}
