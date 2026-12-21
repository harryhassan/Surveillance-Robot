import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../services/map_data.dart';
import '../utils/map_math.dart';

/// Map tab colours (also used by the legend).
class MapColors {
  static const planned = Color(0xFFE53935); // raw A* (red)
  static const smoothed = Color(0xFF43A047); // spline (green)
  static const robot = Color(0xFF1E88E5); // blue
  static const goal = Color(0xFFFB8C00); // orange
  static const initialPose = Color(0xFF8E24AA); // purple
  static const background = Color(0xFF263238);
}

/// Draws the occupancy grid, both paths, the goal and the robot, in scene
/// coordinates (1 unit = 1 map cell). Stroke widths and marker sizes are
/// divided by the current zoom so they stay constant on screen.
class MapPainter extends CustomPainter {
  MapPainter({
    required this.data,
    required this.transform,
    this.dragFrom,
    this.dragTo,
    this.dragColor = MapColors.goal,
  }) : super(repaint: Listenable.merge([data, transform]));

  final MapData data;
  final TransformationController transform;
  final Offset? dragFrom;
  final Offset? dragTo;
  final Color dragColor;

  /// Robot footprint radius (TurtleBot3 Waffle ≈ 0.22 m).
  static const robotRadiusM = 0.22;

  @override
  void paint(Canvas canvas, Size size) {
    final info = data.info;
    final img = data.image;
    if (info == null || img == null) return;
    final px = 1 / transform.value.getMaxScaleOnAxis(); // 1 screen px

    canvas.drawImage(
        img, Offset.zero, Paint()..filterQuality = FilterQuality.none);

    Offset sc(double x, double y) => worldToScene(info, x, y);

    // Paths: dashed red A* underneath with waypoint dots, solid green B-spline on top.
    final raw = data.planned.map((p) => sc(p.$1, p.$2)).toList();
    _dashedPolyline(
      canvas,
      raw,
      MapColors.planned.withValues(alpha: 0.85),
      1.6 * px,
      dash: 7 * px,
      gap: 5 * px,
    );
    final dot = Paint()..color = MapColors.planned;
    for (final p in raw) {
      canvas.drawCircle(p, 3.0 * px, dot);
    }
    _polyline(canvas, data.smoothed.map((p) => sc(p.$1, p.$2)).toList(),
        MapColors.smoothed, 3.2 * px);

    // Goal.
    final g = data.goal;
    if (g != null) {
      final c = sc(g.x, g.y);
      canvas.drawCircle(
          c,
          8 * px,
          Paint()
            ..color = MapColors.goal
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5 * px);
      canvas.drawCircle(c, 3 * px, Paint()..color = MapColors.goal);
      if (g.yaw != null) {
        _arrow(canvas, c, g.yaw!, 22 * px, MapColors.goal, 2.5 * px);
      }
    }

    // Robot.
    final r = data.robot;
    if (r != null) {
      final c = sc(r.x, r.y);
      final radius = math.max(robotRadiusM / info.resolution, 7 * px);
      canvas.drawCircle(
          c, radius, Paint()..color = MapColors.robot.withValues(alpha: 0.35));
      canvas.drawCircle(
          c,
          radius,
          Paint()
            ..color = MapColors.robot
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2 * px);
      _arrow(canvas, c, r.yaw, radius + 12 * px, MapColors.robot, 2.5 * px);
    }

    // Drag preview (goal heading / initial pose).
    if (dragFrom != null) {
      canvas.drawCircle(dragFrom!, 4 * px, Paint()..color = dragColor);
      if (dragTo != null && (dragTo! - dragFrom!).distance > 2 * px) {
        _arrow(canvas, dragFrom!, sceneDragYaw(dragFrom!, dragTo!),
            (dragTo! - dragFrom!).distance, dragColor, 3 * px);
      }
    }
  }

  void _polyline(Canvas canvas, List<Offset> pts, Color color, double width) {
    if (pts.length < 2) return;
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round);
  }

  void _dashedPolyline(
    Canvas canvas,
    List<Offset> pts,
    Color color,
    double width, {
    required double dash,
    required double gap,
  }) {
    if (pts.length < 2) return;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    final step = dash + gap;
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      final total = (b - a).distance;
      if (total < 1e-4) continue;
      final dir = (b - a) / total;
      var dist = 0.0;
      while (dist < total) {
        final end = math.min(dist + dash, total);
        canvas.drawLine(a + dir * dist, a + dir * end, paint);
        dist += step;
      }
    }
  }

  /// Arrow from [from] pointing along world [yaw] (scene y is down).
  void _arrow(Canvas canvas, Offset from, double yaw, double length,
      Color color, double width) {
    final dir = Offset(math.cos(yaw), -math.sin(yaw));
    final tip = from + dir * length;
    final paint = Paint()
      ..color = color
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(from, tip, paint);
    final head = width * 3.5;
    for (final a in [2.6, -2.6]) {
      final d = Offset(math.cos(yaw + a), -math.sin(yaw + a));
      canvas.drawLine(tip, tip + d * head, paint);
    }
  }

  @override
  bool shouldRepaint(MapPainter old) =>
      old.dragFrom != dragFrom ||
      old.dragTo != dragTo ||
      old.dragColor != dragColor ||
      old.data != data;
}
