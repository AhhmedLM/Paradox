import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/engine/sample_assets_generator.dart';
import '../core/engine/scene_evaluator.dart';
import '../core/models/paradox_project.dart';
import '../ui/viewport/scene_renderer.dart';
import 'asset_image_cache.dart';
import 'project_storage_service.dart';

class ExportBundleResult {
  const ExportBundleResult({
    required this.outputDirectory,
    required this.frameCount,
    required this.manifestPath,
    required this.width,
    required this.height,
    required this.fps,
  });

  final String outputDirectory;
  final int frameCount;
  final String manifestPath;
  final int width;
  final int height;
  final int fps;
}

/// Offscreen deterministic PNG frame sequence + self-contained export bundle
/// renderer using Flutter's [ui.PictureRecorder] and [SceneRenderer].
class FrameExporterService {
  FrameExporterService({required this.storageService});

  final ProjectStorageService storageService;

  /// Renders a single frame at [timeSeconds] to a PNG file and returns its path.
  Future<String> exportSingleFrame({
    required ParadoxProject project,
    required double timeSeconds,
    required AssetImageCache imageCache,
    double scale = 1.0,
    Directory? overrideDir,
  }) async {
    await _preloadAllImages(project, imageCache);
    final dir = overrideDir ?? await storageService.getExportsDirectory();
    final bytes = await renderFramePngBytes(
      project: project,
      timeSeconds: timeSeconds,
      imageCache: imageCache,
      scale: scale,
    );
    final ts = DateTime.now().millisecondsSinceEpoch;
    final file = File(p.join(dir.path, '${project.id}_frame_$ts.png'));
    await file.writeAsBytes(bytes);
    return file.path;
  }

