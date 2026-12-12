import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';

/// Interactive or preview-only 3x3 pattern grid with:
/// - Green Start dot, directional arrowheads along every segment, Amber End dot
/// - Segment interpolation so fast drags never skip intermediate dots
class PatternLockPad extends StatefulWidget {
  final List<int> pattern;
  final ValueChanged<List<int>>? onChanged;
  final bool interactive;
  final bool compact;
  final double size;
  final ValueChanged<bool>? onDrawingChanged;

  const PatternLockPad({
    super.key,
    required this.pattern,
    this.onChanged,
    this.interactive = true,
    this.compact = false,
    this.size = 240,
    this.onDrawingChanged,
  });

  @override
  State<PatternLockPad> createState() => _PatternLockPadState();
}

class _PatternLockPadState extends State<PatternLockPad> {
  Offset? _activeDragPoint;
  Offset? _lastPointerPos;
  int? _activePointerId;

  List<Offset> _dotCenters(double size) {
    final padding = size * 0.16;
    final usable = size - padding * 2;
    final step = usable / 2;
    final centers = <Offset>[];
    for (var row = 0; row < 3; row++) {
      for (var col = 0; col < 3; col++) {
        centers.add(Offset(padding + col * step, padding + row * step));
      }
    }
    return centers;
  }

  int? _hitTestDot(Offset localPos, double size) {
    final centers = _dotCenters(size);
    final hitRadius = widget.compact ? size * 0.12 : size * 0.135;
    for (var i = 0; i < centers.length; i++) {
      if ((localPos - centers[i]).distance <= hitRadius) {
        return i;
      }
    }
    return null;
  }

  void _appendDot(int dotIndex, List<int> current) {
    if (current.contains(dotIndex)) return;
    if (current.isNotEmpty) {
      final prev = current.last;
      final r1 = prev ~/ 3;
      final c1 = prev % 3;
      final r2 = dotIndex ~/ 3;
      final c2 = dotIndex % 3;
      if ((r1 + r2).isEven && (c1 + c2).isEven) {
        final mid = ((r1 + r2) ~/ 2) * 3 + ((c1 + c2) ~/ 2);
        if (!current.contains(mid)) {
          current.add(mid);
        }
      }
    }
    current.add(dotIndex);
    HapticFeedback.selectionClick();
  }

  void _startAt(int pointerId, Offset localPos) {
    if (!widget.interactive) return;
    if (_activePointerId != null && _activePointerId != pointerId) return;
    _activePointerId = pointerId;
    widget.onDrawingChanged?.call(true);
    final hit = _hitTestDot(localPos, widget.size);
    final next = <int>[];
    if (hit != null) {
      next.add(hit);
      HapticFeedback.selectionClick();
    }
    setState(() {
      _activeDragPoint = localPos;
      _lastPointerPos = localPos;
    });
    widget.onChanged?.call(next);
  }

  /// Samples intermediate points along fast drag segments so dots between two
  /// pointer samples are never skipped.
  void _updateAt(int pointerId, Offset localPos) {
    if (!widget.interactive || _activePointerId != pointerId) return;
    final next = List<int>.from(widget.pattern);
    final prev = _lastPointerPos ?? localPos;
    final dist = (localPos - prev).distance;
    final steps = math.max(1, (dist / 8.0).ceil());

    var changed = false;
    for (var s = 1; s <= steps; s++) {
      final sample = Offset.lerp(prev, localPos, s / steps)!;
      final hit = _hitTestDot(sample, widget.size);
      if (hit != null && !next.contains(hit)) {
        _appendDot(hit, next);
        changed = true;
      }
    }

    if (changed) {
      widget.onChanged?.call(next);
    }
    setState(() {
      _activeDragPoint = localPos;
      _lastPointerPos = localPos;
    });
  }

  void _endDrag(int pointerId) {
    if (!widget.interactive || _activePointerId != pointerId) return;
    _activePointerId = null;
    widget.onDrawingChanged?.call(false);
    setState(() {
      _activeDragPoint = null;
      _lastPointerPos = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final painter = _PatternPainter(
      pattern: widget.pattern,
      centers: _dotCenters(widget.size),
      activeDragPoint: _activeDragPoint,
      compact: widget.compact,
      isDark: isDark,
    );

    final content = Semantics(
      label: widget.interactive
          ? '3 by 3 pattern lock pad'
          : 'Saved pattern sequence ${widget.pattern.map((d) => d + 1).join(" to ")}',
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: CustomPaint(painter: painter),
      ),
    );

    if (!widget.interactive) {
      return content;
    }

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _startAt(e.pointer, e.localPosition),
      onPointerMove: (e) => _updateAt(e.pointer, e.localPosition),
      onPointerUp: (e) => _endDrag(e.pointer),
      onPointerCancel: (e) => _endDrag(e.pointer),
      child: content,
    );
  }
}

