import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../core/models/media_asset.dart';

/// Asynchronous decoder & in-memory cache of [ui.Image]s for imported or
/// embedded image [MediaAsset]s.
class AssetImageCache {
  AssetImageCache({this.onImageReady});

  final void Function(String assetId)? onImageReady;

  final Map<String, ui.Image> _images = {};
  final Set<String> _loading = {};
  final Set<String> _failed = {};

  ui.Image? getImage(String assetId) => _images[assetId];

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
    _images.clear();
    _loading.clear();
    _failed.clear();
  }
}
