import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../core/engine/scene_evaluator.dart';
import '../../core/math/bezier_curve.dart';
import '../../core/math/path_fitter.dart';
import '../../core/models/keyframe.dart';
import '../../core/models/layer_node.dart';
import '../../core/models/media_asset.dart';
import '../../state/studio_controller.dart';
import '../../state/stylus_controller.dart';
import 'scene_renderer.dart';

/// Region 1 (Top-Right): High-FPS 2.5D Viewport canvas optimized for Android
/// Tablet Stylus (S-Pen) and finger touch.
///
/// Features interactive 4-corner scale handles, top-center rotation handle,
/// live transform readout, viewport zoom controls, contextual quick actions,
/// and direct [CustomPainter.repaint] listenables for smooth 60–120fps rendering.
class ViewportPanel extends StatefulWidget {
  const ViewportPanel({
    super.key,
    required this.controller,
    this.onOpenProperties,
  });

  final StudioController controller;
  final VoidCallback? onOpenProperties;

  @override
  State<ViewportPanel> createState() => _ViewportPanelState();
}

enum _DragTargetKind {
  none,
  layerMove,
  layerScale,
  layerRotate,
  pathNode,
  pathInHandle,
  pathOutHandle,
  drawPath,
  rotate3d,
  cameraPan,
}

class _ViewportPanelState extends State<ViewportPanel> {
  double _viewZoom = 1.0;
  Offset _viewPan = Offset.zero;

  int? _activePointerId;
  final Map<int, Offset> _touchPointers = {};
  double? _pinchStartDist;
  double _pinchStartZoom = 1.0;

  _DragTargetKind _dragKind = _DragTargetKind.none;
  int _dragPathNodeIndex = -1;
  Offset _lastPointerLocal = Offset.zero;
  bool _sideButtonTempCamera = false;

  double _dragStartScaleX = 1.0;
  double _dragStartScaleY = 1.0;
  double _dragStartDist = 1.0;
  double _dragStartRotZ = 0.0;
  double _dragStartAngleRad = 0.0;

  final List<StylusStrokeSample> _activeStroke = [];
  final ValueNotifier<int> _strokeTick = ValueNotifier<int>(0);
  final ValueNotifier<String?> _liveReadout = ValueNotifier<String?>(null);
  DateTime? _strokeStartTime;
  late final Listenable _canvasRepaintListenable;

  StudioController get _studio => widget.controller;

  @override
  void initState() {
    super.initState();
    _canvasRepaintListenable = Listenable.merge([
      _studio.canvasRepaintNotifier,
      _studio.stylus.hoverTick,
      _strokeTick,
      _liveReadout,
    ]);
  }

  @override
  void dispose() {
    _strokeTick.dispose();
    _liveReadout.dispose();
    super.dispose();
  }

  _StageViewportMetrics _computeMetrics(Size panelSize) {
    final stageW = _studio.project.stageWidth.toDouble();
    final stageH = _studio.project.stageHeight.toDouble();
    final padW = math.max(120.0, panelSize.width - 28.0);
    final padH = math.max(90.0, panelSize.height - 52.0);
    final fitScale = math.min(padW / stageW, padH / stageH) * _viewZoom;
    final drawW = stageW * fitScale;
    final drawH = stageH * fitScale;
    final left = (panelSize.width - drawW) * 0.5 + _viewPan.dx;
    final top = (panelSize.height - drawH) * 0.5 + 4.0 + _viewPan.dy;
    return _StageViewportMetrics(
      stageRect: Rect.fromLTWH(left, top, drawW, drawH),
      scale: fitScale,
      stageWidth: stageW,
      stageHeight: stageH,
    );
  }

  Vec2 _localToStageCentered(Offset local, _StageViewportMetrics m) {
    final sx = (local.dx - m.stageRect.left) / m.scale - m.stageWidth * 0.5;
    final sy = (local.dy - m.stageRect.top) / m.scale - m.stageHeight * 0.5;
    return Vec2(sx, sy);
  }

  Offset _stageCenteredToLocal(Vec2 stage, _StageViewportMetrics m) {
    return Offset(
      m.stageRect.left + (stage.x + m.stageWidth * 0.5) * m.scale,
      m.stageRect.top + (stage.y + m.stageHeight * 0.5) * m.scale,
    );
  }

  _GizmoGeometry _computeGizmo(
    EvaluatedLayer eval,
    _StageViewportMetrics metrics,
  ) {
    final center = _stageCenteredToLocal(eval.projectedCenter.stagePosition, metrics);
    final pScale = eval.projectedCenter.perspectiveScale * metrics.scale;
    final w = math.max(
      24.0,
      eval.layer.width * eval.localTransform.scaleX.abs() * pScale,
    );
    final h = math.max(
      24.0,
      eval.layer.height * eval.localTransform.scaleY.abs() * pScale,
    );
    final angleRad = eval.localTransform.rotZDeg * math.pi / 180.0;
    final cosA = math.cos(angleRad);
    final sinA = math.sin(angleRad);
    Offset rot(Offset v) => Offset(
          v.dx * cosA - v.dy * sinA,
          v.dx * sinA + v.dy * cosA,
        );

    final tl = center + rot(Offset(-w * 0.5, -h * 0.5));
    final tr = center + rot(Offset(w * 0.5, -h * 0.5));
    final br = center + rot(Offset(w * 0.5, h * 0.5));
    final bl = center + rot(Offset(-w * 0.5, h * 0.5));
    final topMid = center + rot(Offset(0, -h * 0.5));
    final rotateHandle = center + rot(Offset(0, -h * 0.5 - 26.0));
    return _GizmoGeometry(
      center: center,
      topLeft: tl,
      topRight: tr,
      bottomRight: br,
      bottomLeft: bl,
      topMid: topMid,
      rotateHandle: rotateHandle,
    );
  }

