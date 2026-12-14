import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../core/commands/command_engine.dart';
import '../core/engine/sample_assets_generator.dart';
import '../core/engine/wav_waveform_extractor.dart';
import '../core/models/media_asset.dart';
import 'asset_image_cache.dart';
import 'frame_exporter_service.dart';
import 'project_storage_service.dart';

class CloudUploadedMedia {
  const CloudUploadedMedia({
    required this.mediaId,
    required this.url,
    required this.mimeType,
    required this.sizeBytes,
    this.expiresAt,
  });

  final String mediaId;
  final String url;
  final String mimeType;
  final int sizeBytes;
  final String? expiresAt;
}

typedef CloudMediaUploader = Future<CloudUploadedMedia> Function(
  Uint8List bytes, {
  required String filename,
  required String mimeType,
});

class McpToolCallResult {
  const McpToolCallResult({
    required this.isError,
    required this.content,
  });

  final bool isError;
  final List<Map<String, dynamic>> content;
}

/// Handles multimodal MCP tools (`render_preview_frame`, `get_asset_preview`,
/// `get_asset_media_url`, `import_asset_from_url`) so Paradox and remote AI
/// agents can exchange images and audio without stuffing Base64 inside JSON.
class McpMediaHandler {
  McpMediaHandler({
    required this.commandEngine,
    required this.storageService,
    this.frameExporter,
    this.imageCache,
    this.currentTimeProvider,
    this.localBaseUrlProvider,
    this.httpClientFactory,
  });

  final CommandEngine commandEngine;
  final ProjectStorageService storageService;
  final FrameExporterService? frameExporter;
  final AssetImageCache? imageCache;
  final double Function()? currentTimeProvider;
  final String Function()? localBaseUrlProvider;
  final HttpClient Function()? httpClientFactory;

  static const Set<String> _supportedTools = {
    'render_preview_frame',
    'get_asset_preview',
    'get_asset_media_url',
    'import_asset_from_url',
  };

  static const int _maxDownloadBytes = 25 * 1024 * 1024;
  static const int _maxInlineAudioBytes = 1572864; // 1.5 MB

  bool handlesTool(String toolName) => _supportedTools.contains(toolName);

  Future<McpToolCallResult> executeTool(
    String toolName,
    Map<String, dynamic> args, {
    CloudMediaUploader? cloudUploader,
  }) async {
    switch (toolName) {
      case 'render_preview_frame':
        return _renderPreviewFrame(args, cloudUploader: cloudUploader);
      case 'get_asset_preview':
        return _getAssetPreview(args, cloudUploader: cloudUploader);
      case 'get_asset_media_url':
        return _getAssetMediaUrl(args, cloudUploader: cloudUploader);
      case 'import_asset_from_url':
        return _importAssetFromUrl(args);
      default:
        return McpToolCallResult(
          isError: true,
          content: [_text('أداة وسائط غير معروفة: $toolName')],
        );
    }
  }

  Future<McpToolCallResult> _renderPreviewFrame(
    Map<String, dynamic> args, {
    CloudMediaUploader? cloudUploader,
  }) async {
    final exporter = frameExporter;
    final cache = imageCache;
    if (exporter == null || cache == null) {
      return McpToolCallResult(
        isError: true,
        content: [_text('عارض الإطارات غير مهيأ في هذه البيئة.')],
      );
    }

    final time = (args['time'] as num?)?.toDouble() ??
        currentTimeProvider?.call() ??
        0.0;
    final scale = ((args['scale'] as num?)?.toDouble() ?? 0.5).clamp(0.15, 1.0);
    final uploadToCloud = (args['uploadToCloud'] as bool?) ?? false;
    final shotId = args['shotId'] as String?;
    var targetProject = commandEngine.project;
    if (shotId != null && shotId.isNotEmpty) {
      final shot = commandEngine.project.findShot(shotId);
      if (shot == null) {
        return McpToolCallResult(
          isError: true,
          content: [_text('اللقطة غير موجودة: $shotId')],
        );
      }
      targetProject = shot.toSubProject(commandEngine.project);
    }

    try {
      final rawList = await exporter.renderFramePngBytes(
        project: targetProject,
        timeSeconds: time,
        imageCache: cache,
        scale: scale,
      );
      final pngBytes = Uint8List.fromList(rawList);

      CloudUploadedMedia? uploaded;
      if (uploadToCloud && cloudUploader != null) {
        uploaded = await cloudUploader(
          pngBytes,
          filename: 'preview_${time.toStringAsFixed(2)}s.png',
          mimeType: 'image/png',
        );
      }

      final meta = {
        'ok': true,
        'projectId': commandEngine.project.id,
        'time': time,
        'scale': scale,
        'sizeBytes': pngBytes.length,
        'mimeType': 'image/png',
        if (uploaded != null) 'url': uploaded.url,
        if (uploaded?.expiresAt != null) 'expiresAt': uploaded!.expiresAt,
      };

      return McpToolCallResult(
        isError: false,
        content: [
          _text(_prettyJson(meta)),
          {
            'type': 'image',
            'data': base64Encode(pngBytes),
            'mimeType': 'image/png',
          },
        ],
      );
    } catch (e) {
      return McpToolCallResult(
        isError: true,
        content: [_text('تعذر تصيير إطار المعاينة: $e')],
      );
    }
  }

