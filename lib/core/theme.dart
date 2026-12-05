import 'package:material_ui/material_ui.dart';

abstract final class AppColors {
  static const success = Color(0xFF178A45);
  static const successBackground = Color(0xFFE3F6EA);

  /// 按发言人编号循环使用。
  static const speakers = [
    Color(0xFF17181C),
    Color(0xFFE8505B),
    Color(0xFF3E9BD0),
    Color(0xFF8B5CF6),
    Color(0xFF0F9D7A),
    Color(0xFFD97706),
  ];

  static const background = Color(0xFFEDEDF0);
  static const ink = Color(0xFF17181C);
  static const original = Color(0xFF6B6E78);
  static const hint = Color(0xFF9A9DA6);
  static const chip = Color(0xFFF0F0F3);
  static const line = Color(0xFFE4E4E8);
  static const tick = Color(0xFFC9CAD0);
  static const accent = Color(0xFFFF5A1F);
  static const go = Color(0xFF35C759);
  static const errorBackground = Color(0xFFFFEDE8);
  static const errorText = Color(0xFFB3361B);
}

final appTheme = ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
  scaffoldBackgroundColor: AppColors.background,
  appBarTheme: const AppBarTheme(backgroundColor: AppColors.background),
);

/// 白色带浅阴影的方块按钮。
class RaisedTile extends StatelessWidget {
  const RaisedTile({super.key, required this.child, required this.onTap, required this.padding});

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(12);
    return Material(
      color: Colors.white,
      elevation: 1.5,
      shadowColor: Colors.black38,
      borderRadius: radius,
      child: InkWell(borderRadius: radius, onTap: onTap, child: Padding(padding: padding, child: child)),
    );
  }
}
