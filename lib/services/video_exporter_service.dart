import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/engine/audio_pcm_mixer.dart';
import '../core/engine/sample_assets_generator.dart';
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

class ExportProgress {
  const ExportProgress({
    this.doneFrames = 0,
    this.totalFrames = 0,
    this.phaseAr = '',
    this.framesPerSecond = 0.0,
    this.activeWorkers = 1,
  });

  final int doneFrames;
  final int totalFrames;
  final String phaseAr;
  final double framesPerSecond;
  final int activeWorkers;

  double get fraction =>
      totalFrames > 0 ? (doneFrames / totalFrames).clamp(0.0, 1.0) : 0.0;
}

class VideoExportSettings {
  const VideoExportSettings({
    this.resolution = VideoResolutionPreset.p720,
    this.fps = 30,
    this.quality = VideoQualityPreset.high,
    this.includeAudio = true,
    this.saveToGallery = true,
    this.parallelWorkers = 0,
    this.startSeconds,
    this.endSeconds,
  });

  final VideoResolutionPreset resolution;
  final int fps;
  final VideoQualityPreset quality;
  final bool includeAudio;
  final bool saveToGallery;

  /// `0` = automatic optimal worker concurrency based on output resolution.
  final int parallelWorkers;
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
      width: math.max(160, (rawW ~/ 2) * 2),
      height: math.max(90, (rawH ~/ 2) * 2),
    );
  }

  int resolveWorkerCount(int width, int height) {
    if (parallelWorkers > 0) {
      return parallelWorkers.clamp(1, 8);
    }
    final pixels = width * height;
    if (pixels <= 1280 * 720) return 6;
    if (pixels <= 1920 * 1080) return 4;
    return 3;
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
    this.audioIncluded = false,
    this.audioClipsCount = 0,
    this.audioWarning,
    this.elapsedSeconds = 0.0,
    this.averageFps = 0.0,
  });

  final String outputPath;
  final int encodedFrames;
  final int width;
  final int height;
  final int fps;
  final double durationSeconds;
  final int fileSizeBytes;
  final String? galleryUri;
  final bool audioIncluded;
  final int audioClipsCount;
  final String? audioWarning;
  final double elapsedSeconds;
  final double averageFps;
}

/// Renders Paradox 2.5D animations directly to hardware-accelerated MP4
/// (H.264 video + Stereo AAC-LC audio) using a concurrent multi-frame pipeline
/// over Flutter's binary messenger + Android MediaCodec/MediaMuxer.
class VideoExporterService {
  VideoExporterService({required this.storageService});

  static const MethodChannel _channel = MethodChannel(
    'com.paradox.studio/video_encoder',
  );
  static const String _frameStreamChannel =
      'com.paradox.studio/video_frame_stream';

  final ProjectStorageService storageService;

