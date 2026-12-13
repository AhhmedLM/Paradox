import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/engine/audio_pcm_mixer.dart';
import '../core/engine/scene_evaluator.dart';
import '../core/models/paradox_project.dart';
import '../ui/viewport/scene_renderer.dart';
import 'asset_image_cache.dart';
import 'project_storage_service.dart';

enum VideoResolutionPreset {
  p480('480p', 854, 480),
  p720('720p HD', 1280, 720),
  p1080('1080p FHD', 1920, 1080),
  native('دقة المشروع', 0, 0);

  const VideoResolutionPreset(this.labelAr, this.width, this.height);
  final String labelAr;
  final int width;
  final int height;
}

enum VideoQualityPreset {
  economy('اقتصادية', 4_000_000),
  high('عالية', 8_000_000),
  pro('احترافية', 16_000_000),
  ultra('فائقة', 24_000_000);

  const VideoQualityPreset(this.labelAr, this.bitrateBps);
  final String labelAr;
  final int bitrateBps;
}

class VideoExportSettings {
  const VideoExportSettings({
    this.resolution = VideoResolutionPreset.p720,
    this.fps = 30,
    this.quality = VideoQualityPreset.high,
    this.includeAudio = true,
    this.saveToGallery = true,
    this.startSeconds,
    this.endSeconds,
  });

  final VideoResolutionPreset resolution;
  final int fps;
  final VideoQualityPreset quality;
  final bool includeAudio;
  final bool saveToGallery;
  final double? startSeconds;
  final double? endSeconds;

  ({int width, int height}) resolveDimensions(ParadoxProject project) {
    final rawW = resolution == VideoResolutionPreset.native
        ? project.stageWidth
        : resolution.width;
    final rawH = resolution == VideoResolutionPreset.native
        ? project.stageHeight
        : resolution.height;
    // H.264 requires even dimensions
    return (
      width: (rawW ~/ 2) * 2,
      height: (rawH ~/ 2) * 2,
    );
  }
}

class VideoExportResult {
  const VideoExportResult({
    required this.outputPath,
    required this.encodedFrames,
    required this.width,
    required this.height,
    required this.fps,
    required this.durationSeconds,
    required this.fileSizeBytes,
    this.galleryUri,
  });

  final String outputPath;
  final int encodedFrames;
  final int width;
  final int height;
  final int fps;
  final double durationSeconds;
  final int fileSizeBytes;
  final String? galleryUri;
}

/// Renders Paradox 2.5D animations directly to hardware-accelerated MP4
/// (H.264 video + AAC audio) via Android's native MediaCodec/MediaMuxer.
class VideoExporterService {
  VideoExporterService({required this.storageService});

  static const MethodChannel _channel = MethodChannel(
    'com.paradox.studio/video_encoder',
  );

  final ProjectStorageService storageService;

