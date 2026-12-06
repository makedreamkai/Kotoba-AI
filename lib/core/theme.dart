import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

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

  static const background = Color(0xFFEFF1FA);

  /// 页面背景渐变：雾蓝、淡紫、暖粉。
  static const backdrop = [Color(0xFFE3EEFB), Color(0xFFECE7FA), Color(0xFFFBEAEF)];
  static const ink = Color(0xFF1E2030);
  static const original = Color(0xFF5F6375);
  static const hint = Color(0xFF7E8295);
  static const chip = Color(0x14515AA8);
  static const line = Color(0x1F515AA8);
  static const tick = Color(0xFFBFC2D6);
  static const accent = Color(0xFF6366D9);
  static const go = Color(0xFF2FBF9B);
  static const stop = Color(0xFFF2766B);
  static const waiting = Color(0xFFE9A23B);
  static const errorBackground = Color(0xFFFFEDE8);
  static const errorText = Color(0xFFB3361B);
}

final appTheme = ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: AppColors.accent),
  scaffoldBackgroundColor: AppColors.background,
  appBarTheme: const AppBarTheme(
    backgroundColor: Colors.transparent,
    surfaceTintColor: Colors.transparent,
    scrolledUnderElevation: 0,
  ),
);

/// shadcn 组件的主题，配色跟随 [AppColors]。
final shadTheme = shad.ThemeData(
  radius: 0.8,
  // 用系统字体，中日文和西文保持一致
  typography: const shad.Typography.geist().copyWith(sans: () => const TextStyle()),
  colorScheme: shad.ColorSchemes.lightSlate.copyWith(
    foreground: () => AppColors.ink,
    cardForeground: () => AppColors.ink,
    popoverForeground: () => AppColors.ink,
    primary: () => AppColors.accent,
    primaryForeground: () => Colors.white,
    secondaryForeground: () => AppColors.ink,
    muted: () => const Color(0xFFE9EBF6),
    mutedForeground: () => AppColors.original,
    accent: () => const Color(0xFFEDEEFA),
    accentForeground: () => AppColors.ink,
    destructive: () => const Color(0xFFE4574C),
    destructiveForeground: () => Colors.white,
    border: () => const Color(0xFFDEE0EF),
    input: () => const Color(0xFFDEE0EF),
    ring: () => AppColors.accent,
  ),
);

/// 整页的柔和渐变背景。每个页面各自铺一层，切换页面时不会透出下面的页面。
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    // 浅色背景上用深色的状态栏图标
    value: SystemUiOverlayStyle.dark.copyWith(statusBarColor: Colors.transparent),
    child: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: AppColors.backdrop),
      ),
      child: child,
    ),
  );
}

/// 半透明面板：浅色底、白色高光描边、柔和阴影。不做实时模糊，省电不发热。
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.radius = const BorderRadius.all(Radius.circular(24)),
    this.opacity = 0.6,
  });

  final Widget child;
  final BorderRadius radius;

  /// 底色不透明度。大段文字用高一些的值保证看得清。
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [BoxShadow(color: Color(0x14414A8C), blurRadius: 24, offset: Offset(0, 8))],
      ),
      child: Material(
        color: Colors.white.withValues(alpha: opacity),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: const BorderSide(color: Color(0xCCFFFFFF)),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

/// 带长按提示的圆形图标按钮。
class AppIconButton extends StatelessWidget {
  const AppIconButton({super.key, required this.tooltip, required this.icon, required this.onPressed, this.color});

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: shad.IconButton.ghost(
      shape: shad.ButtonShape.circle,
      onPressed: onPressed,
      icon: Icon(icon, size: 22, color: onPressed == null ? AppColors.tick : color ?? AppColors.ink),
    ),
  );
}

/// 圆形半透明图标按钮。
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({super.key, required this.tooltip, required this.icon, required this.onPressed});

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => GlassPanel(
    child: Padding(
      padding: const EdgeInsets.all(3),
      child: AppIconButton(tooltip: tooltip, icon: icon, onPressed: onPressed),
    ),
  );
}

/// 圆角半透明的底部弹窗。内容多时用 [tall]，弹窗可以超过半屏。
Future<T?> showGlassSheet<T>(BuildContext context, WidgetBuilder builder, {bool tall = false}) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: tall,
      useSafeArea: tall,
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: (context) => GlassPanel(
        radius: const BorderRadius.vertical(top: Radius.circular(32)),
        opacity: 0.97,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(color: AppColors.tick, borderRadius: BorderRadius.circular(2)),
            ),
            Flexible(child: builder(context)),
          ],
        ),
      ),
    );

/// 底部弹窗里的一行选项。[onPressed] 为 null 时置灰。
class SheetOption extends StatelessWidget {
  const SheetOption({super.key, required this.label, required this.onPressed, this.icon, this.selected = false});

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool selected;

  @override
  Widget build(BuildContext context) => shad.GhostButton(
    alignment: Alignment.centerLeft,
    onPressed: onPressed,
    leading: icon == null ? null : Icon(icon, color: onPressed == null ? AppColors.tick : AppColors.accent),
    trailing: selected ? const Icon(Icons.check_rounded, color: AppColors.accent) : null,
    child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(label)),
  );
}

/// 确认弹窗，点确认返回 true。
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool destructive = false,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    // 遮罩由弹窗自己画
    barrierColor: Colors.transparent,
    builder: (context) {
      void confirm() => Navigator.pop(context, true);
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: shad.AlertDialog(
              barrierColor: const Color(0x66171A33),
              title: Text(title),
              content: Text(message),
              actions: [
                shad.OutlineButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
                destructive
                    // 默认只有半透明底色，删除按钮要看得清
                    ? shad.ComponentTheme(
                        data: shad.DestructiveButtonTheme(
                          decoration: (context, states, value) =>
                              (value as BoxDecoration).copyWith(color: AppColors.errorText),
                        ),
                        child: shad.DestructiveButton(onPressed: confirm, child: Text(action)),
                      )
                    : shad.PrimaryButton(onPressed: confirm, child: Text(action)),
              ],
            ),
          ),
        ),
      );
    },
  );
  return confirmed ?? false;
}

/// 顶部的轻提示。跨异步调用时传 Navigator 的 context，页面关掉了也能弹出。
void showMessage(BuildContext context, String text, {Duration duration = const Duration(seconds: 3)}) => shad.showToast(
  context: context,
  location: shad.ToastLocation.topCenter,
  showDuration: duration,
  builder: (context, overlay) => shad.SurfaceCard(child: Text(text)),
);
