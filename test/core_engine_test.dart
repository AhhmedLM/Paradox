import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:paradox/core/commands/command_engine.dart';
import 'package:paradox/core/engine/audio_pcm_mixer.dart';
import 'package:paradox/core/engine/sample_assets_generator.dart';
import 'package:paradox/core/engine/scene_evaluator.dart';
import 'package:paradox/core/engine/wav_waveform_extractor.dart';
import 'package:paradox/core/math/bezier_curve.dart';
import 'package:paradox/core/math/path_fitter.dart';
import 'package:paradox/core/models/paradox_project.dart';

void main() {
  group('CubicBezierEasing & Smooth Curves', () {
    test('evaluates endpoints and monotonic smooth easing accurately', () {
      expect(CubicBezierEasing.linear.evaluate(0.0), 0.0);
      expect(CubicBezierEasing.linear.evaluate(0.5), closeTo(0.5, 1e-4));
      expect(CubicBezierEasing.linear.evaluate(1.0), 1.0);

      final smooth = CubicBezierEasing.easeInOut;
      expect(smooth.evaluate(0.0), 0.0);
      expect(smooth.evaluate(0.5), closeTo(0.5, 1e-3));
      expect(smooth.evaluate(1.0), 1.0);
      // EaseInOut starts slower than linear
      expect(smooth.evaluate(0.2), lessThan(0.2));
      expect(smooth.evaluate(0.8), greaterThan(0.8));

      // Overshoot curve exceeds 1.0 before settling at 1.0
      final over = CubicBezierEasing.overshoot;
      final peak = List.generate(40, (i) => over.evaluate(i / 39.0))
          .reduce(math.max);
      expect(peak, greaterThan(1.0));
      expect(over.evaluate(1.0), 1.0);
    });

    test('PathFitter simplifies noisy stylus stroke into smooth Bézier nodes', () {
      final samples = List.generate(60, (i) {
        final t = i / 59.0;
        final x = -200.0 + t * 400.0;
        final y = math.sin(t * math.pi * 2) * 90.0 + (i.isEven ? 1.5 : -1.5);
        return StylusStrokeSample(
          position: Vec2(x, y),
          elapsedSeconds: t * 2.0,
          pressure: 0.75,
        );
      });

      final nodes = PathFitter.fitStylusStroke(
        samples,
        startTime: 1.0,
        targetDuration: 4.0,
        smoothingStrength: 0.6,
        simplifyEpsilon: 12.0,
      );

      expect(nodes.length, greaterThanOrEqualTo(3));
      expect(nodes.length, lessThanOrEqualTo(12));
      expect(nodes.first.timeSeconds, closeTo(1.0, 1e-2));
      expect(nodes.last.timeSeconds, closeTo(5.0, 1e-2));
      // Intermediate nodes should have non-zero smooth tangent handles
      expect(nodes[1].outHandle.length, greaterThan(1.0));
    });
  });

  group('2.5D SceneEvaluator & Project Serialization', () {
    test('depth-sorts layers back-to-front and resolves parent-child transforms', () {
      final project = ParadoxProject.createDemoProject();
      final scene = SceneEvaluator.evaluate(project, 2.0);

      expect(scene.layersBackToFront, isNotEmpty);
      // Verify monotonic back-to-front painter order in camera space
      for (var i = 1; i < scene.layersBackToFront.length; i++) {
        expect(
          scene.layersBackToFront[i].projectedCenter.cameraDepth,
          greaterThanOrEqualTo(
            scene.layersBackToFront[i - 1].projectedCenter.cameraDepth,
          ),
        );
      }

      // Child layer_halo follows parent layer_glider along its motion path
      final glider = scene.layerById['layer_glider']!;
      final halo = scene.layerById['layer_halo']!;
      expect(halo.worldPosition.distanceTo(glider.worldPosition), lessThan(120.0));
      expect(
        SceneEvaluator.wouldCreateHierarchyCycle(project, 'layer_glider', 'layer_halo'),
        isTrue,
      );
      expect(
        SceneEvaluator.wouldCreateHierarchyCycle(project, 'layer_moon', 'layer_arch'),
        isFalse,
      );
    });

    test('ParadoxProject JSON round-trip preserves layers, curves, camera, and audio', () {
      final original = ParadoxProject.createDemoProject();
      final encoded = original.toPrettyJson();
      final decoded = ParadoxProject.fromJson(
        jsonDecode(encoded) as Map<String, dynamic>,
      );

      expect(decoded.id, original.id);
      expect(decoded.name, original.name);
      expect(decoded.layers.length, original.layers.length);
      expect(decoded.audioTracks.length, original.audioTracks.length);
      expect(decoded.assets.length, original.assets.length);
      expect(
        decoded.findLayer('layer_glider')!.motionPath.length,
        original.findLayer('layer_glider')!.motionPath.length,
      );
    });

    test('procedural WAV generator produces valid PCM WAV parsed by WavWaveformExtractor', () {
      final wav = SampleAssetsGenerator.generateProceduralWav(
        'cinematic_pulse_wav',
        durationSeconds: 2.0,
      );
      final extracted = WavWaveformExtractor.extractFromBytes(wav, bucketCount: 48);

      expect(extracted.peaks.length, 48);
      expect(extracted.durationSeconds, closeTo(2.0, 0.05));
      expect(extracted.peaks.reduce(math.max), greaterThan(0.25));
    });

    test('effectiveDuration auto-expands unboundedly to furthest clip and AudioPcmMixer mixes PCM audio', () async {
      final project = ParadoxProject.createDemoProject();
      expect(project.effectiveDuration, closeTo(8.0, 0.01));

      final engine = CommandEngine(initialProject: project);
      // Place a new layer at 120s..135s (far beyond initial 8s, zero hard cap!)
      final addRes = engine.execute('add_layer', {
        'id': 'far_layer',
        'name': 'لقطة بعيدة',
        'proceduralPreset': 'floating_crystal',
        'startTime': 120.0,
        'endTime': 135.0,
      });
      expect(addRes.ok, isTrue);
      expect(engine.project.effectiveDuration, closeTo(135.0, 0.01));

      // Move layer span further right to 150s -> effectiveDuration becomes 165s
      final moveRes = engine.execute('move_layer_span', {
        'layerId': 'far_layer',
        'startTime': 150.0,
      });
      expect(moveRes.ok, isTrue);
      expect(engine.project.effectiveDuration, closeTo(165.0, 0.01));

      // Reorder layer works cleanly
      final reorderRes = engine.execute('reorder_layer', {
        'layerId': 'far_layer',
        'newIndex': 0,
      });
      expect(reorderRes.ok, isTrue);
      expect(engine.project.layers.first.id, 'far_layer');

      // Mix 1.5s of project audio into 16-bit PCM stream for MP4 AAC muxing
      final pcm = await AudioPcmMixer.mixProjectAudio(
        project: project,
        startSeconds: 0.0,
        endSeconds: 1.5,
        sampleRate: 22050,
      );
      expect(pcm, isNotNull);
      expect(pcm!.length, closeTo(22050 * 1.5 * 2, 16));
    });
  });
}