  Future<VideoExportResult> exportMp4Video({
    required ParadoxProject project,
    required AssetImageCache imageCache,
    required VideoExportSettings settings,
    void Function(int renderedFrames, int totalFrames, String phaseAr)?
        onProgress,
    bool Function()? isCancelled,
  }) async {
    for (final asset in project.assets) {
      if (asset.type.key == 'image' && asset.proceduralPreset == null) {
        await imageCache.loadNow(asset);
      }
    }

    final dims = settings.resolveDimensions(project);
    final startSec = (settings.startSeconds ?? 0.0).clamp(0.0, double.infinity);
    final autoEnd = project.effectiveDuration;
    final endSec = settings.endSeconds != null && settings.endSeconds! > startSec + 0.1
        ? settings.endSeconds!
        : (autoEnd > startSec + 0.1 ? autoEnd : startSec + 1.0);
    final exportDuration = endSec - startSec;
    final fps = settings.fps.clamp(12, 60);
    final totalFrames = (exportDuration * fps).ceil().clamp(1, 360000);

    final exportsDir = await storageService.getExportsDirectory();
    final safeName = project.name
        .trim()
        .replaceAll(RegExp(r'[^\w\u0600-\u06FF\-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final fileName = '${safeName.isEmpty ? 'paradox' : safeName}_$stamp.mp4';
    final outputPath = p.join(exportsDir.path, fileName);

    onProgress?.call(0, totalFrames, 'تهيئة محرك الفيديو...');

    await _channel.invokeMethod('startVideoEncoding', {
      'outputPath': outputPath,
      'width': dims.width,
      'height': dims.height,
      'fps': fps,
      'bitrate': settings.quality.bitrateBps,
    });

    File? tempPcmFile;
    try {
      for (var i = 0; i < totalFrames; i++) {
        if (isCancelled?.call() == true) {
          await _channel.invokeMethod('cancelVideoEncoding');
          throw Exception('تم إلغاء تصدير الفيديو.');
        }

        final t = startSec + i / fps;
        final rgbaBytes = await _renderFrameRawRgba(
          project: project,
          timeSeconds: t,
          imageCache: imageCache,
          width: dims.width,
          height: dims.height,
        );

        await _channel.invokeMethod('encodeVideoFrame', {
          'rgbaBytes': rgbaBytes,
          'frameIndex': i,
        });

        onProgress?.call(i + 1, totalFrames, 'ترميز الفيديو MP4...');
      }

      String? pcmPath;
      if (settings.includeAudio) {
        onProgress?.call(totalFrames, totalFrames, 'دمج مسارات الصوت...');
        final pcmBytes = await AudioPcmMixer.mixProjectAudio(
          project: project,
          startSeconds: startSec,
          endSeconds: endSec,
          sampleRate: AudioPcmMixer.defaultSampleRate,
        );
        if (pcmBytes != null && pcmBytes.isNotEmpty) {
          tempPcmFile = File(p.join(exportsDir.path, '.tmp_mix_$stamp.pcm'));
          await tempPcmFile.writeAsBytes(pcmBytes);
          pcmPath = tempPcmFile.path;
        }
      }

      onProgress?.call(totalFrames, totalFrames, 'حفظ ملف الفيديو النهائي...');

      final rawRes = await _channel.invokeMapMethod<String, dynamic>(
        'finishVideoEncoding',
        {
          'pcmAudioPath': pcmPath,
          'sampleRate': AudioPcmMixer.defaultSampleRate,
          'channels': 1,
          'saveToGallery': settings.saveToGallery,
          'galleryDisplayName': fileName,
        },
      );

      final finalPath = (rawRes?['outputPath'] as String?) ?? outputPath;
      final sizeBytes = (rawRes?['fileSizeBytes'] as num?)?.toInt() ?? 0;
      final encodedFrames =
          (rawRes?['encodedFrames'] as num?)?.toInt() ?? totalFrames;

      return VideoExportResult(
        outputPath: finalPath,
        encodedFrames: encodedFrames,
        width: dims.width,
        height: dims.height,
        fps: fps,
        durationSeconds: exportDuration,
        fileSizeBytes: sizeBytes,
        galleryUri: rawRes?['galleryUri'] as String?,
      );
    } catch (_) {
      try {
        await _channel.invokeMethod('cancelVideoEncoding');
      } catch (_) {}
      rethrow;
    } finally {
      if (tempPcmFile != null && await tempPcmFile.exists()) {
        await tempPcmFile.delete();
      }
    }
  }

  Future<Uint8List> _renderFrameRawRgba({
    required ParadoxProject project,
    required double timeSeconds,
    required AssetImageCache imageCache,
    required int width,
    required int height,
  }) async {
    final scene = SceneEvaluator.evaluate(project, timeSeconds);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    );
    canvas.scale(width / project.stageWidth, height / project.stageHeight);

    SceneRenderer.renderStage(
      canvas: canvas,
      stageSize: Size(
        project.stageWidth.toDouble(),
        project.stageHeight.toDouble(),
      ),
      project: project,
      scene: scene,
      imageCache: imageCache,
      drawDepthGrid: false,
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return byteData!.buffer.asUint8List();
    } finally {
      image.dispose();
      picture.dispose();
    }
  }
}