  void _handlePointerHover(PointerHoverEvent event, _StageViewportMetrics m) {
    final stagePos = _localToStageCentered(event.localPosition, m);
    _studio.stylus.updateHover(event, stagePos);
  }

  void _handlePointerDown(PointerDownEvent event, _StageViewportMetrics m) {
    _studio.stylus.recordPointerTelemetry(event);

    if (event.kind == PointerDeviceKind.touch) {
      _touchPointers[event.pointer] = event.localPosition;
      if (_touchPointers.length == 2) {
        final pts = _touchPointers.values.toList();
        _pinchStartDist = (pts[0] - pts[1]).distance;
        _pinchStartZoom = _viewZoom;
        _cancelActiveDrag();
        return;
      }
    }

    if (!_studio.stylus.shouldAcceptCanvasPointer(event)) {
      return;
    }

    if (event.kind == PointerDeviceKind.invertedStylus) {
      final sel = _studio.selectedLayer;
      if (sel != null && sel.motionPath.isNotEmpty) {
        _studio.dispatch(
          'clear_motion_path',
          {'layerId': sel.id},
          source: 'stylus',
        );
      }
      return;
    }

    _sideButtonTempCamera = false;
    if (StylusController.isStylusKind(event.kind) &&
        StylusController.isSideButtonPressed(event.buttons)) {
      switch (_studio.stylus.sideButtonAction) {
        case StylusSideButtonAction.toggleDrawAndSelect:
          _studio.stylus.toggleDrawAndSelect();
          return;
        case StylusSideButtonAction.addKeyframe:
          _studio.stampTransformKeyframesAtPlayhead();
          return;
        case StylusSideButtonAction.undo:
          _studio.undo();
          return;
        case StylusSideButtonAction.temporaryCamera:
          _sideButtonTempCamera = true;
          break;
      }
    }

    _activePointerId = event.pointer;
    _lastPointerLocal = event.localPosition;

    final effectiveTool =
        _sideButtonTempCamera ? StylusTool.camera : _studio.stylus.activeTool;

    if (effectiveTool == StylusTool.camera) {
      _studio.captureUndoSnapshot();
      _dragKind = _DragTargetKind.cameraPan;
      _studio.selectCamera();
      return;
    }

    if (effectiveTool == StylusTool.drawPath) {
      if (_studio.selectedLayer == null && _studio.activeLayers.isNotEmpty) {
        _studio.selectLayer(_studio.activeLayers.last.id);
      }
      _dragKind = _DragTargetKind.drawPath;
      _activeStroke.clear();
      _strokeStartTime = DateTime.now();
      final stagePos = _localToStageCentered(event.localPosition, m);
      final selZ = _studio.selectedEvaluatedLayer?.worldPosition.z ?? 0.0;
      final worldPos = _stageToWorldXY(stagePos, selZ);
      _activeStroke.add(
        StylusStrokeSample(
          position: worldPos,
          elapsedSeconds: 0.0,
          pressure: _studio.stylus.lastPressure,
        ),
      );
      _strokeTick.value++;
      return;
    }

    if (effectiveTool == StylusTool.rotate3d) {
      _hitTestAndSelectLayer(event.localPosition, m);
      if (_studio.selectedLayer != null && !_studio.selectedLayer!.locked) {
        _studio.captureUndoSnapshot();
        _dragKind = _DragTargetKind.rotate3d;
      }
      return;
    }

    // In Select mode: first check interactive gizmo Rotate & Corner Scale handles
    final selEval = _studio.selectedEvaluatedLayer;
    if (selEval != null && !selEval.layer.locked) {
      final gizmo = _computeGizmo(selEval, m);
      const handleHitRadius = 24.0;
      if ((event.localPosition - gizmo.rotateHandle).distance <=
          handleHitRadius) {
        _studio.captureUndoSnapshot();
        _dragKind = _DragTargetKind.layerRotate;
        _dragStartRotZ = selEval.localTransform.rotZDeg;
        _dragStartAngleRad = math.atan2(
          event.localPosition.dy - gizmo.center.dy,
          event.localPosition.dx - gizmo.center.dx,
        );
        _liveReadout.value = '${_dragStartRotZ.round()}°';
        return;
      }

      for (final corner in [
        gizmo.topLeft,
        gizmo.topRight,
        gizmo.bottomRight,
        gizmo.bottomLeft,
      ]) {
        if ((event.localPosition - corner).distance <= handleHitRadius) {
          _studio.captureUndoSnapshot();
          _dragKind = _DragTargetKind.layerScale;
          _dragStartScaleX = selEval.localTransform.scaleX;
          _dragStartScaleY = selEval.localTransform.scaleY;
          _dragStartDist = math.max(
            12.0,
            (event.localPosition - gizmo.center).distance,
          );
          _liveReadout.value = '${(_dragStartScaleX * 100).round()}%';
          return;
        }
      }
    }

    final selLayer = _studio.selectedLayer;
    if (selLayer != null &&
        _studio.showMotionPaths &&
        selLayer.motionPath.isNotEmpty) {
      final pathHit = _hitTestMotionPath(selLayer, event.localPosition, m);
      if (pathHit != null) {
        _studio.captureUndoSnapshot();
        _dragKind = pathHit.kind;
        _dragPathNodeIndex = pathHit.nodeIndex;
        return;
      }
    }

    _hitTestAndSelectLayer(event.localPosition, m);
    if (_studio.selectedLayer != null && !_studio.selectedLayer!.locked) {
      _studio.captureUndoSnapshot();
      _dragKind = _DragTargetKind.layerMove;
    }
  }

