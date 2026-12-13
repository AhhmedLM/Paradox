import 'dart:math' as math;

/// Immutable 2D vector with JSON serialization for AI-accessible scene data.
class Vec2 {
  const Vec2(this.x, this.y);

  static const Vec2 zero = Vec2(0, 0);

  final double x;
  final double y;

  Vec2 operator +(Vec2 other) => Vec2(x + other.x, y + other.y);
  Vec2 operator -(Vec2 other) => Vec2(x - other.x, y - other.y);
  Vec2 operator *(double scalar) => Vec2(x * scalar, y * scalar);
  Vec2 operator /(double scalar) => Vec2(x / scalar, y / scalar);

  double get length => math.sqrt(x * x + y * y);
  double get lengthSquared => x * x + y * y;

  Vec2 normalized() {
    final len = length;
    if (len < 1e-9) return Vec2.zero;
    return Vec2(x / len, y / len);
  }

  double distanceTo(Vec2 other) => (this - other).length;

  Map<String, dynamic> toJson() => {'x': _round(x), 'y': _round(y)};

  factory Vec2.fromJson(Map<String, dynamic> json) => Vec2(
        (json['x'] as num?)?.toDouble() ?? 0.0,
        (json['y'] as num?)?.toDouble() ?? 0.0,
      );

  @override
  bool operator ==(Object other) =>
      other is Vec2 && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'Vec2(${_round(x)}, ${_round(y)})';
}

/// Immutable 3D vector for 2.5D spatial motion paths and depth calculations.
class Vec3 {
  const Vec3(this.x, this.y, this.z);

  static const Vec3 zero = Vec3(0, 0, 0);

  final double x;
  final double y;
  final double z;

  Vec3 operator +(Vec3 other) => Vec3(x + other.x, y + other.y, z + other.z);
  Vec3 operator -(Vec3 other) => Vec3(x - other.x, y - other.y, z - other.z);
  Vec3 operator *(double scalar) => Vec3(x * scalar, y * scalar, z * scalar);

  double get length => math.sqrt(x * x + y * y + z * z);

  double distanceTo(Vec3 other) => (this - other).length;

  Vec2 get xy => Vec2(x, y);

  Map<String, dynamic> toJson() => {
        'x': _round(x),
        'y': _round(y),
        'z': _round(z),
      };

  factory Vec3.fromJson(Map<String, dynamic> json) => Vec3(
        (json['x'] as num?)?.toDouble() ?? 0.0,
        (json['y'] as num?)?.toDouble() ?? 0.0,
        (json['z'] as num?)?.toDouble() ?? 0.0,
      );

  @override
  bool operator ==(Object other) =>
      other is Vec3 && other.x == x && other.y == y && other.z == z;

  @override
  int get hashCode => Object.hash(x, y, z);

  @override
  String toString() => 'Vec3(${_round(x)}, ${_round(y)}, ${_round(z)})';
}

/// Parametric Cubic Bézier temporal easing curve defined by control points
/// P0=(0,0), P1=(x1,y1), P2=(x2,y2), P3=(1,1).
///
/// Supports overshoot values (`y1` or `y2` outside `[0, 1]`) for springy
/// and cinematic 2.5D motion.
class CubicBezierEasing {
  const CubicBezierEasing({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    this.presetName,
  });

  final double x1;
  final double y1;
  final double x2;
  final double y2;
  final String? presetName;

  static const CubicBezierEasing linear = CubicBezierEasing(
    x1: 0.0,
    y1: 0.0,
    x2: 1.0,
    y2: 1.0,
    presetName: 'linear',
  );

  static const CubicBezierEasing easeInOut = CubicBezierEasing(
    x1: 0.42,
    y1: 0.0,
    x2: 0.58,
    y2: 1.0,
    presetName: 'easeInOut',
  );

  static const CubicBezierEasing smooth = CubicBezierEasing(
    x1: 0.25,
    y1: 0.1,
    x2: 0.25,
    y2: 1.0,
    presetName: 'smooth',
  );

  static const CubicBezierEasing easeOut = CubicBezierEasing(
    x1: 0.0,
    y1: 0.0,
    x2: 0.2,
    y2: 1.0,
    presetName: 'easeOut',
  );

  static const CubicBezierEasing easeIn = CubicBezierEasing(
    x1: 0.4,
    y1: 0.0,
    x2: 1.0,
    y2: 1.0,
    presetName: 'easeIn',
  );

