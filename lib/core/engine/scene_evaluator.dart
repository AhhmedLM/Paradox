import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import '../math/bezier_curve.dart';
import '../math/transform_25d.dart';
import '../models/audio_track.dart';
import '../models/keyframe.dart';
import '../models/layer_node.dart';
import '../models/paradox_project.dart';
import '../models/shot_clip.dart';

/// Evaluated 2.5D state of a single image layer at a specific timestamp.
class EvaluatedLayer {
  const EvaluatedLayer({
    required this.layer,
    required this.localTransform,
    required this.worldMatrix,
    required this.worldPosition,
    required this.projectedCenter,
    required this.effectiveOpacity,
  });

  final ImageLayer layer;
  final Transform25D localTransform;
  final Matrix4 worldMatrix;
  final Vec3 worldPosition;
  final ProjectedPoint25D projectedCenter;
  final double effectiveOpacity;
}

/// Active audio clip state evaluated at a specific timestamp.
class EvaluatedAudioClip {
  const EvaluatedAudioClip({
    required this.track,
    required this.clip,
    required this.clipLocalTime,
    required this.effectiveGain,
    this.sourceShotId,
  });

  final AudioTrack track;
  final AudioClip clip;
  final double clipLocalTime;
  final double effectiveGain;
  final String? sourceShotId;

  String get playbackKey =>
      sourceShotId == null ? clip.id : '$sourceShotId::${clip.id}';
}

/// Active nested [ShotClip] evaluated at its local timeline timestamp.
class EvaluatedShot {
  const EvaluatedShot({
    required this.shot,
    required this.localTime,
    required this.scene,
  });

  final ShotClip shot;
  final double localTime;
  final EvaluatedScene scene;
}

/// Complete deterministic snapshot of the Paradox scene at time [time].
class EvaluatedScene {
  const EvaluatedScene({
    required this.time,
    required this.camera,
    required this.layersBackToFront,
    required this.layerById,
    required this.activeAudioClips,
    this.activeShots = const [],
    this.backgroundColorOverride,
  });

  final double time;
  final EvaluatedCamera25D camera;

  /// Visible & time-active layers sorted from furthest Z (background) to
  /// nearest Z (foreground) in camera space.
  final List<EvaluatedLayer> layersBackToFront;
  final Map<String, EvaluatedLayer> layerById;
  final List<EvaluatedAudioClip> activeAudioClips;
  final List<EvaluatedShot> activeShots;
  final int? backgroundColorOverride;
}

/// Deterministic 2.5D scene evaluator shared by the live tablet viewport,
/// offscreen PNG frame exporter, and AI inspection API.
class SceneEvaluator {
  const SceneEvaluator._();

