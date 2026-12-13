import 'dart:math' as math;

import 'bezier_curve.dart';

/// Raw sample recorded from an Android Stylus (e.g. S-Pen) stroke.
class StylusStrokeSample {
  const StylusStrokeSample({
    required this.position,
    required this.elapsedSeconds,
    this.pressure = 1.0,
  });

  final Vec2 position;
  final double elapsedSeconds;
  final double pressure;
}

/// Simplified smooth path control node with editable Cubic Bézier handles.
class FittedPathNode {
  const FittedPathNode({
    required this.timeSeconds,
    required this.position,
    required this.inHandle,
    required this.outHandle,
    this.pressure = 1.0,
  });

  final double timeSeconds;
  final Vec2 position;

  /// Relative offset from [position] for incoming spatial tangent handle.
  final Vec2 inHandle;

  /// Relative offset from [position] for outgoing spatial tangent handle.
  final Vec2 outHandle;
  final double pressure;

  Map<String, dynamic> toJson() => {
        'time': timeSeconds,
        'x': position.x,
        'y': position.y,
        'inHandle': inHandle.toJson(),
        'outHandle': outHandle.toJson(),
        'pressure': pressure,
      };
}

/// Converts raw stylus strokes into silky-smooth Cubic Bézier motion paths.
///
/// Pipeline:
/// 1. Distance deduplication
/// 2. Multi-pass moving-average smoothing (configurable for shaky hands)
/// 3. Ramer-Douglas-Peucker simplification to compact keyframe count
/// 4. Catmull-Rom to Cubic Bézier tangent estimation for smooth C1 handles
class PathFitter {
  const PathFitter._();