class _PatternPainter extends CustomPainter {
  final List<int> pattern;
  final List<Offset> centers;
  final Offset? activeDragPoint;
  final bool compact;
  final bool isDark;

  _PatternPainter({
    required this.pattern,
    required this.centers,
    required this.activeDragPoint,
    required this.compact,
    required this.isDark,
  });

  static const Color _startColor = Color(0xFF22C55E);
  static const Color _midColor = Color(0xFF7C5CFF);
  static const Color _endColor = Color(0xFFF59E0B);

  Color _colorAtRatio(double t) {
    if (t <= 0.5) {
      return Color.lerp(_startColor, _midColor, t * 2)!;
    }
    return Color.lerp(_midColor, _endColor, (t - 0.5) * 2)!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final segmentCount = math.max(1, pattern.length - 1);
    final strokeWidth = compact ? 2.6 : 4.2;

    for (var i = 0; i < pattern.length - 1; i++) {
      final p1 = centers[pattern[i]];
      final p2 = centers[pattern[i + 1]];
      final segColor = _colorAtRatio((i + 0.5) / segmentCount);

      final linePaint = Paint()
        ..color = segColor.withOpacity(0.92)
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      canvas.drawLine(p1, p2, linePaint);

      _drawArrowHead(canvas, p1, p2, segColor);
    }

    if (activeDragPoint != null && pattern.isNotEmpty) {
      final lastPt = centers[pattern.last];
      final dragPaint = Paint()
        ..color = _midColor.withOpacity(0.5)
        ..strokeWidth = strokeWidth * 0.85
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(lastPt, activeDragPoint!, dragPaint);
    }

    for (var i = 0; i < centers.length; i++) {
      final c = centers[i];
      final orderIndex = pattern.indexOf(i);
      final isSelected = orderIndex != -1;
      final isStart = isSelected && orderIndex == 0;
      final isEnd =
          isSelected && pattern.length > 1 && orderIndex == pattern.length - 1;

      if (!isSelected) {
        final idleDotPaint = Paint()
          ..color = (isDark ? Colors.white : AppColors.lightInkPrimary)
              .withOpacity(compact ? 0.22 : 0.24);
        canvas.drawCircle(c, compact ? 3.2 : 6.0, idleDotPaint);
        continue;
      }

      final ratio =
          pattern.length <= 1 ? 0.0 : orderIndex / (pattern.length - 1);
      final dotColor = _colorAtRatio(ratio);

      final haloPaint = Paint()
        ..color = dotColor.withOpacity(isStart || isEnd ? 0.28 : 0.18)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(
        c,
        compact ? (isStart || isEnd ? 7.5 : 5.5) : (isStart || isEnd ? 18 : 14),
        haloPaint,
      );

      if (isEnd && !compact) {
        final ringPaint = Paint()
          ..color = _endColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0;
        canvas.drawCircle(c, 15, ringPaint);
      }
      if (isStart && !compact) {
        final ringPaint = Paint()
          ..color = _startColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2;
        canvas.drawCircle(c, 16, ringPaint);
      }

      final corePaint = Paint()..color = dotColor;
      canvas.drawCircle(c, compact ? 4.0 : 8.5, corePaint);

      if (!compact) {
        final tp = TextPainter(
          text: TextSpan(
            text: '${orderIndex + 1}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
      }
    }
  }

  void _drawArrowHead(Canvas canvas, Offset p1, Offset p2, Color color) {
    final vec = p2 - p1;
    final len = vec.distance;
    if (len < 12) return;
    final angle = math.atan2(vec.dy, vec.dx);
    final tip = Offset.lerp(p1, p2, 0.56)!;
    final arrowLen = compact ? 6.2 : 10.5;
    const spread = 0.52;

    final leftWing = Offset(
      tip.dx - arrowLen * math.cos(angle - spread),
      tip.dy - arrowLen * math.sin(angle - spread),
    );
    final rightWing = Offset(
      tip.dx - arrowLen * math.cos(angle + spread),
      tip.dy - arrowLen * math.sin(angle + spread),
    );

    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(leftWing.dx, leftWing.dy)
      ..lineTo(rightWing.dx, rightWing.dy)
      ..close();

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, fill);
  }

  @override
  bool shouldRepaint(covariant _PatternPainter oldDelegate) {
    return oldDelegate.pattern != pattern ||
        oldDelegate.activeDragPoint != activeDragPoint ||
        oldDelegate.isDark != isDark ||
        oldDelegate.compact != compact;
  }
}
