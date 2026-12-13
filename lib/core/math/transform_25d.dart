import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import 'bezier_curve.dart';

/// Complete 2.5D transform state of a scene layer at a specific point in time.
class Transform25D {
  const Transform25D({
    this.x = 0.0,
    this.y = 0.0,
    this.z = 0.0,
    this.scaleX = 1.0,
    this.scaleY = 1.0,
    this.rotXDeg = 0.0,
    this.rotYDeg = 0.0,
    this.rotZDeg = 0.0,
    this.pivotX = 0.5,
    this.pivotY = 0.5,
    this.opacity = 1.0,
  });

  /// Horizontal position in scene space (pixels from stage center).
  final double x;

  /// Vertical position in scene space (pixels from stage center, +Y down).
  final double y;

  /// Depth position along Z axis.
  /// Negative Z is further away (background), positive Z is closer (foreground).
  final double z;

  final double scaleX;
  final double scaleY;

  /// Pitch rotation in degrees around X axis.
  final double rotXDeg;

  /// Yaw rotation in degrees around Y axis.
  final double rotYDeg;

  /// Roll rotation in degrees around Z axis.
  final double rotZDeg;

  /// Normalized anchor/pivot point in `[0, 1]` relative to layer dimensions.
  final double pivotX;
  final double pivotY;

  /// Opacity in `[0, 1]`.
  final double opacity;

  Transform25D copyWith({
    double? x,
    double? y,
    double? z,
    double? scaleX,
    double? scaleY,
    double? rotXDeg,
    double? rotYDeg,
    double? rotZDeg,
    double? pivotX,
    double? pivotY,
    double? opacity,
  }) {
    return Transform25D(
      x: x ?? this.x,
      y: y ?? this.y,
      z: z ?? this.z,
      scaleX: scaleX ?? this.scaleX,
      scaleY: scaleY ?? this.scaleY,
      rotXDeg: rotXDeg ?? this.rotXDeg,
      rotYDeg: rotYDeg ?? this.rotYDeg,
      rotZDeg: rotZDeg ?? this.rotZDeg,
      pivotX: pivotX ?? this.pivotX,
      pivotY: pivotY ?? this.pivotY,
      opacity: opacity ?? this.opacity,
    );
  }

  /// Builds local 3D model matrix in stage coordinate space.
  Matrix4 toLocalMatrix() {
    final m = Matrix4.identity();
    m.translateByDouble(x, y, z, 1.0);
    if (rotZDeg != 0.0) m.rotateZ(rotZDeg * math.pi / 180.0);
    if (rotYDeg != 0.0) m.rotateY(rotYDeg * math.pi / 180.0);
    if (rotXDeg != 0.0) m.rotateX(rotXDeg * math.pi / 180.0);
    if (scaleX != 1.0 || scaleY != 1.0) {
      m.scaleByDouble(scaleX, scaleY, 1.0, 1.0);
    }
    return m;
  }

  Map<String, dynamic> toJson() => {
        'x': _r(x),
        'y': _r(y),
        'z': _r(z),
        'scaleX': _r(scaleX),
        'scaleY': _r(scaleY),
        'rotX': _r(rotXDeg),
        'rotY': _r(rotYDeg),
        'rotZ': _r(rotZDeg),
        'pivotX': _r(pivotX),
        'pivotY': _r(pivotY),
        'opacity': _r(opacity),
      };

