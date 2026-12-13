import 'dart:convert';
import 'dart:typed_data';

enum MediaAssetType {
  image('image', 'صورة'),
  audio('audio', 'صوت');

  const MediaAssetType(this.key, this.labelAr);

  final String key;
  final String labelAr;

  static MediaAssetType fromKey(String? key) =>
      key == 'audio' ? MediaAssetType.audio : MediaAssetType.image;
}

/// Image or Audio asset managed by the Paradox media browser and scene graph.
class MediaAsset {
  const MediaAsset({
    required this.id,
    required this.name,
    required this.type,
    this.filePath,
    this.remoteUrl,
    this.mimeType,
    this.sizeBytes,
    this.proceduralPreset,
    this.embeddedBase64,
    this.width = 512,
    this.height = 512,
    this.durationSeconds = 0.0,
    this.waveformPeaks = const [],
    this.tags = const [],
  });

  final String id;
  final String name;
  final MediaAssetType type;

  /// Absolute file path on Android storage when imported by user or AI.
  final String? filePath;

  /// Optional HTTPS URL (e.g. Cloud Run signed URL) when shared with remote AI.
  final String? remoteUrl;

  /// Optional MIME type (e.g. `image/png`, `audio/wav`, `audio/mpeg`).
  final String? mimeType;

  /// Optional binary file size in bytes.
  final int? sizeBytes;

  /// Optional built-in procedural generator identifier (e.g. `sky_dusk`,
  /// `mountains_far`, `hero_orb`, `synth_pad`) so projects load instantaneously
  /// with zero missing assets even offline.
  final String? proceduralPreset;

  /// Optional inline base64 payload for self-contained portable `.paradox` files.
  final String? embeddedBase64;

  final int width;
  final int height;
  final double durationSeconds;

  /// Normalized `[0..1]` amplitude envelope peaks for audio waveform rendering.
  final List<double> waveformPeaks;

  final List<String> tags;

  Uint8List? decodeEmbeddedBytes() {
    if (embeddedBase64 == null || embeddedBase64!.isEmpty) return null;
    try {
      return base64Decode(embeddedBase64!);
    } catch (_) {
      return null;
    }
  }

  MediaAsset copyWith({
    String? id,
    String? name,
    MediaAssetType? type,
    String? filePath,
    String? remoteUrl,
    String? mimeType,
    int? sizeBytes,
    String? proceduralPreset,
    String? embeddedBase64,
    int? width,
    int? height,
    double? durationSeconds,
    List<double>? waveformPeaks,
    List<String>? tags,
  }) {
    return MediaAsset(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      filePath: filePath ?? this.filePath,
      remoteUrl: remoteUrl ?? this.remoteUrl,
      mimeType: mimeType ?? this.mimeType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      proceduralPreset: proceduralPreset ?? this.proceduralPreset,
      embeddedBase64: embeddedBase64 ?? this.embeddedBase64,
      width: width ?? this.width,
      height: height ?? this.height,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      waveformPeaks: waveformPeaks ?? this.waveformPeaks,
      tags: tags ?? this.tags,
    );
  }

  Map<String, dynamic> toJson({bool includeEmbeddedBytes = true}) => {
        'id': id,
        'name': name,
        'type': type.key,
        if (filePath != null) 'filePath': filePath,
        if (remoteUrl != null) 'remoteUrl': remoteUrl,
        if (mimeType != null) 'mimeType': mimeType,
        if (sizeBytes != null) 'sizeBytes': sizeBytes,
        if (proceduralPreset != null) 'proceduralPreset': proceduralPreset,
        if (includeEmbeddedBytes && embeddedBase64 != null)
          'embeddedBase64': embeddedBase64,
        'width': width,
        'height': height,
        'durationSeconds': durationSeconds,
        if (waveformPeaks.isNotEmpty)
          'waveformPeaks': waveformPeaks
              .map((v) => (v * 1000).round() / 1000.0)
              .toList(),
        if (tags.isNotEmpty) 'tags': tags,
      };

  factory MediaAsset.fromJson(Map<String, dynamic> json) => MediaAsset(
        id: (json['id'] as String?) ?? 'asset_unknown',
        name: (json['name'] as String?) ?? 'عنصر وسائط',
        type: MediaAssetType.fromKey(json['type'] as String?),
        filePath: json['filePath'] as String?,
        remoteUrl: json['remoteUrl'] as String?,
        mimeType: json['mimeType'] as String?,
        sizeBytes: (json['sizeBytes'] as num?)?.toInt(),
        proceduralPreset: json['proceduralPreset'] as String?,
        embeddedBase64: json['embeddedBase64'] as String?,
        width: (json['width'] as num?)?.toInt() ?? 512,
        height: (json['height'] as num?)?.toInt() ?? 512,
        durationSeconds: (json['durationSeconds'] as num?)?.toDouble() ?? 0.0,
        waveformPeaks: (json['waveformPeaks'] as List<dynamic>?)
                ?.map((e) => ((e as num).toDouble()).clamp(0.0, 1.0))
                .toList() ??
            const [],
        tags: (json['tags'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
      );
}
