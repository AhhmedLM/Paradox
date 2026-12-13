import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paradox/core/models/paradox_project.dart';
import 'package:paradox/main.dart';
import 'package:paradox/services/asset_image_cache.dart';
import 'package:paradox/services/frame_exporter_service.dart';
import 'package:paradox/services/project_storage_service.dart';
import 'package:paradox/state/studio_controller.dart';
import 'package:paradox/state/stylus_controller.dart';

void main() {
  testWidgets(
    'Home Screen gallery renders cleanly in RTL and navigates to Studio Editor and back',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('paradox_home_test_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final controller = StudioController(
        storageService: ProjectStorageService(overrideBaseDirectory: tempDir),
        autoStartAiServer: false,
        enableAudioPlayback: false,
        autoSaveEnabled: false,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(ParadoxApp(controller: controller));
      await tester.pump(const Duration(milliseconds: 250));

      // Home screen renders with FAB
      expect(find.byKey(const Key('paradox_home_screen')), findsOneWidget);
      expect(find.byKey(const Key('home_new_project_fab')), findsOneWidget);

      // Open active project via rail icon -> switches to Studio Editor
      await tester.tap(find.byIcon(Icons.play_circle_outline_rounded));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('paradox_viewport_panel')), findsOneWidget);
      expect(find.byKey(const Key('studio_save_button')), findsOneWidget);
      expect(find.byKey(const Key('studio_back_home_button')), findsOneWidget);

      // Save and tap back to Home -> returns to Home Screen cleanly
      await tester.runAsync(
        () => controller.saveCurrentProject(generateThumbnail: false),
      );
      await tester.tap(find.byKey(const Key('studio_back_home_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('paradox_home_screen')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Paradox Studio RTL Landscape Tablet layout places all 5 regions accurately with zero overflow',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('paradox_studio_test_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final controller = StudioController(
        storageService: ProjectStorageService(overrideBaseDirectory: tempDir),
        autoStartAiServer: false,
        enableAudioPlayback: false,
        autoSaveEnabled: false,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        ParadoxApp(controller: controller, startInEditor: true),
      );
      await tester.pump(const Duration(milliseconds: 250));

      final topBarRect =
          tester.getRect(find.byKey(const Key('paradox_top_bar')));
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

      // Top bar spans full width above Viewport and Media Browser
      expect(topBarRect.width, closeTo(1280, 2));
      expect(viewportRect.top, greaterThanOrEqualTo(topBarRect.bottom - 1));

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

      // Performance optimization check: seeking playhead updates playheadNotifier
      // and canvasRepaintNotifier WITHOUT notifying full-screen StudioController!
      var fullRebuilds = 0;
      void listener() => fullRebuilds++;
      controller.addListener(listener);
      controller.seek(2.5);
      controller.seek(3.2);
      controller.removeListener(listener);
      expect(fullRebuilds, 0);
      expect(controller.playheadNotifier.value, closeTo(3.2, 1e-4));

      // Verify switching all 4 contextual tabs in «مخصص» works cleanly
      for (final tab in CustomPanelTab.values) {
        controller.setCustomTab(tab);
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
    },
  );

  test('ProjectStorageService persists projects, index metadata, star, rename, duplicate, and delete', () async {
    final tempDir = await Directory.systemTemp.createTemp('paradox_storage_test_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    final storage = ProjectStorageService(overrideBaseDirectory: tempDir);
    final demo = ParadoxProject.createDemoProject();

    final saved = await storage.saveProject(demo);
    expect(File(saved.filePath).existsSync(), isTrue);
    expect(saved.name, demo.name);
    expect(saved.layerCount, demo.layers.length);

    await storage.toggleStar(saved.filePath);
    await storage.renameSavedProject(saved.filePath, 'مشروع معدل');

    var list = await storage.listSavedProjects();
    expect(list.length, 1);
    expect(list.first.starred, isTrue);
    expect(list.first.name, 'مشروع معدل');

    final dup = await storage.duplicateSavedProject(saved.filePath);
    expect(dup, isNotNull);
    list = await storage.listSavedProjects();
    expect(list.length, 2);

    await storage.deleteSavedProject(dup!.filePath);
    list = await storage.listSavedProjects();
    expect(list.length, 1);
  });

  test('StylusController smart palm rejection blocks wide palm contacts while accepting S-Pen', () {
    final stylus = StylusController();
    addTearDown(stylus.dispose);

    const stylusDown = PointerDownEvent(
      kind: PointerDeviceKind.stylus,
      position: Offset(200, 200),
      pressure: 0.6,
    );
    expect(stylus.shouldAcceptCanvasPointer(stylusDown), isTrue);

    const palmTouch = PointerDownEvent(
      kind: PointerDeviceKind.touch,
      position: Offset(260, 260),
      radiusMajor: 42.0,
    );
    expect(stylus.shouldAcceptCanvasPointer(palmTouch), isFalse);
    expect(stylus.palmRejectedCount, 1);

    stylus.setPalmRejectionMode(PalmRejectionMode.stylusOnly);
    const fingerTouch = PointerDownEvent(
      kind: PointerDeviceKind.touch,
      position: Offset(100, 100),
      radiusMajor: 8.0,
    );
    expect(stylus.shouldAcceptCanvasPointer(fingerTouch), isFalse);
  });

  testWidgets('Offscreen FrameExporterService renders valid PNG frame bytes', (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('paradox_export_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    final storage = ProjectStorageService(overrideBaseDirectory: tempDir);
    final controller = StudioController(
      storageService: storage,
      autoStartAiServer: false,
      enableAudioPlayback: false,
      autoSaveEnabled: false,
    );
    addTearDown(controller.dispose);

    final exporter = FrameExporterService(storageService: storage);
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
    expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
  });

  testWidgets('McpMediaHandler render_preview_frame produces MCP ImageContent with valid PNG', (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('paradox_preview_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    final storage = ProjectStorageService(overrideBaseDirectory: tempDir);
    final controller = StudioController(
      storageService: storage,
      autoStartAiServer: false,
      enableAudioPlayback: false,
      autoSaveEnabled: false,
    );
    addTearDown(controller.dispose);

    final res = await tester.runAsync(
      () => controller.mcpMediaHandler.executeTool('render_preview_frame', {
        'time': 1.2,
        'scale': 0.25,
      }),
    );

    expect(res, isNotNull);
    expect(res!.isError, isFalse);
    expect(res.content.length, 2);
    expect(res.content[1]['type'], 'image');
    expect(res.content[1]['mimeType'], 'image/png');
    final decoded = base64Decode(res.content[1]['data'] as String);
    expect(decoded.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
  });

  testWidgets('Cloud Run setup guide dialog opens from AI Console and closes cleanly', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('paradox_guide_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    final controller = StudioController(
      storageService: ProjectStorageService(overrideBaseDirectory: tempDir),
      autoStartAiServer: false,
      enableAudioPlayback: false,
      autoSaveEnabled: false,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ParadoxApp(controller: controller, startInEditor: true),
    );
    await tester.pump(const Duration(milliseconds: 250));

    controller.setCustomTab(CustomPanelTab.ai);
    await tester.pumpAndSettle();

    final guideBtn = find.byKey(const Key('cloud_setup_guide_button'));
    expect(guideBtn, findsOneWidget);
    await tester.tap(guideBtn);
    await tester.pumpAndSettle();

    expect(find.text('دليل النشر والربط مع Gemini Task Mode'), findsOneWidget);
    expect(find.text('نسخ أمر النشر'), findsOneWidget);
    expect(find.text('نسخ مثال أمر لـ Gemini'), findsOneWidget);

    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();

    expect(find.text('دليل النشر والربط مع Gemini Task Mode'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
