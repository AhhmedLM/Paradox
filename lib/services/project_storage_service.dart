import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/engine/wav_waveform_extractor.dart';
import '../core/models/media_asset.dart';
import '../core/models/paradox_project.dart';

/// Metadata summary of a saved `.paradox` project file on tablet storage.
class SavedProjectInfo {
  const SavedProjectInfo({
    required this.filePath,
    required this.fileName,
    required this.modifiedAt,
    required this.sizeBytes,
  });

  final String filePath;
  final String fileName;
  final DateTime modifiedAt;
  final int sizeBytes;
}

/// Handles saving/loading `.paradox` JSON files and importing real images and
/// audio clips from Android tablet storage.
class ProjectStorageService {
  Future<Directory> getProjectsDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'ParadoxProjects'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> getExportsDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'ParadoxExports'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<String> saveProject(
    ParadoxProject project, {
    String? customFilePath,
  }) async {
    final String targetPath;
    if (customFilePath != null && customFilePath.isNotEmpty) {
      targetPath = customFilePath;
    } else {
      final dir = await getProjectsDirectory();
      final slug = _sanitizeFileName(project.name.isEmpty ? project.id : project.name);
      targetPath = p.join(dir.path, '$slug.paradox');
    }
    final file = File(targetPath);
    await file.parent.create(recursive: true);
    final jsonString = project.toPrettyJson(includeEmbeddedBytes: true);
    await file.writeAsString(jsonString, encoding: utf8);
    return file.path;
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
      final entries = await dir.list().toList();
      final result = <SavedProjectInfo>[];
      for (final entity in entries) {
        if (entity is File && entity.path.endsWith('.paradox')) {
          final stat = await entity.stat();
          result.add(
            SavedProjectInfo(
              filePath: entity.path,
              fileName: p.basename(entity.path),
              modifiedAt: stat.modified,
              sizeBytes: stat.size,
            ),
          );
        }
      }
      result.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      return result;
    } catch (_) {
      return const [];
    }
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

  /// Imports an image file from Android tablet storage and returns a ready
  /// [MediaAsset].
  Future<MediaAsset?> pickImageAsset() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.image,
    );
    if (picked.isEmpty) return null;
    final file = picked.first;
    if (file.path == null) return null;
    final id = 'img_${DateTime.now().millisecondsSinceEpoch}';
    final name = p.basenameWithoutExtension(file.name);
    return MediaAsset(
      id: id,
      name: name,
      type: MediaAssetType.image,
      filePath: file.path,
      tags: const ['مستورد'],
    );
  }

  /// Imports an audio file from Android tablet storage and extracts its
  /// waveform envelope for timeline display.
  Future<MediaAsset?> pickAudioAsset() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.audio,
    );
    if (picked.isEmpty) return null;
    final file = picked.first;
    if (file.path == null) return null;
    final diskFile = File(file.path!);
    final bytes = await diskFile.readAsBytes();
    final extracted = WavWaveformExtractor.extractFromBytes(
      bytes,
      bucketCount: 72,
      fallbackSeed: file.name,
    );
    final id = 'aud_${DateTime.now().millisecondsSinceEpoch}';
    final name = p.basenameWithoutExtension(file.name);
    return MediaAsset(
      id: id,
      name: name,
      type: MediaAssetType.audio,
      filePath: file.path,
      durationSeconds: extracted.durationSeconds ?? 5.0,
      waveformPeaks: extracted.peaks,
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
