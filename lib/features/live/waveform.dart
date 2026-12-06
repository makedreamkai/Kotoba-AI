import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

/// 声纹刻度：中间是指针，左侧是最近的音量。
class Waveform extends StatelessWidget {
  const Waveform({super.key, required this.levels, required this.height});

  final List<double> levels;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: CustomPaint(painter: _WaveformPainter(levels)),
  );
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter(this.levels);

  final List<double> levels;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 6.0;
    final middle = size.width / 2;
    final tick = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    void line(double x, double length, Color color) {
      tick.color = color;
      canvas.drawLine(Offset(x, size.height - length), Offset(x, size.height), tick);
    }

    for (var i = 1; i * gap <= middle; i++) {
      final rest = i % 5 == 0 ? 8.0 : 4.0;
      final fade = 1 - i * gap / middle * 0.8;
      final level = i <= levels.length ? levels[levels.length - i] : 0.0;
      line(
        middle - i * gap,
        rest + level * (size.height - rest),
        (level > 0.05 ? AppColors.accent : AppColors.tick).withValues(alpha: fade),
      );
      line(middle + i * gap, rest, AppColors.tick.withValues(alpha: fade));
    }
    line(middle, size.height, AppColors.accent);
  }

  @override
  bool shouldRepaint(_WaveformPainter old) => old.levels != levels;
}