  Future<McpToolCallResult> _getAssetPreview(
    Map<String, dynamic> args, {
    CloudMediaUploader? cloudUploader,
  }) async {
    final assetId = args['assetId']?.toString();
    final asset =
        assetId == null ? null : commandEngine.project.findAsset(assetId);
    if (asset == null) {
      return McpToolCallResult(
        isError: true,
        content: [_text('عنصر الوسائط غير موجود: $assetId')],
      );
    }

    if (asset.type == MediaAssetType.audio) {
      final beatResult = commandEngine.execute(
        'analyze_audio_beats',
        {'assetId': asset.id},
        source: 'mcp',
        recordUndo: false,
      );
      CloudUploadedMedia? uploaded;
      if (cloudUploader != null) {
        try {
          final resolved = await resolveAssetBinary(asset);
          if (resolved != null) {
            uploaded = await cloudUploader(
              resolved.bytes,
              filename: resolved.filename,
              mimeType: resolved.mimeType,
            );
          }
        } catch (_) {}
      }

      final payload = {
        'ok': true,
        ...beatResult.data,
        if (uploaded != null) 'url': uploaded.url,
        if (uploaded?.expiresAt != null) 'expiresAt': uploaded!.expiresAt,
      };
      return McpToolCallResult(
        isError: false,
        content: [_text(_prettyJson(payload))],
      );
    }

    final maxSize = ((args['maxSize'] as num?)?.toInt() ?? 512).clamp(64, 1024);
    final resolved = await resolveAssetBinary(asset, renderMaxSize: maxSize);
    if (resolved == null) {
      return McpToolCallResult(
        isError: true,
        content: [_text('تعذر قراءة بيانات الصورة للعنصر ${asset.id}.')],
      );
    }

    var previewBytes = resolved.bytes;
    var previewMime = resolved.mimeType;
    if (asset.proceduralPreset == null) {
      final downscaled = await _tryDownscaleImageToPng(
        resolved.bytes,
        maxDimension: maxSize,
      );
      if (downscaled != null) {
        previewBytes = downscaled;
        previewMime = 'image/png';
      }
    }

    return McpToolCallResult(
      isError: false,
      content: [
        _text(
          _prettyJson({
            'ok': true,
            'assetId': asset.id,
            'name': asset.name,
            'mimeType': previewMime,
            'sizeBytes': previewBytes.length,
          }),
        ),
        {
          'type': 'image',
          'data': base64Encode(previewBytes),
          'mimeType': previewMime,
        },
      ],
    );
  }

