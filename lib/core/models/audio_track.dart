/// A timed audio clip placed on an independent [AudioTrack].
class AudioClip {
  const AudioClip({
    required this.id,
    required this.assetId,
    required this.name,
    required this.startTime,
    required this.duration,
    this.trimStart = 0.0,
    this.volume = 1.0,
    this.fadeIn = 0.0,
    this.fadeOut = 0.0,
  });

  final String id;
  final String assetId;
  final String name;
  final double startTime;
  final double duration;
  final double trimStart;
  final double volume;
  final double fadeIn;
  final double fadeOut;

  double get endTime => startTime + duration;

  bool containsTime(double time) =>
      time >= startTime - 1e-4 && time <= endTime + 1e-4;

  /// Effective clip gain at timeline [time], applying fade-in and fade-out.
  double gainAt(double time) {
    if (!containsTime(time)) return 0.0;
    final localT = (time - startTime).clamp(0.0, duration);
    var g = volume.clamp(0.0, 2.0);
    if (fadeIn > 1e-4 && localT < fadeIn) {
      g *= (localT / fadeIn).clamp(0.0, 1.0);
    }
    if (fadeOut > 1e-4 && duration - localT < fadeOut) {
      g *= ((duration - localT) / fadeOut).clamp(0.0, 1.0);
    }
    return g;
  }

  AudioClip copyWith({
    String? id,
    String? assetId,
    String? name,
    double? startTime,
    double? duration,
    double? trimStart,
    double? volume,
    double? fadeIn,
    double? fadeOut,
  }) {
    return AudioClip(
      id: id ?? this.id,
      assetId: assetId ?? this.assetId,
      name: name ?? this.name,
      startTime: startTime ?? this.startTime,
      duration: duration ?? this.duration,
      trimStart: trimStart ?? this.trimStart,
      volume: volume ?? this.volume,
      fadeIn: fadeIn ?? this.fadeIn,
      fadeOut: fadeOut ?? this.fadeOut,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'assetId': assetId,
        'name': name,
        'startTime': startTime,
        'duration': duration,
        'trimStart': trimStart,
        'volume': volume,
        'fadeIn': fadeIn,
        'fadeOut': fadeOut,
      };

  factory AudioClip.fromJson(Map<String, dynamic> json) => AudioClip(
        id: (json['id'] as String?) ?? 'clip_unknown',
        assetId: (json['assetId'] as String?) ?? '',
        name: (json['name'] as String?) ?? 'مقطع صوتي',
        startTime: (json['startTime'] as num?)?.toDouble() ?? 0.0,
        duration: (json['duration'] as num?)?.toDouble() ?? 2.0,
        trimStart: (json['trimStart'] as num?)?.toDouble() ?? 0.0,
        volume: ((json['volume'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 2.0),
        fadeIn: (json['fadeIn'] as num?)?.toDouble() ?? 0.0,
        fadeOut: (json['fadeOut'] as num?)?.toDouble() ?? 0.0,
      );
}

/// Independent audio layer track in Paradox timeline, synchronized with motion.
class AudioTrack {
  const AudioTrack({
    required this.id,
    required this.name,
    this.volume = 1.0,
    this.muted = false,
    this.solo = false,
    this.locked = false,
    this.colorValue = 0xFF22D3EE,
    this.clips = const [],
  });

  final String id;
  final String name;
  final double volume;
  final bool muted;
  final bool solo;
  final bool locked;
  final int colorValue;
  final List<AudioClip> clips;

  AudioTrack copyWith({
    String? id,
    String? name,
    double? volume,
    bool? muted,
    bool? solo,
    bool? locked,
    int? colorValue,
    List<AudioClip>? clips,
  }) {
    return AudioTrack(
      id: id ?? this.id,
      name: name ?? this.name,
      volume: volume ?? this.volume,
      muted: muted ?? this.muted,
      solo: solo ?? this.solo,
      locked: locked ?? this.locked,
      colorValue: colorValue ?? this.colorValue,
      clips: clips ?? this.clips,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'volume': volume,
        'muted': muted,
        'solo': solo,
        'locked': locked,
        'color': colorValue,
        'clips': clips.map((c) => c.toJson()).toList(),
      };

  factory AudioTrack.fromJson(Map<String, dynamic> json) => AudioTrack(
        id: (json['id'] as String?) ?? 'audio_unknown',
        name: (json['name'] as String?) ?? 'مسار صوتي',
        volume: ((json['volume'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 2.0),
        muted: (json['muted'] as bool?) ?? false,
        solo: (json['solo'] as bool?) ?? false,
        locked: (json['locked'] as bool?) ?? false,
        colorValue: (json['color'] as num?)?.toInt() ?? 0xFF22D3EE,
        clips: (json['clips'] as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(AudioClip.fromJson)
                .toList() ??
            const [],
      );
}
