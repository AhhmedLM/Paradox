import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Paints a crisp symmetric studio audio waveform inside audio timeline clips
/// and media browser previews.
class WaveformPainter extends CustomPainter {
  const WaveformPainter({
    required this.peaks,
    required this.color,
    this.fadeInFraction = 0.0,
    this.fadeOutFraction = 0.0,
  });

  final List<double> peaks;
  final Color color;
  final double fadeInFraction;
  final double fadeOutFraction;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 2 || size.height <= 2) return;
    final count = peaks.isEmpty ? 36 : peaks.length;
    final midY = size.height * 0.5;

    // Subtle center baseline
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()
        ..color = color.withValues(alpha: 0.22)
        ..strokeWidth = 1.0,
    );

    final barStep = size.width / count;
    final barWidth = math.max(1.2, barStep * 0.62);
    final paint = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..strokeWidth = barWidth
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < count; i++) {
      final frac = i / math.max(1, count - 1);
      var amp = peaks.isEmpty
          ? (0.2 + 0.5 * math.sin(i * 0.65).abs())
          : peaks[i].clamp(0.06, 1.0);

      if (fadeInFraction > 0.001 && frac < fadeInFraction) {
        amp *= (frac / fadeInFraction).clamp(0.1, 1.0);
      }
      if (fadeOutFraction > 0.001 && (1.0 - frac) < fadeOutFraction) {
        amp *= ((1.0 - frac) / fadeOutFraction).clamp(0.1, 1.0);
      }

      final x = (i + 0.5) * barStep;
      final halfH = amp * (size.height * 0.44);
      canvas.drawLine(
        Offset(x, midY - halfH),
        Offset(x, midY + halfH),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant WaveformPainter oldDelegate) =>
      oldDelegate.peaks != peaks ||
      oldDelegate.color != color ||
      oldDelegate.fadeInFraction != fadeInFraction ||
      oldDelegate.fadeOutFraction != fadeOutFraction;
}
