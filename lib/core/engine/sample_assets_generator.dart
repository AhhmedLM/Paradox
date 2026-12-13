import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Pure-Dart procedural audio (PCM WAV) and procedural 2.5D visual artwork
/// generator so Paradox works out-of-the-box with rich layers & synced audio
/// before the user imports their own files.
class SampleAssetsGenerator {
  const SampleAssetsGenerator._();

  static const Map<String, String> proceduralImagePresetsAr = {
    'nebula_sky': 'سماء السديم',
    'glowing_moon': 'القمر المتوهج',
    'distant_mountains': 'جبال بعيدة',
    'geometric_arch': 'بوابة هندسية',
    'luminous_glider': 'طائرة مضيئة',
    'energy_halo': 'هالة طاقة',
    'foreground_silhouette': 'صخور المقدمة',
    'floating_crystal': 'بلورة عائمة',
    'neon_rings': 'حلقات نيون',
    'cloud_veil': 'سحب شفافة',
  };

  /// Synthesizes a valid 16-bit mono PCM WAV file in memory for a procedural
  /// audio preset so `audioplayers` plays real sound synced with the timeline.
  static Uint8List generateProceduralWav(
    String preset, {
    double durationSeconds = 6.0,
    int sampleRate = 22050,
  }) {
    final totalSamples = (durationSeconds * sampleRate).round();
    final dataSize = totalSamples * 2;
    final buffer = ByteData(44 + dataSize);

    // RIFF header
    _writeAscii(buffer, 0, 'RIFF');
    buffer.setUint32(4, 36 + dataSize, Endian.little);
    _writeAscii(buffer, 8, 'WAVE');
    _writeAscii(buffer, 12, 'fmt ');
    buffer.setUint32(16, 16, Endian.little); // PCM fmt chunk size
    buffer.setUint16(20, 1, Endian.little); // PCM format
    buffer.setUint16(22, 1, Endian.little); // Mono
    buffer.setUint32(24, sampleRate, Endian.little);
    buffer.setUint32(28, sampleRate * 2, Endian.little);
    buffer.setUint16(32, 2, Endian.little); // Block align
    buffer.setUint16(34, 16, Endian.little); // 16-bit
    _writeAscii(buffer, 36, 'data');
    buffer.setUint32(40, dataSize, Endian.little);

    final isPulse = preset == 'cinematic_pulse_wav';
    for (var i = 0; i < totalSamples; i++) {
      final t = i / sampleRate;
      final fadeIn = (t / 0.35).clamp(0.0, 1.0);
      final fadeOut = ((durationSeconds - t) / 0.45).clamp(0.0, 1.0);
      final env = fadeIn * fadeOut;

      double sample;
      if (isPulse) {
        // Warm rhythmic cinematic pulse at 120 BPM (0.5s per beat)
        final beatPhase = (t % 0.5) / 0.5;
        final beatEnv = math.exp(-beatPhase * 6.5);
        final subBass = math.sin(2 * math.pi * 65.41 * t) * 0.55;
        final fifth = math.sin(2 * math.pi * 196.0 * t) * 0.25 * beatEnv;
        final shimmer = math.sin(2 * math.pi * 392.0 * t) * 0.14 * beatEnv;
        sample = (subBass * beatEnv + fifth + shimmer) * env * 0.65;
      } else {
        // Dreamy ambient minor-9th synth pad
        final lfo = 0.72 + 0.28 * math.sin(2 * math.pi * 0.22 * t);
        final f1 = math.sin(2 * math.pi * 146.83 * t); // D3
        final f2 = math.sin(2 * math.pi * 220.00 * t) * 0.65; // A3
        final f3 = math.sin(2 * math.pi * 261.63 * t) * 0.45; // C4
        final f4 = math.sin(2 * math.pi * 329.63 * t) * 0.35 * lfo; // E4
        sample = (f1 + f2 + f3 + f4) * 0.22 * env;
      }

      final pcm = (sample.clamp(-1.0, 1.0) * 32767).round();
      buffer.setInt16(44 + i * 2, pcm, Endian.little);
    }

    return buffer.buffer.asUint8List();
  }

