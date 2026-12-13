import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/engine/sample_assets_generator.dart';
import '../../core/engine/scene_evaluator.dart';
import '../../core/models/media_asset.dart';
import '../../core/models/paradox_project.dart';
import '../../services/asset_image_cache.dart';

/// Pure deterministic 2.5D scene renderer shared identically between the live
/// interactive Viewport and the offscreen PNG Frame Exporter.
class SceneRenderer {
  const SceneRenderer._();

  static void renderStage({
    required Canvas canvas,
    required Size stageSize,
    required ParadoxProject project,
    required EvaluatedScene scene,
    required AssetImageCache imageCache,
    bool drawDepthGrid = false,
  }) {
    final stageRect = Offset.zero & stageSize;

    // 1. Background fill
    canvas.save();
    canvas.clipRect(stageRect);
    canvas.drawRect(
      stageRect,
      Paint()..color = Color(project.backgroundColorValue),
    );

    if (drawDepthGrid) {
      _drawSubtle25DGrid(canvas, stageSize, scene);
    }

    // 2. Render each visible 2.5D layer in back-to-front painter's order
    for (final evalLayer in scene.layersBackToFront) {
      final layer = evalLayer.layer;
      final asset = project.findAsset(layer.assetId);

      final matrix = scene.camera.composeLayerCanvasMatrix(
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

    canvas.restore();
  }

  static void _drawLayerVisual({
    required Canvas canvas,
    required Rect rect,
    required MediaAsset? asset,
    required double opacity,
    required Color accentColor,
    required AssetImageCache imageCache,
  }) {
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
          ..filterQuality = FilterQuality.high
          ..color = Color.fromRGBO(255, 255, 255, opacity.clamp(0.0, 1.0));
        canvas.drawImageRect(decoded, src, rect, paint);
        return;
      }

      if (asset.proceduralPreset != null) {
        SampleAssetsGenerator.paintProceduralImage(
          canvas,
          rect,
          asset.proceduralPreset!,
          opacity: opacity,
        );
        return;
      }

      // Kick off async decoding for real disk/base64 image assets
      imageCache.ensureLoaded(asset);
    }

    // Graceful stylized placeholder while an image loads or if missing
    final fill = Paint()
      ..color = accentColor.withValues(alpha: 0.25 * opacity);
    final border = Paint()
      ..color = accentColor.withValues(alpha: 0.85 * opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(14));
    canvas.drawRRect(rrect, fill);
    canvas.drawRRect(rrect, border);
  }

  static void _drawSubtle25DGrid(
    Canvas canvas,
    Size stageSize,
    EvaluatedScene scene,
  ) {
    final gridPaint = Paint()
      ..color = const Color(0x16FFFFFF)
      ..strokeWidth = 1.0;

    final cx = stageSize.width * 0.5;
    final cy = stageSize.height * 0.5;

    // Subtle parallax center reticle responding to camera offset
    final parallaxX = cx - scene.camera.x * 0.25;
    final parallaxY = cy - scene.camera.y * 0.25;
    canvas.drawLine(
      Offset(parallaxX, 0),
      Offset(parallaxX, stageSize.height),
      gridPaint,
    );
    canvas.drawLine(
      Offset(0, parallaxY),
      Offset(stageSize.width, parallaxY),
      gridPaint,
    );
  }
}