  Future<McpToolCallResult> _getAssetMediaUrl(
    Map<String, dynamic> args, {
    CloudMediaUploader? cloudUploader,
  }) async {
    final assetId = args['assetId']?.toString();
    final asset =
        assetId == null ? null : commandEngine.project.findAsset(assetId);
    if (asset == null) {
      return McpToolCallResult(
        isError: true,
        content: [_text('عنصر الوسائط غير موجود: $assetId')],
      );
    }

    final resolved = await resolveAssetBinary(asset);
    if (resolved == null || resolved.bytes.isEmpty) {
      return McpToolCallResult(
        isError: true,
        content: [_text('تعذر العثور على الملف الثنائي للعنصر ${asset.id}.')],
      );
    }

    final includeInlineAudio = (args['includeInlineAudio'] as bool?) ?? false;
    final content = <Map<String, dynamic>>[];

    if (cloudUploader != null) {
      try {
        final uploaded = await cloudUploader(
          resolved.bytes,
          filename: resolved.filename,
          mimeType: resolved.mimeType,
        );
        content.add(
          _text(
            _prettyJson({
              'ok': true,
              'assetId': asset.id,
              'name': asset.name,
              'type': asset.type.key,
              'url': uploaded.url,
              'mimeType': uploaded.mimeType,
              'sizeBytes': uploaded.sizeBytes,
              if (uploaded.expiresAt != null) 'expiresAt': uploaded.expiresAt,
            }),
          ),
        );
      } catch (e) {
        return McpToolCallResult(
          isError: true,
          content: [_text('تعذر رفع الملف إلى الخادم السحابي: $e')],
        );
      }
    } else {
      final base = localBaseUrlProvider?.call();
      final localUrl = base == null
          ? null
          : '$base/api/v1/assets/${Uri.encodeComponent(asset.id)}';
      content.add(
        _text(
          _prettyJson({
            'ok': true,
            'assetId': asset.id,
            'name': asset.name,
            'type': asset.type.key,
            'url': ?localUrl,
            'mimeType': resolved.mimeType,
            'sizeBytes': resolved.bytes.length,
          }),
        ),
      );
    }

    if (includeInlineAudio &&
        asset.type == MediaAssetType.audio &&
        resolved.bytes.length <= _maxInlineAudioBytes) {
      content.add({
        'type': 'audio',
        'data': base64Encode(resolved.bytes),
        'mimeType': resolved.mimeType,
      });
    }

    return McpToolCallResult(isError: false, content: content);
  }

  Future<McpToolCallResult> _importAssetFromUrl(
    Map<String, dynamic> args,
  ) async {
    final rawUrl = args['url']?.toString().trim() ?? '';
    final name = args['name']?.toString().trim() ?? '';
    final uri = Uri.tryParse(rawUrl);

    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return McpToolCallResult(
        isError: true,
        content: [_text('الرابط غير صالح: يجب أن يبدأ بـ https:// أو http://')],
      );
    }
    if (name.isEmpty) {
      return McpToolCallResult(
        isError: true,
        content: [_text('اسم الوسائط (name) مطلوب.')],
      );
    }

