import 'package:material_ui/material_ui.dart';

import 'jatare_theme.dart';

/// Логотип Jatare: кольцо с «выкушенным» сегментом и коралловая точка.
///
/// Повторяет `brand_mark.html` с сайта: кольцо рисуется цветом текста,
/// точка — коралловым акцентом бренда.
class JatareMark extends StatelessWidget {
  const JatareMark({super.key, this.size = 28, this.color, this.dotColor});

  final double size;
  final Color? color;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _MarkPainter(
          ring: color ?? p.text,
          dot: dotColor ?? JatareColors.coral,
        ),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter({required this.ring, required this.dot});

  final Color ring;
  final Color dot;

  @override
  void paint(Canvas canvas, Size size) {
    // Логический вьюбокс совпадает с SVG с сайта: viewBox="12 12 76 76".
    const vbOrigin = 12.0;
    const vbSize = 76.0;
    final scale = size.width / vbSize;
    canvas.save();
    canvas.scale(scale);
    canvas.translate(-vbOrigin, -vbOrigin);

    // Кольцо: дуга почти полного круга, разрыв в правом верхнем углу под точку.
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 15
      ..color = ring
      ..strokeCap = StrokeCap.butt;
    const center = Offset(50, 50);
    const radius = 30.5;
    // Разрыв там же, где в SVG (`mark.svg`): дуга идёт от -15° на 300°, оставляя
    // 60° пустоты с центром в -45° — в правом верхнем углу, ровно под точку.
    // Углы — в радианах, отсчёт по часовой стрелке (ось Y вниз, как в canvas).
    const startAngle = -0.261799; // -15°
    const sweepAngle = 5.235988; // 300°
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepAngle,
      false,
      ringPaint,
    );

    // Коралловая точка в разрыве.
    final dotPaint = Paint()..color = dot;
    canvas.drawCircle(const Offset(76.16, 23.84), 10, dotPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.ring != ring || old.dot != dot;
}

/// Логотип с надписью «jatare» — для шапки и экрана входа.
class JatareLogo extends StatelessWidget {
  const JatareLogo({super.key, this.markSize = 30, this.wordColor, this.showWord = true});

  final double markSize;
  final Color? wordColor;
  final bool showWord;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        JatareMark(size: markSize),
        if (showWord) ...[
          SizedBox(width: markSize * 0.3),
          Text(
            'jatare',
            style: TextStyle(
              fontFamily: 'InterDisplay',
              fontWeight: FontWeight.w700,
              fontSize: markSize * 0.92,
              height: 1,
              letterSpacing: -0.5,
              color: wordColor ?? p.text,
            ),
          ),
        ],
      ],
    );
  }
}
