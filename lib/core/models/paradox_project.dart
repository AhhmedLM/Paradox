import 'dart:convert';

import '../math/bezier_curve.dart';
import '../math/transform_25d.dart';
import 'audio_track.dart';
import 'camera_25d.dart';
import 'keyframe.dart';
import 'layer_node.dart';
import 'media_asset.dart';
import 'shot_clip.dart';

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
    this.shots = const [],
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
  final List<ShotClip> shots;
  final Camera25D camera;
  final Map<String, dynamic> metadata;

  /// Dynamic project duration automatically determined by the furthest clip,
  /// shot, image layer span, audio clip, camera keyframe, or motion path node.
  ///
  /// There is no fixed ceiling — placing or extending any clip automatically
  /// expands the video length.
  double get effectiveDuration {
    var maxEnd = 0.0;
    for (final shot in shots) {
      if (shot.endTime > maxEnd) maxEnd = shot.endTime;
    }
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
    return maxEnd > 0.1 ? maxEnd : (duration > 0.1 ? duration : 5.0);
  }

  int get totalFrames => (effectiveDuration * fps).ceil();

  int get totalLayerCount =>
      layers.length + shots.fold<int>(0, (sum, s) => sum + s.layers.length);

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

  ShotClip? findShot(String shotId) {
    for (final s in shots) {
      if (s.id == shotId) return s;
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
    List<ShotClip>? shots,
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
      shots: shots ?? this.shots,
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
          'duration': effectiveDuration,
          'backgroundColor': backgroundColorValue,
        },
        'camera': camera.toJson(),
        'assets': assets
            .map((a) => a.toJson(includeEmbeddedBytes: includeEmbeddedBytes))
            .toList(),
        'layers': layers.map((l) => l.toJson()).toList(),
        'audioTracks': audioTracks.map((t) => t.toJson()).toList(),
        if (shots.isNotEmpty) 'shots': shots.map((s) => s.toJson()).toList(),
        if (metadata.isNotEmpty) 'metadata': metadata,
      };

  String toPrettyJson({bool includeEmbeddedBytes = false}) =>
      const JsonEncoder.withIndent('  ').convert(
        toJson(includeEmbeddedBytes: includeEmbeddedBytes),
      );

  factory ParadoxProject.fromJson(Map<String, dynamic> json) {
    final stage = json['stage'] as Map<String, dynamic>? ?? const {};
    final rawDuration = (stage['duration'] as num?)?.toDouble() ?? 8.0;
    return ParadoxProject(
      schemaVersion: (json['schemaVersion'] as String?) ?? '1.0.0',
      id: (json['id'] as String?) ?? 'proj_default',
      name: (json['name'] as String?) ?? 'مشروع Paradox',
      description: (json['description'] as String?) ?? '',
      stageWidth: (stage['width'] as num?)?.toInt() ?? 1280,
      stageHeight: (stage['height'] as num?)?.toInt() ?? 720,
      fps: ((stage['fps'] as num?)?.toInt() ?? 30).clamp(12, 120),
      duration: rawDuration > 0.1 ? rawDuration : 5.0,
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
      shots: (json['shots'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(ShotClip.fromJson)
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

  /// Creates a clean blank 2.5D project ready for custom tablet/stylus work.
  factory ParadoxProject.createBlankProject({
    String? id,
    String name = 'مشروع جديد',
    int stageWidth = 1280,
    int stageHeight = 720,
    int fps = 30,
    double duration = 8.0,
  }) {
    final uniqueId = id ?? 'proj_${DateTime.now().millisecondsSinceEpoch}';
    return ParadoxProject(
      id: uniqueId,
      name: name,
      description: 'مشهد 2.5D فارغ',
      stageWidth: stageWidth,
      stageHeight: stageHeight,
      fps: fps,
      duration: duration,
      backgroundColorValue: 0xFF0A0A0A,
      assets: const [
        MediaAsset(
          id: 'asset_crystal_starter',
          name: 'عنصر أساسي',
          type: MediaAssetType.image,
          proceduralPreset: 'floating_crystal',
          width: 320,
          height: 320,
          tags: ['أساسي'],
        ),
        MediaAsset(
          id: 'asset_audio_starter',
          name: 'صوت محيطي',
          type: MediaAssetType.audio,
          proceduralPreset: 'ambient_pad_wav',
          durationSeconds: 6.0,
          tags: ['صوت'],
        ),
      ],
      layers: [
        ImageLayer(
          id: 'layer_1',
          name: 'طبقة 1',
          assetId: 'asset_crystal_starter',
          width: 240,
          height: 240,
          startTime: 0.0,
          endTime: duration,
          accentColorValue: 0xFF9E9E9E,
          baseTransform: const Transform25D(x: 0, y: 0, z: 0),
        ),
      ],
      audioTracks: const [
        AudioTrack(
          id: 'audio_track_1',
          name: 'مسار الصوت 1',
          volume: 0.85,
          colorValue: 0xFFA3B1C2,
        ),
      ],
      metadata: const {
        'author': 'Paradox Studio',
        'aiReady': true,
      },
    );
  }

  /// Creates a sleek 3-layer minimalist 2.5D Parallax showcase template.
  factory ParadoxProject.createParallaxStageTemplate({
    String? id,
    String name = 'قالب بارالاكس سريع',
  }) {
    final uniqueId = id ?? 'proj_${DateTime.now().millisecondsSinceEpoch}';
    return ParadoxProject(
      id: uniqueId,
      name: name,
      description: 'قالب 3 طبقات بعمق Z جاهز للتحريك بالقلم أو الذكاء الاصطناعي',
      stageWidth: 1280,
      stageHeight: 720,
      fps: 30,
      duration: 6.0,
      backgroundColorValue: 0xFF0A0A0A,
      assets: const [
        MediaAsset(
          id: 'tpl_bg',
          name: 'خلفية جبال',
          type: MediaAssetType.image,
          proceduralPreset: 'distant_mountains',
          width: 1520,
          height: 520,
        ),
        MediaAsset(
          id: 'tpl_arch',
          name: 'بوابة وسطى',
          type: MediaAssetType.image,
          proceduralPreset: 'geometric_arch',
          width: 440,
          height: 480,
        ),
        MediaAsset(
          id: 'tpl_crystal',
          name: 'عنصر أمامي',
          type: MediaAssetType.image,
          proceduralPreset: 'floating_crystal',
          width: 220,
          height: 260,
        ),
      ],
      camera: const Camera25D(
        focalLength: 860,
        tracks: {
          CameraProperty.x: [
            ScalarKeyframe(
              id: 'tpl_cx0',
              time: 0.0,
              value: -65,
              easing: CubicBezierEasing.cinematic,
            ),
            ScalarKeyframe(
              id: 'tpl_cx1',
              time: 3.0,
              value: 65,
              easing: CubicBezierEasing.cinematic,
            ),
            ScalarKeyframe(
              id: 'tpl_cx2',
              time: 6.0,
              value: -65,
              easing: CubicBezierEasing.cinematic,
            ),
          ],
        },
      ),
      layers: const [
        ImageLayer(
          id: 'tpl_layer_bg',
          name: 'الخلفية البعيدة',
          assetId: 'tpl_bg',
          width: 1580,
          height: 540,
          endTime: 6.0,
          accentColorValue: 0xFF787878,
          baseTransform: Transform25D(x: 0, y: 150, z: -280),
        ),
        ImageLayer(
          id: 'tpl_layer_mid',
          name: 'البوابة الوسطى',
          assetId: 'tpl_arch',
          width: 400,
          height: 450,
          endTime: 6.0,
          accentColorValue: 0xFFA3A3A3,
          baseTransform: Transform25D(x: 0, y: 40, z: -30),
        ),
        ImageLayer(
          id: 'tpl_layer_fg',
          name: 'العنصر الأمامي',
          assetId: 'tpl_crystal',
          width: 190,
          height: 230,
          endTime: 6.0,
          accentColorValue: 0xFFD4D4D4,
          baseTransform: Transform25D(x: 0, y: -20, z: 140),
        ),
      ],
      audioTracks: const [
        AudioTrack(
          id: 'tpl_audio_1',
          name: 'مسار صوتي',
          colorValue: 0xFFA3B1C2,
        ),
      ],
    );
  }

  /// Creates a 2-shot story project demonstrating nested Shot timelines
  /// (each Shot encapsulates its own layers, animated camera, and audio tracks).
  factory ParadoxProject.createMultiShotStoryTemplate({
    String? id,
    String name = 'قصة متعددة اللقطات',
  }) {
    final synthWave = List<double>.generate(
      64,
      (i) => (0.28 + 0.45 * (i % 7) / 6.0).clamp(0.15, 0.92),
    );
    final pulseWave = List<double>.generate(
      48,
      (i) => (i % 6 == 0 ? 0.9 : 0.25),
    );

    return ParadoxProject(
      id: id ?? 'proj_shots_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      description: 'قصة بمشهدين منفصلين: لكل لقطة طبقاتها وكاميرتها وتايم لاين خاص بها',
      stageWidth: 1280,
      stageHeight: 720,
      fps: 30,
      duration: 8.0,
      backgroundColorValue: 0xFF070A12,
      assets: [
        const MediaAsset(
          id: 'ms_sky',
          name: 'سماء السديم',
          type: MediaAssetType.image,
          proceduralPreset: 'nebula_sky',
          width: 1440,
          height: 840,
        ),
        const MediaAsset(
          id: 'ms_moon',
          name: 'القمر المتوهج',
          type: MediaAssetType.image,
          proceduralPreset: 'glowing_moon',
          width: 320,
          height: 320,
        ),
        const MediaAsset(
          id: 'ms_mountains',
          name: 'جبال بعيدة',
          type: MediaAssetType.image,
          proceduralPreset: 'distant_mountains',
          width: 1520,
          height: 520,
        ),
        const MediaAsset(
          id: 'ms_arch',
          name: 'بوابة هندسية',
          type: MediaAssetType.image,
          proceduralPreset: 'geometric_arch',
          width: 480,
          height: 520,
        ),
        const MediaAsset(
          id: 'ms_glider',
          name: 'طائرة مضيئة',
          type: MediaAssetType.image,
          proceduralPreset: 'luminous_glider',
          width: 240,
          height: 150,
        ),
        const MediaAsset(
          id: 'ms_crystal',
          name: 'بلورة طاقة',
          type: MediaAssetType.image,
          proceduralPreset: 'floating_crystal',
          width: 220,
          height: 260,
        ),
        MediaAsset(
          id: 'ms_ambient',
          name: 'موسيقى الخلفية الرئيسية',
          type: MediaAssetType.audio,
          proceduralPreset: 'ambient_pad_wav',
          durationSeconds: 8.0,
          waveformPeaks: synthWave,
        ),
        MediaAsset(
          id: 'ms_pulse',
          name: 'إيقاع اللقطة الأولى',
          type: MediaAssetType.audio,
          proceduralPreset: 'cinematic_pulse_wav',
          durationSeconds: 3.5,
          waveformPeaks: pulseWave,
        ),
      ],
      audioTracks: const [
        AudioTrack(
          id: 'ms_master_music',
          name: 'الموسيقى الرئيسية',
          volume: 0.75,
          colorValue: 0xFF22D3EE,
          clips: [
            AudioClip(
              id: 'ms_master_clip_1',
              assetId: 'ms_ambient',
              name: 'موسيقى الخلفية الرئيسية',
              startTime: 0.0,
              duration: 8.0,
              fadeIn: 0.5,
              fadeOut: 0.7,
            ),
          ],
        ),
      ],
      shots: [
        ShotClip(
          id: 'shot_1',
          name: 'اللقطة 1: الافتتاح السماوي',
          startTime: 0.0,
          duration: 4.0,
          accentColorValue: 0xFF06B6D4,
          backgroundColorValue: 0xFF090D18,
          camera: const Camera25D(
            focalLength: 880,
            tracks: {
              CameraProperty.x: [
                ScalarKeyframe(
                  id: 's1_cx0',
                  time: 0.0,
                  value: -70,
                  easing: CubicBezierEasing.cinematic,
                ),
                ScalarKeyframe(
                  id: 's1_cx1',
                  time: 4.0,
                  value: 60,
                  easing: CubicBezierEasing.cinematic,
                ),
              ],
              CameraProperty.zoom: [
                ScalarKeyframe(id: 's1_cz0', time: 0.0, value: 0.96),
                ScalarKeyframe(id: 's1_cz1', time: 4.0, value: 1.08),
              ],
            },
          ),
          layers: const [
            ImageLayer(
              id: 's1_sky',
              name: 'السماء العميقة',
              assetId: 'ms_sky',
              width: 1460,
              height: 840,
              startTime: 0.0,
              endTime: 4.0,
              accentColorValue: 0xFF38BDF8,
              baseTransform: Transform25D(x: 0, y: 0, z: -380),
            ),
            ImageLayer(
              id: 's1_moon',
              name: 'القمر',
              assetId: 'ms_moon',
              width: 280,
              height: 280,
              startTime: 0.0,
              endTime: 4.0,
              accentColorValue: 0xFFF59E0B,
              baseTransform: Transform25D(x: -160, y: -120, z: -220),
            ),
            ImageLayer(
              id: 's1_mountains',
              name: 'الجبال البعيدة',
              assetId: 'ms_mountains',
              width: 1520,
              height: 500,
              startTime: 0.0,
              endTime: 4.0,
              accentColorValue: 0xFF06B6D4,
              baseTransform: Transform25D(x: 0, y: 150, z: -90),
            ),
          ],
          audioTracks: const [
            AudioTrack(
              id: 's1_sfx_track',
              name: 'مؤثرات اللقطة 1',
              volume: 0.85,
              colorValue: 0xFF06B6D4,
              clips: [
                AudioClip(
                  id: 's1_pulse_clip',
                  assetId: 'ms_pulse',
                  name: 'إيقاع اللقطة الأولى',
                  startTime: 0.4,
                  duration: 3.2,
                  fadeIn: 0.2,
                  fadeOut: 0.4,
                ),
              ],
            ),
          ],
        ),
        ShotClip(
          id: 'shot_2',
          name: 'اللقطة 2: رحلة البوابة',
          startTime: 4.0,
          duration: 4.0,
          accentColorValue: 0xFF6366F1,
          backgroundColorValue: 0xFF0C0A1A,
          camera: const Camera25D(
            focalLength: 840,
            tracks: {
              CameraProperty.y: [
                ScalarKeyframe(
                  id: 's2_cy0',
                  time: 0.0,
                  value: 20,
                  easing: CubicBezierEasing.easeInOut,
                ),
                ScalarKeyframe(
                  id: 's2_cy1',
                  time: 4.0,
                  value: -24,
                  easing: CubicBezierEasing.easeInOut,
                ),
              ],
              CameraProperty.z: [
                ScalarKeyframe(
                  id: 's2_cz0',
                  time: 0.0,
                  value: -30,
                  easing: CubicBezierEasing.smooth,
                ),
                ScalarKeyframe(
                  id: 's2_cz1',
                  time: 4.0,
                  value: 55,
                  easing: CubicBezierEasing.smooth,
                ),
              ],
            },
          ),
          layers: const [
            ImageLayer(
              id: 's2_arch',
              name: 'البوابة الهندسية',
              assetId: 'ms_arch',
              width: 460,
              height: 500,
              startTime: 0.0,
              endTime: 4.0,
              accentColorValue: 0xFF8B5CF6,
              baseTransform: Transform25D(x: 0, y: 30, z: -60),
            ),
            ImageLayer(
              id: 's2_glider',
              name: 'الطائرة المضيئة',
              assetId: 'ms_glider',
              width: 210,
              height: 130,
              startTime: 0.0,
              endTime: 4.0,
              accentColorValue: 0xFF6366F1,
              orientToPath: true,
              baseTransform: Transform25D(x: -220, y: 20, z: 70),
              motionPath: [
                MotionPathNode(
                  id: 's2_mp0',
                  time: 0.0,
                  position: Vec3(-260, 40, 60),
                  outHandle: Vec3(-120, -40, 60),
                ),
                MotionPathNode(
                  id: 's2_mp1',
                  time: 2.0,
                  position: Vec3(0, -45, 95),
                  inHandle: Vec3(-80, -45, 85),
                  outHandle: Vec3(90, -45, 105),
                ),
                MotionPathNode(
                  id: 's2_mp2',
                  time: 4.0,
                  position: Vec3(260, 15, 70),
                  inHandle: Vec3(140, 30, 80),
                ),
              ],
            ),
            ImageLayer(
              id: 's2_crystal',
              name: 'بلورة الطاقة',
              assetId: 'ms_crystal',
              width: 170,
              height: 200,
              startTime: 0.5,
              endTime: 4.0,
              accentColorValue: 0xFFEC4899,
              baseTransform: Transform25D(x: 210, y: 80, z: 130),
            ),
          ],
        ),
      ],
      metadata: const {
        'author': 'Paradox Studio',
        'aiReady': true,
        'multiShotTemplate': true,
      },
    );
  }
}

