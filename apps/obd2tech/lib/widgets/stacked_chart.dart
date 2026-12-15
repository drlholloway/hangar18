import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// One signal on a [StackedChart].
class ChartSeries {
  const ChartSeries({
    required this.label,
    required this.unit,
    required this.t,
    required this.v,
    this.decimals = 1,
  });
  final String label;
  final String unit;

  /// Sample times in seconds, ascending.
  final List<double> t;
  final List<double> v;
  final int decimals;
}

typedef ChartMark = ({double t, String text});

/// A text state against time (open or closed loop, a gear, a switch),
/// drawn as a colored strip above the lanes.
class ChartBand {
  const ChartBand({required this.label, required this.t, required this.text});
  final String label;

  /// When the state changed, in seconds, ascending, and what it became.
  final List<double> t;
  final List<String> text;
}

/// Strip colors: quieter than the lines below them, and closed loop (the
/// normal state) is always the same green.
Color bandColor(String state, int index) {
  const others = [
    Color(0xFFB07A12),
    Color(0xFF5F6F7A),
    Color(0xFF7A4FB5),
    Color(0xFF1E8A9A),
  ];
  return state.startsWith('closed loop')
      ? const Color(0xFF2B8A6E)
      : others[index % others.length];
}

/// Splits a chart selection entry into its signal keys: `rpm` is a lane of
/// one, `stft_b1+evap_purge_pct` two signals sharing a lane.
List<String> laneKeys(String entry) => entry.split('+');

const chartPalette = [
  Color(0xFF2B8A6E),
  Color(0xFFC9482B),
  Color(0xFF2B5FB8),
  Color(0xFFB07A12),
  Color(0xFF7A4FB5),
  Color(0xFF1E8A9A),
];

/// Signals against a shared time axis, one lane each, the way a data logger
/// shows them: every lane scales to its own range, so an rpm trace and a
/// fuel trim can be read together. Touch or hover to read values at a
/// moment; the driver's marks are drawn as flags. A lane can hold two
/// signals, each on its own scale. With [onZoom] set, pinching (or a
/// trackpad pinch) zooms and a two-finger drag pans.
class StackedChart extends StatefulWidget {
  const StackedChart({
    super.key,
    required this.lanes,
    required this.tMin,
    required this.tMax,
    this.marks = const [],
    this.bands = const [],
    this.onZoom,
    this.limitMin = 0,
    this.limitMax = double.infinity,
  });

  /// One signal per lane.
  StackedChart.single({
    Key? key,
    required List<ChartSeries> series,
    required double tMin,
    required double tMax,
    List<ChartMark> marks = const [],
  }) : this(
         key: key,
         lanes: [
           for (final s in series) [s],
         ],
         tMin: tMin,
         tMax: tMax,
         marks: marks,
       );

  /// Each lane's signals: one, or two overlaid.
  final List<List<ChartSeries>> lanes;
  final double tMin;
  final double tMax;
  final List<ChartMark> marks;
  final List<ChartBand> bands;

  /// Called with the new time range when the user zooms or pans. The range
  /// stays inside [limitMin] to [limitMax].
  final void Function(double tMin, double tMax)? onZoom;
  final double limitMin;
  final double limitMax;

  static const bandHeight = 20.0;

  /// Height that gives [lanes] lanes comfortable room.
  static double heightFor(int lanes, {int bands = 0}) =>
      lanes * 104.0 + 26 + bands * bandHeight;

  @override
  State<StackedChart> createState() => _StackedChartState();
}

class _StackedChartState extends State<StackedChart> {
  /// Cursor position as a fraction of the plot width, or null.
  double? _cursor;

  double _fraction(Offset local, double width) =>
      ((local.dx - _ChartPainter.left) /
              (width - _ChartPainter.left - _ChartPainter.right))
          .clamp(0.0, 1.0);

  void _move(Offset local, double width) =>
      setState(() => _cursor = _fraction(local, width));

  // Where a pinch started: the range then, and the time under the fingers.
  double _startMin = 0, _startSpan = 1, _anchor = 0;

