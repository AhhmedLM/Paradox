import 'dart:convert';

import '../math/bezier_curve.dart';
import '../math/transform_25d.dart';
import 'audio_track.dart';
import 'camera_25d.dart';
import 'keyframe.dart';
import 'layer_node.dart';
import 'media_asset.dart';

/// Root declarative `.paradox` project model.
///
/// Designed as a clean, self-describing JSON document so both the interactive
/// tablet studio and external AI agents can read, reason about, and mutate any
/// scene deterministically.
class ParadoxProject {
  const ParadoxProject({
    required this.id,
    required this.name,
    this.schemaVersion = '1.0.0',
    this.description = '',
    this.stageWidth = 1280,
    this.stageHeight = 720,
    this.fps = 30,
    this.duration = 8.0,
    this.backgroundColorValue = 0xFF0A0D16,
    this.assets = const [],
    this.layers = const [],
    this.audioTracks = const [],
    this.camera = const Camera25D(),
    this.metadata = const {},
  });

  final String schemaVersion;
  final String id;
  final String name;
  final String description;
  final int stageWidth;
  final int stageHeight;
  final int fps;
  final double duration;
  final int backgroundColorValue;
  final List<MediaAsset> assets;
  final List<ImageLayer> layers;
  final List<AudioTrack> audioTracks;
  final Camera25D camera;
  final Map<String, dynamic> metadata;

  int get totalFrames => (duration * fps).round();

