import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../core/engine/sample_assets_generator.dart';
import '../core/models/media_asset.dart';

/// Asynchronous decoder & in-memory cache of [ui.Image]s and pre-recorded
/// [ui.Picture]s for imported, embedded, and procedural image [MediaAsset]s.
///
/// Caching procedural presets as [ui.Picture] avoids recomputing gradients,
/// starfields, and boolean `ui.Path.combine` operations every frame at 60–120fps.
class AssetImageCache {
  AssetImageCache({this.onImageReady});

  final void Function(String assetId)? onImageReady;

  final Map<String, ui.Image> _images = {};
  final Map<String, ui.Picture> _proceduralPictures = {};
  final Set<String> _loading = {};
  final Set<String> _failed = {};

  static const double _proceduralCacheBaseSize = 512.0;

  ui.Image? getImage(String assetId) => _images[assetId];

  /// Returns a cached [ui.Picture] recorded in a normalized `512x512` space
  /// for the given procedural [preset], recording it lazily once.
  ui.Picture getProceduralPicture(String preset) {
    final existing = _proceduralPictures[preset];
    if (existing != null) return existing;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      const ui.Rect.fromLTWH(
        0,
        0,
        _proceduralCacheBaseSize,
        _proceduralCacheBaseSize,
      ),
    );
    SampleAssetsGenerator.paintProceduralImage(
      canvas,
      const ui.Rect.fromLTWH(
        0,
        0,
        _proceduralCacheBaseSize,
        _proceduralCacheBaseSize,
      ),
      preset,
      opacity: 1.0,
    );
    final pic = recorder.endRecording();
    _proceduralPictures[preset] = pic;
    return pic;
  }

  static double get proceduralCacheBaseSize => _proceduralCacheBaseSize;

  void ensureLoaded(MediaAsset asset) {
    if (asset.type != MediaAssetType.image) return;
    if (asset.proceduralPreset != null &&
        asset.filePath == null &&
        asset.embeddedBase64 == null) {
      return;
    }
    if (_images.containsKey(asset.id) ||
        _loading.contains(asset.id) ||
        _failed.contains(asset.id)) {
      return;
    }
    _loading.add(asset.id);
    _decodeAsset(asset);
  }

  Future<ui.Image?> loadNow(MediaAsset asset) async {
    if (_images.containsKey(asset.id)) return _images[asset.id];
    final bytes = await _readBytes(asset);
    if (bytes == null || bytes.isEmpty) return null;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      _images[asset.id] = frame.image;
      return frame.image;
    } catch (_) {
      _failed.add(asset.id);
      return null;
    }
  }

  Future<void> _decodeAsset(MediaAsset asset) async {
    try {
      final bytes = await _readBytes(asset);
      if (bytes == null || bytes.isEmpty) {
        _failed.add(asset.id);
        return;
      }
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      _images[asset.id] = frame.image;
      onImageReady?.call(asset.id);
    } catch (_) {
      _failed.add(asset.id);
    } finally {
      _loading.remove(asset.id);
    }
  }

  Future<Uint8List?> _readBytes(MediaAsset asset) async {
    final embedded = asset.decodeEmbeddedBytes();
    if (embedded != null) return embedded;
    final path = asset.filePath;
    if (path != null && path.isNotEmpty) {
      final f = File(path);
      if (await f.exists()) {
        return f.readAsBytes();
      }
    }
    return null;
  }

  void dispose() {
    for (final img in _images.values) {
      img.dispose();
    }
    for (final pic in _proceduralPictures.values) {
      pic.dispose();
    }
    _images.clear();
    _proceduralPictures.clear();
    _loading.clear();
    _failed.clear();
  }
}
