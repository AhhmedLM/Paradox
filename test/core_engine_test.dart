import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradox/core/commands/command_engine.dart';
import 'package:paradox/core/engine/audio_pcm_mixer.dart';
import 'package:paradox/core/engine/sample_assets_generator.dart';
import 'package:paradox/core/engine/scene_evaluator.dart';
import 'package:paradox/core/engine/wav_waveform_extractor.dart';
import 'package:paradox/core/math/bezier_curve.dart';
import 'package:paradox/core/math/path_fitter.dart';
import 'package:paradox/core/models/audio_track.dart';
import 'package:paradox/core/models/camera_25d.dart';
import 'package:paradox/core/models/media_asset.dart';
import 'package:paradox/core/models/paradox_project.dart';
import 'package:paradox/core/models/shot_clip.dart';

Uint8List _buildCustomWav({
  required int audioFormat,
  required int bitsPerSample,
  required int sampleRate,
  required int channels,
  required List<double> monoSamples,
}) {
  final bytesPerSample = bitsPerSample ~/ 8;
  final dataSize = monoSamples.length * channels * bytesPerSample;
  final bd = ByteData(44 + dataSize);
  void writeAscii(int off, String s) {
    for (var i = 0; i < s.length; i++) {
      bd.setUint8(off + i, s.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  bd.setUint32(4, 36 + dataSize, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, audioFormat, Endian.little);
  bd.setUint16(22, channels, Endian.little);
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * channels * bytesPerSample, Endian.little);
  bd.setUint16(32, channels * bytesPerSample, Endian.little);
  bd.setUint16(34, bitsPerSample, Endian.little);
  writeAscii(36, 'data');
  bd.setUint32(40, dataSize, Endian.little);

  var pos = 44;
  for (final s in monoSamples) {
    for (var ch = 0; ch < channels; ch++) {
      if (audioFormat == 3 && bitsPerSample == 32) {
        bd.setFloat32(pos, s, Endian.little);
      } else if (bitsPerSample == 24) {
        final v = (s.clamp(-1.0, 1.0) * 8388607.0).round();
        bd.setUint8(pos, v & 0xFF);
        bd.setUint8(pos + 1, (v >> 8) & 0xFF);
        bd.setUint8(pos + 2, (v >> 16) & 0xFF);
      } else {
        bd.setInt16(pos, (s.clamp(-1.0, 1.0) * 32767.0).round(), Endian.little);
      }
      pos += bytesPerSample;
    }
  }
  return bd.buffer.asUint8List();
}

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

      // Mix 1.5s of project audio into stereo 16-bit PCM stream for MP4 AAC muxing
      final pcm = await AudioPcmMixer.mixProjectAudio(
        project: project,
        startSeconds: 0.0,
        endSeconds: 1.5,
        sampleRate: 22050,
        channels: 2,
      );
      expect(pcm, isNotNull);
      expect(pcm!.length, closeTo(22050 * 1.5 * 2 * 2, 32));
    });

    test('AudioPcmMixer decodes 24-bit int and 32-bit float WAV and respects mute/solo', () async {
      final samples = List<double>.generate(
        400,
        (i) => math.sin(2 * math.pi * i / 40.0) * 0.6,
      );
      final wav24 = _buildCustomWav(
        audioFormat: 1,
        bitsPerSample: 24,
        sampleRate: 16000,
        channels: 2,
        monoSamples: samples,
      );
      final decoded24 = AudioPcmMixer.decodeWavToFloatStereo(wav24);
      expect(decoded24, isNotNull);
      expect(decoded24!.left.length, 400);
      expect(decoded24.left[10], closeTo(samples[10], 1e-3));

      final wavFloat = _buildCustomWav(
        audioFormat: 3,
        bitsPerSample: 32,
        sampleRate: 16000,
        channels: 1,
        monoSamples: samples,
      );
      final decodedFloat = AudioPcmMixer.decodeWavToFloatStereo(wavFloat);
      expect(decodedFloat, isNotNull);
      expect(decodedFloat!.right[10], closeTo(samples[10], 1e-4));

      // Mute / solo filtering
      final base = ParadoxProject.createDemoProject();
      final mutedTracks = base.audioTracks
          .map((t) => t.copyWith(muted: true))
          .toList();
      final mutedProj = base.copyWith(audioTracks: mutedTracks);
      expect(
        AudioPcmMixer.collectActiveAudioClips(
          mutedProj,
          startSeconds: 0.0,
          endSeconds: 5.0,
        ),
        isEmpty,
      );

      final soloTracks = <AudioTrack>[
        base.audioTracks[0].copyWith(solo: true),
        base.audioTracks[1].copyWith(solo: false),
      ];
      final soloProj = base.copyWith(audioTracks: soloTracks);
      final activeSolo = AudioPcmMixer.collectActiveAudioClips(
        soloProj,
        startSeconds: 0.0,
        endSeconds: 5.0,
      );
      expect(activeSolo.length, 1);
      expect(activeSolo.first.track.id, base.audioTracks[0].id);
    });

    test('CommandEngine.pushUndoSnapshot rolls back continuous recordUndo:false edits cleanly', () {
      final engine = CommandEngine(initialProject: ParadoxProject.createDemoProject());
      final initialX = engine.project.findLayer('layer_glider')!.baseTransform.x;

      engine.pushUndoSnapshot();
      engine.execute('update_layer', {'layerId': 'layer_glider', 'x': 310.0}, recordUndo: false);
      engine.execute('update_layer', {'layerId': 'layer_glider', 'x': 420.0}, recordUndo: false);
      expect(engine.project.findLayer('layer_glider')!.baseTransform.x, 420.0);
      expect(engine.canUndo, isTrue);

      final undoRes = engine.execute('undo', const {});
      expect(undoRes.ok, isTrue);
      expect(engine.project.findLayer('layer_glider')!.baseTransform.x, initialX);
    });

    test('ShotClip JSON round-trip, effectiveDuration, SceneEvaluator switching, and shot audio projection', () async {
      final story = ParadoxProject.createMultiShotStoryTemplate();
      final encoded = jsonDecode(jsonEncode(story.toJson())) as Map<String, dynamic>;
      final restored = ParadoxProject.fromJson(encoded);

      expect(restored.shots.length, 2);
      expect(restored.findShot('shot_1')!.camera, isA<Camera25D>());
      expect(restored.findShot('shot_1')!.layers.length, 3);
      expect(restored.findShot('shot_2')!.layers.length, 3);
      expect(restored.findShot('shot_1')!.audioTracks.length, 1);
      expect(restored.findShot('shot_1')!.backgroundColorValue, 0xFF090D18);
      expect(restored.effectiveDuration, closeTo(8.0, 0.01));

      // Extending Shot 2 to 12s expands master effectiveDuration automatically
      final extended = restored.copyWith(
        shots: [
          restored.shots[0],
          restored.shots[1].copyWith(duration: 8.0),
        ],
      );
      expect(extended.effectiveDuration, closeTo(12.0, 0.01));

      // SceneEvaluator switches cleanly between Shot 1 (t=1.0) and Shot 2 (t=5.0)
      final eval1 = SceneEvaluator.evaluate(restored, 1.0);
      expect(eval1.activeShots.length, 1);
      expect(eval1.activeShots.first.shot.id, 'shot_1');
      expect(eval1.activeShots.first.localTime, closeTo(1.0, 1e-4));
      expect(eval1.backgroundColorOverride, 0xFF090D18);
      expect(eval1.activeShots.first.scene.layersBackToFront.length, 3);

      final eval2 = SceneEvaluator.evaluate(restored, 5.0);
      expect(eval2.activeShots.length, 1);
      expect(eval2.activeShots.first.shot.id, 'shot_2');
      expect(eval2.activeShots.first.localTime, closeTo(1.0, 1e-4));
      expect(eval2.backgroundColorOverride, 0xFF0C0A1A);
      expect(eval2.activeShots.first.scene.layersBackToFront.length, 3);

      // AudioPcmMixer projects audio clips inside trimmed Shots onto master even when master audioTracks is empty
      final shotOnlyAudioProj = ParadoxProject(
        id: 'proj_shot_audio_only',
        name: 'صوت داخل اللقطة فقط',
        assets: const [
          MediaAsset(
            id: 'a_pulse',
            name: 'نبضة',
            type: MediaAssetType.audio,
            proceduralPreset: 'cinematic_pulse_wav',
            durationSeconds: 6.0,
          ),
        ],
        audioTracks: const [],
        shots: const [
          ShotClip(
            id: 'trimmed_shot',
            name: 'لقطة مقصوصة',
            startTime: 2.0,
            duration: 3.0,
            trimStart: 1.0,
            audioTracks: [
              AudioTrack(
                id: 'tr_inner',
                name: 'صوت داخلي',
                clips: [
                  AudioClip(
                    id: 'clip_inner',
                    assetId: 'a_pulse',
                    name: 'نبضة داخلية',
                    startTime: 0.5,
                    duration: 4.5,
                    trimStart: 0.2,
                  ),
                ],
              ),
            ],
          ),
        ],
      );

      final activeAudio = AudioPcmMixer.collectActiveAudioClips(
        shotOnlyAudioProj,
        startSeconds: 0.0,
        endSeconds: 6.0,
      );
      expect(activeAudio.length, 1);
      expect(activeAudio.first.clip.id, 'trimmed_shot__clip_inner');
      expect(activeAudio.first.clip.startTime, closeTo(2.0, 1e-4));
      expect(activeAudio.first.clip.duration, closeTo(3.0, 1e-4));
      expect(activeAudio.first.clip.trimStart, closeTo(0.7, 1e-4));

      final mixedPcm = await AudioPcmMixer.mixProjectAudio(
        project: shotOnlyAudioProj,
        startSeconds: 0.0,
        endSeconds: 5.0,
        sampleRate: 22050,
        channels: 2,
      );
      expect(mixedPcm, isNotNull);
      expect(mixedPcm!.length, closeTo(22050 * 5 * 2 * 2, 32));
    });
  });
}
