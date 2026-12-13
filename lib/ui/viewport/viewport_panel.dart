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
/// Tablet Stylus (S-Pen).
///
/// Uses [RepaintBoundary] + direct [CustomPainter.repaint] listenable so
/// 60–120fps playback, scrubbing, and S-Pen hovering repaint ONLY the canvas
/// without rebuilding any widgets. Zero glow, pure Samsung Studio monochrome.
class ViewportPanel extends StatefulWidget {
  const ViewportPanel({
    super.key,
    required this.controller,
  });

  final StudioController controller;

  @override
  State<ViewportPanel> createState() => _ViewportPanelState();
}

enum _DragTargetKind {
  none,
  layerMove,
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

  final List<StylusStrokeSample> _activeStroke = [];
  final ValueNotifier<int> _strokeTick = ValueNotifier<int>(0);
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
    ]);
  }

  @override
  void dispose() {
    _strokeTick.dispose();
    super.dispose();
  }

  _StageViewportMetrics _computeMetrics(Size panelSize) {
    final stageW = _studio.project.stageWidth.toDouble();
    final stageH = _studio.project.stageHeight.toDouble();
    final padW = math.max(120.0, panelSize.width - 28.0);
    final padH = math.max(90.0, panelSize.height - 46.0);
    final fitScale = math.min(padW / stageW, padH / stageH) * _viewZoom;
    final drawW = stageW * fitScale;
    final drawH = stageH * fitScale;
    final left = (panelSize.width - drawW) * 0.5 + _viewPan.dx;
    final top = (panelSize.height - drawH) * 0.5 + 8.0 + _viewPan.dy;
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
      _strokeTick.value++;
      return;
    }

    if (effectiveTool == StylusTool.rotate3d) {
      _hitTestAndSelectLayer(event.localPosition, m);
      _dragKind = _DragTargetKind.rotate3d;
      return;
    }

    final selLayer = _studio.selectedLayer;
    if (selLayer != null &&
        _studio.showMotionPaths &&
        selLayer.motionPath.isNotEmpty) {
      final pathHit = _hitTestMotionPath(selLayer, event.localPosition, m);
      if (pathHit != null) {
        _dragKind = pathHit.kind;
        _dragPathNodeIndex = pathHit.nodeIndex;
        return;
      }
    }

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
        _studio.dispatch(
          'update_camera',
          {'x': cam.x - stageDelta.x, 'y': cam.y - stageDelta.y},
          source: 'stylus',
          recordUndo: false,
          lightweight: true,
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
            lightweight: true,
          );
        } else {
          _studio.setLayerPropertyValue(
            eval.layer.id,
            AnimProperty.x,
            t.x + worldDelta.x,
            source: 'stylus',
            recordUndo: false,
            lightweight: true,
          );
          _studio.setLayerPropertyValue(
            eval.layer.id,
            AnimProperty.y,
            t.y + worldDelta.y,
            source: 'stylus',
            recordUndo: false,
            lightweight: true,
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
          lightweight: true,
        );
        _studio.setLayerPropertyValue(
          eval.layer.id,
          AnimProperty.rotX,
          (t.rotXDeg - deltaLocal.dy * 0.45).clamp(-85.0, 85.0),
          source: 'stylus',
          recordUndo: false,
          lightweight: true,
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
      // Refresh inspector once drag completes
      _studio.setStatusMessage(null);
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
  }

  ({_DragTargetKind kind, int nodeIndex})? _hitTestMotionPath(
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

  @override
  Widget build(BuildContext context) {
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

              // Minimal Samsung Notes-style top-left zoom & canvas toggles pill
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
                      onTap: () =>
                          _studio.setShowMotionPaths(!_studio.showMotionPaths),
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
                    InkWell(
                      onTap: () => setState(() {
                        _viewZoom = 1.0;
                        _viewPan = Offset.zero;
                      }),
                      borderRadius: BorderRadius.circular(99),
                      child: Container(
                        height: 26,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgElevated.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: ParadoxColors.borderSubtle,
                          ),
                        ),
                        child: Text(
                          '${(_viewZoom * 100).round()}%',
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w500,
                            color: ParadoxColors.textSecondary,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Minimal monochrome layer/depth badge top-right
              Positioned(
                top: 8,
                right: 10,
                child: Container(
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: ParadoxColors.bgElevated.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: ParadoxColors.borderSubtle),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _studio.cameraSelected
                            ? 'الكاميرا 2.5D'
                            : (_studio.selectedLayer?.name ?? 'المستعرض'),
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
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // Clean flat hint when in Stylus Draw Path mode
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
                      color: ParadoxColors.bgElevated.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: ParadoxColors.borderActive),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.draw_rounded,
                          size: 13,
                          color: ParadoxColors.textPrimary,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'ارسم مسار الحركة مباشرة بالقلم للتحويل لمنحنى سلس',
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
          );
        },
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
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: active
                ? ParadoxColors.bgHover
                : ParadoxColors.bgElevated.withValues(alpha: 0.9),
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
    super.repaint,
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
      project: studio.project,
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

    // Crisp single-pass spline (NO glow stroke!)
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
        canvas.drawCircle(inPt, 3.6, handleFill);
      }
      if (node.outHandle.length > 1.0) {
        final outPt = _toLocal(
          cam.projectWorldPoint(node.position + node.outHandle).stagePosition,
        );
        canvas.drawLine(anchor, outPt, armPaint);
        canvas.drawCircle(outPt, 3.6, handleFill);
      }
      canvas.drawCircle(anchor, 4.8, nodeFill);
      canvas.drawCircle(anchor, 4.8, nodeStroke);
    }
  }

  void _paintSelectionGizmo(Canvas canvas, EvaluatedLayer eval) {
    final center = _toLocal(eval.projectedCenter.stagePosition);
    final pScale = eval.projectedCenter.perspectiveScale * metrics.scale;
    final w = eval.layer.width * eval.localTransform.scaleX.abs() * pScale;
    final h = eval.layer.height * eval.localTransform.scaleY.abs() * pScale;
    final rect = Rect.fromCenter(center: center, width: w, height: h);

    canvas.drawRect(
      rect,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );

    final cornerFill = Paint()..color = Colors.white;
    final cornerStroke = Paint()
      ..color = ParadoxColors.bgBlack
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (final pt in [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
      rect.bottomRight,
    ]) {
      canvas.drawCircle(pt, 3.8, cornerFill);
      canvas.drawCircle(pt, 3.8, cornerStroke);
    }

    canvas.drawCircle(
      center,
      3.8,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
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