  /// Exports the full animation as a PNG sequence (`frame_0001.png` ...),
  /// audio track WAVs, `.paradox` project copy, and `export_manifest.json`.
  Future<ExportBundleResult> exportFrameSequenceBundle({
    required ParadoxProject project,
    required AssetImageCache imageCache,
    int? overrideFps,
    double resolutionScale = 0.5,
    void Function(int renderedFrames, int totalFrames)? onProgress,
    bool Function()? isCancelled,
    Directory? overrideRootDir,
  }) async {
    await _preloadAllImages(project, imageCache);

    final fps = (overrideFps ?? project.fps).clamp(12, 60);
    final duration = project.effectiveDuration;
    final totalFrames = (duration * fps).ceil().clamp(1, 360000);
    final outW = (project.stageWidth * resolutionScale).round().clamp(160, 3840);
    final outH = (project.stageHeight * resolutionScale).round().clamp(90, 2160);

    final rootDir = overrideRootDir ?? await storageService.getExportsDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final bundleDir = Directory(p.join(rootDir.path, '${project.id}_bundle_$stamp'));
    final framesDir = Directory(p.join(bundleDir.path, 'frames'));
    final audioDir = Directory(p.join(bundleDir.path, 'audio'));
    await framesDir.create(recursive: true);
    await audioDir.create(recursive: true);

    var rendered = 0;
    const concurrency = 4;
    final pendingFrames = Queue<Future<void>>();
    var nextFrame = 0;

    Future<void> renderAndWriteFrame(int idx) async {
      final t = idx / fps;
      final pngBytes = await renderFramePngBytes(
        project: project,
        timeSeconds: t,
        imageCache: imageCache,
        scale: resolutionScale,
      );
      if (isCancelled?.call() == true) return;
      final frameName = 'frame_${(idx + 1).toString().padLeft(4, '0')}.png';
      await File(p.join(framesDir.path, frameName)).writeAsBytes(pngBytes);
      rendered++;
      onProgress?.call(rendered, totalFrames);
    }

    while (nextFrame < totalFrames) {
      if (isCancelled?.call() == true) break;
      while (pendingFrames.length >= concurrency) {
        await pendingFrames.removeFirst();
      }
      if (isCancelled?.call() == true) break;
      final idx = nextFrame++;
      pendingFrames.addLast(renderAndWriteFrame(idx));
    }
    if (pendingFrames.isNotEmpty) {
      await Future.wait(pendingFrames);
    }

    // Export procedural / embedded / disk audio assets alongside frames for muxing
    final exportedAudioAssets = <Map<String, dynamic>>[];
    for (final asset in project.assets) {
      if (asset.type.key != 'audio') continue;
      if (asset.proceduralPreset != null) {
        final wavBytes = SampleAssetsGenerator.generateProceduralWav(
          asset.proceduralPreset!,
          durationSeconds:
              asset.durationSeconds > 0.5 ? asset.durationSeconds : duration,
        );
        final outAudio = File(p.join(audioDir.path, '${asset.id}.wav'));
        await outAudio.writeAsBytes(wavBytes);
        exportedAudioAssets.add({
          'assetId': asset.id,
          'file': 'audio/${asset.id}.wav',
        });
      } else if (asset.filePath != null && asset.filePath!.isNotEmpty) {
        final srcFile = File(asset.filePath!);
        if (await srcFile.exists()) {
          final ext = p.extension(srcFile.path).isNotEmpty
              ? p.extension(srcFile.path)
              : '.wav';
          final destName = '${asset.id}$ext';
          await srcFile.copy(p.join(audioDir.path, destName));
          exportedAudioAssets.add({
            'assetId': asset.id,
            'file': 'audio/$destName',
            'sourceFile': asset.filePath,
          });
        } else {
          exportedAudioAssets.add({
            'assetId': asset.id,
            'sourceFile': asset.filePath,
          });
        }
      }
    }

    // Save project snapshot + export manifest
    await File(p.join(bundleDir.path, 'project.paradox'))
        .writeAsString(project.toPrettyJson(includeEmbeddedBytes: true));

    final manifest = {
      'schemaVersion': '1.0.0',
      'projectId': project.id,
      'projectName': project.name,
      'width': outW,
      'height': outH,
      'fps': fps,
      'durationSeconds': duration,
      'renderedFrames': rendered,
      'framesPattern': 'frames/frame_%04d.png',
      'audioAssets': exportedAudioAssets,
      'audioTracks': project.audioTracks.map((t) => t.toJson()).toList(),
      'ffmpegExampleCommand':
          'ffmpeg -framerate $fps -i frames/frame_%04d.png -c:v libx264 -pix_fmt yuv420p output.mp4',
    };
    final manifestFile = File(p.join(bundleDir.path, 'export_manifest.json'));
    await manifestFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(manifest),
    );

    return ExportBundleResult(
      outputDirectory: bundleDir.path,
      frameCount: rendered,
      manifestPath: manifestFile.path,
      width: outW,
      height: outH,
      fps: fps,
    );
  }

  /// Renders a single frame offscreen into PNG bytes.
  Future<List<int>> renderFramePngBytes({
    required ParadoxProject project,
    required double timeSeconds,
    required AssetImageCache imageCache,
    double scale = 1.0,
  }) async {
    final outW = (project.stageWidth * scale).round().clamp(160, 3840);
    final outH = (project.stageHeight * scale).round().clamp(90, 2160);
    final scene = SceneEvaluator.evaluate(project, timeSeconds);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
    );
    canvas.scale(
      outW / project.stageWidth,
      outH / project.stageHeight,
    );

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
    final image = await picture.toImage(outW, outH);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData!.buffer.asUint8List();
    } finally {
      image.dispose();
      picture.dispose();
    }
  }

  Future<void> _preloadAllImages(
    ParadoxProject project,
    AssetImageCache cache,
  ) async {
    for (final asset in project.assets) {
      if (asset.type.key == 'image' && asset.proceduralPreset == null) {
        await cache.loadNow(asset);
      }
    }
  }
}