  void _handlePointerMove(PointerMoveEvent event, _StageViewportMetrics m) {
    _studio.stylus.recordPointerTelemetry(event);

    if (event.kind == PointerDeviceKind.touch &&
        _touchPointers.containsKey(event.pointer)) {
      _touchPointers[event.pointer] = event.localPosition;
      if (_touchPointers.length == 2 && _pinchStartDist != null) {
        final pts = _touchPointers.values.toList();
        final dist = (pts[0] - pts[1]).distance;
        setState(() {
          _viewZoom =
              (_pinchStartZoom * (dist / math.max(10.0, _pinchStartDist!)))
                  .clamp(0.45, 3.0);
          _viewPan += event.delta * 0.5;
        });
        return;
      }
    }

    if (event.pointer != _activePointerId || _dragKind == _DragTargetKind.none) {
      return;
    }

    final deltaLocal = event.localPosition - _lastPointerLocal;
    _lastPointerLocal = event.localPosition;
    final stageDelta = Vec2(deltaLocal.dx / m.scale, deltaLocal.dy / m.scale);

    switch (_dragKind) {
      case _DragTargetKind.drawPath:
        final stagePos = _localToStageCentered(event.localPosition, m);
        final selZ = _studio.selectedEvaluatedLayer?.worldPosition.z ?? 0.0;
        final worldPos = _stageToWorldXY(stagePos, selZ);
        final elapsed = _strokeStartTime == null
            ? 0.0
            : DateTime.now().difference(_strokeStartTime!).inMilliseconds /
                1000.0;
        _activeStroke.add(
          StylusStrokeSample(
            position: worldPos,
            elapsedSeconds: elapsed,
            pressure: _studio.stylus.lastPressure,
          ),
        );
        _strokeTick.value++;
        break;

      case _DragTargetKind.cameraPan:
        final cam = _studio.evaluatedScene.camera;
        final nextCamX = cam.x - stageDelta.x;
        final nextCamY = cam.y - stageDelta.y;
        _studio.dispatch(
          'update_camera',
          {'x': nextCamX, 'y': nextCamY},
          source: 'stylus',
          recordUndo: false,
          lightweight: true,
        );
        _liveReadout.value = 'كاميرا ${nextCamX.round()}, ${nextCamY.round()}';
        break;

      case _DragTargetKind.layerScale:
        final eval = _studio.selectedEvaluatedLayer;
        if (eval == null || eval.layer.locked) return;
        final centerLocal =
            _stageCenteredToLocal(eval.projectedCenter.stagePosition, m);
        final curDist = math.max(8.0, (event.localPosition - centerLocal).distance);
        final factor = (curDist / _dragStartDist).clamp(0.1, 6.0);
        final nextSX = (_dragStartScaleX * factor).clamp(0.05, 6.0);
        final nextSY = (_dragStartScaleY * factor).clamp(0.05, 6.0);
        _studio.setLayerPropertyValue(
          eval.layer.id,
          AnimProperty.scaleX,
          nextSX,
          source: 'stylus',
          recordUndo: false,
          lightweight: true,
        );
        _studio.setLayerPropertyValue(
          eval.layer.id,
          AnimProperty.scaleY,
          nextSY,
          source: 'stylus',
          recordUndo: false,
          lightweight: true,
        );
        _liveReadout.value = '${(nextSX * 100).round()}%';
        break;

      case _DragTargetKind.layerRotate:
        final eval = _studio.selectedEvaluatedLayer;
        if (eval == null || eval.layer.locked) return;
        final centerLocal =
            _stageCenteredToLocal(eval.projectedCenter.stagePosition, m);
        final curAngle = math.atan2(
          event.localPosition.dy - centerLocal.dy,
          event.localPosition.dx - centerLocal.dx,
        );
        var deltaRad = curAngle - _dragStartAngleRad;
        while (deltaRad > math.pi) {
          deltaRad -= 2 * math.pi;
        }
        while (deltaRad < -math.pi) {
          deltaRad += 2 * math.pi;
        }
        final nextRotZ = _dragStartRotZ + deltaRad * 180.0 / math.pi;
        _studio.setLayerPropertyValue(
          eval.layer.id,
          AnimProperty.rotZ,
          nextRotZ,
          source: 'stylus',
          recordUndo: false,
          lightweight: true,
        );
        _liveReadout.value = '${nextRotZ.round()}°';
        break;

      case _DragTargetKind.layerMove:
        final eval = _studio.selectedEvaluatedLayer;
        if (eval == null || eval.layer.locked) return;
        final worldDelta = _studio.evaluatedScene.camera.unprojectStageDelta(
          stageDelta,
          eval.worldPosition.z,
        );
        final t = eval.localTransform;
        if (eval.layer.motionPath.isNotEmpty) {
          final nearestIdx = _findNearestPathNodeIndex(
            eval.layer.motionPath,
            _studio.currentTime,
          );
          final node = eval.layer.motionPath[nearestIdx];
          final nx = node.position.x + worldDelta.x;
          final ny = node.position.y + worldDelta.y;
          _studio.dispatch(
            'update_motion_path_node',
            {
              'layerId': eval.layer.id,
              'nodeIndex': nearestIdx,
              'x': nx,
              'y': ny,
            },
            source: 'stylus',
            recordUndo: false,
            lightweight: true,
          );
          _liveReadout.value = 'X ${nx.round()}, Y ${ny.round()}';
        } else {
          final nx = t.x + worldDelta.x;
          final ny = t.y + worldDelta.y;
          _studio.setLayerPropertyValue(
            eval.layer.id,
            AnimProperty.x,
            nx,
            source: 'stylus',
            recordUndo: false,
            lightweight: true,
          );
          _studio.setLayerPropertyValue(
            eval.layer.id,
            AnimProperty.y,
            ny,
            source: 'stylus',
            recordUndo: false,
            lightweight: true,
          );
          _liveReadout.value = 'X ${nx.round()}, Y ${ny.round()}';
        }
        break;

      case _DragTargetKind.rotate3d:
        final eval = _studio.selectedEvaluatedLayer;
        if (eval == null || eval.layer.locked) return;
        final t = eval.localTransform;
        final nextRotY = (t.rotYDeg + deltaLocal.dx * 0.45).clamp(-85.0, 85.0);
        final nextRotX = (t.rotXDeg - deltaLocal.dy * 0.45).clamp(-85.0, 85.0);
        _studio.setLayerPropertyValue(
          eval.layer.id,
          AnimProperty.rotY,
          nextRotY,
          source: 'stylus',
          recordUndo: false,
          lightweight: true,
        );
        _studio.setLayerPropertyValue(
          eval.layer.id,
          AnimProperty.rotX,
          nextRotX,
          source: 'stylus',
          recordUndo: false,
          lightweight: true,
        );
        _liveReadout.value = 'X ${nextRotX.round()}° • Y ${nextRotY.round()}°';
        break;

      case _DragTargetKind.pathNode:
      case _DragTargetKind.pathInHandle:
      case _DragTargetKind.pathOutHandle:
        final sel = _studio.selectedLayer;
        if (sel == null ||
            _dragPathNodeIndex < 0 ||
            _dragPathNodeIndex >= sel.motionPath.length) {
          return;
        }
        final node = sel.motionPath[_dragPathNodeIndex];
        final worldDelta = _studio.evaluatedScene.camera.unprojectStageDelta(
          stageDelta,
          node.position.z,
        );
        if (_dragKind == _DragTargetKind.pathNode) {
          _studio.dispatch(
            'update_motion_path_node',
            {
              'layerId': sel.id,
              'nodeIndex': _dragPathNodeIndex,
              'x': node.position.x + worldDelta.x,
              'y': node.position.y + worldDelta.y,
            },
            source: 'stylus',
            recordUndo: false,
            lightweight: true,
          );
        } else if (_dragKind == _DragTargetKind.pathInHandle) {
          final nextIn = Vec3(
            node.inHandle.x + worldDelta.x,
            node.inHandle.y + worldDelta.y,
            node.inHandle.z,
          );
          _studio.dispatch(
            'update_motion_path_node',
            {
              'layerId': sel.id,
              'nodeIndex': _dragPathNodeIndex,
              'inHandle': nextIn.toJson(),
            },
            source: 'stylus',
            recordUndo: false,
            lightweight: true,
          );
        } else {
          final nextOut = Vec3(
            node.outHandle.x + worldDelta.x,
            node.outHandle.y + worldDelta.y,
            node.outHandle.z,
          );
          _studio.dispatch(
            'update_motion_path_node',
            {
              'layerId': sel.id,
              'nodeIndex': _dragPathNodeIndex,
              'outHandle': nextOut.toJson(),
            },
            source: 'stylus',
            recordUndo: false,
            lightweight: true,
          );
        }
        break;

      case _DragTargetKind.none:
        break;
    }
  }

