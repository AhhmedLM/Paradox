import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../core/math/bezier_curve.dart';
import '../../core/models/keyframe.dart';
import '../../state/studio_controller.dart';

/// Clean zero-glow Cubic Bézier Smooth Curve Editor inside Region 3 («مخصص»).
class CurveEditorWidget extends StatefulWidget {
  const CurveEditorWidget({
    super.key,
    required this.controller,
  });

  final StudioController controller;

  @override
  State<CurveEditorWidget> createState() => _CurveEditorWidgetState();
}

class _CurveEditorWidgetState extends State<CurveEditorWidget> {
  int _draggingHandle = 0;

  StudioController get _studio => widget.controller;

  @override
  Widget build(BuildContext context) {
    final easing = _studio.getActiveEasingCurve();
    final layer = _studio.selectedLayer;

    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'منحنى التسارع (Cubic Bézier)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: ParadoxColors.textPrimary,
                  letterSpacing: 0,
                ),
              ),
            ),
            Text(
              '(${easing.x1.toStringAsFixed(2)}, ${easing.y1.toStringAsFixed(2)})',
              textDirection: TextDirection.ltr,
              style: const TextStyle(
                fontSize: 9.5,
                color: ParadoxColors.textMuted,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),

        if (layer != null && layer.motionPath.isEmpty)
          SizedBox(
            height: 26,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final prop in AnimProperty.values)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: InkWell(
                      onTap: () => _studio.setSelectedCurveProperty(prop),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _studio.selectedCurveProperty == prop
                              ? ParadoxColors.bgHover
                              : ParadoxColors.bgDeep,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: _studio.selectedCurveProperty == prop
                                ? ParadoxColors.borderStrong
                                : ParadoxColors.borderSubtle,
                          ),
                        ),
                        child: Text(
                          prop.labelAr,
                          style: TextStyle(
                            fontSize: 10,
                            color: _studio.selectedCurveProperty == prop
                                ? ParadoxColors.textPrimary
                                : ParadoxColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

        const SizedBox(height: 6),

        // Flat zero-glow Cubic Bézier canvas
        RepaintBoundary(
          child: Container(
            height: 146,
            decoration: BoxDecoration(
              color: ParadoxColors.bgBlack,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: ParadoxColors.borderSubtle),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = constraints.biggest;
                const pad = 20.0;
                final plot = Rect.fromLTWH(
                  pad,
                  pad,
                  size.width - pad * 2,
                  size.height - pad * 2,
                );

                Offset toCanvas(double nx, double ny) => Offset(
                      plot.left + nx * plot.width,
                      plot.bottom - ny * plot.height,
                    );

                ({double x, double y}) fromCanvas(Offset pt) => (
                      x: ((pt.dx - plot.left) / plot.width).clamp(0.0, 1.0),
                      y: ((plot.bottom - pt.dy) / plot.height).clamp(-0.4, 1.4),
                    );

                final p1 = toCanvas(easing.x1, easing.y1);
                final p2 = toCanvas(easing.x2, easing.y2);

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (d) {
                    final d1 = (d.localPosition - p1).distance;
                    final d2 = (d.localPosition - p2).distance;
                    setState(() {
                      if (d1 <= d2 && d1 < 38) {
                        _draggingHandle = 1;
                      } else if (d2 < 38) {
                        _draggingHandle = 2;
                      } else {
                        _draggingHandle = d1 <= d2 ? 1 : 2;
                      }
                    });
                  },
                  onPanUpdate: (d) {
                    final norm = fromCanvas(d.localPosition);
                    if (_draggingHandle == 1) {
                      _studio.updateActiveEasingCurve(
                        easing.copyWith(x1: norm.x, y1: norm.y, presetName: null),
                      );
                    } else if (_draggingHandle == 2) {
                      _studio.updateActiveEasingCurve(
                        easing.copyWith(x2: norm.x, y2: norm.y, presetName: null),
                      );
                    }
                  },
                  onPanEnd: (_) => setState(() => _draggingHandle = 0),
                  child: CustomPaint(
                    size: size,
                    painter: _BezierCurveCanvasPainter(
                      easing: easing,
                      plotRect: plot,
                      activeHandle: _draggingHandle,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Smooth easing presets
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            for (final entry in CubicBezierEasing.presets.entries)
              InkWell(
                onTap: () => _studio.updateActiveEasingCurve(entry.value),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: easing == entry.value
                        ? ParadoxColors.bgHover
                        : ParadoxColors.bgElevated,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: easing == entry.value
                          ? ParadoxColors.borderStrong
                          : ParadoxColors.borderSubtle,
                    ),
                  ),
                  child: Text(
                    CubicBezierEasing.presetLabelsAr[entry.key] ?? entry.key,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: easing == entry.value
                          ? ParadoxColors.textPrimary
                          : ParadoxColors.textSecondary,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ),
          ],
        ),

        if (layer != null) ...[
          const SizedBox(height: 10),
          const Text(
            'توليد مسار حركة 2.5D سلس',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: ParadoxColors.textMuted,
              letterSpacing: 0,
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              _pathPresetBtn('مسار 8', 'figure8', layer.id),
              const SizedBox(width: 5),
              _pathPresetBtn('مدار بيضاوي', 'orbit', layer.id),
              const SizedBox(width: 5),
              _pathPresetBtn('قوس سينمائي', 'arc', layer.id),
            ],
          ),
        ],
      ],
    );
  }

  Widget _pathPresetBtn(String label, String pattern, String layerId) {
    return Expanded(
      child: InkWell(
        onTap: () => _studio.dispatch('generate_smooth_orbit_path', {
          'layerId': layerId,
          'pattern': pattern,
        }),
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: ParadoxColors.bgInteractive,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: ParadoxColors.borderSubtle),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10.5,
              color: ParadoxColors.textPrimary,
              fontWeight: FontWeight.w500,
              letterSpacing: 0,
            ),
          ),
        ),
      ),
    );
  }
}