  static void _writeAscii(ByteData bd, int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      bd.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  /// Renders crisp procedural art onto [canvas] inside [rect] for built-in
  /// presets (used identically by the live Viewport, Media Thumbnails, and
  /// offscreen PNG Exporter).
  static void paintProceduralImage(
    ui.Canvas canvas,
    ui.Rect rect,
    String preset, {
    double opacity = 1.0,
  }) {
    canvas.save();
    canvas.translate(rect.left, rect.top);
    final w = rect.width;
    final h = rect.height;

    ui.Color c(int argb, [double alphaScale = 1.0]) {
      final base = ui.Color(argb);
      return base.withValues(alpha: (base.a * alphaScale * opacity).clamp(0.0, 1.0));
    }

    switch (preset) {
      case 'nebula_sky':
        final bg = ui.Paint()
          ..shader = ui.Gradient.linear(
            ui.Offset(0, 0),
            ui.Offset(w, h),
            [c(0xFF0B1026), c(0xFF1A1440), c(0xFF0E1D38)],
            [0.0, 0.52, 1.0],
          );
        canvas.drawRect(ui.Rect.fromLTWH(0, 0, w, h), bg);

        final glow1 = ui.Paint()
          ..shader = ui.Gradient.radial(
            ui.Offset(w * 0.72, h * 0.3),
            w * 0.42,
            [c(0x664F46E5), c(0x004F46E5)],
          );
        canvas.drawCircle(ui.Offset(w * 0.72, h * 0.3), w * 0.42, glow1);

        final glow2 = ui.Paint()
          ..shader = ui.Gradient.radial(
            ui.Offset(w * 0.25, h * 0.62),
            w * 0.36,
            [c(0x5506B6D4), c(0x0006B6D4)],
          );
        canvas.drawCircle(ui.Offset(w * 0.25, h * 0.62), w * 0.36, glow2);

        // Deterministic starfield
        final starPaint = ui.Paint()..color = c(0xFFE2E8F0, 0.75);
        for (var i = 0; i < 65; i++) {
          final sx = ((i * 197 + 43) % 1000) / 1000.0 * w;
          final sy = ((i * 313 + 71) % 1000) / 1000.0 * h * 0.8;
          final r = (i % 5 == 0) ? 2.1 : 1.1;
          canvas.drawCircle(ui.Offset(sx, sy), r, starPaint);
        }
        break;

      case 'glowing_moon':
        final center = ui.Offset(w * 0.5, h * 0.5);
        final radius = math.min(w, h) * 0.32;
        final halo = ui.Paint()
          ..shader = ui.Gradient.radial(
            center,
            radius * 1.55,
            [c(0x99FDE68A), c(0x33F59E0B), c(0x00F59E0B)],
            [0.35, 0.68, 1.0],
          );
        canvas.drawCircle(center, radius * 1.55, halo);

        final disc = ui.Paint()
          ..shader = ui.Gradient.linear(
            ui.Offset(center.dx - radius, center.dy - radius),
            ui.Offset(center.dx + radius, center.dy + radius),
            [c(0xFFFFFBEB), c(0xFFFCD34D), c(0xFFD97706)],
            [0.0, 0.55, 1.0],
          );
        canvas.drawCircle(center, radius, disc);

        final crater = ui.Paint()..color = c(0x3392400E);
        canvas.drawCircle(
          ui.Offset(center.dx - radius * 0.26, center.dy - radius * 0.14),
          radius * 0.18,
          crater,
        );
        canvas.drawCircle(
          ui.Offset(center.dx + radius * 0.22, center.dy + radius * 0.22),
          radius * 0.13,
          crater,
        );
        break;

      case 'distant_mountains':
        final backPath = ui.Path()
          ..moveTo(0, h)
          ..lineTo(0, h * 0.58)
          ..lineTo(w * 0.14, h * 0.26)
          ..lineTo(w * 0.29, h * 0.48)
          ..lineTo(w * 0.48, h * 0.14)
          ..lineTo(w * 0.64, h * 0.44)
          ..lineTo(w * 0.82, h * 0.20)
          ..lineTo(w, h * 0.50)
          ..lineTo(w, h)
          ..close();
        final backPaint = ui.Paint()
          ..shader = ui.Gradient.linear(
            ui.Offset(0, 0),
            ui.Offset(0, h),
            [c(0xFF312E81), c(0xFF1E1B4B)],
          );
        canvas.drawPath(backPath, backPaint);

        final frontPath = ui.Path()
          ..moveTo(0, h)
          ..lineTo(0, h * 0.72)
          ..lineTo(w * 0.22, h * 0.42)
          ..lineTo(w * 0.39, h * 0.65)
          ..lineTo(w * 0.58, h * 0.34)
          ..lineTo(w * 0.76, h * 0.60)
          ..lineTo(w * 0.92, h * 0.38)
          ..lineTo(w, h * 0.62)
          ..lineTo(w, h)
          ..close();
        final frontPaint = ui.Paint()
          ..shader = ui.Gradient.linear(
            ui.Offset(0, h * 0.3),
            ui.Offset(0, h),
            [c(0xFF4338CA, 0.85), c(0xFF0F172A)],
          );
        canvas.drawPath(frontPath, frontPaint);
        break;

      case 'geometric_arch':
        final outer = ui.Path()
          ..addRRect(
            ui.RRect.fromRectAndCorners(
              ui.Rect.fromLTWH(w * 0.14, h * 0.08, w * 0.72, h * 0.86),
              topLeft: ui.Radius.circular(w * 0.36),
              topRight: ui.Radius.circular(w * 0.36),
            ),
          );
        final inner = ui.Path()
          ..addRRect(
            ui.RRect.fromRectAndCorners(
              ui.Rect.fromLTWH(w * 0.27, h * 0.22, w * 0.46, h * 0.72),
              topLeft: ui.Radius.circular(w * 0.23),
              topRight: ui.Radius.circular(w * 0.23),
            ),
          );
        final archShape = ui.Path.combine(
          ui.PathOperation.difference,
          outer,
          inner,
        );

        final portalGlow = ui.Paint()
          ..shader = ui.Gradient.radial(
            ui.Offset(w * 0.5, h * 0.54),
            w * 0.38,
            [c(0x8838BDF8), c(0x226366F1), c(0x006366F1)],
            [0.0, 0.55, 1.0],
          );
        canvas.drawPath(inner, portalGlow);

        final archPaint = ui.Paint()
          ..shader = ui.Gradient.linear(
            ui.Offset(0, 0),
            ui.Offset(w, h),
            [c(0xFF64748B), c(0xFF1E293B), c(0xFF0F172A)],
            [0.0, 0.45, 1.0],
          );
        canvas.drawPath(archShape, archPaint);

        final rimPaint = ui.Paint()
          ..color = c(0xFF38BDF8, 0.7)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 3.0;
        canvas.drawPath(inner, rimPaint);
        break;

      case 'luminous_glider':
        final body = ui.Path()
          ..moveTo(w * 0.94, h * 0.50)
          ..quadraticBezierTo(w * 0.62, h * 0.14, w * 0.12, h * 0.20)
          ..lineTo(w * 0.26, h * 0.50)
          ..lineTo(w * 0.12, h * 0.80)
          ..quadraticBezierTo(w * 0.62, h * 0.86, w * 0.94, h * 0.50)
          ..close();

        final thrust = ui.Paint()
          ..shader = ui.Gradient.radial(
            ui.Offset(w * 0.20, h * 0.50),
            w * 0.28,
            [c(0xDD34D399), c(0x4406B6D4), c(0x0006B6D4)],
            [0.0, 0.5, 1.0],
          );
        canvas.drawCircle(ui.Offset(w * 0.20, h * 0.50), w * 0.28, thrust);

        final hull = ui.Paint()
          ..shader = ui.Gradient.linear(
            ui.Offset(w * 0.1, h * 0.1),
            ui.Offset(w * 0.95, h * 0.85),
            [c(0xFFE2E8F0), c(0xFF38BDF8), c(0xFF1D4ED8)],
            [0.0, 0.45, 1.0],
          );
        canvas.drawPath(body, hull);

        final cockpit = ui.Paint()..color = c(0xFF0F172A, 0.85);
        canvas.drawOval(
          ui.Rect.fromCenter(
            center: ui.Offset(w * 0.58, h * 0.50),
            width: w * 0.28,
            height: h * 0.22,
          ),
          cockpit,
        );
        final visor = ui.Paint()..color = c(0xFF67E8F9, 0.9);
        canvas.drawOval(
          ui.Rect.fromCenter(
            center: ui.Offset(w * 0.61, h * 0.48),
            width: w * 0.18,
            height: h * 0.11,
          ),
          visor,
        );
        break;

      case 'energy_halo':
        final center = ui.Offset(w * 0.5, h * 0.5);
        final r = math.min(w, h) * 0.40;
        final ringGlow = ui.Paint()
          ..shader = ui.Gradient.radial(
            center,
            r * 1.2,
            [c(0x44EC4899), c(0x66A855F7), c(0x00A855F7)],
            [0.2, 0.72, 1.0],
          );
        canvas.drawCircle(center, r * 1.2, ringGlow);

        final ring = ui.Paint()
          ..color = c(0xFFF472B6, 0.95)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 3.5;
        canvas.drawCircle(center, r * 0.76, ring);

        final nodePaint = ui.Paint()..color = c(0xFFFDE047, 0.95);
        for (var i = 0; i < 4; i++) {
          final a = i * math.pi / 2.0;
          canvas.drawCircle(
            ui.Offset(center.dx + math.cos(a) * r * 0.76,
                center.dy + math.sin(a) * r * 0.76),
            4.5,
            nodePaint,
          );
        }
        break;

      case 'foreground_silhouette':
        final fg = ui.Path()
          ..moveTo(0, h)
          ..lineTo(0, h * 0.34)
          ..quadraticBezierTo(w * 0.12, h * 0.18, w * 0.24, h * 0.56)
          ..quadraticBezierTo(w * 0.48, h * 0.85, w * 0.74, h * 0.48)
          ..quadraticBezierTo(w * 0.88, h * 0.16, w, h * 0.30)
          ..lineTo(w, h)
          ..close();
        final fgPaint = ui.Paint()
          ..shader = ui.Gradient.linear(
            ui.Offset(0, 0),
            ui.Offset(0, h),
            [c(0xFF0F172A), c(0xFF020617)],
          );
        canvas.drawPath(fg, fgPaint);

        final edge = ui.Paint()
          ..color = c(0xFF2DD4BF, 0.35)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 2.0;
        canvas.drawPath(fg, edge);
        break;

      case 'floating_crystal':
        final diamond = ui.Path()
          ..moveTo(w * 0.5, h * 0.06)
          ..lineTo(w * 0.84, h * 0.46)
          ..lineTo(w * 0.5, h * 0.94)
          ..lineTo(w * 0.16, h * 0.46)
          ..close();
        final paint = ui.Paint()
          ..shader = ui.Gradient.linear(
            ui.Offset(0, 0),
            ui.Offset(w, h),
            [c(0xFF67E8F9), c(0xFF6366F1), c(0xFFA855F7)],
            [0.0, 0.5, 1.0],
          );
        canvas.drawPath(diamond, paint);
        final facet = ui.Paint()..color = c(0x44FFFFFF);
        final leftFacet = ui.Path()
          ..moveTo(w * 0.5, h * 0.06)
          ..lineTo(w * 0.5, h * 0.94)
          ..lineTo(w * 0.16, h * 0.46)
          ..close();
        canvas.drawPath(leftFacet, facet);
        break;

      case 'neon_rings':
        final center = ui.Offset(w * 0.5, h * 0.5);
        final maxR = math.min(w, h) * 0.44;
        for (var i = 0; i < 3; i++) {
          final p = ui.Paint()
            ..color = c(i == 0 ? 0xFF38BDF8 : (i == 1 ? 0xFFA855F7 : 0xFF34D399),
                0.85 - i * 0.15)
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 4.0 - i * 0.8;
          canvas.drawCircle(center, maxR * (1.0 - i * 0.25), p);
        }
        break;

      case 'cloud_veil':
      default:
        final cloudPaint = ui.Paint()
          ..shader = ui.Gradient.radial(
            ui.Offset(w * 0.5, h * 0.5),
            w * 0.48,
            [c(0x66CBD5E1), c(0x2294A3B8), c(0x0094A3B8)],
            [0.0, 0.55, 1.0],
          );
        canvas.drawOval(ui.Rect.fromLTWH(w * 0.08, h * 0.25, w * 0.84, h * 0.50), cloudPaint);
        canvas.drawOval(ui.Rect.fromLTWH(w * 0.24, h * 0.14, w * 0.52, h * 0.52), cloudPaint);
        break;
    }

    canvas.restore();
  }
}