  Future<VideoExportResult> exportMp4Video({
    required ParadoxProject project,
    required AssetImageCache imageCache,
    required VideoExportSettings settings,
    void Function(int renderedFrames, int totalFrames, String phaseAr)?
        onProgress,
    void Function(ExportProgress progress)? onDetailedProgress,
    bool Function()? isCancelled,
  }) async {
    final stopwatch = Stopwatch()..start();

    for (final asset in project.assets) {
      if (asset.type.key == 'image' && asset.proceduralPreset == null) {
        await imageCache.loadNow(asset);
      }
    }

    final dims = settings.resolveDimensions(project);
    final workerCount = settings.resolveWorkerCount(dims.width, dims.height);
    final startSec = (settings.startSeconds ?? 0.0).clamp(0.0, double.infinity);
    final autoEnd = project.effectiveDuration;
    final endSec =
        settings.endSeconds != null && settings.endSeconds! > startSec + 0.1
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

    void emitProgress(
      int done,
      String phase, {
      double? overrideFps,
    }) {
      final elapsedSec = stopwatch.elapsedMilliseconds / 1000.0;
      final rate = overrideFps ??
          (elapsedSec > 0.15 && done > 0 ? done / elapsedSec : 0.0);
      onProgress?.call(done, totalFrames, phase);
      onDetailedProgress?.call(
        ExportProgress(
          doneFrames: done,
          totalFrames: totalFrames,
          phaseAr: phase,
          framesPerSecond: rate,
          activeWorkers: workerCount,
        ),
      );
    }

    emitProgress(0, 'تهيئة محرك التصدير المتعدد...');

    final tempAudioFiles = <File>[];
    final activeAudioClips = settings.includeAudio
        ? AudioPcmMixer.collectActiveAudioClips(
            project,
            startSeconds: startSec,
            endSeconds: endSec,
          )
        : const <ActiveAudioClipRef>[];

    final nativeAudioClipSpecs = <Map<String, dynamic>>[];
    final cachedTempAssetPaths = <String, String>{};

    if (settings.includeAudio && activeAudioClips.isNotEmpty) {
      for (final item in activeAudioClips) {
        final asset = item.asset;
        var resolvedPath = cachedTempAssetPaths[asset.id];

        if (resolvedPath == null &&
            asset.filePath != null &&
            asset.filePath!.isNotEmpty) {
          if (asset.filePath!.startsWith('content://') ||
              await File(asset.filePath!).exists()) {
            resolvedPath = asset.filePath!;
          }
        }

        if (resolvedPath == null && asset.embeddedBase64 != null) {
          final embeddedBytes = asset.decodeEmbeddedBytes();
          if (embeddedBytes != null && embeddedBytes.isNotEmpty) {
            final ext = ProjectStorageService.inferExtension(
              mimeType: asset.mimeType,
              url: asset.filePath,
              type: asset.type,
            );
            final tmpFile = File(
              p.join(exportsDir.path, '.tmp_emb_${stamp}_${asset.id}$ext'),
            );
            await tmpFile.writeAsBytes(embeddedBytes);
            tempAudioFiles.add(tmpFile);
            resolvedPath = tmpFile.path;
            cachedTempAssetPaths[asset.id] = resolvedPath;
          }
        }

        if (resolvedPath == null && asset.proceduralPreset != null) {
          final neededDur = math.max(
            item.clip.trimStart + item.clip.duration + 0.5,
            asset.durationSeconds,
          );
          final wavBytes = SampleAssetsGenerator.generateProceduralWav(
            asset.proceduralPreset!,
            durationSeconds: neededDur,
          );
          final tmpFile = File(
            p.join(exportsDir.path, '.tmp_proc_${stamp}_${asset.id}.wav'),
          );
          await tmpFile.writeAsBytes(wavBytes);
          tempAudioFiles.add(tmpFile);
          resolvedPath = tmpFile.path;
          cachedTempAssetPaths[asset.id] = resolvedPath;
        }

        if (resolvedPath != null) {
          nativeAudioClipSpecs.add({
            'path': resolvedPath,
            'startTime': item.clip.startTime,
            'duration': item.clip.duration,
            'trimStart': item.clip.trimStart,
            'volume': item.combinedVolume,
            'fadeIn': item.clip.fadeIn,
            'fadeOut': item.clip.fadeOut,
          });
        }
      }
    }

    final startRes = await _channel.invokeMapMethod<String, dynamic>(
      'startVideoEncoding',
      {
        'outputPath': outputPath,
        'width': dims.width,
        'height': dims.height,
        'fps': fps,
        'bitrate': settings.quality.bitrateBps,
        'poolSize': math.max(6, workerCount + 2).clamp(6, 10),
        'includeAudio': settings.includeAudio && nativeAudioClipSpecs.isNotEmpty,
        'rangeStart': startSec,
        'rangeEnd': endSec,
        'audioClips': nativeAudioClipSpecs,
      },
    );

    final parallelAudioStarted = startRes?['parallelAudioStarted'] == true;
    var useBinaryStream = startRes?['binaryStreamSupported'] != false;

    File? tempPcmFile;
    final inFlightRenders = <int, Future<ByteData>>{};
    final pendingSubmits = Queue<Future<void>>();

    try {
      var nextToQueue = 0;
      var nextToSubmit = 0;
      var completedFrames = 0;
      Object? submitError;
      StackTrace? submitStack;
      var lastProgressMs = 0;

      void queueMoreRenders() {
        while (nextToQueue < totalFrames &&
            inFlightRenders.length < workerCount) {
          final idx = nextToQueue++;
          final t = startSec + idx / fps;
          inFlightRenders[idx] = _renderFrameRawRgba(
            project: project,
            timeSeconds: t,
            imageCache: imageCache,
            width: dims.width,
            height: dims.height,
          );
        }
      }

      Future<void> submitFrameBytes(int frameIdx, ByteData rgbaData) async {
        if (useBinaryStream) {
          final ack = await ServicesBinding.instance.defaultBinaryMessenger.send(
            _frameStreamChannel,
            rgbaData,
          );
          if (ack == null) {
            // Binary handler unavailable (e.g. unit test mock) -> MethodChannel fallback
            useBinaryStream = false;
            final bytes = rgbaData.buffer.asUint8List(
              rgbaData.offsetInBytes,
              rgbaData.lengthInBytes,
            );
            await _channel.invokeMethod('encodeVideoFrame', {
              'rgbaBytes': bytes,
              'frameIndex': frameIdx,
            });
          } else if (ack.lengthInBytes < 1 || ack.getUint8(0) != 1) {
            var detail = '';
            if (ack.lengthInBytes > 1) {
              final errBytes = ack.buffer.asUint8List(
                ack.offsetInBytes + 1,
                ack.lengthInBytes - 1,
              );
              detail = utf8.decode(errBytes, allowMalformed: true).trim();
            } else if (ack.lengthInBytes == 0) {
              detail = 'استجابة فارغة من المشفّر';
            }
            throw Exception(
              detail.isEmpty
                  ? 'تعذر ترميز الإطار رقم ${frameIdx + 1}.'
                  : 'تعذر ترميز الإطار رقم ${frameIdx + 1}: $detail',
            );
          }
        } else {
          final bytes = rgbaData.buffer.asUint8List(
            rgbaData.offsetInBytes,
            rgbaData.lengthInBytes,
          );
          await _channel.invokeMethod('encodeVideoFrame', {
            'rgbaBytes': bytes,
            'frameIndex': frameIdx,
          });
        }

        completedFrames++;
        final nowMs = stopwatch.elapsedMilliseconds;
        if (completedFrames == totalFrames || nowMs - lastProgressMs >= 65) {
          lastProgressMs = nowMs;
          emitProgress(
            completedFrames,
            'تصدير متعدد ($workerCount×) • MP4...',
          );
        }
      }

      const maxSubmitInFlight = 4;
      queueMoreRenders();

      while (nextToSubmit < totalFrames) {
        if (submitError != null) {
          Error.throwWithStackTrace(submitError!, submitStack!);
        }
        if (isCancelled?.call() == true) {
          await _channel.invokeMethod('cancelVideoEncoding');
          throw Exception('تم إلغاء تصدير الفيديو.');
        }

        final renderFuture = inFlightRenders.remove(nextToSubmit)!;
        final rgbaData = await renderFuture;
        // Immediately queue the next frame while submitting this one
        queueMoreRenders();

        if (isCancelled?.call() == true) {
          await _channel.invokeMethod('cancelVideoEncoding');
          throw Exception('تم إلغاء تصدير الفيديو.');
        }

        while (pendingSubmits.length >= maxSubmitInFlight) {
          await pendingSubmits.removeFirst();
          if (submitError != null) {
            Error.throwWithStackTrace(submitError!, submitStack!);
          }
        }

        final frameIdx = nextToSubmit++;
        pendingSubmits.addLast(
          submitFrameBytes(frameIdx, rgbaData).catchError(
            (Object err, StackTrace st) {
              submitError ??= err;
              submitStack ??= st;
            },
          ),
        );
      }

      if (pendingSubmits.isNotEmpty) {
        await Future.wait(pendingSubmits);
      }
      if (submitError != null) {
        Error.throwWithStackTrace(submitError!, submitStack!);
      }

      String? pcmPath;
      if (settings.includeAudio && !parallelAudioStarted) {
        emitProgress(totalFrames, 'دمج مسارات الصوت...');
        final pcmBytes = await AudioPcmMixer.mixProjectAudio(
          project: project,
          startSeconds: startSec,
          endSeconds: endSec,
          sampleRate: AudioPcmMixer.defaultSampleRate,
          channels: 2,
        );
        if (pcmBytes != null && pcmBytes.isNotEmpty) {
          tempPcmFile = File(p.join(exportsDir.path, '.tmp_mix_$stamp.pcm'));
          await tempPcmFile.writeAsBytes(pcmBytes);
          pcmPath = tempPcmFile.path;
        }
      }

      emitProgress(totalFrames, 'حفظ ودمج الفيديو والصوت...');

      final rawRes = await _channel.invokeMapMethod<String, dynamic>(
        'finishVideoEncoding',
        {
          'pcmAudioPath': pcmPath,
          'sampleRate': AudioPcmMixer.defaultSampleRate,
          'channels': 2,
          'saveToGallery': settings.saveToGallery,
          'galleryDisplayName': fileName,
        },
      );

      stopwatch.stop();
      final elapsedSec =
          math.max(0.01, stopwatch.elapsedMilliseconds / 1000.0);
      final finalPath = (rawRes?['outputPath'] as String?) ?? outputPath;
      final sizeBytes = (rawRes?['fileSizeBytes'] as num?)?.toInt() ?? 0;
      final encodedFrames =
          (rawRes?['encodedFrames'] as num?)?.toInt() ?? totalFrames;
      final audioIncluded = (rawRes?['audioIncluded'] as bool?) ??
          (pcmPath != null || parallelAudioStarted);
      final audioClipsCount =
          (rawRes?['audioClipsCount'] as num?)?.toInt() ??
              (audioIncluded ? nativeAudioClipSpecs.length : 0);
      final audioWarning = rawRes?['audioError'] as String?;

      return VideoExportResult(
        outputPath: finalPath,
        encodedFrames: encodedFrames,
        width: dims.width,
        height: dims.height,
        fps: fps,
        durationSeconds: exportDuration,
        fileSizeBytes: sizeBytes,
        galleryUri: rawRes?['galleryUri'] as String?,
        audioIncluded: audioIncluded,
        audioClipsCount: audioClipsCount,
        audioWarning: audioWarning,
        elapsedSeconds: elapsedSec,
        averageFps: encodedFrames / elapsedSec,
      );
    } catch (_) {
      for (final f in inFlightRenders.values) {
        unawaited(f.then<void>((_) {}, onError: (_, _) {}));
      }
      if (pendingSubmits.isNotEmpty) {
        unawaited(Future.wait(pendingSubmits).catchError((_) => <void>[]));
      }
      try {
        await _channel.invokeMethod('cancelVideoEncoding');
      } catch (_) {}
      rethrow;
    } finally {
      if (tempPcmFile != null && await tempPcmFile.exists()) {
        await tempPcmFile.delete();
      }
      for (final tmp in tempAudioFiles) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
      }
    }
  }

  Future<ByteData> _renderFrameRawRgba({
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
      if (byteData == null) {
        throw StateError('Failed to extract RGBA ByteData from rendered frame');
      }
      return byteData;
    } finally {
      image.dispose();
      picture.dispose();
    }
  }
}
