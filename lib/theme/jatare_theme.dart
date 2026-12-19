import 'package:material_ui/material_ui.dart';

/// Фирменный стиль Jatare, перенесённый с сайта jatare.xyz.
///
/// Источник — `website/static/website/css/brand.css`. Палитра, типографика и
/// радиусы совпадают со сайтом: тёмный «чернильный» блок первого экрана,
/// коралловый акцент, тёплая бумажная подложка, скруглённые «пилюли».
class JatareColors {
  JatareColors._();

  /// Основной чернильный цвет бренда.
  static const ink = Color(0xFF17171C);

  /// Коралловый акцент — кнопки, активные состояния.
  static const coral = Color(0xFFFF5A36);

  /// Коралловый при наведении/нажатии.
  static const coralHi = Color(0xFFFF6D4D);

  /// Тёплая бумага — фон светлой темы.
  static const paper = Color(0xFFF7F5F2);

  /// Светлая тема.
  static const cardLight = Color(0xFFFFFFFF);
  static const softLight = Color(0xFFEFEBE6);
  static const lineLight = Color(0xFFE4DED7);
  static const lineStrongLight = Color(0xFFCFC7BD);
  static const textLight = ink;
  static const mutedLight = Color(0xFF5C5A60);
  static const accentTextLight = Color(0xFFBC3517);
  static const tintLight = Color(0xFFFFE9E3);
  static const onTintLight = Color(0xFF9C2B11);

  /// Тёмная тема.
  static const pageDark = Color(0xFF121215);
  static const cardDark = Color(0xFF1B1B20);
  static const softDark = Color(0xFF222228);
  static const lineDark = Color(0xFF2E2E35);
  static const lineStrongDark = Color(0xFF45454E);
  static const textDark = paper;
  static const mutedDark = Color(0xFFB4B1B8);
  static const accentTextDark = Color(0xFFFF8366);
  static const tintDark = Color(0xFF3A211C);
  static const onTintDark = Color(0xFFFFB4A2);

  /// Статусы.
  static const online = Color(0xFF3FA36B);
  static const busy = Color(0xFFD9822B);
  static const offline = Color(0xFF8A878F);
}

/// Цвета текущей темы. Достаются через `JatarePalette.of(context)`.
class JatarePalette {
  const JatarePalette({
    required this.page,
    required this.card,
    required this.soft,
    required this.line,
    required this.lineStrong,
    required this.text,
    required this.muted,
    required this.accentText,
    required this.tint,
    required this.onTint,
    required this.panel,
    required this.isDark,
  });

  final Color page;
  final Color card;
  final Color soft;
  final Color line;
  final Color lineStrong;
  final Color text;
  final Color muted;
  final Color accentText;
  final Color tint;
  final Color onTint;
  final Color panel;
  final bool isDark;

  static const light = JatarePalette(
    page: JatareColors.paper,
    card: JatareColors.cardLight,
    soft: JatareColors.softLight,
    line: JatareColors.lineLight,
    lineStrong: JatareColors.lineStrongLight,
    text: JatareColors.textLight,
    muted: JatareColors.mutedLight,
    accentText: JatareColors.accentTextLight,
    tint: JatareColors.tintLight,
    onTint: JatareColors.onTintLight,
    panel: JatareColors.ink,
    isDark: false,
  );

  static const dark = JatarePalette(
    page: JatareColors.pageDark,
    card: JatareColors.cardDark,
    soft: JatareColors.softDark,
    line: JatareColors.lineDark,
    lineStrong: JatareColors.lineStrongDark,
    text: JatareColors.textDark,
    muted: JatareColors.mutedDark,
    accentText: JatareColors.accentTextDark,
    tint: JatareColors.tintDark,
    onTint: JatareColors.onTintDark,
    panel: JatareColors.cardDark,
    isDark: true,
  );

  static JatarePalette of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }
}

/// Расширение темы: палитра бренда + шрифты.
class JatareTheme extends ThemeExtension<JatareTheme> {
  const JatareTheme({required this.palette});

  final JatarePalette palette;

  @override
  JatareTheme copyWith({JatarePalette? palette}) =>
      JatareTheme(palette: palette ?? this.palette);

  @override
  JatareTheme lerp(ThemeExtension<JatareTheme>? other, double t) {
    if (other is! JatareTheme) return this;
    return JatareTheme(palette: t < 0.5 ? palette : other.palette);
  }
}

/// Собирает ThemeData для светлой и тёмной темы в стиле сайта.
class JatareThemeFactory {
  JatareThemeFactory._();

  static ThemeData light() => _build(JatarePalette.light, Brightness.light);

  static ThemeData dark() => _build(JatarePalette.dark, Brightness.dark);

  static ThemeData _build(JatarePalette p, Brightness brightness) {
    final textTheme = _textTheme(p);
    final colorScheme = ColorScheme.fromSeed(
      seedColor: JatareColors.coral,
      brightness: brightness,
    ).copyWith(
      primary: JatareColors.coral,
      onPrimary: JatareColors.ink,
      surface: p.page,
      onSurface: p.text,
      outline: p.line,
      error: const Color(0xFFC0392B),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: 'Inter',
      scaffoldBackgroundColor: p.page,
      colorScheme: colorScheme,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: p.page,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
        iconTheme: IconThemeData(color: p.text, size: 22),
      ),
      dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
      extensions: [JatareTheme(palette: p)],
    );
  }

  static TextTheme _textTheme(JatarePalette p) {
    // Заголовки — Inter Display (как --font-voice на сайте), текст — Inter.
    return TextTheme(
      displayLarge: TextStyle(
        fontFamily: 'InterDisplay',
        fontWeight: FontWeight.w700,
        fontSize: 40,
        height: 1.12,
        letterSpacing: -0.9,
        color: p.text,
      ),
      displayMedium: TextStyle(
        fontFamily: 'InterDisplay',
        fontWeight: FontWeight.w700,
        fontSize: 32,
        height: 1.15,
        letterSpacing: -0.6,
        color: p.text,
      ),
      headlineMedium: TextStyle(
        fontFamily: 'InterDisplay',
        fontWeight: FontWeight.w700,
        fontSize: 26,
        height: 1.18,
        letterSpacing: -0.4,
        color: p.text,
      ),
      headlineSmall: TextStyle(
        fontFamily: 'InterDisplay',
        fontWeight: FontWeight.w700,
        fontSize: 22,
        height: 1.2,
        letterSpacing: -0.3,
        color: p.text,
      ),
      titleLarge: TextStyle(
        fontFamily: 'Inter',
        fontWeight: FontWeight.w600,
        fontSize: 18,
        height: 1.3,
        color: p.text,
      ),
      titleMedium: TextStyle(
        fontFamily: 'Inter',
        fontWeight: FontWeight.w600,
        fontSize: 16,
        height: 1.3,
        color: p.text,
      ),
      bodyLarge: TextStyle(
        fontFamily: 'Inter',
        fontWeight: FontWeight.w400,
        fontSize: 16,
        height: 1.45,
        color: p.text,
      ),
      bodyMedium: TextStyle(
        fontFamily: 'Inter',
        fontWeight: FontWeight.w400,
        fontSize: 14.5,
        height: 1.45,
        color: p.text,
      ),
      bodySmall: TextStyle(
        fontFamily: 'Inter',
        fontWeight: FontWeight.w400,
        fontSize: 13,
        height: 1.45,
        color: p.muted,
      ),
      labelLarge: TextStyle(
        fontFamily: 'Inter',
        fontWeight: FontWeight.w600,
        fontSize: 15,
        height: 1.2,
        color: p.text,
      ),
    );
  }
}