  void _handlePointerUp(PointerEvent event) {
    _touchPointers.remove(event.pointer);
    if (_touchPointers.length < 2) {
      _pinchStartDist = null;
    }

    if (event.pointer != _activePointerId) return;

    final endedDrag = _dragKind;
    if (endedDrag == _DragTargetKind.drawPath && _activeStroke.length >= 2) {
      _studio.applyStylusMotionStroke(
        List<StylusStrokeSample>.from(_activeStroke),
      );
    } else if (endedDrag != _DragTargetKind.none &&
        endedDrag != _DragTargetKind.drawPath) {
      // Refresh inspector & Undo/Redo button state once drag completes
      _studio.setStatusMessage(null);
    }

    _cancelActiveDrag();
  }

  void _cancelActiveDrag() {
    _activePointerId = null;
    _dragKind = _DragTargetKind.none;
    _dragPathNodeIndex = -1;
    _sideButtonTempCamera = false;
    _liveReadout.value = null;
    if (_activeStroke.isNotEmpty) {
      _activeStroke.clear();
      _strokeTick.value++;
    }
  }

  Vec2 _stageToWorldXY(Vec2 stagePos, double worldZ) {
    final cam = _studio.evaluatedScene.camera;
    final unproj = cam.unprojectStageDelta(stagePos, worldZ);
    return Vec2(unproj.x + cam.x, unproj.y + cam.y);
  }

  void _hitTestAndSelectLayer(Offset localPos, _StageViewportMetrics m) {
    final stagePos = _localToStageCentered(localPos, m);
    for (final eval in _studio.evaluatedScene.layersBackToFront.reversed) {
      if (eval.layer.locked) continue;
      final center = eval.projectedCenter.stagePosition;
      final pScale = eval.projectedCenter.perspectiveScale;
      final halfW =
          eval.layer.width * eval.localTransform.scaleX.abs() * pScale * 0.5;
      final halfH =
          eval.layer.height * eval.localTransform.scaleY.abs() * pScale * 0.5;
      final hitRect = Rect.fromCenter(
        center: Offset(center.x, center.y),
        width: math.max(64.0, halfW * 2),
        height: math.max(64.0, halfH * 2),
      );
      if (hitRect.contains(Offset(stagePos.x, stagePos.y))) {
        _studio.selectLayer(eval.layer.id);
        return;
      }
    }
    if (!_studio.isInsideShot &&
        _studio.evaluatedScene.activeShots.isNotEmpty) {
      _studio.selectShot(_studio.evaluatedScene.activeShots.last.shot.id);
    }
  }

