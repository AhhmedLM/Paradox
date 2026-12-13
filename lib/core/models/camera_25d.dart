import '../math/transform_25d.dart';
import 'keyframe.dart';

enum CameraProperty {
  x('x', 'إزاحة X'),
  y('y', 'إزاحة Y'),
  z('z', 'اقتراب Z'),
  zoom('zoom', 'تكبير'),
  focalLength('focalLength', 'البعد البؤري'),
  rotX('rotX', 'إمالة X'),
  rotY('rotY', 'التفاف Y'),
  rotZ('rotZ', 'تدوير Z');

  const CameraProperty(this.key, this.labelAr);

  final String key;
  final String labelAr;

  static CameraProperty? fromKey(String key) {
    for (final p in CameraProperty.values) {
      if (p.key == key) return p;
    }
    return null;
  }
}

/// Animated 2.5D virtual camera that creates real perspective parallax across
/// depth-distributed image layers.
class Camera25D {
  const Camera25D({
    this.x = 0.0,
    this.y = 0.0,
    this.z = 0.0,
    this.zoom = 1.0,
    this.focalLength = 950.0,
    this.rotXDeg = 0.0,
    this.rotYDeg = 0.0,
    this.rotZDeg = 0.0,
    this.tracks = const {},
  });

  final double x;
  final double y;
  final double z;
  final double zoom;
  final double focalLength;
  final double rotXDeg;
  final double rotYDeg;
  final double rotZDeg;
  final Map<CameraProperty, List<ScalarKeyframe>> tracks;

  EvaluatedCamera25D evaluateAt(double time) {
    return EvaluatedCamera25D(
      x: evaluateScalarTrack(tracks[CameraProperty.x], time, x),
      y: evaluateScalarTrack(tracks[CameraProperty.y], time, y),
      z: evaluateScalarTrack(tracks[CameraProperty.z], time, z),
      zoom: evaluateScalarTrack(tracks[CameraProperty.zoom], time, zoom)
          .clamp(0.2, 5.0),
      focalLength: evaluateScalarTrack(
        tracks[CameraProperty.focalLength],
        time,
        focalLength,
      ).clamp(300.0, 3000.0),
      rotXDeg: evaluateScalarTrack(tracks[CameraProperty.rotX], time, rotXDeg),
      rotYDeg: evaluateScalarTrack(tracks[CameraProperty.rotY], time, rotYDeg),
      rotZDeg: evaluateScalarTrack(tracks[CameraProperty.rotZ], time, rotZDeg),
    );
  }

  List<double> get allKeyframeTimes {
    final times = <double>{};
    for (final list in tracks.values) {
      for (final kf in list) {
        times.add((kf.time * 1000).round() / 1000.0);
      }
    }
    final sorted = times.toList()..sort();
    return sorted;
  }

  Camera25D copyWith({
    double? x,
    double? y,
    double? z,
    double? zoom,
    double? focalLength,
    double? rotXDeg,
    double? rotYDeg,
    double? rotZDeg,
    Map<CameraProperty, List<ScalarKeyframe>>? tracks,
  }) {
    return Camera25D(
      x: x ?? this.x,
      y: y ?? this.y,
      z: z ?? this.z,
      zoom: zoom ?? this.zoom,
      focalLength: focalLength ?? this.focalLength,
      rotXDeg: rotXDeg ?? this.rotXDeg,
      rotYDeg: rotYDeg ?? this.rotYDeg,
      rotZDeg: rotZDeg ?? this.rotZDeg,
      tracks: tracks ?? this.tracks,
    );
  }

  Map<String, dynamic> toJson() => {
        'x': x,
        'y': y,
        'z': z,
        'zoom': zoom,
        'focalLength': focalLength,
        'rotX': rotXDeg,
        'rotY': rotYDeg,
        'rotZ': rotZDeg,
        'tracks': {
          for (final entry in tracks.entries)
            if (entry.value.isNotEmpty)
              entry.key.key: entry.value.map((k) => k.toJson()).toList(),
        },
      };

  factory Camera25D.fromJson(Map<String, dynamic> json) {
    final parsedTracks = <CameraProperty, List<ScalarKeyframe>>{};
    final rawTracks = json['tracks'] as Map<String, dynamic>?;
    if (rawTracks != null) {
      for (final entry in rawTracks.entries) {
        final prop = CameraProperty.fromKey(entry.key);
        if (prop == null) continue;
        final list = (entry.value as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(ScalarKeyframe.fromJson)
                .toList() ??
            <ScalarKeyframe>[];
        list.sort((a, b) => a.time.compareTo(b.time));
        if (list.isNotEmpty) parsedTracks[prop] = list;
      }
    }
    return Camera25D(
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      z: (json['z'] as num?)?.toDouble() ?? 0.0,
      zoom: (json['zoom'] as num?)?.toDouble() ?? 1.0,
      focalLength: (json['focalLength'] as num?)?.toDouble() ?? 950.0,
      rotXDeg: (json['rotX'] as num?)?.toDouble() ?? 0.0,
      rotYDeg: (json['rotY'] as num?)?.toDouble() ?? 0.0,
      rotZDeg: (json['rotZ'] as num?)?.toDouble() ?? 0.0,
      tracks: parsedTracks,
    );
  }
}