  static EvaluatedScene evaluate(ParadoxProject project, double time) {
    final t = time < 0.0 ? 0.0 : time;
    final camera = project.camera.evaluateAt(t);

    final layerMap = <String, ImageLayer>{
      for (final l in project.layers) l.id: l,
    };
    final localTransforms = <String, Transform25D>{};
    for (final layer in project.layers) {
      localTransforms[layer.id] = evaluateLayerLocalTransform(layer, t);
    }

    final worldMatrices = <String, Matrix4>{};
    final effectiveOpacities = <String, double>{};

    Matrix4 resolveWorldMatrix(String id, Set<String> visiting) {
      final cached = worldMatrices[id];
      if (cached != null) return cached;
      final layer = layerMap[id]!;
      final local = localTransforms[id]!;
      final localMat = local.toLocalMatrix();
      var opacity = local.opacity;

      Matrix4 world;
      final parentId = layer.parentId;
      if (parentId != null &&
          layerMap.containsKey(parentId) &&
          !visiting.contains(parentId)) {
        visiting.add(id);
        final parentWorld = resolveWorldMatrix(parentId, visiting);
        visiting.remove(id);
        world = parentWorld * localMat;
        opacity *= effectiveOpacities[parentId] ?? 1.0;
      } else {
        world = localMat;
      }

      worldMatrices[id] = world;
      effectiveOpacities[id] = opacity.clamp(0.0, 1.0);
      return world;
    }

    final evaluatedAll = <String, EvaluatedLayer>{};
    final visibleList = <EvaluatedLayer>[];

    for (final layer in project.layers) {
      final world = resolveWorldMatrix(layer.id, <String>{});
      final local = localTransforms[layer.id]!;
      final origin = world.transform3(Vector3.zero());
      final worldPos = Vec3(origin.x, origin.y, origin.z);
      final projected = camera.projectWorldPoint(worldPos);
      final evalLayer = EvaluatedLayer(
        layer: layer,
        localTransform: local,
        worldMatrix: world,
        worldPosition: worldPos,
        projectedCenter: projected,
        effectiveOpacity: effectiveOpacities[layer.id] ?? local.opacity,
      );
      evaluatedAll[layer.id] = evalLayer;
      if (layer.isActiveAt(t) &&
          !projected.behindCamera &&
          evalLayer.effectiveOpacity > 0.002) {
        visibleList.add(evalLayer);
      }
    }

    // Painter's order: furthest negative cameraDepth drawn first, closest last.
    visibleList.sort(
      (a, b) => a.projectedCenter.cameraDepth
          .compareTo(b.projectedCenter.cameraDepth),
    );

    // Evaluate nested shots active at master time `t` (strictly single-level).
    final evaluatedShots = <EvaluatedShot>[];
    final activeAudio = <EvaluatedAudioClip>[];
    int? bgOverride;

    for (final shot in project.shots) {
      if (!shot.containsTime(t)) continue;
      final localT = shot.masterToLocalTime(t);
      final shotScene = evaluate(shot.toSubProject(project), localT);
      evaluatedShots.add(
        EvaluatedShot(
          shot: shot,
          localTime: localT,
          scene: shotScene,
        ),
      );
      if (shot.backgroundColorValue != null) {
        bgOverride = shot.backgroundColorValue;
      }
      for (final ac in shotScene.activeAudioClips) {
        activeAudio.add(
          EvaluatedAudioClip(
            track: ac.track,
            clip: ac.clip,
            clipLocalTime: ac.clipLocalTime,
            effectiveGain: ac.effectiveGain,
            sourceShotId: shot.id,
          ),
        );
      }
    }

    // Evaluate active master audio clips considering solo / mute states.
    final hasAnySolo = project.audioTracks.any((tr) => tr.solo);
    for (final track in project.audioTracks) {
      if (track.muted) continue;
      if (hasAnySolo && !track.solo) continue;
      for (final clip in track.clips) {
        if (!clip.containsTime(t)) continue;
        final gain = (clip.gainAt(t) * track.volume).clamp(0.0, 1.5);
        if (gain <= 0.001) continue;
        activeAudio.add(
          EvaluatedAudioClip(
            track: track,
            clip: clip,
            clipLocalTime: clip.trimStart + (t - clip.startTime),
            effectiveGain: gain,
          ),
        );
      }
    }

    return EvaluatedScene(
      time: t,
      camera: camera,
      layersBackToFront: visibleList,
      layerById: evaluatedAll,
      activeAudioClips: activeAudio,
      activeShots: evaluatedShots,
      backgroundColorOverride: bgOverride,
    );
  }

  /// Evaluates a layer's local 2.5D transform at [time], combining smooth
  /// Cubic Bézier spatial motion paths and scalar keyframe tracks.
  static Transform25D evaluateLayerLocalTransform(
    ImageLayer layer,
    double time,
  ) {
    final base = layer.baseTransform;
    double x = evaluateScalarTrack(layer.tracks[AnimProperty.x], time, base.x);
    double y = evaluateScalarTrack(layer.tracks[AnimProperty.y], time, base.y);
    double z = evaluateScalarTrack(layer.tracks[AnimProperty.z], time, base.z);
    double rotZ = evaluateScalarTrack(
      layer.tracks[AnimProperty.rotZ],
      time,
      base.rotZDeg,
    );

    if (layer.motionPath.isNotEmpty) {
      final pathEval = evaluateMotionPath(layer.motionPath, time);
      x = pathEval.position.x;
      y = pathEval.position.y;
      z = pathEval.position.z;
      if (layer.orientToPath && pathEval.tangent2D.length > 1e-3) {
        final angleDeg =
            math.atan2(pathEval.tangent2D.y, pathEval.tangent2D.x) *
                180.0 /
                math.pi;
        rotZ += angleDeg;
      }
    }

    final scaleX = evaluateScalarTrack(
      layer.tracks[AnimProperty.scaleX],
      time,
      base.scaleX,
    );
    final scaleY = evaluateScalarTrack(
      layer.tracks[AnimProperty.scaleY],
      time,
      base.scaleY,
    );
    final rotX = evaluateScalarTrack(
      layer.tracks[AnimProperty.rotX],
      time,
      base.rotXDeg,
    );
    final rotY = evaluateScalarTrack(
      layer.tracks[AnimProperty.rotY],
      time,
      base.rotYDeg,
    );
    final opacity = evaluateScalarTrack(
      layer.tracks[AnimProperty.opacity],
      time,
      base.opacity,
    ).clamp(0.0, 1.0);

    return Transform25D(
      x: x,
      y: y,
      z: z,
      scaleX: scaleX,
      scaleY: scaleY,
      rotXDeg: rotX,
      rotYDeg: rotY,
      rotZDeg: rotZ,
      pivotX: base.pivotX,
      pivotY: base.pivotY,
      opacity: opacity,
    );
  }