  ({_DragTargetKind kind, int nodeIndex})? _hitTestMotionPath(
    ImageLayer layer,
    Offset localPos,
    _StageViewportMetrics m,
  ) {
    final cam = _studio.evaluatedScene.camera;
    const hitRadius = 22.0;
    for (var i = 0; i < layer.motionPath.length; i++) {
      final node = layer.motionPath[i];
      final outPt = _stageCenteredToLocal(
        cam.projectWorldPoint(node.position + node.outHandle).stagePosition,
        m,
      );
      if (node.outHandle.length > 1.0 &&
          (outPt - localPos).distance <= hitRadius) {
        return (kind: _DragTargetKind.pathOutHandle, nodeIndex: i);
      }
      final inPt = _stageCenteredToLocal(
        cam.projectWorldPoint(node.position + node.inHandle).stagePosition,
        m,
      );
      if (node.inHandle.length > 1.0 &&
          (inPt - localPos).distance <= hitRadius) {
        return (kind: _DragTargetKind.pathInHandle, nodeIndex: i);
      }
      final anchorPt = _stageCenteredToLocal(
        cam.projectWorldPoint(node.position).stagePosition,
        m,
      );
      if ((anchorPt - localPos).distance <= hitRadius) {
        return (kind: _DragTargetKind.pathNode, nodeIndex: i);
      }
    }
    return null;
  }

