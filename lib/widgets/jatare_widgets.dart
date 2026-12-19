import 'package:material_ui/material_ui.dart';

import '../theme/jatare_theme.dart';

/// Коралловая кнопка-пилюля — как `.p-btn.main` на сайте.
class JatareButton extends StatelessWidget {
  const JatareButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = true,
    this.variant = JatareButtonVariant.primary,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  final bool expand;
  final JatareButtonVariant variant;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    final enabled = onPressed != null && !loading;

    final child = loading
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: variant == JatareButtonVariant.primary
                  ? JatareColors.ink
                  : p.text,
            ),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18),
                const SizedBox(width: 8),
              ],
              Text(label),
            ],
          );

    final isPrimary = variant == JatareButtonVariant.primary;
    final bg = isPrimary ? JatareColors.coral : Colors.transparent;
    final fg = isPrimary ? JatareColors.ink : p.text;

    return SizedBox(
      width: expand ? double.infinity : null,
      child: Material(
        color: enabled ? bg : bg.withValues(alpha: 0.5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
          side: isPrimary
              ? BorderSide.none
              : BorderSide(color: p.lineStrong),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: enabled ? onPressed : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            child: DefaultTextStyle(
              style: TextStyle(
                fontFamily: 'Inter',
                fontWeight: FontWeight.w600,
                fontSize: 15,
                color: fg,
              ),
              textAlign: TextAlign.center,
              child: IconTheme(
                data: IconThemeData(color: fg),
                child: Center(child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum JatareButtonVariant { primary, secondary }

/// Карточка с рамкой — как `.p-card` на сайте.
class JatareCard extends StatelessWidget {
  const JatareCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.onTap,
    this.highlighted = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    final content = Padding(padding: padding, child: child);
    return Material(
      color: p.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: highlighted ? JatareColors.coral : p.line,
          width: highlighted ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? content
          : InkWell(onTap: onTap, child: content),
    );
  }
}

/// Небольшая метка-пилюля (`p-tag`, `p-pill`).
class JatareTag extends StatelessWidget {
  const JatareTag({
    super.key,
    required this.label,
    this.icon,
    this.color,
    this.background,
    this.accent = false,
  });

  final String label;
  final IconData? icon;
  final Color? color;
  final Color? background;

  /// Акцентная метка — коралловый фон (как `.p-tag.br`).
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    final bg = background ?? (accent ? JatareColors.coral : p.tint);
    final fg = color ?? (accent ? JatareColors.ink : p.onTint);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Inter',
              fontWeight: FontWeight.w600,
              fontSize: 12.5,
              height: 1.2,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// Кружок со статусом сервера.
class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.color, this.size = 8});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// Полноэкранное состояние «идёт загрузка».
class JatareLoader extends StatelessWidget {
  const JatareLoader({super.key, this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
              color: JatareColors.coral,
            ),
          ),
          if (message != null) ...[
            const SizedBox(height: 16),
            Text(message!, style: TextStyle(color: p.muted)),
          ],
        ],
      ),
    );
  }
}

/// Сообщение об ошибке с кнопкой «Повторить».
class JatareError extends StatelessWidget {
  const JatareError({super.key, required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 40, color: p.muted),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: p.muted, fontSize: 15),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 20),
              JatareButton(
                label: 'Повторить',
                expand: false,
                variant: JatareButtonVariant.secondary,
                onPressed: onRetry,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
