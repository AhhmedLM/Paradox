import 'dart:math' as math;

import 'audio_track.dart';
import 'camera_25d.dart';
import 'layer_node.dart';
import 'paradox_project.dart';

/// A nested Shot container inside the master Paradox timeline.
///
/// Each [ShotClip] encapsulates its own internal timeline (2.5D [layers],
/// animated [camera], [audioTracks], and optional [backgroundColorValue]),
/// while sharing [ParadoxProject.assets] and stage configuration with its parent
/// project. Master time `t` inside `[startTime, endTime)` maps deterministically
/// to local shot time `trimStart + (t - startTime)`.
class ShotClip {
  const ShotClip({
    required this.id,
    required this.name,
    this.startTime = 0.0,
    this.duration = 4.0,
    this.trimStart = 0.0,
    this.visible = true,
    this.locked = false,
    this.accentColorValue = 0xFF6366F1,
    this.backgroundColorValue,
    this.camera = const Camera25D(),
    this.layers = const [],
    this.audioTracks = const [],
  });

  static const List<int> paletteColors = <int>[
    0xFF6366F1,
    0xFF06B6D4,
    0xFF10B981,
    0xFFF59E0B,
    0xFFEC4899,
    0xFF8B5CF6,
  ];

  final String id;
  final String name;
  final double startTime;
  final double duration;
  final double trimStart;
  final bool visible;
  final bool locked;
  final int accentColorValue;
  final int? backgroundColorValue;
  final Camera25D camera;
  final List<ImageLayer> layers;
  final List<AudioTrack> audioTracks;

  double get endTime => startTime + duration;

  bool containsTime(double masterTime) =>
      visible && masterTime >= startTime && masterTime < endTime;

  double masterToLocalTime(double masterTime) =>
      math.max(0.0, trimStart + (masterTime - startTime));

  /// Furthest content timestamp inside this shot's internal timeline.
  double get internalDuration {
    var maxEnd = 0.0;
    for (final layer in layers) {
      if (layer.endTime > maxEnd) maxEnd = layer.endTime;
      for (final track in layer.tracks.values) {
        for (final kf in track) {
          if (kf.time > maxEnd) maxEnd = kf.time;
        }
      }
      for (final node in layer.motionPath) {
        if (node.time > maxEnd) maxEnd = node.time;
      }
    }
    for (final track in camera.tracks.values) {
      for (final kf in track) {
        if (kf.time > maxEnd) maxEnd = kf.time;
      }
    }
    for (final audioTrack in audioTracks) {
      for (final clip in audioTrack.clips) {
        if (clip.endTime > maxEnd) maxEnd = clip.endTime;
      }
    }
    return maxEnd > 0.1 ? maxEnd : duration;
  }

  ImageLayer? findLayer(String layerId) {
    for (final l in layers) {
      if (l.id == layerId) return l;
    }
    return null;
  }

  AudioTrack? findAudioTrack(String trackId) {
    for (final t in audioTracks) {
      if (t.id == trackId) return t;
    }
    return null;
  }

  /// Adapts this shot into a single-level [ParadoxProject] sharing assets and
  /// stage dimensions from [parent], allowing full reuse of SceneEvaluator,
  /// SceneRenderer, CommandEngine, and VideoExporterService.
  ParadoxProject toSubProject(ParadoxProject parent) {
    return ParadoxProject(
      schemaVersion: parent.schemaVersion,
      id: '${parent.id}__$id',
      name: name,
      description: parent.description,
      stageWidth: parent.stageWidth,
      stageHeight: parent.stageHeight,
      fps: parent.fps,
      duration: duration,
      backgroundColorValue: backgroundColorValue ?? parent.backgroundColorValue,
      assets: parent.assets,
      layers: layers,
      audioTracks: audioTracks,
      camera: camera,
      shots: const [],
    );
  }

  ShotClip copyWith({
    String? id,
    String? name,
    double? startTime,
    double? duration,
    double? trimStart,
    bool? visible,
    bool? locked,
    int? accentColorValue,
    int? backgroundColorValue,
    bool clearBackgroundColor = false,
    Camera25D? camera,
    List<ImageLayer>? layers,
    List<AudioTrack>? audioTracks,
  }) {
    return ShotClip(
      id: id ?? this.id,
      name: name ?? this.name,
      startTime: startTime ?? this.startTime,
      duration: duration ?? this.duration,
      trimStart: trimStart ?? this.trimStart,
      visible: visible ?? this.visible,
      locked: locked ?? this.locked,
      accentColorValue: accentColorValue ?? this.accentColorValue,
      backgroundColorValue: clearBackgroundColor
          ? null
          : (backgroundColorValue ?? this.backgroundColorValue),
      camera: camera ?? this.camera,
      layers: layers ?? this.layers,
      audioTracks: audioTracks ?? this.audioTracks,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'startTime': startTime,
        'duration': duration,
        'trimStart': trimStart,
        'visible': visible,
        'locked': locked,
        'accentColor': accentColorValue,
        if (backgroundColorValue != null)
          'backgroundColor': backgroundColorValue,
        'camera': camera.toJson(),
        'layers': layers.map((l) => l.toJson()).toList(),
        'audioTracks': audioTracks.map((t) => t.toJson()).toList(),
      };

  factory ShotClip.fromJson(Map<String, dynamic> json) {
    final rawStart = (json['startTime'] as num?)?.toDouble() ?? 0.0;
    final rawDur = (json['duration'] as num?)?.toDouble() ?? 4.0;
    final rawTrim = (json['trimStart'] as num?)?.toDouble() ?? 0.0;
    return ShotClip(
      id: (json['id'] as String?) ?? 'shot_unknown',
      name: (json['name'] as String?) ?? 'لقطة',
      startTime: math.max(0.0, rawStart),
      duration: math.max(0.25, rawDur),
      trimStart: math.max(0.0, rawTrim),
      visible: (json['visible'] as bool?) ?? true,
      locked: (json['locked'] as bool?) ?? false,
      accentColorValue: (json['accentColor'] as num?)?.toInt() ?? 0xFF6366F1,
      backgroundColorValue: (json['backgroundColor'] as num?)?.toInt(),
      camera: json['camera'] is Map<String, dynamic>
          ? Camera25D.fromJson(json['camera'] as Map<String, dynamic>)
          : const Camera25D(),
      layers: (json['layers'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(ImageLayer.fromJson)
              .toList() ??
          const [],
      audioTracks: (json['audioTracks'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(AudioTrack.fromJson)
              .toList() ??
          const [],
    );
  }
}