  /// Evaluates a layer's 3D Cubic Bézier [motionPath] at [time], returning
  /// both interpolated position and 2D tangent vector.
  static ({Vec3 position, Vec2 tangent2D}) evaluateMotionPath(
    List<MotionPathNode> nodes,
    double time,
  ) {
    if (nodes.isEmpty) {
      return (position: Vec3.zero, tangent2D: Vec2.zero);
    }
    if (nodes.length == 1) {
      return (position: nodes.first.position, tangent2D: Vec2.zero);
    }
    if (time <= nodes.first.time) {
      final a = nodes[0];
      final b = nodes[1];
      final c1 = a.position + a.outHandle;
      final c2 = b.position + b.inHandle;
      final tan = evalCubicBezierTangent2D(
        a.position.xy,
        c1.xy,
        c2.xy,
        b.position.xy,
        0.01,
      );
      return (position: a.position, tangent2D: tan);
    }
    if (time >= nodes.last.time) {
      final a = nodes[nodes.length - 2];
      final b = nodes.last;
      final c1 = a.position + a.outHandle;
      final c2 = b.position + b.inHandle;
      final tan = evalCubicBezierTangent2D(
        a.position.xy,
        c1.xy,
        c2.xy,
        b.position.xy,
        0.99,
      );
      return (position: b.position, tangent2D: tan);
    }

    for (var i = 0; i < nodes.length - 1; i++) {
      final a = nodes[i];
      final b = nodes[i + 1];
      if (time >= a.time && time <= b.time) {
        final span = b.time - a.time;
        if (span <= 1e-6) {
          return (position: b.position, tangent2D: Vec2.zero);
        }
        final rawT = ((time - a.time) / span).clamp(0.0, 1.0);
        final u = a.easing.evaluate(rawT).clamp(0.0, 1.0);
        final c1 = a.position + a.outHandle;
        final c2 = b.position + b.inHandle;
        final pos = evalCubicBezier3D(a.position, c1, c2, b.position, u);
        final tan = evalCubicBezierTangent2D(
          a.position.xy,
          c1.xy,
          c2.xy,
          b.position.xy,
          u.clamp(0.001, 0.999),
        );
        return (position: pos, tangent2D: tan);
      }
    }
    return (position: nodes.last.position, tangent2D: Vec2.zero);
  }

  /// Samples the full 3D curve of a layer's [motionPath] for Viewport display.
  static List<Vec3> sampleMotionPathCurve(
    List<MotionPathNode> nodes, {
    int samplesPerSegment = 24,
  }) {
    if (nodes.length < 2) {
      return nodes.map((n) => n.position).toList();
    }
    final pts = <Vec3>[];
    for (var i = 0; i < nodes.length - 1; i++) {
      final a = nodes[i];
      final b = nodes[i + 1];
      final c1 = a.position + a.outHandle;
      final c2 = b.position + b.inHandle;
      final startStep = i == 0 ? 0 : 1;
      for (var s = startStep; s <= samplesPerSegment; s++) {
        final t = s / samplesPerSegment;
        pts.add(evalCubicBezier3D(a.position, c1, c2, b.position, t));
      }
    }
    return pts;
  }

  /// Checks whether setting [candidateParentId] as parent of [layerId] would
  /// create a cycle in the parent-child hierarchy.
  static bool wouldCreateHierarchyCycle(
    ParadoxProject project,
    String layerId,
    String? candidateParentId,
  ) {
    if (candidateParentId == null) return false;
    if (candidateParentId == layerId) return true;
    final visited = <String>{layerId};
    String? curr = candidateParentId;
    while (curr != null) {
      if (visited.contains(curr)) return true;
      visited.add(curr);
      curr = project.findLayer(curr)?.parentId;
    }
    return false;
  }
}
