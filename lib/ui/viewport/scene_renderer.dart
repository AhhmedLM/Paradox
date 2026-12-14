import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/engine/scene_evaluator.dart';
import '../../core/math/transform_25d.dart';
import '../../core/models/media_asset.dart';
import '../../core/models/paradox_project.dart';
import '../../services/asset_image_cache.dart';

/// Pure deterministic, high-FPS 2.5D scene renderer shared identically between
/// the live interactive Viewport, Home Screen thumbnails, and PNG Frame Exporter.
class SceneRenderer {
  const SceneRenderer._();

  static final Paint _bgPaint = Paint();
  static final Paint _gridPaint = Paint()
    ..color = const Color(0x14FFFFFF)
    ..strokeWidth = 1.0;

  static void renderStage({
    required Canvas canvas,
    required Size stageSize,
    required ParadoxProject project,
    required EvaluatedScene scene,
    required AssetImageCache imageCache,
    bool drawDepthGrid = false,
  }) {
    final stageRect = Offset.zero & stageSize;

    // 1. Background fill (respecting active Shot background override if any)
    canvas.save();
    canvas.clipRect(stageRect);
    _bgPaint.color = Color(
      scene.backgroundColorOverride ?? project.backgroundColorValue,
    );
    canvas.drawRect(stageRect, _bgPaint);

    if (drawDepthGrid) {
      final gridScene = scene.activeShots.isNotEmpty
          ? scene.activeShots.last.scene
          : scene;
      _drawSubtle25DGrid(canvas, stageSize, gridScene);
    }

    // 2. Render active nested shots (each with its own internal 2.5D camera & layers)
    for (final evalShot in scene.activeShots) {
      _renderLayerList(
        canvas: canvas,
        stageSize: stageSize,
        project: project,
        camera: evalShot.scene.camera,
        layers: evalShot.scene.layersBackToFront,
        imageCache: imageCache,
      );
    }

    // 3. Render master 2.5D overlay layers (if any) back-to-front
    _renderLayerList(
      canvas: canvas,
      stageSize: stageSize,
      project: project,
      camera: scene.camera,
      layers: scene.layersBackToFront,
      imageCache: imageCache,
    );

    canvas.restore();
  }

  static void _renderLayerList({
    required Canvas canvas,
    required Size stageSize,
    required ParadoxProject project,
    required EvaluatedCamera25D camera,
    required List<EvaluatedLayer> layers,
    required AssetImageCache imageCache,
  }) {
    for (var i = 0; i < layers.length; i++) {
      final evalLayer = layers[i];
      final layer = evalLayer.layer;
      final asset = project.findAsset(layer.assetId);

      final matrix = camera.composeLayerCanvasMatrix(
        worldMatrix: evalLayer.worldMatrix,
        stageWidth: stageSize.width,
        stageHeight: stageSize.height,
      );

      final pivotX = layer.width * evalLayer.localTransform.pivotX;
      final pivotY = layer.height * evalLayer.localTransform.pivotY;
      final localRect = Rect.fromLTWH(
        -pivotX,
        -pivotY,
        layer.width,
        layer.height,
      );

      canvas.save();
      canvas.transform(matrix.storage);

      _drawLayerVisual(
        canvas: canvas,
        rect: localRect,
        asset: asset,
        opacity: evalLayer.effectiveOpacity,
        accentColor: Color(layer.accentColorValue),
        imageCache: imageCache,
      );

      canvas.restore();
    }
  }

  static void _drawLayerVisual({
    required Canvas canvas,
    required Rect rect,
    required MediaAsset? asset,
    required double opacity,
    required Color accentColor,
    required AssetImageCache imageCache,
  }) {
    final clampedOpacity = opacity.clamp(0.0, 1.0);
    if (asset != null) {
      final ui.Image? decoded = imageCache.getImage(asset.id);
      if (decoded != null) {
        final src = Rect.fromLTWH(
          0,
          0,
          decoded.width.toDouble(),
          decoded.height.toDouble(),
        );
        final paint = Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(255, 255, 255, clampedOpacity);
        canvas.drawImageRect(decoded, src, rect, paint);
        return;
      }

      if (asset.proceduralPreset != null) {
        // Draw pre-recorded ui.Picture scaled into localRect (orders of
        // magnitude faster than rebuilding paths & gradients each frame).
        final pic = imageCache.getProceduralPicture(asset.proceduralPreset!);
        final base = AssetImageCache.proceduralCacheBaseSize;
        final needsLayer = clampedOpacity < 0.995;
        if (needsLayer) {
          canvas.saveLayer(
            rect,
            Paint()..color = Color.fromRGBO(255, 255, 255, clampedOpacity),
          );
        } else {
          canvas.save();
        }
        canvas.translate(rect.left, rect.top);
        canvas.scale(rect.width / base, rect.height / base);
        canvas.drawPicture(pic);
        canvas.restore();
        return;
      }

      // Kick off async decoding for real disk/base64 image assets
      imageCache.ensureLoaded(asset);

      // Subtle placeholder only while an imported disk image is decoding
      final fill = Paint()
        ..color = accentColor.withValues(alpha: 0.14 * clampedOpacity);
      final border = Paint()
        ..color = const Color(0xFF525252).withValues(alpha: clampedOpacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(10));
      canvas.drawRRect(rrect, fill);
      canvas.drawRRect(rrect, border);
    }
  }

  static void _drawSubtle25DGrid(
    Canvas canvas,
    Size stageSize,
    EvaluatedScene scene,
  ) {
    final cx = stageSize.width * 0.5;
    final cy = stageSize.height * 0.5;
    final parallaxX = cx - scene.camera.x * 0.25;
    final parallaxY = cy - scene.camera.y * 0.25;

    canvas.drawLine(
      Offset(parallaxX, 0),
      Offset(parallaxX, stageSize.height),
      _gridPaint,
    );
    canvas.drawLine(
      Offset(0, parallaxY),
      Offset(stageSize.width, parallaxY),
      _gridPaint,
    );
  }
}