  static const CubicBezierEasing cinematic = CubicBezierEasing(
    x1: 0.65,
    y1: 0.0,
    x2: 0.35,
    y2: 1.0,
    presetName: 'cinematic',
  );

  static const CubicBezierEasing overshoot = CubicBezierEasing(
    x1: 0.34,
    y1: 1.45,
    x2: 0.64,
    y2: 1.0,
    presetName: 'overshoot',
  );

  static const CubicBezierEasing snappy = CubicBezierEasing(
    x1: 0.16,
    y1: 1.0,
    x2: 0.3,
    y2: 1.0,
    presetName: 'snappy',
  );

  static const Map<String, CubicBezierEasing> presets = {
    'linear': linear,
    'smooth': smooth,
    'easeInOut': easeInOut,
    'easeOut': easeOut,
    'easeIn': easeIn,
    'cinematic': cinematic,
    'overshoot': overshoot,
    'snappy': snappy,
  };

  static const Map<String, String> presetLabelsAr = {
    'linear': 'خطي',
    'smooth': 'ناعم',
    'easeInOut': 'دخول وخروج سلس',
    'easeOut': 'توقف ناعم',
    'easeIn': 'انطلاق بطيء',
    'cinematic': 'سينمائي',
    'overshoot': 'ارتداد مرن',
    'snappy': 'سريع وخاطف',
  };

  static CubicBezierEasing fromPreset(String name) =>
      presets[name] ?? smooth;

