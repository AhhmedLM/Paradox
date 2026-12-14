import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/engine/wav_waveform_extractor.dart';
import '../core/models/media_asset.dart';
import '../core/models/paradox_project.dart';

/// Metadata summary of a saved `.paradox` project file for fast Home Screen
/// gallery rendering without parsing full project payloads.
class SavedProjectInfo {
  const SavedProjectInfo({
    required this.id,
    required this.name,
    required this.filePath,
    required this.fileName,
    required this.modifiedAt,
    required this.sizeBytes,
    this.durationSeconds = 8.0,
    this.layerCount = 0,
    this.audioTrackCount = 0,
    this.stageWidth = 1280,
    this.stageHeight = 720,
    this.starred = false,
    this.thumbnailPath,
  });

  final String id;
  final String name;
  final String filePath;
  final String fileName;
  final DateTime modifiedAt;
  final int sizeBytes;
  final double durationSeconds;
  final int layerCount;
  final int audioTrackCount;
  final int stageWidth;
  final int stageHeight;
  final bool starred;
  final String? thumbnailPath;

  SavedProjectInfo copyWith({
    String? name,
    DateTime? modifiedAt,
    int? sizeBytes,
    double? durationSeconds,
    int? layerCount,
    int? audioTrackCount,
    bool? starred,
    String? thumbnailPath,
  }) {
    return SavedProjectInfo(
      id: id,
      name: name ?? this.name,
      filePath: filePath,
      fileName: fileName,
      modifiedAt: modifiedAt ?? this.modifiedAt,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      layerCount: layerCount ?? this.layerCount,
      audioTrackCount: audioTrackCount ?? this.audioTrackCount,
      stageWidth: stageWidth,
      stageHeight: stageHeight,
      starred: starred ?? this.starred,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
    );
  }

  Map<String, dynamic> toIndexJson() => {
        'id': id,
        'name': name,
        'filePath': filePath,
        'fileName': fileName,
        'modifiedAt': modifiedAt.toIso8601String(),
        'sizeBytes': sizeBytes,
        'durationSeconds': durationSeconds,
        'layerCount': layerCount,
        'audioTrackCount': audioTrackCount,
        'stageWidth': stageWidth,
        'stageHeight': stageHeight,
        'starred': starred,
        if (thumbnailPath != null) 'thumbnailPath': thumbnailPath,
      };

  factory SavedProjectInfo.fromIndexJson(Map<String, dynamic> json) {
    return SavedProjectInfo(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'مشروع Paradox',
      filePath: (json['filePath'] as String?) ?? '',
      fileName: (json['fileName'] as String?) ?? '',
      modifiedAt: DateTime.tryParse((json['modifiedAt'] as String?) ?? '') ??
          DateTime.now(),
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toDouble() ?? 8.0,
      layerCount: (json['layerCount'] as num?)?.toInt() ?? 0,
      audioTrackCount: (json['audioTrackCount'] as num?)?.toInt() ?? 0,
      stageWidth: (json['stageWidth'] as num?)?.toInt() ?? 1280,
      stageHeight: (json['stageHeight'] as num?)?.toInt() ?? 720,
      starred: (json['starred'] as bool?) ?? false,
      thumbnailPath: json['thumbnailPath'] as String?,
    );
  }
}

/// Handles saving/loading `.paradox` JSON files, maintaining a fast metadata
/// index + PNG thumbnails for the Home Screen gallery, and importing real
/// images and audio files from Android tablet storage.
class ProjectStorageService {
  ProjectStorageService({this.overrideBaseDirectory});

  final Directory? overrideBaseDirectory;