  int _findNearestPathNodeIndex(List<MotionPathNode> nodes, double time) {
    var bestIdx = 0;
    var bestDiff = double.infinity;
    for (var i = 0; i < nodes.length; i++) {
      final diff = (nodes[i].time - time).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  String? _activeToolHintText() {
    switch (_studio.stylus.activeTool) {
      case StylusTool.drawPath:
        return 'ارسم مسار الحركة مباشرة على المستعرض للتحويل لمنحنى سلس';
      case StylusTool.rotate3d:
        return 'اسحب أفقياً/عمودياً لإمالة الطبقة في الفضاء 2.5D';
      case StylusTool.camera:
        return 'اسحب لتحريك الكاميرا 2.5D مع العمق (البارالاكس)';
      case StylusTool.select:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedLayer = _studio.selectedLayer;
    final touchBlockedMsg = _studio.stylus.lastTouchBlockMessage;
    final toolHint = _activeToolHintText();

    return Container(
      color: ParadoxColors.bgBlack,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final metrics = _computeMetrics(size);

          return DragTarget<MediaAsset>(
            onWillAcceptWithDetails: (details) =>
                details.data.type == MediaAssetType.image,
            onAcceptWithDetails: (details) {
              final box = context.findRenderObject() as RenderBox?;
              if (box == null) {
                _studio.addImageAssetToStage(details.data);
                return;
              }
              final localDrop = box.globalToLocal(details.offset);
              final stagePos = _localToStageCentered(localDrop, metrics);
              final worldPos = _stageToWorldXY(stagePos, 40.0);
              _studio.addImageAssetToStage(
                details.data,
                x: worldPos.x,
                y: worldPos.y,
                z: 40.0,
              );
            },
            builder: (context, candidateData, rejectedData) {
              final isDragHovering = candidateData.isNotEmpty;
              return Stack(
                children: [
                  // Isolated RepaintBoundary Canvas (repaints directly at 60–120fps)
                  Positioned.fill(
                    child: MouseRegion(
                      onExit: (_) => _studio.stylus.clearHover(),
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerHover: (e) => _handlePointerHover(e, metrics),
                        onPointerDown: (e) => _handlePointerDown(e, metrics),
                        onPointerMove: (e) => _handlePointerMove(e, metrics),
                        onPointerUp: _handlePointerUp,
                        onPointerCancel: _handlePointerUp,
                        child: RepaintBoundary(
                          child: CustomPaint(
                            size: size,
                            isComplex: true,
                            willChange: true,
                            painter: _ViewportCompositePainter(
                              studio: _studio,
                              metrics: metrics,
                              activeStroke: _activeStroke,
                              liveReadout: _liveReadout,
                              computeGizmo: _computeGizmo,
                              repaint: _canvasRepaintListenable,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                  if (isDragHovering)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Container(
                          margin: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: ParadoxColors.accentPrimary,
                              width: 1.5,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: ParadoxColors.bgElevated
                                  .withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: ParadoxColors.borderStrong,
                              ),
                            ),
                            child: const Text(
                              'أفلت الصورة هنا لإضافتها كطبقة 2.5D في هذا الموضع',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: ParadoxColors.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Top-left zoom controls & canvas toggles pill
                  Positioned(
                    top: 8,
                    left: 10,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _flatIconBtn(
                          icon: Icons.gesture_rounded,
                          tooltip: 'إظهار مسارات المنحنيات',
                          active: _studio.showMotionPaths,
                          onTap: () => _studio
                              .setShowMotionPaths(!_studio.showMotionPaths),
                        ),
                        const SizedBox(width: 4),
                        _flatIconBtn(
                          icon: Icons.grid_4x4_rounded,
                          tooltip: 'شبكة العمق',
                          active: _studio.showDepthGrid,
                          onTap: () =>
                              _studio.setShowDepthGrid(!_studio.showDepthGrid),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          height: 28,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color:
                                ParadoxColors.bgElevated.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: ParadoxColors.borderSubtle,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _zoomMiniBtn(
                                icon: Icons.remove_rounded,
                                tooltip: 'تصغير العرض',
                                onTap: () => setState(() {
                                  _viewZoom =
                                      (_viewZoom - 0.15).clamp(0.45, 3.0);
                                }),
                              ),
                              InkWell(
                                onTap: () => setState(() {
                                  _viewZoom = 1.0;
                                  _viewPan = Offset.zero;
                                }),
                                borderRadius: BorderRadius.circular(99),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  child: Text(
                                    '${(_viewZoom * 100).round()}%',
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w500,
                                      color: ParadoxColors.textPrimary,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              _zoomMiniBtn(
                                icon: Icons.add_rounded,
                                tooltip: 'تكبير العرض',
                                onTap: () => setState(() {
                                  _viewZoom =
                                      (_viewZoom + 0.15).clamp(0.45, 3.0);
                                }),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Top-right monochrome Shot / Layer / Depth pill
                  Positioned(
                    top: 8,
                    right: 10,
                    child: Builder(
                      builder: (_) {
                        final activeShot = _studio.activeShot;
                        final masterActiveShot = !_studio.isInsideShot &&
                                _studio.evaluatedScene.activeShots.isNotEmpty
                            ? _studio.evaluatedScene.activeShots.last.shot
                            : null;
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (activeShot != null) ...[
                              InkWell(
                                onTap: _studio.exitShot,
                                borderRadius: BorderRadius.circular(99),
                                child: Container(
                                  height: 28,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Color(activeShot.accentColorValue)
                                        .withValues(alpha: 0.22),
                                    borderRadius: BorderRadius.circular(99),
                                    border: Border.all(
                                      color: Color(activeShot.accentColorValue),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.chevron_right_rounded,
                                        size: 16,
                                        color: ParadoxColors.textPrimary,
                                      ),
                                      const SizedBox(width: 2),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 160,
                                        ),
                                        child: Text(
                                          'المشهد الرئيسي | 🎬 ${activeShot.name}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: ParadoxColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ] else if (masterActiveShot != null) ...[
                              InkWell(
                                onTap: () =>
                                    _studio.enterShot(masterActiveShot.id),
                                borderRadius: BorderRadius.circular(99),
                                child: Container(
                                  height: 28,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: ParadoxColors.bgElevated
                                        .withValues(alpha: 0.92),
                                    borderRadius: BorderRadius.circular(99),
                                    border: Border.all(
                                      color: Color(
                                        masterActiveShot.accentColorValue,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.movie_filter_outlined,
                                        size: 13,
                                        color: Color(
                                          masterActiveShot.accentColorValue,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 180,
                                        ),
                                        child: Text(
                                          '${masterActiveShot.name} • تحرير اللقطة',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: ParadoxColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Container(
                              height: 28,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              decoration: BoxDecoration(
                                color: ParadoxColors.bgElevated
                                    .withValues(alpha: 0.92),
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(
                                  color: ParadoxColors.borderSubtle,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _studio.cameraSelected
                                        ? 'الكاميرا 2.5D'
                                        : (selectedLayer?.name ?? 'المستعرض'),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: ParadoxColors.textPrimary,
                                      letterSpacing: 0,
                                    ),
                                  ),
                                  if (_studio.selectedEvaluatedLayer != null) ...[
                                    const SizedBox(width: 6),
                                    Text(
                                      'Z ${_studio.selectedEvaluatedLayer!.worldPosition.z.toStringAsFixed(0)}',
                                      textDirection: TextDirection.ltr,
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: ParadoxColors.textMuted,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),

                  // One-tap banner if "Stylus Only" mode blocked a finger tap
                  if (touchBlockedMsg != null)
                    Positioned(
                      top: 42,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: InkWell(
                          onTap: () => _studio.stylus
                              .setPalmRejectionMode(PalmRejectionMode.smart),
                          borderRadius: BorderRadius.circular(99),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: ParadoxColors.bgInteractive
                                  .withValues(alpha: 0.95),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: ParadoxColors.accentAmber,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.touch_app_outlined,
                                  size: 14,
                                  color: ParadoxColors.accentAmber,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  touchBlockedMsg,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: ParadoxColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Contextual Floating Layer Quick-Actions Bar (bottom-center)
                  if (selectedLayer != null && toolHint == null)
                    Positioned(
                      bottom: 8,
                      left: 12,
                      right: 12,
                      child: Center(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Container(
                            key: const Key('viewport_layer_quick_actions'),
                            height: 32,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(
                              color: ParadoxColors.bgElevated
                                  .withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: ParadoxColors.borderActive,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _quickActionChip(
                                  icon: Icons.diamond_outlined,
                                  label: 'مفتاح',
                                  onTap:
                                      _studio.stampTransformKeyframesAtPlayhead,
                                ),
                                _quickDivider(),
                                _quickActionChip(
                                  icon: Icons.center_focus_strong_outlined,
                                  label: 'توسيط',
                                  onTap: _studio.centerSelectedLayer,
                                ),
                                _quickDivider(),
                                _quickActionChip(
                                  icon: Icons.copy_outlined,
                                  label: 'تكرار',
                                  onTap: () =>
                                      _studio.dispatch('duplicate_layer', {
                                    'layerId': selectedLayer.id,
                                  }),
                                ),
                                _quickDivider(),
                                _quickActionChip(
                                  icon: Icons.tune_rounded,
                                  label: 'خصائص',
                                  onTap: () {
                                    _studio.setCustomTab(
                                      CustomPanelTab.properties,
                                    );
                                    widget.onOpenProperties?.call();
                                  },
                                ),
                                _quickDivider(),
                                _quickActionChip(
                                  icon: Icons.delete_outline_rounded,
                                  label: 'حذف',
                                  color: ParadoxColors.accentRose,
                                  onTap: () =>
                                      _studio.dispatch('delete_layer', {
                                    'layerId': selectedLayer.id,
                                  }),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Clean flat hint when Draw Path / Rotate 3D / Camera mode is active
                  if (toolHint != null)
                    Positioned(
                      bottom: 10,
                      right: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color:
                              ParadoxColors.bgElevated.withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: ParadoxColors.borderActive),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.info_outline_rounded,
                              size: 13,
                              color: ParadoxColors.textPrimary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              toolHint,
                              style: const TextStyle(
                                fontSize: 11,
                                color: ParadoxColors.textPrimary,
                                letterSpacing: 0,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _zoomMiniBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(99),
        child: SizedBox(
          width: 24,
          height: 24,
          child: Icon(icon, size: 14, color: ParadoxColors.textSecondary),
        ),
      ),
    );
  }

  Widget _quickDivider() => Container(
        width: 1,
        height: 14,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        color: ParadoxColors.borderSubtle,
      );

  Widget _quickActionChip({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
  }) {
    final c = color ?? ParadoxColors.textPrimary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(99),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: c),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                color: c,
                letterSpacing: 0,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _flatIconBtn({
    required IconData icon,
    required String tooltip,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(99),
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: active
                ? ParadoxColors.bgHover
                : ParadoxColors.bgElevated.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: active
                  ? ParadoxColors.borderStrong
                  : ParadoxColors.borderSubtle,
            ),
          ),
          child: Icon(
            icon,
            size: 14,
            color: active
                ? ParadoxColors.textPrimary
                : ParadoxColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _GizmoGeometry {
  const _GizmoGeometry({
    required this.center,
    required this.topLeft,
    required this.topRight,
    required this.bottomRight,
    required this.bottomLeft,
    required this.topMid,
    required this.rotateHandle,
  });

  final Offset center;
  final Offset topLeft;
  final Offset topRight;
  final Offset bottomRight;
  final Offset bottomLeft;
  final Offset topMid;
  final Offset rotateHandle;
}

class _StageViewportMetrics {
  const _StageViewportMetrics({
    required this.stageRect,
    required this.scale,
    required this.stageWidth,
    required this.stageHeight,
  });

  final Rect stageRect;
  final double scale;
  final double stageWidth;
  final double stageHeight;

  @override
  bool operator ==(Object other) =>
      other is _StageViewportMetrics &&
      other.stageRect == stageRect &&
      other.scale == scale &&
      other.stageWidth == stageWidth &&
      other.stageHeight == stageHeight;

  @override
  int get hashCode => Object.hash(stageRect, scale, stageWidth, stageHeight);
}

class _ViewportCompositePainter extends CustomPainter {
  const _ViewportCompositePainter({
    required this.studio,
    required this.metrics,
    required this.activeStroke,
    required this.liveReadout,
    required this.computeGizmo,
    super.repaint,
  });

  final StudioController studio;
  final _StageViewportMetrics metrics;
  final List<StylusStrokeSample> activeStroke;
  final ValueNotifier<String?> liveReadout;
  final _GizmoGeometry Function(EvaluatedLayer, _StageViewportMetrics)
      computeGizmo;

  Offset _toLocal(Vec2 stageCentered) => Offset(
        metrics.stageRect.left +
            (stageCentered.x + metrics.stageWidth * 0.5) * metrics.scale,
        metrics.stageRect.top +
            (stageCentered.y + metrics.stageHeight * 0.5) * metrics.scale,
      );

  @override
  void paint(Canvas canvas, Size size) {
    // Pure black OLED surround (zero blur drop shadow!)
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = ParadoxColors.bgBlack,
    );

    final stageRRect = RRect.fromRectAndRadius(
      metrics.stageRect,
      const Radius.circular(4),
    );

    // Render 2.5D stage inside clip
    canvas.save();
    canvas.clipRRect(stageRRect);
    canvas.translate(metrics.stageRect.left, metrics.stageRect.top);
    canvas.scale(metrics.scale, metrics.scale);

    SceneRenderer.renderStage(
      canvas: canvas,
      stageSize: Size(metrics.stageWidth, metrics.stageHeight),
      project: studio.activeTimelineProject,
      scene: studio.evaluatedScene,
      imageCache: studio.imageCache,
      drawDepthGrid: studio.showDepthGrid,
    );
    canvas.restore();

    // Crisp hairline stage border (no glow)
    canvas.drawRRect(
      stageRRect,
      Paint()
        ..color = studio.cameraSelected
            ? ParadoxColors.accentPrimary
            : ParadoxColors.borderSubtle
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    final selEval = studio.selectedEvaluatedLayer;
    if (selEval != null) {
      _paintParentLink(canvas, selEval);
      if (studio.showMotionPaths && selEval.layer.motionPath.length >= 2) {
        _paintMotionPath(canvas, selEval.layer);
      }
      _paintSelectionGizmo(canvas, selEval);
    }

    if (activeStroke.length >= 2) {
      _paintActiveStylusStroke(canvas);
    }

    if (studio.stylus.showHoverReticle && studio.stylus.isHovering) {
      _paintStylusHoverReticle(canvas);
    }

    final readout = liveReadout.value;
    if (readout != null && readout.isNotEmpty) {
      _paintLiveReadoutBadge(canvas, size, readout, selEval);
    }
  }

  void _paintParentLink(Canvas canvas, EvaluatedLayer child) {
    final parentId = child.layer.parentId;
    if (parentId == null) return;
    final parentEval = studio.evaluatedScene.layerById[parentId];
    if (parentEval == null) return;
    final a = _toLocal(parentEval.projectedCenter.stagePosition);
    final b = _toLocal(child.projectedCenter.stagePosition);
    final paint = Paint()
      ..color = ParadoxColors.textSecondary.withValues(alpha: 0.7)
      ..strokeWidth = 1.2;
    final total = (b - a).distance;
    const seg = 5.0;
    for (double d = 0; d < total; d += seg * 2) {
      final t0 = (d / total).clamp(0.0, 1.0);
      final t1 = ((d + seg) / total).clamp(0.0, 1.0);
      canvas.drawLine(Offset.lerp(a, b, t0)!, Offset.lerp(a, b, t1)!, paint);
    }
  }

  void _paintMotionPath(Canvas canvas, ImageLayer layer) {
    final cam = studio.evaluatedScene.camera;
    final sampled = SceneEvaluator.sampleMotionPathCurve(
      layer.motionPath,
      samplesPerSegment: 24,
    );
    if (sampled.length < 2) return;

    final path = ui.Path();
    for (var i = 0; i < sampled.length; i++) {
      final proj = cam.projectWorldPoint(sampled[i]);
      final pt = _toLocal(proj.stagePosition);
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = ParadoxColors.accentPrimary.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round,
    );

    final armPaint = Paint()
      ..color = ParadoxColors.textSecondary.withValues(alpha: 0.65)
      ..strokeWidth = 1.0;
    final handleFill = Paint()..color = ParadoxColors.textSecondary;
    final nodeFill = Paint()..color = ParadoxColors.bgBlack;
    final nodeStroke = Paint()
      ..color = ParadoxColors.accentPrimary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    for (final node in layer.motionPath) {
      final anchor =
          _toLocal(cam.projectWorldPoint(node.position).stagePosition);
      if (node.inHandle.length > 1.0) {
        final inPt = _toLocal(
          cam.projectWorldPoint(node.position + node.inHandle).stagePosition,
        );
        canvas.drawLine(anchor, inPt, armPaint);
        canvas.drawCircle(inPt, 4.2, handleFill);
      }
      if (node.outHandle.length > 1.0) {
        final outPt = _toLocal(
          cam.projectWorldPoint(node.position + node.outHandle).stagePosition,
        );
        canvas.drawLine(anchor, outPt, armPaint);
        canvas.drawCircle(outPt, 4.2, handleFill);
      }
      canvas.drawCircle(anchor, 5.2, nodeFill);
      canvas.drawCircle(anchor, 5.2, nodeStroke);
    }
  }

  void _paintSelectionGizmo(Canvas canvas, EvaluatedLayer eval) {
    final g = computeGizmo(eval, metrics);

    final boxPath = ui.Path()
      ..moveTo(g.topLeft.dx, g.topLeft.dy)
      ..lineTo(g.topRight.dx, g.topRight.dy)
      ..lineTo(g.bottomRight.dx, g.bottomRight.dy)
      ..lineTo(g.bottomLeft.dx, g.bottomLeft.dy)
      ..close();

    canvas.drawPath(
      boxPath,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.78)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    if (!eval.layer.locked) {
      // Top rotation stem + circle handle
      canvas.drawLine(
        g.topMid,
        g.rotateHandle,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.8)
          ..strokeWidth = 1.2,
      );
      canvas.drawCircle(g.rotateHandle, 6.0, Paint()..color = ParadoxColors.bgBlack);
      canvas.drawCircle(
        g.rotateHandle,
        6.0,
        Paint()
          ..color = ParadoxColors.accentAmber
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
    }

    final cornerFill = Paint()..color = Colors.white;
    final cornerStroke = Paint()
      ..color = ParadoxColors.bgBlack
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    for (final pt in [
      g.topLeft,
      g.topRight,
      g.bottomLeft,
      g.bottomRight,
    ]) {
      canvas.drawCircle(pt, 5.2, cornerFill);
      canvas.drawCircle(pt, 5.2, cornerStroke);
    }

    canvas.drawCircle(
      g.center,
      4.0,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
  }

  void _paintLiveReadoutBadge(
    Canvas canvas,
    Size size,
    String text,
    EvaluatedLayer? selEval,
  ) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: ParadoxColors.textPrimary,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final anchor = selEval != null
        ? _toLocal(selEval.projectedCenter.stagePosition) - const Offset(0, 42)
        : Offset(size.width * 0.5, 52);
    final pillW = tp.width + 16;
    final pillH = tp.height + 8;
    final left = (anchor.dx - pillW * 0.5).clamp(12.0, size.width - pillW - 12);
    final top = (anchor.dy - pillH * 0.5).clamp(40.0, size.height - pillH - 44);
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, pillW, pillH),
      const Radius.circular(99),
    );
    canvas.drawRRect(
      rrect,
      Paint()..color = ParadoxColors.bgElevated.withValues(alpha: 0.94),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = ParadoxColors.borderStrong
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    tp.paint(canvas, Offset(left + 8, top + 4));
  }

  void _paintActiveStylusStroke(Canvas canvas) {
    final cam = studio.evaluatedScene.camera;
    final z = studio.selectedEvaluatedLayer?.worldPosition.z ?? 0.0;
    for (var i = 1; i < activeStroke.length; i++) {
      final a = _toLocal(
        cam
            .projectWorldPoint(
              Vec3(activeStroke[i - 1].position.x,
                  activeStroke[i - 1].position.y, z),
            )
            .stagePosition,
      );
      final b = _toLocal(
        cam
            .projectWorldPoint(
              Vec3(activeStroke[i].position.x, activeStroke[i].position.y, z),
            )
            .stagePosition,
      );
      final pressure = studio.stylus.pressureAffectsStroke
          ? activeStroke[i].pressure.clamp(0.25, 1.0)
          : 0.65;
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = ParadoxColors.accentPrimary
          ..strokeWidth = 1.5 + pressure * 2.5
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  void _paintStylusHoverReticle(Canvas canvas) {
    final pos = studio.stylus.hoverLocalPosition;
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    canvas.drawCircle(pos, 9.5, paint);
    canvas.drawCircle(pos, 1.6, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _ViewportCompositePainter oldDelegate) =>
      oldDelegate.metrics != metrics || oldDelegate.studio != studio;
}
