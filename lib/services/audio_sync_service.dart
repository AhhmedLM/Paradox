import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';

import '../core/engine/sample_assets_generator.dart';
import '../core/engine/scene_evaluator.dart';
import '../core/models/media_asset.dart';
import '../core/models/paradox_project.dart';

/// Synchronizes independent Paradox [AudioTrack] clips with the animation
/// timeline playhead on Android tablets, with safe fallback when running in
/// headless unit/widget tests.
class AudioSyncService {
  AudioSyncService({this.enabled = true});

  final bool enabled;
  final Map<String, AudioPlayer> _players = {};
  final Map<String, Uint8List> _proceduralWavCache = {};
  final Set<String> _activeClipIds = {};
  bool _platformUnavailable = false;
  DateTime _lastSeekSync = DateTime.fromMillisecondsSinceEpoch(0);

  /// Synchronizes audio playback with [scene] while [isPlaying] is true.
  Future<void> sync({
    required ParadoxProject project,
    required EvaluatedScene scene,
    required bool isPlaying,
    bool forceSeek = false,
  }) async {
    if (!enabled || _platformUnavailable) return;

    if (!isPlaying) {
      await pauseAll();
      return;
    }

    final desiredByClip = <String, EvaluatedAudioClip>{
      for (final ac in scene.activeAudioClips) ac.playbackKey: ac,
    };

    // Pause clips that are no longer active at this timestamp.
    for (final clipId in List<String>.from(_activeClipIds)) {
      if (!desiredByClip.containsKey(clipId)) {
        await _pauseClip(clipId);
      }
    }

    final now = DateTime.now();
    final allowResync =
        forceSeek || now.difference(_lastSeekSync).inMilliseconds > 350;
    if (allowResync) {
      _lastSeekSync = now;
    }

    for (final entry in desiredByClip.entries) {
      final clipId = entry.key;
      final evaluated = entry.value;
      final asset = project.findAsset(evaluated.clip.assetId);
      if (asset == null) continue;

      try {
        final player = _players.putIfAbsent(clipId, AudioPlayer.new);
        final vol = evaluated.effectiveGain.clamp(0.0, 1.0);
        await player.setVolume(vol);

        final wasActive = _activeClipIds.contains(clipId);
        if (!wasActive || forceSeek) {
          final source = _buildSource(asset);
          if (source == null) continue;
          final targetPos = Duration(
            milliseconds: (evaluated.clipLocalTime * 1000).round().clamp(0, 3600000),
          );
          await player.play(source, position: targetPos, volume: vol);
          _activeClipIds.add(clipId);
        } else if (allowResync) {
          final curPos = await player.getCurrentPosition();
          if (curPos != null) {
            final expectedMs = (evaluated.clipLocalTime * 1000).round();
            if ((curPos.inMilliseconds - expectedMs).abs() > 260) {
              await player.seek(Duration(milliseconds: expectedMs.clamp(0, 3600000)));
            }
          }
        }
      } catch (_) {
        // Missing platform plugin in headless widget tests: disable gracefully.
        _platformUnavailable = true;
        return;
      }
    }
  }

  /// Plays a quick audition preview of a single audio asset from the media browser.
  Future<void> previewAsset(MediaAsset asset) async {
    if (!enabled || _platformUnavailable) return;
    try {
      final source = _buildSource(asset);
      if (source == null) return;
      final previewPlayer = _players.putIfAbsent('__preview__', AudioPlayer.new);
      await previewPlayer.stop();
      await previewPlayer.play(source, volume: 0.9);
    } catch (_) {
      _platformUnavailable = true;
    }
  }

  Future<void> stopPreview() async {
    final previewPlayer = _players['__preview__'];
    if (previewPlayer == null) return;
    try {
      await previewPlayer.stop();
    } catch (_) {}
  }

  Source? _buildSource(MediaAsset asset) {
    if (asset.filePath != null &&
        asset.filePath!.isNotEmpty &&
        File(asset.filePath!).existsSync()) {
      return DeviceFileSource(asset.filePath!);
    }
    final embedded = asset.decodeEmbeddedBytes();
    if (embedded != null && embedded.isNotEmpty) {
      return BytesSource(embedded);
    }
    if (asset.proceduralPreset != null) {
      final wav = _proceduralWavCache.putIfAbsent(
        '${asset.proceduralPreset}_${asset.durationSeconds.toStringAsFixed(1)}',
        () => SampleAssetsGenerator.generateProceduralWav(
          asset.proceduralPreset!,
          durationSeconds:
              asset.durationSeconds > 0.5 ? asset.durationSeconds : 6.0,
        ),
      );
      return BytesSource(wav);
    }
    return null;
  }

  Future<void> _pauseClip(String clipId) async {
    _activeClipIds.remove(clipId);
    final player = _players[clipId];
    if (player == null) return;
    try {
      await player.pause();
    } catch (_) {}
  }

  Future<void> pauseAll() async {
    for (final clipId in List<String>.from(_activeClipIds)) {
      await _pauseClip(clipId);
    }
  }

  Future<void> stopAll() async {
    _activeClipIds.clear();
    for (final player in _players.values) {
      try {
        await player.stop();
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    _activeClipIds.clear();
    for (final player in _players.values) {
      try {
        await player.dispose();
      } catch (_) {}
    }
    _players.clear();
  }
}