  /// Evaluates eased progress for normalized time [t] in `[0, 1]`.
  double evaluate(double t) {
    if (t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;
    if (x1 == y1 && x2 == y2) return t;

    final u = _solveCurveX(t);
    return _sampleCurveY(u);
  }

  /// Evaluates approximate instantaneous velocity dy/dx at normalized time [t].
  double velocityAt(double t) {
    const eps = 1e-3;
    final t0 = (t - eps).clamp(0.0, 1.0);
    final t1 = (t + eps).clamp(0.0, 1.0);
    if ((t1 - t0).abs() < 1e-6) return 1.0;
    return (evaluate(t1) - evaluate(t0)) / (t1 - t0);
  }

  double _sampleCurveX(double u) {
    final ax = 3.0 * x1 - 3.0 * x2 + 1.0;
    final bx = 3.0 * x2 - 6.0 * x1;
    final cx = 3.0 * x1;
    return ((ax * u + bx) * u + cx) * u;
  }

  double _sampleCurveY(double u) {
    final ay = 3.0 * y1 - 3.0 * y2 + 1.0;
    final by = 3.0 * y2 - 6.0 * y1;
    final cy = 3.0 * y1;
    return ((ay * u + by) * u + cy) * u;
  }

  double _sampleCurveDerivativeX(double u) {
    final ax = 3.0 * x1 - 3.0 * x2 + 1.0;
    final bx = 3.0 * x2 - 6.0 * x1;
    final cx = 3.0 * x1;
    return (3.0 * ax * u + 2.0 * bx) * u + cx;
  }

  double _solveCurveX(double x) {
    var u = x;
    // Newton-Raphson iterations first for fast convergence.
    for (var i = 0; i < 8; i++) {
      final err = _sampleCurveX(u) - x;
      if (err.abs() < 1e-6) return u;
      final d = _sampleCurveDerivativeX(u);
      if (d.abs() < 1e-6) break;
      u -= err / d;
    }

    // Fallback binary subdivision for guaranteed convergence.
    var lo = 0.0;
    var hi = 1.0;
    u = x;
    for (var i = 0; i < 20; i++) {
      final cur = _sampleCurveX(u);
      if ((cur - x).abs() < 1e-6) return u;
      if (x > cur) {
        lo = u;
      } else {
        hi = u;
      }
      u = 0.5 * (lo + hi);
    }
    return u;
  }

  CubicBezierEasing copyWith({
    double? x1,
    double? y1,
    double? x2,
    double? y2,
    String? presetName,
  }) {
    return CubicBezierEasing(
      x1: (x1 ?? this.x1).clamp(0.0, 1.0),
      y1: (y1 ?? this.y1).clamp(-0.6, 1.6),
      x2: (x2 ?? this.x2).clamp(0.0, 1.0),
      y2: (y2 ?? this.y2).clamp(-0.6, 1.6),
      presetName: presetName,
    );
  }

  Map<String, dynamic> toJson() => {
        'x1': _round(x1),
        'y1': _round(y1),
        'x2': _round(x2),
        'y2': _round(y2),
        if (presetName != null) 'preset': presetName,
      };

  factory CubicBezierEasing.fromJson(Map<String, dynamic> json) {
    final preset = json['preset'] as String?;
    if (preset != null &&
        json['x1'] == null &&
        json['y1'] == null &&
        presets.containsKey(preset)) {
      return presets[preset]!;
    }
    return CubicBezierEasing(
      x1: ((json['x1'] as num?)?.toDouble() ?? 0.25).clamp(0.0, 1.0),
      y1: ((json['y1'] as num?)?.toDouble() ?? 0.1).clamp(-0.6, 1.6),
      x2: ((json['x2'] as num?)?.toDouble() ?? 0.25).clamp(0.0, 1.0),
      y2: ((json['y2'] as num?)?.toDouble() ?? 1.0).clamp(-0.6, 1.6),
      presetName: preset,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CubicBezierEasing &&
      other.x1 == x1 &&
      other.y1 == y1 &&
      other.x2 == x2 &&
      other.y2 == y2;

  @override
  int get hashCode => Object.hash(x1, y1, x2, y2);
}

/// Evaluates a 2D Cubic Bézier curve at parameter [t] in `[0, 1]`.
Vec2 evalCubicBezier2D(Vec2 p0, Vec2 c1, Vec2 c2, Vec2 p3, double t) {
  final mt = 1.0 - t;
  final mt2 = mt * mt;
  final t2 = t * t;
  final a = mt2 * mt;
  final b = 3.0 * mt2 * t;
  final c = 3.0 * mt * t2;
  final d = t2 * t;
  return Vec2(
    a * p0.x + b * c1.x + c * c2.x + d * p3.x,
    a * p0.y + b * c1.y + c * c2.y + d * p3.y,
  );
}

/// Evaluates the tangent vector of a 2D Cubic Bézier curve at [t].
Vec2 evalCubicBezierTangent2D(Vec2 p0, Vec2 c1, Vec2 c2, Vec2 p3, double t) {
  final mt = 1.0 - t;
  final a = 3.0 * mt * mt;
  final b = 6.0 * mt * t;
  final c = 3.0 * t * t;
  return Vec2(
    a * (c1.x - p0.x) + b * (c2.x - c1.x) + c * (p3.x - c2.x),
    a * (c1.y - p0.y) + b * (c2.y - c1.y) + c * (p3.y - c2.y),
  );
}

/// Evaluates a 3D Cubic Bézier curve at parameter [t] in `[0, 1]`.
Vec3 evalCubicBezier3D(Vec3 p0, Vec3 c1, Vec3 c2, Vec3 p3, double t) {
  final mt = 1.0 - t;
  final mt2 = mt * mt;
  final t2 = t * t;
  final a = mt2 * mt;
  final b = 3.0 * mt2 * t;
  final c = 3.0 * mt * t2;
  final d = t2 * t;
  return Vec3(
    a * p0.x + b * c1.x + c * c2.x + d * p3.x,
    a * p0.y + b * c1.y + c * c2.y + d * p3.y,
    a * p0.z + b * c1.z + c * c2.z + d * p3.z,
  );
}

/// Evaluates a centripetal Catmull-Rom spline segment between [p1] and [p2].
Vec3 evalCatmullRom3D(
  Vec3 p0,
  Vec3 p1,
  Vec3 p2,
  Vec3 p3,
  double t, {
  double tension = 0.5,
}) {
  final t2 = t * t;
  final t3 = t2 * t;
  final s = tension;

  double interp(double v0, double v1, double v2, double v3) {
    final m1 = s * (v2 - v0);
    final m2 = s * (v3 - v1);
    final h00 = 2.0 * t3 - 3.0 * t2 + 1.0;
    final h10 = t3 - 2.0 * t2 + t;
    final h01 = -2.0 * t3 + 3.0 * t2;
    final h11 = t3 - t2;
    return h00 * v1 + h10 * m1 + h01 * v2 + h11 * m2;
  }

  return Vec3(
    interp(p0.x, p1.x, p2.x, p3.x),
    interp(p0.y, p1.y, p2.y, p3.y),
    interp(p0.z, p1.z, p2.z, p3.z),
  );
}

double _round(double v) => (v * 10000.0).roundToDouble() / 10000.0;
