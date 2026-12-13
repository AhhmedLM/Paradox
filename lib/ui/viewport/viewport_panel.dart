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
import '../../state/studio_controller.dart';
import '../../state/stylus_controller.dart';
import 'scene_renderer.dart';

/// Region 1 (Top-Right): Main 2.5D Viewport canvas optimized for Android Tablet
/// Stylus (S-Pen) interaction, palm rejection, hover reticle, smooth Cubic
/// Bézier motion path drawing, and interactive handle manipulation.
class ViewportPanel extends StatefulWidget {
  const ViewportPanel({
    super.key,
    required this.controller,
  });

  final StudioController controller;

  @override
  State<ViewportPanel> createState() => _ViewportPanelState();
}

enum _DragTargetKind { none, layerMove, pathNode, pathInHandle, pathOutHandle, drawPath, rotate3d, cameraPan }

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

  final List<StylusStrokeSample> _activeStroke = [];
  DateTime? _strokeStartTime;

  StudioController get _studio => widget.controller;

  _StageViewportMetrics _computeMetrics(Size panelSize) {
    final stageW = _studio.project.stageWidth.toDouble();
    final stageH = _studio.project.stageHeight.toDouble();
    final padW = math.max(120.0, panelSize.width - 36.0);
    final padH = math.max(90.0, panelSize.height - 56.0);
    final fitScale = math.min(padW / stageW, padH / stageH) * _viewZoom;
    final drawW = stageW * fitScale;
    final drawH = stageH * fitScale;
    final left = (panelSize.width - drawW) * 0.5 + _viewPan.dx;
    final top = (panelSize.height - drawH) * 0.5 + 10.0 + _viewPan.dy;
    return _StageViewportMetrics(
      stageRect: Rect.fromLTWH(left, top, drawW, drawH),
      scale: fitScale,
      stageWidth: stageW,
      stageHeight: stageH,
    );
  }

  /// Converts panel-local coordinates to centered stage coordinates `(0,0)` at center.
  Vec2 _localToStageCentered(Offset local, _StageViewportMetrics m) {
    final sx = (local.dx - m.stageRect.left) / m.scale - m.stageWidth * 0.5;
    final sy = (local.dy - m.stageRect.top) / m.scale - m.stageHeight * 0.5;
    return Vec2(sx, sy);
  }

  /// Converts centered stage coordinates into panel-local coordinates.
  Offset _stageCenteredToLocal(Vec2 stage, _StageViewportMetrics m) {
    return Offset(
      m.stageRect.left + (stage.x + m.stageWidth * 0.5) * m.scale,
      m.stageRect.top + (stage.y + m.stageHeight * 0.5) * m.scale,
    );
  }

  void _handlePointerHover(PointerHoverEvent event, _StageViewportMetrics m) {
    final stagePos = _localToStageCentered(event.localPosition, m);
    _studio.stylus.updateHover(event, stagePos);
  }

  void _handlePointerDown(PointerDownEvent event, _StageViewportMetrics m) {
    _studio.stylus.recordPointerTelemetry(event);

    // Track touch pointers for 2-finger tablet zoom/pan regardless of stylus-only mode.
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

    // Palm rejection gate!
    if (!_studio.stylus.shouldAcceptCanvasPointer(event)) {
      return;
    }

    // Handle S-Pen inverted eraser end: clear selected layer's motion path
    if (event.kind == PointerDeviceKind.invertedStylus) {
      final sel = _studio.selectedLayer;
      if (sel != null && sel.motionPath.isNotEmpty) {
        _studio.dispatch('clear_motion_path', {'layerId': sel.id}, source: 'stylus');
      }
      return;
    }

    // Handle S-Pen barrel side button press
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
      _dragKind = _DragTargetKind.cameraPan;
      _studio.selectCamera();
      return;
    }

    if (effectiveTool == StylusTool.drawPath) {
      if (_studio.selectedLayer == null && _studio.project.layers.isNotEmpty) {
        _studio.selectLayer(_studio.project.layers.last.id);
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
      setState(() {});
      return;
    }

    if (effectiveTool == StylusTool.rotate3d) {
      _hitTestAndSelectLayer(event.localPosition, m);
      _dragKind = _DragTargetKind.rotate3d;
      return;
    }

    // Select & Transform mode: first check motion path handles/nodes of selected layer
    final selLayer = _studio.selectedLayer;
    if (selLayer != null && _studio.showMotionPaths && selLayer.motionPath.isNotEmpty) {
      final pathHit = _hitTestMotionPath(selLayer, event.localPosition, m);
      if (pathHit != null) {
        _dragKind = pathHit.kind;
        _dragPathNodeIndex = pathHit.nodeIndex;
        return;
      }
    }

    // Next hit-test layers front-to-back
    _hitTestAndSelectLayer(event.localPosition, m);
    if (_studio.selectedLayer != null && !_studio.selectedLayer!.locked) {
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
          _viewZoom = (_pinchStartZoom * (dist / math.max(10.0, _pinchStartDist!)))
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
            : DateTime.now().difference(_strokeStartTime!).inMilliseconds / 1000.0;
        _activeStroke.add(
          StylusStrokeSample(
            position: worldPos,
            elapsedSeconds: elapsed,
            pressure: _studio.stylus.lastPressure,
          ),
        );
        setState(() {});
        break;

      case _DragTargetKind.cameraPan:
        final cam = _studio.evaluatedScene.camera;
        _studio.dispatch(
          'update_camera',
          {
            'x': cam.x - stageDelta.x,
            'y': cam.y - stageDelta.y,
          },
          source: 'stylus',
          recordUndo: false,
        );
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
          // Shift nearest path node when layer uses a spatial motion path
          final nearestIdx = _findNearestPathNodeIndex(
            eval.layer.motionPath,
            _studio.currentTime,
          );
          final node = eval.layer.motionPath[nearestIdx];
          _studio.dispatch(
            'update_motion_path_node',
            {
              'layerId': eval.layer.id,
              'nodeIndex': nearestIdx,
              'x': node.position.x + worldDelta.x,
              'y': node.position.y + worldDelta.y,
            },
            source: 'stylus',
            recordUndo: false,
          );
        } else {
          _studio.setLayerPropertyValue(
            eval.layer.id,
            AnimProperty.x,
            t.x + worldDelta.x,
            source: 'stylus',
            recordUndo: false,
          );
          _studio.setLayerPropertyValue(
            eval.layer.id,
            AnimProperty.y,
            t.y + worldDelta.y,
            source: 'stylus',
            recordUndo: false,
          );
        }
        break;

      case _DragTargetKind.rotate3d:
        final eval = _studio.selectedEvaluatedLayer;
        if (eval == null || eval.layer.locked) return;
        final t = eval.localTransform;
        _studio.setLayerPropertyValue(
          eval.layer.id,
          AnimProperty.rotY,
          (t.rotYDeg + deltaLocal.dx * 0.45).clamp(-85.0, 85.0),
          source: 'stylus',
          recordUndo: false,
        );
        _studio.setLayerPropertyValue(
          eval.layer.id,
          AnimProperty.rotX,
          (t.rotXDeg - deltaLocal.dy * 0.45).clamp(-85.0, 85.0),
          source: 'stylus',
          recordUndo: false,
        );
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

    if (_dragKind == _DragTargetKind.drawPath && _activeStroke.length >= 2) {
      _studio.applyStylusMotionStroke(List<StylusStrokeSample>.from(_activeStroke));
    }

    _cancelActiveDrag();
  }

  void _cancelActiveDrag() {
    _activePointerId = null;
    _dragKind = _DragTargetKind.none;
    _dragPathNodeIndex = -1;
    _sideButtonTempCamera = false;
    if (_activeStroke.isNotEmpty) {
      _activeStroke.clear();
      setState(() {});
    }
  }

  Vec2 _stageToWorldXY(Vec2 stagePos, double worldZ) {
    final cam = _studio.evaluatedScene.camera;
    final unproj = cam.unprojectStageDelta(stagePos, worldZ);
    return Vec2(unproj.x + cam.x, unproj.y + cam.y);
  }

  void _hitTestAndSelectLayer(Offset localPos, _StageViewportMetrics m) {
    final stagePos = _localToStageCentered(localPos, m);
    // Iterate front-to-back so foreground layers receive hits first
    for (final eval in _studio.evaluatedScene.layersBackToFront.reversed) {
      if (eval.layer.locked) continue;
      final center = eval.projectedCenter.stagePosition;
      final pScale = eval.projectedCenter.perspectiveScale;
      final halfW = eval.layer.width * eval.localTransform.scaleX.abs() * pScale * 0.5;
      final halfH = eval.layer.height * eval.localTransform.scaleY.abs() * pScale * 0.5;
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
  }

  ({ _DragTargetKind kind, int nodeIndex })? _hitTestMotionPath(
    ImageLayer layer,
    Offset localPos,
    _StageViewportMetrics m,
  ) {
    final cam = _studio.evaluatedScene.camera;
    const hitRadius = 18.0;
    for (var i = 0; i < layer.motionPath.length; i++) {
      final node = layer.motionPath[i];
      final outPt = _stageCenteredToLocal(
        cam.projectWorldPoint(node.position + node.outHandle).stagePosition,
        m,
      );
      if (node.outHandle.length > 1.0 && (outPt - localPos).distance <= hitRadius) {
        return (kind: _DragTargetKind.pathOutHandle, nodeIndex: i);
      }
      final inPt = _stageCenteredToLocal(
        cam.projectWorldPoint(node.position + node.inHandle).stagePosition,
        m,
      );
      if (node.inHandle.length > 1.0 && (inPt - localPos).distance <= hitRadius) {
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

  @override
  Widget build(BuildContext context) {
    return Container(
      color: ParadoxColors.bgDeep,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final metrics = _computeMetrics(size);

          return Stack(
            children: [
              // Interactive 2.5D Canvas + Stylus Listener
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
                    child: CustomPaint(
                      size: size,
                      painter: _ViewportCompositePainter(
                        studio: _studio,
                        metrics: metrics,
                        activeStroke: _activeStroke,
                      ),
                    ),
                  ),
                ),
              ),

              // Minimal floating top HUD inside the Viewport
              Positioned(
                top: 8,
                right: 10,
                left: 10,
                child: Row(
                  children: [
                    _hudPill(
                      icon: Icons.layers_rounded,
                      text: _studio.cameraSelected
                          ? 'الكاميرا 2.5D'
                          : (_studio.selectedLayer?.name ?? 'المستعرض 2.5D'),
                      accent: _studio.cameraSelected
                          ? ParadoxColors.accentAmber
                          : ParadoxColors.accentBlue,
                    ),
                    if (_studio.selectedEvaluatedLayer != null) ...[
                      const SizedBox(width: 6),
                      _hudPill(
                        icon: Icons.threed_rotation_rounded,
                        text:
                            'العمق Z: ${_studio.selectedEvaluatedLayer!.worldPosition.z.toStringAsFixed(0)}',
                        accent: ParadoxColors.accentCyan,
                      ),
                    ],
                    const Spacer(),
                    _viewportToggleChip(
                      icon: Icons.gesture_rounded,
                      tooltip: 'إظهار مسارات المنحنيات السلسة',
                      active: _studio.showMotionPaths,
                      onTap: () =>
                          _studio.setShowMotionPaths(!_studio.showMotionPaths),
                    ),
                    const SizedBox(width: 4),
                    _viewportToggleChip(
                      icon: Icons.grid_4x4_rounded,
                      tooltip: 'شبكة العمق',
                      active: _studio.showDepthGrid,
                      onTap: () =>
                          _studio.setShowDepthGrid(!_studio.showDepthGrid),
                    ),
                    const SizedBox(width: 4),
                    _viewportToggleChip(
                      icon: Icons.center_focus_strong_rounded,
                      tooltip: 'إعادة ضبط عرض المستعرض',
                      active: false,
                      onTap: () => setState(() {
                        _viewZoom = 1.0;
                        _viewPan = Offset.zero;
                      }),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: ParadoxColors.bgElevated.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: ParadoxColors.borderSubtle),
                      ),
                      child: Text(
                        '${(_viewZoom * 100).round()}% • ${_studio.project.stageWidth}×${_studio.project.stageHeight}',
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: ParadoxColors.textSecondary,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Contextual hint when in Stylus Draw Path mode
              if (_studio.stylus.activeTool == StylusTool.drawPath)
                Positioned(
                  bottom: 10,
                  right: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: ParadoxColors.accentPurple.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: ParadoxColors.accentPurple.withValues(alpha: 0.7),
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.draw_rounded,
                          size: 14,
                          color: ParadoxColors.accentPurple,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'ارسم مسار الحركة مباشرة بالقلم لتحويله تلقائياً إلى منحنى Bézier سلس',
                          style: TextStyle(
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
      ),
    );
  }

  Widget _hudPill({
    required IconData icon,
    required String text,
    required Color accent,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: ParadoxColors.bgElevated.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: accent),
          const SizedBox(width: 5),
          Text(
            text,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: ParadoxColors.textPrimary,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
  }

  Widget _viewportToggleChip({
    required IconData icon,
    required String tooltip,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 28,
          height: 26,
          decoration: BoxDecoration(
            color: active
                ? ParadoxColors.accentBlue.withValues(alpha: 0.22)
                : ParadoxColors.bgElevated.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: active
                  ? ParadoxColors.accentBlue
                  : ParadoxColors.borderSubtle,
            ),
          ),
          child: Icon(
            icon,
            size: 15,
            color: active
                ? ParadoxColors.accentBlue
                : ParadoxColors.textSecondary,
          ),
        ),
      ),
    );
  }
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
}

class _ViewportCompositePainter extends CustomPainter {
  const _ViewportCompositePainter({
    required this.studio,
    required this.metrics,
    required this.activeStroke,
  });

  final StudioController studio;
  final _StageViewportMetrics metrics;
  final List<StylusStrokeSample> activeStroke;

  Offset _toLocal(Vec2 stageCentered) => Offset(
        metrics.stageRect.left +
            (stageCentered.x + metrics.stageWidth * 0.5) * metrics.scale,
        metrics.stageRect.top +
            (stageCentered.y + metrics.stageHeight * 0.5) * metrics.scale,
      );

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle dark surround canvas dots
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = ParadoxColors.bgDeep,
    );

    // Stage frame elevation shadow & crisp outline
    final stageRRect = RRect.fromRectAndRadius(
      metrics.stageRect,
      const Radius.circular(6),
    );
    canvas.drawRRect(
      stageRRect.shift(const Offset(0, 6)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
    );

    // Render 2.5D stage inside clip
    canvas.save();
    canvas.clipRRect(stageRRect);
    canvas.translate(metrics.stageRect.left, metrics.stageRect.top);
    canvas.scale(metrics.scale, metrics.scale);

    SceneRenderer.renderStage(
      canvas: canvas,
      stageSize: Size(metrics.stageWidth, metrics.stageHeight),
      project: studio.project,
      scene: studio.evaluatedScene,
      imageCache: studio.imageCache,
      drawDepthGrid: studio.showDepthGrid,
    );
    canvas.restore();

    // Stage border
    canvas.drawRRect(
      stageRRect,
      Paint()
        ..color = studio.cameraSelected
            ? ParadoxColors.accentAmber.withValues(alpha: 0.75)
            : ParadoxColors.borderActive
        ..style = PaintingStyle.stroke
        ..strokeWidth = studio.cameraSelected ? 1.8 : 1.1,
    );

    // Overlays (motion paths, parent-child link, selection gizmo, live stroke, hover reticle)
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
  }

  void _paintParentLink(Canvas canvas, EvaluatedLayer child) {
    final parentId = child.layer.parentId;
    if (parentId == null) return;
    final parentEval = studio.evaluatedScene.layerById[parentId];
    if (parentEval == null) return;
    final a = _toLocal(parentEval.projectedCenter.stagePosition);
    final b = _toLocal(child.projectedCenter.stagePosition);
    final paint = Paint()
      ..color = ParadoxColors.accentAmber.withValues(alpha: 0.8)
      ..strokeWidth = 1.5;
    // Dashed connector
    final total = (b - a).distance;
    const seg = 6.0;
    for (double d = 0; d < total; d += seg * 2) {
      final t0 = (d / total).clamp(0.0, 1.0);
      final t1 = ((d + seg) / total).clamp(0.0, 1.0);
      canvas.drawLine(
        Offset.lerp(a, b, t0)!,
        Offset.lerp(a, b, t1)!,
        paint,
      );
    }
  }

  void _paintMotionPath(Canvas canvas, ImageLayer layer) {
    final cam = studio.evaluatedScene.camera;
    final sampled = SceneEvaluator.sampleMotionPathCurve(
      layer.motionPath,
      samplesPerSegment: 28,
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

    // Soft outer glow + crisp inner spline
    canvas.drawPath(
      path,
      Paint()
        ..color = ParadoxColors.accentPurple.withValues(alpha: 0.30)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = ParadoxColors.accentCyan
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round,
    );

    // Draw nodes and draggable Cubic Bézier tangent handles
    final armPaint = Paint()
      ..color = ParadoxColors.accentPurple.withValues(alpha: 0.72)
      ..strokeWidth = 1.2;
    final handleFill = Paint()..color = ParadoxColors.accentPurple;
    final nodeFill = Paint()..color = ParadoxColors.bgDeep;
    final nodeStroke = Paint()
      ..color = ParadoxColors.accentCyan
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    for (final node in layer.motionPath) {
      final anchor = _toLocal(cam.projectWorldPoint(node.position).stagePosition);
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
      canvas.drawCircle(anchor, 5.5, nodeFill);
      canvas.drawCircle(anchor, 5.5, nodeStroke);
    }
  }

  void _paintSelectionGizmo(Canvas canvas, EvaluatedLayer eval) {
    final center = _toLocal(eval.projectedCenter.stagePosition);
    final pScale = eval.projectedCenter.perspectiveScale * metrics.scale;
    final w = eval.layer.width * eval.localTransform.scaleX.abs() * pScale;
    final h = eval.layer.height * eval.localTransform.scaleY.abs() * pScale;
    final rect = Rect.fromCenter(center: center, width: w, height: h);
    final color = Color(eval.layer.accentColorValue);

    canvas.drawRect(
      rect,
      Paint()
        ..color = color.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Corner handles
    final cornerFill = Paint()..color = Colors.white;
    final cornerStroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    for (final pt in [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
      rect.bottomRight,
    ]) {
      canvas.drawCircle(pt, 4.2, cornerFill);
      canvas.drawCircle(pt, 4.2, cornerStroke);
    }

    // Center pivot reticle
    canvas.drawCircle(
      center,
      4.5,
      Paint()
        ..color = ParadoxColors.accentAmber
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
    canvas.drawCircle(center, 1.8, Paint()..color = ParadoxColors.accentAmber);
  }

  void _paintActiveStylusStroke(Canvas canvas) {
    final cam = studio.evaluatedScene.camera;
    final z = studio.selectedEvaluatedLayer?.worldPosition.z ?? 0.0;
    for (var i = 1; i < activeStroke.length; i++) {
      final a = _toLocal(
        cam
            .projectWorldPoint(
              Vec3(activeStroke[i - 1].position.x, activeStroke[i - 1].position.y, z),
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
          : 0.7;
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = ParadoxColors.accentPurple
          ..strokeWidth = 1.8 + pressure * 3.4
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  void _paintStylusHoverReticle(Canvas canvas) {
    final pos = studio.stylus.hoverLocalPosition;
    final isDraw = studio.stylus.activeTool == StylusTool.drawPath;
    final ringColor = isDraw
        ? ParadoxColors.accentPurple
        : ParadoxColors.accentCyan;

    canvas.drawCircle(
      pos,
      11,
      Paint()
        ..color = ringColor.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.drawCircle(pos, 2.0, Paint()..color = ringColor);

    final cross = Paint()
      ..color = ringColor.withValues(alpha: 0.5)
      ..strokeWidth = 1.0;
    canvas.drawLine(pos + const Offset(-16, 0), pos + const Offset(-7, 0), cross);
    canvas.drawLine(pos + const Offset(7, 0), pos + const Offset(16, 0), cross);
    canvas.drawLine(pos + const Offset(0, -16), pos + const Offset(0, -7), cross);
    canvas.drawLine(pos + const Offset(0, 7), pos + const Offset(0, 16), cross);
  }

  @override
  bool shouldRepaint(covariant _ViewportCompositePainter oldDelegate) => true;
}
