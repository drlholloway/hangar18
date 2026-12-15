import 'package:material_ui/material_ui.dart';

/// A small line of recent values, scaled to its own range.
class Sparkline extends StatelessWidget {
  const Sparkline({super.key, required this.values, this.color});
  final List<double> values;
  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.infinite,
    painter: _SparkPainter(
      values,
      color ?? Theme.of(context).colorScheme.primary,
    ),
  );
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.color);
  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2 || size.isEmpty) return;
    var lo = values.first, hi = values.first;
    for (final v in values) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    // A flat signal draws through the middle instead of dividing by zero.
    final span = hi - lo;
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = size.width * i / (values.length - 1);
      final t = span == 0 ? 0.5 : (values[i] - lo) / span;
      final y = size.height - 1 - t * (size.height - 2);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_SparkPainter old) => true;
}