  MediaAsset? findAsset(String assetId) {
    for (final a in assets) {
      if (a.id == assetId) return a;
    }
    return null;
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

  ParadoxProject copyWith({
    String? schemaVersion,
    String? id,
    String? name,
    String? description,
    int? stageWidth,
    int? stageHeight,
    int? fps,
    double? duration,
    int? backgroundColorValue,
    List<MediaAsset>? assets,
    List<ImageLayer>? layers,
    List<AudioTrack>? audioTracks,
    Camera25D? camera,
    Map<String, dynamic>? metadata,
  }) {
    return ParadoxProject(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      stageWidth: stageWidth ?? this.stageWidth,
      stageHeight: stageHeight ?? this.stageHeight,
      fps: fps ?? this.fps,
      duration: duration ?? this.duration,
      backgroundColorValue: backgroundColorValue ?? this.backgroundColorValue,
      assets: assets ?? this.assets,
      layers: layers ?? this.layers,
      audioTracks: audioTracks ?? this.audioTracks,
      camera: camera ?? this.camera,
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, dynamic> toJson({bool includeEmbeddedBytes = true}) => {
        'schemaVersion': schemaVersion,
        'id': id,
        'name': name,
        'description': description,
        'stage': {
          'width': stageWidth,
          'height': stageHeight,
          'fps': fps,
          'duration': duration,
          'backgroundColor': backgroundColorValue,
        },
        'camera': camera.toJson(),
        'assets': assets
            .map((a) => a.toJson(includeEmbeddedBytes: includeEmbeddedBytes))
            .toList(),
        'layers': layers.map((l) => l.toJson()).toList(),
        'audioTracks': audioTracks.map((t) => t.toJson()).toList(),
        if (metadata.isNotEmpty) 'metadata': metadata,
      };

  String toPrettyJson({bool includeEmbeddedBytes = false}) =>
      const JsonEncoder.withIndent('  ').convert(
        toJson(includeEmbeddedBytes: includeEmbeddedBytes),
      );

  factory ParadoxProject.fromJson(Map<String, dynamic> json) {
    final stage = json['stage'] as Map<String, dynamic>? ?? const {};
    return ParadoxProject(
      schemaVersion: (json['schemaVersion'] as String?) ?? '1.0.0',
      id: (json['id'] as String?) ?? 'proj_default',
      name: (json['name'] as String?) ?? 'مشروع Paradox',
      description: (json['description'] as String?) ?? '',
      stageWidth: (stage['width'] as num?)?.toInt() ?? 1280,
      stageHeight: (stage['height'] as num?)?.toInt() ?? 720,
      fps: ((stage['fps'] as num?)?.toInt() ?? 30).clamp(12, 120),
      duration: ((stage['duration'] as num?)?.toDouble() ?? 8.0).clamp(1.0, 600.0),
      backgroundColorValue:
          (stage['backgroundColor'] as num?)?.toInt() ?? 0xFF0A0D16,
      camera: json['camera'] is Map<String, dynamic>
          ? Camera25D.fromJson(json['camera'] as Map<String, dynamic>)
          : const Camera25D(),
      assets: (json['assets'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(MediaAsset.fromJson)
              .toList() ??
          const [],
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
      metadata: (json['metadata'] as Map<String, dynamic>?) ?? const {},
    );
  }

  /// Creates a rich, ready-to-play 2.5D demo scene demonstrating multi-depth
  /// parallax, smooth Cubic Bézier motion paths, parent-child rigging,
  /// animated 2.5D camera, and synced audio layers.
  factory ParadoxProject.createDemoProject() {
    final synthWave = List<double>.generate(
      72,
      (i) => (0.28 + 0.42 * (0.5 + 0.5 * (i % 9) / 8.0) * (i % 2 == 0 ? 1.0 : 0.72))
          .clamp(0.1, 0.95),
    );
    final pulseWave = List<double>.generate(
      64,
      (i) => (i % 8 == 0 ? 0.94 : (i % 4 == 0 ? 0.62 : 0.22)),
    );

    return ParadoxProject(
      id: 'proj_oasis_25d',
      name: 'واحة الفضاء 2.5D',
      description: 'مشهد تجريبي متعدد الطبقات يبرز العمق الشبه ثلاثي الأبعاد والمنحنيات السلسة وطبقات الصوت',
      stageWidth: 1280,
      stageHeight: 720,
      fps: 30,
      duration: 8.0,
      backgroundColorValue: 0xFF090C15,
      assets: [
        const MediaAsset(
          id: 'asset_sky',
          name: 'سماء السديم',
          type: MediaAssetType.image,
          proceduralPreset: 'nebula_sky',
          width: 1440,
          height: 840,
          tags: ['خلفية', 'سماء'],
        ),
        const MediaAsset(
          id: 'asset_moon',
          name: 'القمر المتوهج',
          type: MediaAssetType.image,
          proceduralPreset: 'glowing_moon',
          width: 320,
          height: 320,
          tags: ['سماء', 'إضاءة'],
        ),
        const MediaAsset(
          id: 'asset_mountains',
          name: 'جبال بعيدة',
          type: MediaAssetType.image,
          proceduralPreset: 'distant_mountains',
          width: 1520,
          height: 520,
          tags: ['عمق', 'جبال'],
        ),
        const MediaAsset(
          id: 'asset_arch',
          name: 'بوابة هندسية',
          type: MediaAssetType.image,
          proceduralPreset: 'geometric_arch',
          width: 480,
          height: 520,
          tags: ['مقدمة', 'معمار'],
        ),
        const MediaAsset(
          id: 'asset_drone',
          name: 'طائرة مضيئة',
          type: MediaAssetType.image,
          proceduralPreset: 'luminous_glider',
          width: 240,
          height: 150,
          tags: ['شخصية', 'حركة'],
        ),
        const MediaAsset(
          id: 'asset_halo',
          name: 'هالة طاقة (ابن)',
          type: MediaAssetType.image,
          proceduralPreset: 'energy_halo',
          width: 160,
          height: 160,
          tags: ['مؤثر', 'تابع'],
        ),
        const MediaAsset(
          id: 'asset_foreground',
          name: 'صخور المقدمة',
          type: MediaAssetType.image,
          proceduralPreset: 'foreground_silhouette',
          width: 1600,
          height: 340,
          tags: ['مقدمة', 'بارالاكس'],
        ),
        MediaAsset(
          id: 'asset_audio_ambient',
          name: 'موسيقى محيطية ناعمة',
          type: MediaAssetType.audio,
          proceduralPreset: 'ambient_pad_wav',
          durationSeconds: 8.0,
          waveformPeaks: synthWave,
          tags: ['موسيقى', 'محيط'],
        ),
        MediaAsset(
          id: 'asset_audio_pulse',
          name: 'إيقاع نبضي متزامن',
          type: MediaAssetType.audio,
          proceduralPreset: 'cinematic_pulse_wav',
          durationSeconds: 4.5,
          waveformPeaks: pulseWave,
          tags: ['مؤثر صوتي', 'إيقاع'],
        ),
      ],
      camera: const Camera25D(
        x: 0.0,
        y: 0.0,
        z: 0.0,
        zoom: 1.0,
        focalLength: 880.0,
        tracks: {
          CameraProperty.x: [
            ScalarKeyframe(
              id: 'cam_x_0',
              time: 0.0,
              value: -85.0,
              easing: CubicBezierEasing.cinematic,
            ),
            ScalarKeyframe(
              id: 'cam_x_1',
              time: 4.0,
              value: 75.0,
              easing: CubicBezierEasing.cinematic,
            ),
            ScalarKeyframe(
              id: 'cam_x_2',
              time: 8.0,
              value: -85.0,
              easing: CubicBezierEasing.smooth,
            ),
          ],
          CameraProperty.y: [
            ScalarKeyframe(
              id: 'cam_y_0',
              time: 0.0,
              value: -18.0,
              easing: CubicBezierEasing.easeInOut,
            ),
            ScalarKeyframe(
              id: 'cam_y_1',
              time: 4.0,
              value: 14.0,
              easing: CubicBezierEasing.easeInOut,
            ),
            ScalarKeyframe(
              id: 'cam_y_2',
              time: 8.0,
              value: -18.0,
              easing: CubicBezierEasing.easeInOut,
            ),
          ],
          CameraProperty.z: [
            ScalarKeyframe(
              id: 'cam_z_0',
              time: 0.0,
              value: -20.0,
              easing: CubicBezierEasing.smooth,
            ),
            ScalarKeyframe(
              id: 'cam_z_1',
              time: 4.0,
              value: 45.0,
              easing: CubicBezierEasing.smooth,
            ),
            ScalarKeyframe(
              id: 'cam_z_2',
              time: 8.0,
              value: -20.0,
              easing: CubicBezierEasing.smooth,
            ),
          ],
          CameraProperty.rotY: [
            ScalarKeyframe(
              id: 'cam_ry_0',
              time: 0.0,
              value: -3.2,
              easing: CubicBezierEasing.cinematic,
            ),
            ScalarKeyframe(
              id: 'cam_ry_1',
              time: 4.0,
              value: 3.2,
              easing: CubicBezierEasing.cinematic,
            ),
            ScalarKeyframe(
              id: 'cam_ry_2',
              time: 8.0,
              value: -3.2,
              easing: CubicBezierEasing.cinematic,
            ),
          ],
        },
      ),
      layers: const [
        ImageLayer(
          id: 'layer_sky',
          name: 'خلفية السديم',
          assetId: 'asset_sky',
          width: 1750,
          height: 1020,
          startTime: 0.0,
          endTime: 8.0,
          accentColorValue: 0xFF6366F1,
          baseTransform: Transform25D(x: 0, y: 0, z: -480, scaleX: 1.25, scaleY: 1.25),
        ),
        ImageLayer(
          id: 'layer_moon',
          name: 'القمر البعيد',
          assetId: 'asset_moon',
          width: 280,
          height: 280,
          startTime: 0.0,
          endTime: 8.0,
          accentColorValue: 0xFFF59E0B,
          baseTransform: Transform25D(x: 260, y: -155, z: -360),
          tracks: {
            AnimProperty.rotZ: [
              ScalarKeyframe(id: 'moon_r0', time: 0.0, value: 0.0, easing: CubicBezierEasing.linear),
              ScalarKeyframe(id: 'moon_r1', time: 8.0, value: 18.0, easing: CubicBezierEasing.linear),
            ],
          },
        ),
        ImageLayer(
          id: 'layer_mountains',
          name: 'سلسلة الجبال',
          assetId: 'asset_mountains',
          width: 1620,
          height: 520,
          startTime: 0.0,
          endTime: 8.0,
          accentColorValue: 0xFF8B5CF6,
          baseTransform: Transform25D(x: 0, y: 155, z: -220),
        ),
        ImageLayer(
          id: 'layer_arch',
          name: 'البوابة المركزية',
          assetId: 'asset_arch',
          width: 440,
          height: 480,
          startTime: 0.0,
          endTime: 8.0,
          accentColorValue: 0xFF3B82F6,
          baseTransform: Transform25D(x: -40, y: 45, z: -40),
          tracks: {
            AnimProperty.rotY: [
              ScalarKeyframe(id: 'arch_ry0', time: 0.0, value: -7.0, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'arch_ry1', time: 4.0, value: 7.0, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'arch_ry2', time: 8.0, value: -7.0, easing: CubicBezierEasing.easeInOut),
            ],
          },
        ),
        ImageLayer(
          id: 'layer_glider',
          name: 'الطائرة المضيئة',
          assetId: 'asset_drone',
          width: 210,
          height: 132,
          startTime: 0.0,
          endTime: 8.0,
          accentColorValue: 0xFF10B981,
          baseTransform: Transform25D(x: -340, y: -60, z: 95),
          orientToPath: true,
          motionPath: [
            MotionPathNode(
              id: 'mp_0',
              time: 0.0,
              position: Vec3(-380, 35, 65),
              outHandle: Vec3(140, -135, 35),
              easing: CubicBezierEasing.cinematic,
            ),
            MotionPathNode(
              id: 'mp_1',
              time: 2.8,
              position: Vec3(-10, -110, 145),
              inHandle: Vec3(-120, -10, -25),
              outHandle: Vec3(135, 18, 25),
              easing: CubicBezierEasing.smooth,
            ),
            MotionPathNode(
              id: 'mp_2',
              time: 5.4,
              position: Vec3(330, 15, 110),
              inHandle: Vec3(-95, -85, 25),
              outHandle: Vec3(-85, 95, -20),
              easing: CubicBezierEasing.cinematic,
            ),
            MotionPathNode(
              id: 'mp_3',
              time: 8.0,
              position: Vec3(-380, 35, 65),
              inHandle: Vec3(190, 95, -35),
              easing: CubicBezierEasing.smooth,
            ),
          ],
          tracks: {
            AnimProperty.rotY: [
              ScalarKeyframe(id: 'gl_ry0', time: 0.0, value: -14, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'gl_ry1', time: 4.0, value: 16, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'gl_ry2', time: 8.0, value: -14, easing: CubicBezierEasing.easeInOut),
            ],
          },
        ),
        ImageLayer(
          id: 'layer_halo',
          name: 'هالة الطاقة (تابعة)',
          assetId: 'asset_halo',
          parentId: 'layer_glider',
          width: 145,
          height: 145,
          startTime: 0.0,
          endTime: 8.0,
          accentColorValue: 0xFFEC4899,
          baseTransform: Transform25D(x: -56, y: 6, z: -18, opacity: 0.85),
          tracks: {
            AnimProperty.rotZ: [
              ScalarKeyframe(id: 'halo_rz0', time: 0.0, value: 0.0, easing: CubicBezierEasing.linear),
              ScalarKeyframe(id: 'halo_rz1', time: 8.0, value: 360.0, easing: CubicBezierEasing.linear),
            ],
            AnimProperty.scaleX: [
              ScalarKeyframe(id: 'halo_sx0', time: 0.0, value: 0.85, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'halo_sx1', time: 2.0, value: 1.18, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'halo_sx2', time: 4.0, value: 0.85, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'halo_sx3', time: 6.0, value: 1.18, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'halo_sx4', time: 8.0, value: 0.85, easing: CubicBezierEasing.easeInOut),
            ],
            AnimProperty.scaleY: [
              ScalarKeyframe(id: 'halo_sy0', time: 0.0, value: 0.85, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'halo_sy1', time: 2.0, value: 1.18, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'halo_sy2', time: 4.0, value: 0.85, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'halo_sy3', time: 6.0, value: 1.18, easing: CubicBezierEasing.easeInOut),
              ScalarKeyframe(id: 'halo_sy4', time: 8.0, value: 0.85, easing: CubicBezierEasing.easeInOut),
            ],
          },
        ),
        ImageLayer(
          id: 'layer_foreground',
          name: 'صخور المقدمة',
          assetId: 'asset_foreground',
          width: 1580,
          height: 310,
          startTime: 0.0,
          endTime: 8.0,
          accentColorValue: 0xFF14B8A6,
          baseTransform: Transform25D(x: 0, y: 265, z: 210),
        ),
      ],
      audioTracks: const [
        AudioTrack(
          id: 'audio_track_music',
          name: 'الموسيقى المحيطية',
          volume: 0.85,
          colorValue: 0xFF22D3EE,
          clips: [
            AudioClip(
              id: 'clip_ambient_1',
              assetId: 'asset_audio_ambient',
              name: 'موسيقى محيطية ناعمة',
              startTime: 0.0,
              duration: 8.0,
              fadeIn: 0.6,
              fadeOut: 0.8,
            ),
          ],
        ),
        AudioTrack(
          id: 'audio_track_sfx',
          name: 'المؤثرات والإيقاع',
          volume: 0.9,
          colorValue: 0xFFA855F7,
          clips: [
            AudioClip(
              id: 'clip_pulse_1',
              assetId: 'asset_audio_pulse',
              name: 'إيقاع نبضي متزامن',
              startTime: 1.2,
              duration: 4.5,
              fadeIn: 0.25,
              fadeOut: 0.35,
            ),
          ],
        ),
      ],
      metadata: const {
        'author': 'Paradox Studio',
        'aiReady': true,
      },
    );
  }
}
