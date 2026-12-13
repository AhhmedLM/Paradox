import '../math/bezier_curve.dart';

/// Animatable properties on a 2.5D image layer.
enum AnimProperty {
  x('x', 'الموضع X'),
  y('y', 'الموضع Y'),
  z('z', 'العمق Z'),
  scaleX('scaleX', 'الحجم X'),
  scaleY('scaleY', 'الحجم Y'),
  rotX('rotX', 'دوران X'),
  rotY('rotY', 'دوران Y'),
  rotZ('rotZ', 'دوران Z'),
  opacity('opacity', 'الشفافية');

  const AnimProperty(this.key, this.labelAr);

  final String key;
  final String labelAr;

  static AnimProperty? fromKey(String key) {
    for (final p in AnimProperty.values) {
      if (p.key == key) return p;
    }
    return null;
  }
}

/// Scalar animation keyframe with outgoing Cubic Bézier easing curve.
class ScalarKeyframe {
  const ScalarKeyframe({
    required this.id,
    required this.time,
    required this.value,
    this.easing = CubicBezierEasing.smooth,
  });

  final String id;

  /// Time in seconds along the project timeline.
  final double time;
  final double value;

  /// Outgoing easing curve toward the next keyframe.
  final CubicBezierEasing easing;

  ScalarKeyframe copyWith({
    String? id,
    double? time,
    double? value,
    CubicBezierEasing? easing,
  }) {
    return ScalarKeyframe(
      id: id ?? this.id,
      time: time ?? this.time,
      value: value ?? this.value,
      easing: easing ?? this.easing,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'time': _roundTime(time),
        'value': _roundVal(value),
        'easing': easing.toJson(),
      };

  factory ScalarKeyframe.fromJson(Map<String, dynamic> json) => ScalarKeyframe(
        id: (json['id'] as String?) ??
            'kf_${((json['time'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(3)}',
        time: ((json['time'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 3600.0),
        value: (json['value'] as num?)?.toDouble() ?? 0.0,
        easing: json['easing'] is Map<String, dynamic>
            ? CubicBezierEasing.fromJson(json['easing'] as Map<String, dynamic>)
            : (json['easing'] is String
                ? CubicBezierEasing.fromPreset(json['easing'] as String)
                : CubicBezierEasing.smooth),
      );
}

/// 3D spatial motion-path control node with Cubic Bézier spatial handles and
/// per-segment temporal easing.
class MotionPathNode {
  const MotionPathNode({
    required this.id,
    required this.time,
    required this.position,
    this.inHandle = Vec3.zero,
    this.outHandle = Vec3.zero,
    this.easing = CubicBezierEasing.smooth,
  });

  final String id;
  final double time;
  final Vec3 position;

  /// Incoming spatial Bézier handle relative to [position].
  final Vec3 inHandle;

  /// Outgoing spatial Bézier handle relative to [position].
  final Vec3 outHandle;

  /// Temporal easing from this node to the next node.
  final CubicBezierEasing easing;

  MotionPathNode copyWith({
    String? id,
    double? time,
    Vec3? position,
    Vec3? inHandle,
    Vec3? outHandle,
    CubicBezierEasing? easing,
  }) {
    return MotionPathNode(
      id: id ?? this.id,
      time: time ?? this.time,
      position: position ?? this.position,
      inHandle: inHandle ?? this.inHandle,
      outHandle: outHandle ?? this.outHandle,
      easing: easing ?? this.easing,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'time': _roundTime(time),
        'position': position.toJson(),
        'inHandle': inHandle.toJson(),
        'outHandle': outHandle.toJson(),
        'easing': easing.toJson(),
      };

  factory MotionPathNode.fromJson(Map<String, dynamic> json) {
    final posJson = json['position'] as Map<String, dynamic>?;
    final pos = posJson != null
        ? Vec3.fromJson(posJson)
        : Vec3(
            (json['x'] as num?)?.toDouble() ?? 0.0,
            (json['y'] as num?)?.toDouble() ?? 0.0,
            (json['z'] as num?)?.toDouble() ?? 0.0,
          );
    return MotionPathNode(
      id: (json['id'] as String?) ??
          'mp_${((json['time'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(3)}',
      time: ((json['time'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 3600.0),
      position: pos,
      inHandle: json['inHandle'] is Map<String, dynamic>
          ? Vec3.fromJson(json['inHandle'] as Map<String, dynamic>)
          : Vec3.zero,
      outHandle: json['outHandle'] is Map<String, dynamic>
          ? Vec3.fromJson(json['outHandle'] as Map<String, dynamic>)
          : Vec3.zero,
      easing: json['easing'] is Map<String, dynamic>
          ? CubicBezierEasing.fromJson(json['easing'] as Map<String, dynamic>)
          : (json['easing'] is String
              ? CubicBezierEasing.fromPreset(json['easing'] as String)
              : CubicBezierEasing.smooth),
    );
  }
}

/// Evaluates a sorted list of [ScalarKeyframe]s at [time], falling back to
/// [defaultValue] when the track is empty.
double evaluateScalarTrack(
  List<ScalarKeyframe>? keyframes,
  double time,
  double defaultValue,
) {
  if (keyframes == null || keyframes.isEmpty) return defaultValue;
  if (keyframes.length == 1) return keyframes.first.value;
  if (time <= keyframes.first.time) return keyframes.first.value;
  if (time >= keyframes.last.time) return keyframes.last.value;

  for (var i = 0; i < keyframes.length - 1; i++) {
    final a = keyframes[i];
    final b = keyframes[i + 1];
    if (time >= a.time && time <= b.time) {
      final span = b.time - a.time;
      if (span <= 1e-6) return b.value;
      final t = ((time - a.time) / span).clamp(0.0, 1.0);
      final eased = a.easing.evaluate(t);
      return a.value + (b.value - a.value) * eased;
    }
  }
  return keyframes.last.value;
}

double _roundTime(double v) => (v * 1000.0).roundToDouble() / 1000.0;
double _roundVal(double v) => (v * 10000.0).roundToDouble() / 10000.0;