  factory Transform25D.fromJson(Map<String, dynamic> json) => Transform25D(
        x: (json['x'] as num?)?.toDouble() ?? 0.0,
        y: (json['y'] as num?)?.toDouble() ?? 0.0,
        z: (json['z'] as num?)?.toDouble() ?? 0.0,
        scaleX: (json['scaleX'] as num?)?.toDouble() ??
            (json['scale'] as num?)?.toDouble() ??
            1.0,
        scaleY: (json['scaleY'] as num?)?.toDouble() ??
            (json['scale'] as num?)?.toDouble() ??
            1.0,
        rotXDeg: (json['rotX'] as num?)?.toDouble() ?? 0.0,
        rotYDeg: (json['rotY'] as num?)?.toDouble() ?? 0.0,
        rotZDeg: (json['rotZ'] as num?)?.toDouble() ?? 0.0,
        pivotX: (json['pivotX'] as num?)?.toDouble() ?? 0.5,
        pivotY: (json['pivotY'] as num?)?.toDouble() ?? 0.5,
        opacity: ((json['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0),
      );

  static double _r(double v) => (v * 1000.0).roundToDouble() / 1000.0;
}

/// Camera parameters evaluated at a given moment in time.
class EvaluatedCamera25D {
  const EvaluatedCamera25D({
    this.x = 0.0,
    this.y = 0.0,
    this.z = 0.0,
    this.zoom = 1.0,
    this.focalLength = 900.0,
    this.rotXDeg = 0.0,
    this.rotYDeg = 0.0,
    this.rotZDeg = 0.0,
  });

  final double x;
  final double y;
  final double z;
  final double zoom;

  /// Perspective distance in scene pixels (smaller = stronger 2.5D parallax).
  final double focalLength;
  final double rotXDeg;
  final double rotYDeg;
  final double rotZDeg;

  /// Builds the view matrix transforming world space into camera space.
  Matrix4 buildViewMatrix() {
    final m = Matrix4.identity();
    m.scaleByDouble(zoom, zoom, 1.0, 1.0);
    if (rotZDeg != 0.0) m.rotateZ(-rotZDeg * math.pi / 180.0);
    if (rotYDeg != 0.0) m.rotateY(-rotYDeg * math.pi / 180.0);
    if (rotXDeg != 0.0) m.rotateX(-rotXDeg * math.pi / 180.0);
    m.translateByDouble(-x, -y, -z, 1.0);
    return m;
  }

  /// Builds perspective projection matrix centered at origin.
  ///
  /// Uses right-handed convention where +Z moves closer to camera (`w = 1 - z/f`).
  Matrix4 buildPerspectiveMatrix() {
    final safeF = math.max(250.0, focalLength);
    final p = Matrix4.identity();
    p.setEntry(3, 2, -1.0 / safeF);
    return p;
  }

  /// Projects a 3D world point into 2D stage coordinates (centered at 0,0)
  /// along with its perspective scale factor and camera-space depth.
  ProjectedPoint25D projectWorldPoint(Vec3 worldPoint) {
    final view = buildViewMatrix();
    final camPos = view.transform3(Vector3(worldPoint.x, worldPoint.y, worldPoint.z));
    final safeF = math.max(250.0, focalLength);
    final denom = math.max(0.12, 1.0 - camPos.z / safeF);
    final perspectiveScale = 1.0 / denom;
    return ProjectedPoint25D(
      stagePosition: Vec2(
        camPos.x * perspectiveScale,
        camPos.y * perspectiveScale,
      ),
      cameraDepth: camPos.z,
      perspectiveScale: perspectiveScale,
      behindCamera: (1.0 - camPos.z / safeF) <= 0.12,
    );
  }

  /// Unprojects a 2D stage delta `(dx, dy)` at a given world Z depth back into
  /// world-space X/Y movement, so stylus dragging feels 1:1 on any Z plane!
  Vec2 unprojectStageDelta(Vec2 stageDelta, double layerWorldZ) {
    final safeF = math.max(250.0, focalLength);
    final relZ = layerWorldZ - z;
    final denom = math.max(0.12, 1.0 - relZ / safeF);
    final safeZoom = math.max(0.1, zoom);
    final factor = denom / safeZoom;
    return Vec2(stageDelta.x * factor, stageDelta.y * factor);
  }

  /// Composes the full canvas Matrix4 to draw a layer whose world transform is
  /// [worldMatrix] onto a stage centered at `(stageWidth / 2, stageHeight / 2)`.
  Matrix4 composeLayerCanvasMatrix({
    required Matrix4 worldMatrix,
    required double stageWidth,
    required double stageHeight,
  }) {
    final center = Matrix4.identity()
      ..translateByDouble(stageWidth * 0.5, stageHeight * 0.5, 0.0, 1.0);
    final perspective = buildPerspectiveMatrix();
    final view = buildViewMatrix();
    return center * perspective * view * worldMatrix;
  }
}

/// Result of projecting a 3D world point onto the 2D stage.
class ProjectedPoint25D {
  const ProjectedPoint25D({
    required this.stagePosition,
    required this.cameraDepth,
    required this.perspectiveScale,
    required this.behindCamera,
  });

  final Vec2 stagePosition;
  final double cameraDepth;
  final double perspectiveScale;
  final bool behindCamera;
}