  void _zoomTo(double span, double anchor, double fraction) {
    final zoom = widget.onZoom;
    if (zoom == null || !widget.limitMax.isFinite) return;
    final whole = widget.limitMax - widget.limitMin;
    if (whole <= 0) return;
    final s = span.clamp(math.min(whole, math.max(2.0, whole / 500)), whole);
    final lo = (anchor - fraction * s).clamp(
      widget.limitMin,
      widget.limitMax - s,
    );
    zoom(lo, lo + s);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) => MouseRegion(
        onHover: (e) => _move(e.localPosition, box.maxWidth),
        onExit: (_) => setState(() => _cursor = null),
        child: Listener(
          // A mouse has no pinch: a horizontal scroll pans, and a scale
          // event (where the platform sends one) zooms.
          onPointerSignal: (e) {
            if (widget.onZoom == null) return;
            final span = widget.tMax - widget.tMin;
            final f = _fraction(e.localPosition, box.maxWidth);
            if (e is PointerScaleEvent) {
              _zoomTo(span / e.scale, widget.tMin + f * span, f);
            } else if (e is PointerScrollEvent &&
                e.scrollDelta.dx.abs() > e.scrollDelta.dy.abs()) {
              final shift = e.scrollDelta.dx / box.maxWidth * span;
              _zoomTo(span, widget.tMin + shift, 0);
            }
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _move(d.localPosition, box.maxWidth),
            onScaleStart: (d) {
              _startMin = widget.tMin;
              _startSpan = math.max(widget.tMax - widget.tMin, 1e-6);
              _anchor =
                  _startMin +
                  _fraction(d.localFocalPoint, box.maxWidth) * _startSpan;
            },
            onScaleUpdate: (d) {
              if (d.pointerCount < 2 || widget.onZoom == null) {
                _move(d.localFocalPoint, box.maxWidth);
                return;
              }
              // Two fingers: spread to zoom, slide to pan. The moment that
              // was under the fingers stays under them.
              final scale = d.horizontalScale == 1.0
                  ? d.scale
                  : d.horizontalScale;
              _zoomTo(
                _startSpan / scale.clamp(0.01, 100.0),
                _anchor,
                _fraction(d.localFocalPoint, box.maxWidth),
              );
            },
            child: CustomPaint(
              size: Size.infinite,
              painter: _ChartPainter(
                lanes: widget.lanes,
                bands: widget.bands,
                tMin: widget.tMin,
                tMax: math.max(widget.tMax, widget.tMin + 1),
                marks: widget.marks,
                cursor: _cursor,
                scheme: t.colorScheme,
                // Painters take their text style from the theme, so test
                // renders use the loaded font.
                text: t.textTheme.labelSmall ?? const TextStyle(fontSize: 11),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.lanes,
    required this.bands,
    required this.tMin,
    required this.tMax,
    required this.marks,
    required this.cursor,
    required this.scheme,
    required this.text,
  });

  static const left = 8.0, right = 8.0, axis = 22.0;

  final List<List<ChartSeries>> lanes;
  final List<ChartBand> bands;
  final double tMin, tMax;
  final List<ChartMark> marks;
  final double? cursor;
  final ColorScheme scheme;
  final TextStyle text;

  double _label(
    Canvas c,
    String s,
    Offset at, {
    Color? color,
    bool right = false,
    bool bold = false,
    double maxWidth = 400,
  }) {
    final p = TextPainter(
      text: TextSpan(
        text: s,
        style: text.copyWith(
          color: color ?? scheme.onSurfaceVariant,
          fontWeight: bold ? FontWeight.w600 : null,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    p.paint(c, right ? at - Offset(p.width, 0) : at);
    return p.width;
  }

  static String clock(double s) {
    final m = s ~/ 60;
    return '$m:${(s - m * 60).floor().toString().padLeft(2, '0')}';
  }

  /// Index of the last sample at or before [time], or -1.
  static int _at(List<double> t, double time) {
    var lo = 0, hi = t.length - 1, found = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (t[mid] <= time) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return found;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bandsH = bands.length * StackedChart.bandHeight;
    if (lanes.isEmpty || size.height < axis + bandsH + 20) return;
    final plotW = size.width - left - right;
    final laneH = (size.height - axis - bandsH) / lanes.length;
    final span = tMax - tMin;
    double x(double time) => left + (time - tMin) / span * plotW;
    final grid = Paint()
      ..color = scheme.outlineVariant
      ..strokeWidth = 1;
    final cursorT = cursor == null ? null : tMin + cursor! * span;

    // Text states: one strip each, a color per distinct state.
    for (var b = 0; b < bands.length; b++) {
      final band = bands[b];
      final top = b * StackedChart.bandHeight;
      final n = math.min(band.t.length, band.text.length);
      final colors = <String, Color>{};
      // Closed loop keeps its color wherever it first appears.
      var others = 0;
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(left, top, size.width - right, top + 18));
      for (var k = 0; k < n; k++) {
        final color = colors.putIfAbsent(
          band.text[k],
          () => bandColor(
            band.text[k],
            band.text[k].startsWith('closed loop') ? 0 : others++,
          ),
        );
        final from = math.max(band.t[k], tMin);
        final to = math.min(k + 1 < n ? band.t[k + 1] : tMax, tMax);
        if (to <= from || band.text[k].isEmpty) continue;
        final x0 = x(from), x1 = x(to);
        canvas.drawRect(
          Rect.fromLTRB(x0, top + 2, x1, top + 18),
          Paint()..color = color.withValues(alpha: 0.28),
        );
        canvas.drawRect(
          Rect.fromLTRB(x0, top + 2, math.min(x0 + 2, x1), top + 18),
          Paint()..color = color,
        );
        if (x1 - x0 > 44) {
          _label(
            canvas,
            band.text[k],
            Offset(x0 + 5, top + 3),
            color: scheme.onSurface,
            maxWidth: x1 - x0 - 8,
          );
        }
      }
      canvas.restore();
    }

    var colorIndex = 0;
    for (var i = 0; i < lanes.length; i++) {
      final lane = lanes[i];
      final top = bandsH + i * laneH;
      final plotTop = top + 20, plotBottom = top + laneH - 6;
      canvas.drawLine(
        Offset(left, top + laneH),
        Offset(size.width - right, top + laneH),
        grid,
      );
      var headLeft = left;
      var headRight = size.width - right;
      // The second signal's value is drawn first, so the first signal's
      // sits to its left: the same order as the names.
      final values = <(String, Color)>[];

      for (var j = 0; j < lane.length; j++) {
        final s = lane[j];
        final color = chartPalette[colorIndex++ % chartPalette.length];
        final shared = lane.length > 1;

        // Visible samples, with one on each side so lines reach the
        // edges.
        final n = math.min(s.t.length, s.v.length);
        final first = math.max(0, _at(s.t, tMin));
        var last = _at(s.t, tMax);
        if (last < n - 1) last++;
        if (last > n - 1) last = n - 1;
        var lo = double.infinity, hi = double.negativeInfinity;
        for (var k = first; k <= last && k < s.v.length; k++) {
          lo = math.min(lo, s.v[k]);
          hi = math.max(hi, s.v[k]);
        }
        final empty = lo > hi;
        if (!empty && hi - lo < 1e-9) {
          // A flat signal sits in the middle of its lane.
          lo -= 1;
          hi += 1;
        }
        double y(double v) =>
            plotBottom - (v - lo) / (hi - lo) * (plotBottom - plotTop);

        if (!empty) {
          canvas.save();
          canvas.clipRect(
            Rect.fromLTRB(left, top, size.width - right, top + laneH),
          );
          final line = Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..strokeJoin = StrokeJoin.round
            ..isAntiAlias = true;
          final path = Path();
          final count = last - first + 1;
          if (count <= plotW * 2) {
            for (var k = first; k <= last; k++) {
              final p = Offset(x(s.t[k]), y(s.v[k]));
              k == first ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
            }
          } else {
            // More samples than pixels: keep each pixel column's extremes
            // so a one-sample spike still shows.
            var k = first;
            var started = false;
            while (k <= last) {
              final px = x(s.t[k]).floorToDouble();
              var mn = s.v[k], mx = s.v[k];
              k++;
              while (k <= last && x(s.t[k]).floorToDouble() == px) {
                mn = math.min(mn, s.v[k]);
                mx = math.max(mx, s.v[k]);
                k++;
              }
              if (!started) {
                path.moveTo(px, y(mn));
                started = true;
              } else {
                path.lineTo(px, y(mn));
              }
              if (mx != mn) path.lineTo(px, y(mx));
            }
          }
          canvas.drawPath(path, line);
          canvas.restore();
        }

        // Lane header: names on the left, values on the right. With a
        // cursor it is the value at that moment, otherwise the newest.
        final idx = empty
            ? -1
            : cursorT == null
            ? math.min(last, s.v.length - 1)
            : math.min(_at(s.t, cursorT), n - 1);
        final value = idx < 0 ? '-' : s.v[idx].toStringAsFixed(s.decimals);
        values.add(('$value ${s.unit}'.trim(), color));
        if (j > 0) {
          headLeft += _label(
            canvas,
            '  ·  ',
            Offset(headLeft, top + 3),
            color: scheme.outline,
          );
        }
        headLeft += _label(
          canvas,
          s.label,
          Offset(headLeft, top + 3),
          color: shared ? color : scheme.onSurface,
          bold: shared,
          // Room is kept for the values on the right; of the rest, the
          // first name leaves the second at least a short one.
          maxWidth: math.max(
            40,
            left +
                plotW -
                80 * lane.length -
                headLeft -
                (j < lane.length - 1 ? 70 : 0),
          ),
        );
        if (!empty) {
          // Each signal has its own scale: the first one's limits on the
          // left edge, the second one's on the right.
          final edge = j == 0 ? left : size.width - right;
          final scaleColor = shared ? color : null;
          _label(
            canvas,
            hi.toStringAsFixed(s.decimals),
            Offset(edge, plotTop),
            color: scaleColor,
            right: j > 0,
          );
          _label(
            canvas,
            lo.toStringAsFixed(s.decimals),
            Offset(edge, plotBottom - 13),
            color: scaleColor,
            right: j > 0,
          );
        }
      }
      for (final (text, color) in values.reversed) {
        headRight -=
            _label(
              canvas,
              text,
              Offset(headRight, top + 3),
              color: color,
              right: true,
              bold: true,
            ) +
            12;
      }
    }

    // Time axis.
    final plotBottom = size.height - axis;
    const ticks = 4;
    for (var k = 0; k <= ticks; k++) {
      final time = tMin + span * k / ticks;
      final px = x(time);
      canvas.drawLine(Offset(px, plotBottom), Offset(px, plotBottom + 4), grid);
      _label(
        canvas,
        clock(time),
        Offset(px + (k == ticks ? 0 : 3), plotBottom + 6),
        right: k == ticks,
      );
    }

    // The driver's marks.
    final flag = Paint()
      ..color = scheme.error
      ..strokeWidth = 1.2;
    for (final m in marks) {
      if (m.t < tMin || m.t > tMax) continue;
      final px = x(m.t);
      for (var yy = bandsH; yy < plotBottom; yy += 7) {
        canvas.drawLine(Offset(px, yy), Offset(px, yy + 4), flag);
      }
      final toRight = px < size.width - 120;
      _label(
        canvas,
        m.text,
        Offset(px + (toRight ? 4 : -4), plotBottom - 15),
        color: scheme.error,
        right: !toRight,
        maxWidth: 110,
      );
    }

    if (cursorT != null) {
      final px = x(cursorT);
      canvas.drawLine(
        Offset(px, 0),
        Offset(px, plotBottom),
        Paint()
          ..color = scheme.onSurface
          ..strokeWidth = 1,
      );
      final toRight = px < size.width - 60;
      _label(
        canvas,
        clock(cursorT),
        Offset(px + (toRight ? 4 : -4), plotBottom - 30),
        color: scheme.onSurface,
        right: !toRight,
        bold: true,
      );
    }
  }

  @override
  bool shouldRepaint(_ChartPainter old) => true;
}
