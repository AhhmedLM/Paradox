import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradox/main.dart';
import 'package:paradox/services/asset_image_cache.dart';
import 'package:paradox/services/frame_exporter_service.dart';
import 'package:paradox/services/project_storage_service.dart';
import 'package:paradox/state/studio_controller.dart';
import 'package:paradox/state/stylus_controller.dart';

void main() {
  testWidgets(
    'Paradox RTL Landscape Tablet layout places all 5 regions accurately with zero overflow',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = StudioController(
        autoStartAiServer: false,
        enableAudioPlayback: false,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(ParadoxApp(controller: controller));
      await tester.pumpAndSettle();

      final viewportRect =
          tester.getRect(find.byKey(const Key('paradox_viewport_panel')));
      final mediaRect =
          tester.getRect(find.byKey(const Key('paradox_media_browser')));
      final customRect =
          tester.getRect(find.byKey(const Key('paradox_custom_panel')));
      final timelineRect =
          tester.getRect(find.byKey(const Key('paradox_timeline_panel')));
      final bottomBarRect =
          tester.getRect(find.byKey(const Key('paradox_bottom_bar')));

      // 1. Viewport is Top-Right; Media Browser is Top-Left
      expect(viewportRect.left, greaterThanOrEqualTo(mediaRect.right));
      expect(viewportRect.top, lessThan(timelineRect.top));

      // 2. Custom «مخصص» area is Bottom-Left under Media Browser
      expect(customRect.top, greaterThan(mediaRect.bottom));
      expect(customRect.right, lessThanOrEqualTo(viewportRect.left));

      // 3. Timeline is Bottom-Right under Viewport
      expect(timelineRect.top, greaterThan(viewportRect.bottom));
      expect(timelineRect.left, greaterThanOrEqualTo(customRect.right));

      // 4. Bottom control bar spans full width at the very bottom under Timeline
      expect(bottomBarRect.top, greaterThanOrEqualTo(timelineRect.bottom - 1));
      expect(bottomBarRect.width, closeTo(1280, 2));

      // Verify switching all 4 contextual tabs in «مخصص» works smoothly
      for (final tab in CustomPanelTab.values) {
        controller.setCustomTab(tab);
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
    },
  );

  test('StylusController smart palm rejection blocks wide palm contacts while accepting S-Pen', () {
    final stylus = StylusController();
    addTearDown(stylus.dispose);

    const stylusDown = PointerDownEvent(
      kind: PointerDeviceKind.stylus,
      position: Offset(200, 200),
      pressure: 0.6,
    );
    expect(stylus.shouldAcceptCanvasPointer(stylusDown), isTrue);

    // Immediately following large palm touch should be rejected in Smart mode
    const palmTouch = PointerDownEvent(
      kind: PointerDeviceKind.touch,
      position: Offset(260, 260),
      radiusMajor: 42.0,
    );
    expect(stylus.shouldAcceptCanvasPointer(palmTouch), isFalse);
    expect(stylus.palmRejectedCount, 1);

    // Stylus-only mode blocks any single touch
    stylus.setPalmRejectionMode(PalmRejectionMode.stylusOnly);
    const fingerTouch = PointerDownEvent(
      kind: PointerDeviceKind.touch,
      position: Offset(100, 100),
      radiusMajor: 8.0,
    );
    expect(stylus.shouldAcceptCanvasPointer(fingerTouch), isFalse);
  });

  testWidgets('Offscreen FrameExporterService renders valid PNG frame bytes', (tester) async {
    final controller = StudioController(
      autoStartAiServer: false,
      enableAudioPlayback: false,
    );
    addTearDown(controller.dispose);

    final exporter = FrameExporterService(
      storageService: ProjectStorageService(),
    );
    final cache = AssetImageCache();
    addTearDown(cache.dispose);

    final bytes = await tester.runAsync(
      () => exporter.renderFramePngBytes(
        project: controller.project,
        timeSeconds: 1.5,
        imageCache: cache,
        scale: 0.25,
      ),
    );

    expect(bytes, isNotNull);
    expect(bytes!.length, greaterThan(200));
    // Standard PNG magic header: 0x89 'P' 'N' 'G'
    expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
  });
}
