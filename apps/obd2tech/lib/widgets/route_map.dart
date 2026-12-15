import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// One recorded position, with the value of the signal the route is
/// colored by at that moment (null where there was none yet).
typedef RoutePoint = ({double lat, double lon, double? value});

/// The drive as a line on a plain background, colored by a signal: blue at
/// the low end of its range, red at the high end. No map tiles are
/// fetched; the app makes no network calls, so this is the shape of the
/// route with a scale bar, north up.
class RouteMap extends StatelessWidget {
  const RouteMap({
    super.key,
    required this.points,
    this.legend = '',
    this.format,
  });

  final List<RoutePoint> points;

  /// The name and unit of the signal behind the colors.
  final String legend;

  /// Formats a value for the legend's ends.
  final String Function(double value)? format;

  /// Blue through green and yellow to red, for [f] from 0 to 1.
  static Color ramp(double f) =>
      HSVColor.fromAHSV(1, 230 * (1 - f.clamp(0.0, 1.0)), 0.78, 0.86).toColor();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return CustomPaint(
      size: Size.infinite,
      painter: _RoutePainter(
        points: points,
        legend: legend,
        format: format ?? (v) => v.toStringAsFixed(1),
        scheme: t.colorScheme,
        text: t.textTheme.labelSmall ?? const TextStyle(fontSize: 11),
      ),
    );
  }
}

class _RoutePainter extends CustomPainter {
  _RoutePainter({
    required this.points,
    required this.legend,
    required this.format,
    required this.scheme,
    required this.text,
  });

  final List<RoutePoint> points;
  final String legend;
  final String Function(double) format;
  final ColorScheme scheme;
  final TextStyle text;

  double _label(
    Canvas c,
    String s,
    Offset at, {
    bool right = false,
    Color? color,
  }) {
    final p = TextPainter(
      text: TextSpan(
        text: s,
        style: text.copyWith(color: color ?? scheme.onSurfaceVariant),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    p.paint(c, right ? at - Offset(p.width, 0) : at);
    return p.width;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    const pad = 14.0, footer = 30.0;
    var minLat = double.infinity, maxLat = -double.infinity;
    var minLon = double.infinity, maxLon = -double.infinity;
    var lo = double.infinity, hi = -double.infinity;
    for (final p in points) {
      minLat = math.min(minLat, p.lat);
      maxLat = math.max(maxLat, p.lat);
      minLon = math.min(minLon, p.lon);
      maxLon = math.max(maxLon, p.lon);
      final v = p.value;
      if (v != null) {
        lo = math.min(lo, v);
        hi = math.max(hi, v);
      }
    }
    // Flat projection, fine over the length of a drive: a degree of
    // longitude shrinks with the cosine of the latitude.
    const metersPerDegree = 111320.0;
    final kx =
        metersPerDegree * math.cos((minLat + maxLat) / 2 * math.pi / 180);
    final widthM = math.max((maxLon - minLon) * kx, 20.0);
    final heightM = math.max((maxLat - minLat) * metersPerDegree, 20.0);
    final plot = Rect.fromLTRB(
      pad,
      pad,
      size.width - pad,
      size.height - pad - footer,
    );
    if (plot.width <= 0 || plot.height <= 0) return;
    final scale = math.min(plot.width / widthM, plot.height / heightM);
    final cx = (minLon + maxLon) / 2, cy = (minLat + maxLat) / 2;
    Offset at(RoutePoint p) => Offset(
      plot.center.dx + (p.lon - cx) * kx * scale,
      plot.center.dy - (p.lat - cy) * metersPerDegree * scale,
    );

    final colored = lo <= hi;
    final range = hi - lo < 1e-9 ? 1.0 : hi - lo;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;
    for (var i = 1; i < points.length; i++) {
      final v = points[i].value;
      line.color = !colored || v == null
          ? scheme.outline
          : RouteMap.ramp((v - lo) / range);
      canvas.drawLine(at(points[i - 1]), at(points[i]), line);
    }

    // Start (hollow) and end (filled).
    final start = at(points.first), end = at(points.last);
    canvas.drawCircle(start, 6, Paint()..color = scheme.surface);
    canvas.drawCircle(
      start,
      6,
      Paint()
        ..color = scheme.onSurface
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawCircle(end, 6, Paint()..color = scheme.onSurface);

    // Scale bar: a round distance that takes up to a quarter of the width.
    final want = plot.width / 4 / scale;
    var bar = 10.0;
    for (final step in const [
      20.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0,
      20000.0, 50000.0, 100000.0, //
    ]) {
      if (step <= want) bar = step;
    }
    final by = size.height - footer + 12;
    final ink = Paint()
      ..color = scheme.onSurfaceVariant
      ..strokeWidth = 1.5;
    canvas.drawLine(Offset(pad, by), Offset(pad + bar * scale, by), ink);
    canvas.drawLine(Offset(pad, by - 4), Offset(pad, by + 4), ink);
    canvas.drawLine(
      Offset(pad + bar * scale, by - 4),
      Offset(pad + bar * scale, by + 4),
      ink,
    );
    _label(
      canvas,
      bar >= 1000
          ? '${(bar / 1000).toStringAsFixed(0)} km'
          : '${bar.toInt()} m',
      Offset(pad + bar * scale + 6, by - 7),
    );

    // Color legend, on the right.
    if (colored) {
      const w = 90.0;
      final x1 = size.width - pad, x0 = x1 - w;
      final hiW = _label(canvas, format(hi), Offset(x1, by + 5), right: true);
      _label(canvas, format(lo), Offset(x0, by + 5));
      canvas.drawRect(
        Rect.fromLTRB(x0, by - 6, x1, by + 2),
        Paint()
          ..shader = LinearGradient(
            colors: [for (var i = 0; i <= 8; i++) RouteMap.ramp(i / 8)],
          ).createShader(Rect.fromLTRB(x0, 0, x1, 1)),
      );
      if (legend.isNotEmpty && hiW < w) {
        _label(
          canvas,
          legend,
          Offset(x0 - 8, by - 7),
          right: true,
          color: scheme.onSurface,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_RoutePainter old) =>
      old.points != points || old.legend != legend || old.scheme != scheme;
}