  Future<Directory> getProjectsDirectory() async {
    final base = overrideBaseDirectory ?? await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'ParadoxProjects'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> getExportsDirectory() async {
    final base = overrideBaseDirectory ?? await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'ParadoxExports'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> getMediaDirectory() async {
    final base = overrideBaseDirectory ?? await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'ParadoxMedia'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Persists imported image/audio binary bytes in `ParadoxMedia/` so JSON
  /// project files stay lightweight without embedding huge Base64 blobs.
  Future<String> saveMediaBytes({
    required String assetId,
    required List<int> bytes,
    required String extension,
  }) async {
    final dir = await getMediaDirectory();
    final slug = _sanitizeFileName(assetId);
    final ext = extension.startsWith('.') ? extension : '.$extension';
    final file = File(p.join(dir.path, '$slug$ext'));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  static String inferExtension({
    String? mimeType,
    String? url,
    required MediaAssetType type,
  }) {
    final mime = (mimeType ?? '').toLowerCase().split(';').first.trim();
    const byMime = {
      'image/png': '.png',
      'image/jpeg': '.jpg',
      'image/jpg': '.jpg',
      'image/webp': '.webp',
      'image/gif': '.gif',
      'audio/wav': '.wav',
      'audio/x-wav': '.wav',
      'audio/wave': '.wav',
      'audio/mpeg': '.mp3',
      'audio/mp3': '.mp3',
      'audio/mp4': '.m4a',
      'audio/aac': '.aac',
      'audio/ogg': '.ogg',
      'audio/flac': '.flac',
    };
    if (byMime.containsKey(mime)) return byMime[mime]!;

    if (url != null && url.isNotEmpty) {
      final parsed = Uri.tryParse(url);
      final pathPart = parsed?.path ?? url;
      final ext = p.extension(pathPart).toLowerCase();
      if (ext.isNotEmpty && ext.length <= 6) {
        return ext;
      }
    }

    return type == MediaAssetType.audio ? '.wav' : '.png';
  }

  Future<File> _getIndexFile() async {
    final dir = await getProjectsDirectory();
    return File(p.join(dir.path, '.paradox_index.json'));
  }

  Future<Map<String, SavedProjectInfo>> _readIndex() async {
    try {
      final indexFile = await _getIndexFile();
      if (!await indexFile.exists()) return {};
      final raw = await indexFile.readAsString(encoding: utf8);
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return {};
      final map = <String, SavedProjectInfo>{};
      for (final entry in decoded.entries) {
        if (entry.value is Map<String, dynamic>) {
          map[entry.key] = SavedProjectInfo.fromIndexJson(
            entry.value as Map<String, dynamic>,
          );
        }
      }
      return map;
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeIndex(Map<String, SavedProjectInfo> map) async {
    try {
      final indexFile = await _getIndexFile();
      final payload = {
        for (final entry in map.entries) entry.key: entry.value.toIndexJson(),
      };
      await indexFile.writeAsString(jsonEncode(payload), encoding: utf8);
    } catch (_) {}
  }

  Future<SavedProjectInfo> saveProject(
    ParadoxProject project, {
    String? customFilePath,
    List<int>? thumbnailPngBytes,
  }) async {
    final dir = await getProjectsDirectory();
    final String targetPath;
    if (customFilePath != null && customFilePath.isNotEmpty) {
      targetPath = customFilePath;
    } else {
      final slug = _sanitizeFileName(project.id);
      targetPath = p.join(dir.path, '$slug.paradox');
    }

    final file = File(targetPath);
    await file.parent.create(recursive: true);
    final jsonString = project.toPrettyJson(includeEmbeddedBytes: true);
    await file.writeAsString(jsonString, encoding: utf8);

    String? thumbPath;
    final candidateThumb = p.setExtension(targetPath, '.thumb.png');
    if (thumbnailPngBytes != null && thumbnailPngBytes.isNotEmpty) {
      await File(candidateThumb).writeAsBytes(thumbnailPngBytes);
      thumbPath = candidateThumb;
    } else if (await File(candidateThumb).exists()) {
      thumbPath = candidateThumb;
    }

    final stat = await file.stat();
    final index = await _readIndex();
    final previous = index[targetPath];
    final info = SavedProjectInfo(
      id: project.id,
      name: project.name,
      filePath: targetPath,
      fileName: p.basename(targetPath),
      modifiedAt: stat.modified,
      sizeBytes: stat.size,
      durationSeconds: project.duration,
      layerCount: project.totalLayerCount,
      audioTrackCount: project.audioTracks.length,
      stageWidth: project.stageWidth,
      stageHeight: project.stageHeight,
      starred: previous?.starred ?? false,
      thumbnailPath: thumbPath,
    );
    index[targetPath] = info;
    await _writeIndex(index);
    return info;
  }

  Future<ParadoxProject> loadProjectFromFile(String filePath) async {
    final file = File(filePath);
    final raw = await file.readAsString(encoding: utf8);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return ParadoxProject.fromJson(decoded);
  }

  Future<List<SavedProjectInfo>> listSavedProjects() async {
    try {
      final dir = await getProjectsDirectory();
      if (!await dir.exists()) return const [];
      final index = await _readIndex();
      final entries = await dir.list().toList();
      final result = <SavedProjectInfo>[];
      final alivePaths = <String>{};

      for (final entity in entries) {
        if (entity is File && entity.path.endsWith('.paradox')) {
          alivePaths.add(entity.path);
          final cached = index[entity.path];
          final stat = await entity.stat();
          final thumbFile = File(p.setExtension(entity.path, '.thumb.png'));
          final thumbPath = await thumbFile.exists() ? thumbFile.path : null;

          if (cached != null &&
              cached.sizeBytes == stat.size &&
              cached.modifiedAt.difference(stat.modified).inSeconds.abs() <= 2) {
            result.add(cached.copyWith(thumbnailPath: thumbPath));
          } else {
            // Hydrate metadata once from disk file
            try {
              final proj = await loadProjectFromFile(entity.path);
              final info = SavedProjectInfo(
                id: proj.id,
                name: proj.name,
                filePath: entity.path,
                fileName: p.basename(entity.path),
                modifiedAt: stat.modified,
                sizeBytes: stat.size,
                durationSeconds: proj.duration,
                layerCount: proj.totalLayerCount,
                audioTrackCount: proj.audioTracks.length,
                stageWidth: proj.stageWidth,
                stageHeight: proj.stageHeight,
                starred: cached?.starred ?? false,
                thumbnailPath: thumbPath,
              );
              index[entity.path] = info;
              result.add(info);
            } catch (_) {}
          }
        }
      }

      // Prune stale index entries
      index.removeWhere((k, _) => !alivePaths.contains(k));
      await _writeIndex(index);

      result.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      return result;
    } catch (_) {
      return const [];
    }
  }

  Future<void> toggleStar(String filePath) async {
    final index = await _readIndex();
    final current = index[filePath];
    if (current == null) return;
    index[filePath] = current.copyWith(starred: !current.starred);
    await _writeIndex(index);
  }

  Future<void> renameSavedProject(String filePath, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final proj = await loadProjectFromFile(filePath);
    final updated = proj.copyWith(name: trimmed);
    await saveProject(updated, customFilePath: filePath);
  }

  Future<SavedProjectInfo?> duplicateSavedProject(String filePath) async {
    final proj = await loadProjectFromFile(filePath);
    final newId = 'proj_${DateTime.now().millisecondsSinceEpoch}';
    final copy = proj.copyWith(
      id: newId,
      name: '${proj.name} (نسخة)',
    );
    List<int>? thumbBytes;
    final srcThumb = File(p.setExtension(filePath, '.thumb.png'));
    if (await srcThumb.exists()) {
      thumbBytes = await srcThumb.readAsBytes();
    }
    return saveProject(copy, thumbnailPngBytes: thumbBytes);
  }

  Future<void> deleteSavedProject(String filePath) async {
    final file = File(filePath);
    if (await file.exists()) {
      await file.delete();
    }
    final thumb = File(p.setExtension(filePath, '.thumb.png'));
    if (await thumb.exists()) {
      await thumb.delete();
    }
    final index = await _readIndex();
    index.remove(filePath);
    await _writeIndex(index);
  }

  /// Opens the native Android picker to import an external `.paradox` file.
  Future<({ParadoxProject project, String path})?> pickAndLoadProject() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['paradox', 'json'],
    );
    if (picked.isEmpty) return null;
    final filePath = picked.first.path;
    if (filePath == null) return null;
    final project = await loadProjectFromFile(filePath);
    return (project: project, path: filePath);
  }

  static const MethodChannel _nativeAudioProbeChannel = MethodChannel(
    'com.paradox.studio/video_encoder',
  );

  /// Probes duration and waveform peaks for compressed audio formats (MP3/M4A/OGG/AAC/FLAC)
  /// via Android MediaMetadataRetriever + MediaCodec when available.
  Future<({double? durationSeconds, List<double>? peaks})?> probeAudioFile(
    String filePath, {
    int bucketCount = 72,
  }) async {
    try {
      final res = await _nativeAudioProbeChannel.invokeMapMethod<String, dynamic>(
        'probeAudioFile',
        {'filePath': filePath, 'bucketCount': bucketCount},
      );
      if (res == null) return null;
      final dur = (res['durationSeconds'] as num?)?.toDouble();
      final rawPeaks = res['peaks'] as List<dynamic>?;
      final peaks = rawPeaks
          ?.map((e) => ((e as num).toDouble()).clamp(0.05, 1.0))
          .toList();
      return (durationSeconds: dur, peaks: peaks);
    } catch (_) {
      return null;
    }
  }

  /// Imports an image file from Android tablet storage, copies it into
  /// `ParadoxMedia/`, and returns a ready [MediaAsset].
  Future<MediaAsset?> pickImageAsset() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.image,
    );
    if (picked.isEmpty) return null;
    final file = picked.first;
    final id = 'img_${DateTime.now().millisecondsSinceEpoch}';
    final name = p.basenameWithoutExtension(file.name);

    String? savedPath = file.path;
    final ext = p.extension(file.name).isNotEmpty
        ? p.extension(file.name).toLowerCase()
        : '.png';

    Uint8List? bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (_) {
      if (file.path != null) {
        final diskFile = File(file.path!);
        if (await diskFile.exists()) {
          bytes = await diskFile.readAsBytes();
        }
      }
    }
    if (bytes != null && bytes.isNotEmpty) {
      savedPath = await saveMediaBytes(
        assetId: id,
        bytes: bytes,
        extension: ext,
      );
    }
    if (savedPath == null) return null;

    return MediaAsset(
      id: id,
      name: name,
      type: MediaAssetType.image,
      filePath: savedPath,
      tags: const ['مستورد'],
    );
  }

  /// Imports an audio file from Android tablet storage, persists it into
  /// `ParadoxMedia/`, and extracts its real duration & waveform envelope.
  Future<MediaAsset?> pickAudioAsset() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.audio,
    );
    if (picked.isEmpty) return null;
    final file = picked.first;

    final id = 'aud_${DateTime.now().millisecondsSinceEpoch}';
    final name = p.basenameWithoutExtension(file.name);
    final ext = p.extension(file.name).isNotEmpty
        ? p.extension(file.name).toLowerCase()
        : '.wav';

    Uint8List? bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (_) {
      if (file.path != null) {
        final diskFile = File(file.path!);
        if (await diskFile.exists()) {
          bytes = await diskFile.readAsBytes();
        }
      }
    }
    if (bytes == null || bytes.isEmpty) return null;

    final savedPath = await saveMediaBytes(
      assetId: id,
      bytes: bytes,
      extension: ext,
    );

    final extracted = WavWaveformExtractor.extractFromBytes(
      bytes,
      bucketCount: 72,
      fallbackSeed: file.name,
    );

    var durationSec = extracted.durationSeconds;
    var peaks = extracted.peaks;
    if (durationSec == null) {
      final probed = await probeAudioFile(savedPath, bucketCount: 72);
      if (probed != null) {
        if (probed.durationSeconds != null && probed.durationSeconds! > 0.1) {
          durationSec = probed.durationSeconds;
        }
        if (probed.peaks != null && probed.peaks!.isNotEmpty) {
          peaks = probed.peaks!;
        }
      }
    }

    return MediaAsset(
      id: id,
      name: name,
      type: MediaAssetType.audio,
      filePath: savedPath,
      durationSeconds: durationSec ?? 5.0,
      waveformPeaks: peaks,
      tags: const ['صوت مستورد'],
    );
  }

  String _sanitizeFileName(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[^\w\u0600-\u06FF\-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    return cleaned.isEmpty ? 'paradox_scene' : cleaned;
  }
}