  static List<FittedPathNode> fitStylusStroke(
    List<StylusStrokeSample> rawSamples, {
    required double startTime,
    required double targetDuration,
    double smoothingStrength = 0.55,
    double simplifyEpsilon = 14.0,
    int maxNodes = 12,
  }) {
    if (rawSamples.isEmpty) return const [];
    if (rawSamples.length == 1) {
      return [
        FittedPathNode(
          timeSeconds: startTime,
          position: rawSamples.first.position,
          inHandle: Vec2.zero,
          outHandle: Vec2.zero,
          pressure: rawSamples.first.pressure,
        ),
      ];
    }

    // 1. Deduplicate near-identical samples.
    final filtered = <StylusStrokeSample>[rawSamples.first];
    for (var i = 1; i < rawSamples.length; i++) {
      if (rawSamples[i].position.distanceTo(filtered.last.position) >= 2.0) {
        filtered.add(rawSamples[i]);
      }
    }
    if (filtered.length == 1) {
      filtered.add(rawSamples.last);
    }

    // 2. Apply gentle Gaussian-like smoothing passes while anchoring endpoints.
    final passes = (smoothingStrength.clamp(0.0, 1.0) * 5).round();
    var points = filtered.map((s) => s.position).toList();
    for (var p = 0; p < passes; p++) {
      final next = List<Vec2>.from(points);
      for (var i = 1; i < points.length - 1; i++) {
        next[i] = Vec2(
          points[i - 1].x * 0.25 + points[i].x * 0.5 + points[i + 1].x * 0.25,
          points[i - 1].y * 0.25 + points[i].y * 0.5 + points[i + 1].y * 0.25,
        );
      }
      points = next;
    }

    // 3. Simplify using Ramer-Douglas-Peucker; adapt epsilon if too many nodes.
    var epsilon = simplifyEpsilon.clamp(3.0, 80.0);
    var keptIndices = _rdpIndices(points, epsilon);
    var safety = 0;
    while (keptIndices.length > maxNodes && safety < 12) {
      epsilon *= 1.35;
      keptIndices = _rdpIndices(points, epsilon);
      safety++;
    }

    // Compute cumulative arc length to assign smooth timestamps proportional
    // to drawn path length (producing natural constant-feel motion curves).
    final simplifiedPositions = [for (final idx in keptIndices) points[idx]];
    final simplifiedPressures = [
      for (final idx in keptIndices) filtered[idx].pressure,
    ];
    final arcLengths = <double>[0.0];
    for (var i = 1; i < simplifiedPositions.length; i++) {
      arcLengths.add(
        arcLengths.last +
            simplifiedPositions[i].distanceTo(simplifiedPositions[i - 1]),
      );
    }
    final totalLength = arcLengths.last;
    final safeDuration = math.max(0.25, targetDuration);

    // 4. Compute C1-continuous Cubic Bézier tangent handles using Catmull-Rom
    // conversion: outHandle = (p[i+1] - p[i-1]) / 6, inHandle = -outHandle.
    final nodes = <FittedPathNode>[];
    final count = simplifiedPositions.length;
    for (var i = 0; i < count; i++) {
      final frac = totalLength > 1e-4
          ? arcLengths[i] / totalLength
          : (count > 1 ? i / (count - 1) : 0.0);
      final time = startTime + frac * safeDuration;

      Vec2 inHandle = Vec2.zero;
      Vec2 outHandle = Vec2.zero;

      if (count >= 2) {
        if (i == 0) {
          final dir = simplifiedPositions[1] - simplifiedPositions[0];
          outHandle = dir * 0.28;
        } else if (i == count - 1) {
          final dir = simplifiedPositions[i] - simplifiedPositions[i - 1];
          inHandle = dir * -0.28;
        } else {
          final prev = simplifiedPositions[i - 1];
          final curr = simplifiedPositions[i];
          final next = simplifiedPositions[i + 1];
          final tangent = (next - prev) * (1.0 / 6.0);
          final prevDist = curr.distanceTo(prev);
          final nextDist = curr.distanceTo(next);
          final maxIn = prevDist * 0.45;
          final maxOut = nextDist * 0.45;
          inHandle = _clampLength(tangent * -1.0, maxIn);
          outHandle = _clampLength(tangent, maxOut);
        }
      }

      nodes.add(
        FittedPathNode(
          timeSeconds: (time * 1000.0).roundToDouble() / 1000.0,
          position: simplifiedPositions[i],
          inHandle: inHandle,
          outHandle: outHandle,
          pressure: simplifiedPressures[i],
        ),
      );
    }
    return nodes;
  }

  static Vec2 _clampLength(Vec2 v, double maxLen) {
    final len = v.length;
    if (len <= maxLen || len < 1e-6) return v;
    return v * (maxLen / len);
  }

  static List<int> _rdpIndices(List<Vec2> pts, double epsilon) {
    if (pts.length <= 2) {
      return List.generate(pts.length, (i) => i);
    }
    final keep = List<bool>.filled(pts.length, false);
    keep[0] = true;
    keep[pts.length - 1] = true;

    void recurse(int start, int end) {
      if (end <= start + 1) return;
      var maxDist = -1.0;
      var index = start;
      final a = pts[start];
      final b = pts[end];
      for (var i = start + 1; i < end; i++) {
        final d = _pointToSegmentDistance(pts[i], a, b);
        if (d > maxDist) {
          maxDist = d;
          index = i;
        }
      }
      if (maxDist > epsilon) {
        keep[index] = true;
        recurse(start, index);
        recurse(index, end);
      }
    }

    recurse(0, pts.length - 1);
    return [
      for (var i = 0; i < keep.length; i++)
        if (keep[i]) i,
    ];
  }

  static double _pointToSegmentDistance(Vec2 p, Vec2 a, Vec2 b) {
    final ab = b - a;
    final lenSq = ab.lengthSquared;
    if (lenSq < 1e-9) return p.distanceTo(a);
    final t = (((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / lenSq).clamp(
      0.0,
      1.0,
    );
    final proj = Vec2(a.x + t * ab.x, a.y + t * ab.y);
    return p.distanceTo(proj);
  }
}