    final client = httpClientFactory?.call() ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(uri);
      req.followRedirects = true;
      final res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return McpToolCallResult(
          isError: true,
          content: [_text('فشل تنزيل الوسائط (HTTP ${res.statusCode}).')],
        );
      }

      final builder = BytesBuilder(copy: false);
      await for (final chunk in res) {
        if (builder.length + chunk.length > _maxDownloadBytes) {
          return McpToolCallResult(
            isError: true,
            content: [_text('حجم الملف يتجاوز الحد المسموح (25 MB).')],
          );
        }
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) {
        return McpToolCallResult(
          isError: true,
          content: [_text('الملف الذي تم تنزيله فارغ.')],
        );
      }

      final headerMime = res.headers.contentType?.mimeType;
      final explicitType = args['type']?.toString().trim().toLowerCase();
      final mimeType = _resolveMimeType(
        headerMime: headerMime,
        url: rawUrl,
        bytes: bytes,
        explicitType: explicitType,
      );
      final assetType = explicitType == 'audio'
          ? MediaAssetType.audio
          : explicitType == 'image'
              ? MediaAssetType.image
              : (mimeType.startsWith('audio/')
                  ? MediaAssetType.audio
                  : MediaAssetType.image);

      var assetId = args['id']?.toString().trim();
      if (assetId == null || assetId.isEmpty) {
        assetId = 'asset_${DateTime.now().millisecondsSinceEpoch}';
      }
      if (commandEngine.project.findAsset(assetId) != null) {
        assetId = '${assetId}_${DateTime.now().microsecondsSinceEpoch % 10000}';
      }

      final ext = ProjectStorageService.inferExtension(
        mimeType: mimeType,
        url: rawUrl,
        type: assetType,
      );
      final localPath = await storageService.saveMediaBytes(
        assetId: assetId,
        bytes: bytes,
        extension: ext,
      );

      var width = 512;
      var height = 512;
      var durationSec = 0.0;
      var waveformPeaks = const <double>[];

      if (assetType == MediaAssetType.audio) {
        final extracted = WavWaveformExtractor.extractFromBytes(
          bytes,
          bucketCount: 72,
          fallbackSeed: name,
        );
        waveformPeaks = extracted.peaks;
        var resolvedDur = extracted.durationSeconds;
        if (resolvedDur == null) {
          final probed =
              await storageService.probeAudioFile(localPath, bucketCount: 72);
          if (probed != null) {
            if (probed.durationSeconds != null &&
                probed.durationSeconds! > 0.1) {
              resolvedDur = probed.durationSeconds;
            }
            if (probed.peaks != null && probed.peaks!.isNotEmpty) {
              waveformPeaks = probed.peaks!;
            }
          }
        }
        durationSec = resolvedDur ?? 5.0;
      } else {
        final dims = await _tryDecodeImageDimensions(bytes);
        if (dims != null) {
          width = dims.$1;
          height = dims.$2;
        }
      }

      final addAssetRes = commandEngine.execute(
        'add_asset',
        {
          'id': assetId,
          'name': name,
          'type': assetType.key,
          'filePath': localPath,
          'remoteUrl': rawUrl,
          'mimeType': mimeType,
          'sizeBytes': bytes.length,
          'width': width,
          'height': height,
          if (assetType == MediaAssetType.audio) 'durationSeconds': durationSec,
          if (waveformPeaks.isNotEmpty) 'waveformPeaks': waveformPeaks,
          'tags': const ['سحابي', 'AI'],
        },
        source: 'mcp',
      );
      if (!addAssetRes.ok) {
        return McpToolCallResult(
          isError: true,
          content: [_text(addAssetRes.message)],
        );
      }

      final createdAsset = commandEngine.project.findAsset(assetId);
      if (createdAsset != null && assetType == MediaAssetType.image) {
        imageCache?.ensureLoaded(createdAsset);
      }

      String? createdLayerId;
      String? createdClipId;
      String? usedTrackId;
      final addToScene = (args['addToScene'] as bool?) ?? false;

      if (addToScene) {
        final shotId = args['shotId'] as String?;
        final hasShotId = shotId != null && shotId.isNotEmpty;
        if (assetType == MediaAssetType.image) {
          final layerRes = commandEngine.execute(
            'add_layer',
            {
              if (hasShotId) 'shotId': shotId,
              'name': name,
              'assetId': assetId,
              'width': math.min(width.toDouble(), 720.0),
              'height': math.min(height.toDouble(), 720.0),
              if (args['x'] != null) 'x': args['x'],
              if (args['y'] != null) 'y': args['y'],
              if (args['z'] != null) 'z': args['z'],
              if (args['startTime'] != null) 'startTime': args['startTime'],
            },
            source: 'mcp',
          );
          if (layerRes.ok) {
            createdLayerId = layerRes.data['layerId'] as String?;
          }
        } else {
          final targetTracks = hasShotId
              ? (commandEngine.project.findShot(shotId)?.audioTracks ?? const [])
              : commandEngine.project.audioTracks;
          if (targetTracks.isEmpty) {
            final trRes = commandEngine.execute(
              'add_audio_track',
              {
                if (hasShotId) 'shotId': shotId,
                'name': 'مسار صوتي AI',
              },
              source: 'mcp',
            );
            usedTrackId = trRes.data['trackId'] as String?;
          } else {
            usedTrackId = targetTracks.first.id;
          }
          if (usedTrackId != null) {
            final clipRes = commandEngine.execute(
              'add_audio_clip',
              {
                if (hasShotId) 'shotId': shotId,
                'trackId': usedTrackId,
                'assetId': assetId,
                'name': name,
                'startTime': (args['startTime'] as num?)?.toDouble() ?? 0.0,
                'duration': durationSec > 0.2 ? durationSec : 4.0,
              },
              source: 'mcp',
            );
            if (clipRes.ok) {
              createdClipId = clipRes.data['clipId'] as String?;
            }
          }
        }
      }

      return McpToolCallResult(
        isError: false,
        content: [
          _text(
            _prettyJson({
              'ok': true,
              'stateVersion': commandEngine.stateVersion,
              'assetId': assetId,
              'name': name,
              'type': assetType.key,
              'filePath': localPath,
              'remoteUrl': rawUrl,
              'mimeType': mimeType,
              'sizeBytes': bytes.length,
              if (assetType == MediaAssetType.image) ...{
                'width': width,
                'height': height,
              },
              if (assetType == MediaAssetType.audio)
                'durationSeconds': durationSec,
              'layerId': ?createdLayerId,
              'trackId': ?usedTrackId,
              'clipId': ?createdClipId,
            }),
          ),
        ],
      );
    } catch (e) {
      return McpToolCallResult(
        isError: true,
        content: [_text('تعذر استيراد الوسائط من الرابط: $e')],
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Resolves raw binary bytes + MIME type + filename for an existing asset.
  Future<({Uint8List bytes, String mimeType, String filename})?>
      resolveAssetBinary(
    MediaAsset asset, {
    int? renderMaxSize,
  }) async {
    final embedded = asset.decodeEmbeddedBytes();
    if (embedded != null && embedded.isNotEmpty) {
      final mime = asset.mimeType ??
          (asset.type == MediaAssetType.audio ? 'audio/wav' : 'image/png');
      final ext = ProjectStorageService.inferExtension(
        mimeType: mime,
        url: asset.filePath,
        type: asset.type,
      );
      return (bytes: embedded, mimeType: mime, filename: '${asset.id}$ext');
    }

    if (asset.filePath != null && asset.filePath!.isNotEmpty) {
      final file = File(asset.filePath!);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        final mime = asset.mimeType ??
            _mimeFromPath(asset.filePath!, asset.type);
        final ext = ProjectStorageService.inferExtension(
          mimeType: mime,
          url: asset.filePath,
          type: asset.type,
        );
        return (bytes: bytes, mimeType: mime, filename: '${asset.id}$ext');
      }
    }

    if (asset.proceduralPreset != null) {
      if (asset.type == MediaAssetType.audio) {
        final wav = SampleAssetsGenerator.generateProceduralWav(
          asset.proceduralPreset!,
          durationSeconds:
              asset.durationSeconds > 0.5 ? asset.durationSeconds : 6.0,
        );
        return (
          bytes: wav,
          mimeType: 'audio/wav',
          filename: '${asset.id}.wav',
        );
      } else {
        final targetW =
            (renderMaxSize ?? asset.width).clamp(64, 1024);
        final targetH =
            (renderMaxSize ?? asset.height).clamp(64, 1024);
        final png = await _renderProceduralImagePng(
          asset.proceduralPreset!,
          width: targetW,
          height: targetH,
        );
        if (png != null) {
          return (
            bytes: png,
            mimeType: 'image/png',
            filename: '${asset.id}.png',
          );
        }
      }
    }

    return null;
  }

  Future<Uint8List?> _renderProceduralImagePng(
    String preset, {
    required int width,
    required int height,
  }) async {
    try {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(
        recorder,
        ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      );
      SampleAssetsGenerator.paintProceduralImage(
        canvas,
        ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        preset,
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(width, height);
      try {
        final bd = await image.toByteData(format: ui.ImageByteFormat.png);
        return bd?.buffer.asUint8List();
      } finally {
        image.dispose();
        picture.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _tryDownscaleImageToPng(
    Uint8List rawBytes, {
    required int maxDimension,
  }) async {
    try {
      final codec = await ui.instantiateImageCodec(
        rawBytes,
        targetWidth: maxDimension,
      );
      final frame = await codec.getNextFrame();
      try {
        final bd = await frame.image.toByteData(format: ui.ImageByteFormat.png);
        return bd?.buffer.asUint8List();
      } finally {
        frame.image.dispose();
        codec.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  Future<(int, int)?> _tryDecodeImageDimensions(Uint8List rawBytes) async {
    try {
      final codec = await ui.instantiateImageCodec(rawBytes);
      final frame = await codec.getNextFrame();
      final dims = (frame.image.width, frame.image.height);
      frame.image.dispose();
      codec.dispose();
      return dims;
    } catch (_) {
      return null;
    }
  }

  String _resolveMimeType({
    String? headerMime,
    required String url,
    required Uint8List bytes,
    String? explicitType,
  }) {
    if (headerMime != null &&
        headerMime.isNotEmpty &&
        headerMime != 'application/octet-stream') {
      return headerMime;
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x41 &&
        bytes[10] == 0x56 &&
        bytes[11] == 0x45) {
      return 'audio/wav';
    }
    final fallbackType =
        explicitType == 'audio' ? MediaAssetType.audio : MediaAssetType.image;
    final ext = ProjectStorageService.inferExtension(
      url: url,
      type: fallbackType,
    );
    return _mimeFromPath('file$ext', fallbackType);
  }

  String _mimeFromPath(String filePath, MediaAssetType type) {
    final lower = filePath.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.wav')) return 'audio/wav';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.m4a')) return 'audio/mp4';
    if (lower.endsWith('.ogg')) return 'audio/ogg';
    if (lower.endsWith('.flac')) return 'audio/flac';
    return type == MediaAssetType.audio ? 'audio/wav' : 'image/png';
  }

  Map<String, dynamic> _text(String text) => {
        'type': 'text',
        'text': text,
      };

  String _prettyJson(Map<String, dynamic> data) =>
      const JsonEncoder.withIndent('  ').convert(data);
}