class _BezierCurveCanvasPainter extends CustomPainter {
  const _BezierCurveCanvasPainter({
    required this.easing,
    required this.plotRect,
    required this.activeHandle,
  });

  final CubicBezierEasing easing;
  final Rect plotRect;
  final int activeHandle;

  Offset _pt(double nx, double ny) => Offset(
        plotRect.left + nx * plotRect.width,
        plotRect.bottom - ny * plotRect.height,
      );

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = ParadoxColors.borderSubtle
      ..strokeWidth = 0.7;
    for (var i = 0; i <= 4; i++) {
      final f = i / 4.0;
      canvas.drawLine(
        Offset(plotRect.left + f * plotRect.width, plotRect.top),
        Offset(plotRect.left + f * plotRect.width, plotRect.bottom),
        gridPaint,
      );
      canvas.drawLine(
        Offset(plotRect.left, plotRect.top + f * plotRect.height),
        Offset(plotRect.right, plotRect.top + f * plotRect.height),
        gridPaint,
      );
    }

    final p0 = _pt(0, 0);
    final p3 = _pt(1, 1);
    canvas.drawLine(
      p0,
      p3,
      Paint()
        ..color = ParadoxColors.borderActive
        ..strokeWidth = 0.9,
    );

    final p1 = _pt(easing.x1, easing.y1);
    final p2 = _pt(easing.x2, easing.y2);

    canvas.drawLine(
      p0,
      p1,
      Paint()
        ..color = ParadoxColors.textMuted
        ..strokeWidth = 1.1,
    );
    canvas.drawLine(
      p3,
      p2,
      Paint()
        ..color = ParadoxColors.textMuted
        ..strokeWidth = 1.1,
    );

    final curvePath = Path()..moveTo(p0.dx, p0.dy);
    const steps = 40;
    for (var i = 1; i <= steps; i++) {
      final t = i / steps;
      final pt = _pt(t, easing.evaluate(t));
      curvePath.lineTo(pt.dx, pt.dy);
    }

    // Crisp monochrome white curve (NO glow!)
    canvas.drawPath(
      curvePath,
      Paint()
        ..color = ParadoxColors.accentPrimary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawCircle(p0, 3.4, Paint()..color = ParadoxColors.textSecondary);
    canvas.drawCircle(p3, 3.4, Paint()..color = ParadoxColors.textSecondary);

    canvas.drawCircle(
      p1,
      activeHandle == 1 ? 7.5 : 5.5,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(p1, 2.2, Paint()..color = ParadoxColors.bgBlack);

    canvas.drawCircle(
      p2,
      activeHandle == 2 ? 7.5 : 5.5,
      Paint()..color = ParadoxColors.accentCyan,
    );
    canvas.drawCircle(p2, 2.2, Paint()..color = ParadoxColors.bgBlack);
  }

  @override
  bool shouldRepaint(covariant _BezierCurveCanvasPainter oldDelegate) =>
      oldDelegate.easing != easing || oldDelegate.activeHandle != activeHandle;
}
