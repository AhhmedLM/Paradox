import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paradox/core/models/audio_track.dart';
import 'package:paradox/core/models/media_asset.dart';
import 'package:paradox/core/models/paradox_project.dart';
import 'package:paradox/main.dart';
import 'package:paradox/services/asset_image_cache.dart';
import 'package:paradox/services/frame_exporter_service.dart';
import 'package:paradox/services/project_storage_service.dart';
import 'package:paradox/services/video_exporter_service.dart';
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
    'Paradox Studio RTL Landscape Tablet layout places all 5 regions accurately with zero overflow at 1280x800 and 1024x640',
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

      // Also verify smaller tablet viewport (1024x640) renders with zero overflow
      tester.view.physicalSize = const Size(1024, 640);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Quick Guide, Sidebar collapse toggle, and Canvas Undo work smoothly', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('paradox_ux_test_');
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

    // Open Quick Guide dialog (`?`) and close it
    await tester.tap(find.byKey(const Key('quick_guide_button')));
    await tester.pumpAndSettle();
    expect(find.text('دليل استخدام Paradox السريع'), findsOneWidget);
    await tester.tap(find.text('فهمت'));
    await tester.pumpAndSettle();
    expect(find.text('دليل استخدام Paradox السريع'), findsNothing);

    // Toggle sidebar collapse & expand
    expect(find.byKey(const Key('paradox_media_browser')), findsOneWidget);
    await tester.tap(find.byKey(const Key('toggle_sidebar_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('paradox_media_browser')), findsNothing);
    await tester.tap(find.byKey(const Key('toggle_sidebar_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('paradox_media_browser')), findsOneWidget);

    // Drag inside Viewport to move selected layer -> Undo restores original X
    controller.selectLayer('layer_arch');
    await tester.pump();
    final vpCenter = tester.getCenter(find.byKey(const Key('paradox_viewport_panel')));
    final beforeX = controller.selectedEvaluatedLayer!.localTransform.x;
    await tester.dragFrom(vpCenter, const Offset(80, 0));
    await tester.pump();
    final afterX = controller.selectedEvaluatedLayer!.localTransform.x;
    expect(afterX, isNot(closeTo(beforeX, 1e-2)));
    expect(controller.canUndo, isTrue);
    controller.undo();
    await tester.pump();
    expect(controller.selectedEvaluatedLayer!.localTransform.x, closeTo(beforeX, 1e-3));

    expect(tester.takeException(), isNull);
  });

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

  test('StylusController smart palm rejection blocks wide palm contacts while accepting S-Pen and normal finger touch', () {
    final stylus = StylusController();
    addTearDown(stylus.dispose);

    // Normal finger touch (radius ~14, size ~0.18) before stylus hovers/touches is accepted
    const normalFinger = PointerDownEvent(
      kind: PointerDeviceKind.touch,
      position: Offset(220, 220),
      radiusMajor: 14.0,
      size: 0.18,
    );
    expect(stylus.shouldAcceptCanvasPointer(normalFinger), isTrue);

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
    expect(stylus.lastTouchBlockMessage, isNotNull);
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

  testWidgets(
    'VideoExporterService streams multi-frame export via BinaryMessenger with MP3 + WAV audio clips',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('paradox_vid_pipe_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final mp3File = File('${tempDir.path}/sample_music.mp3');
      mp3File.writeAsBytesSync(List<int>.filled(64, 0xFF));

      final baseProj = ParadoxProject.createDemoProject();
      final customProj = baseProj.copyWith(
        assets: [
          ...baseProj.assets,
          MediaAsset(
            id: 'asset_mp3',
            name: 'موسيقى MP3',
            type: MediaAssetType.audio,
            filePath: mp3File.path,
            durationSeconds: 3.0,
          ),
        ],
        audioTracks: [
          ...baseProj.audioTracks,
          const AudioTrack(
            id: 'track_mp3',
            name: 'مسار MP3',
            clips: [
              AudioClip(
                id: 'clip_mp3',
                assetId: 'asset_mp3',
                name: 'موسيقى MP3',
                startTime: 0.0,
                duration: 2.0,
              ),
            ],
          ),
        ],
      );

      final storage = ProjectStorageService(overrideBaseDirectory: tempDir);
      final controller = StudioController(
        initialProject: customProj,
        storageService: storage,
        autoStartAiServer: false,
        enableAudioPlayback: false,
        autoSaveEnabled: false,
      );
      addTearDown(controller.dispose);

      Map<String, dynamic>? capturedStartArgs;
      var streamedFrameCount = 0;

      const codec = StandardMethodCodec();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler('com.paradox.studio/video_encoder', (msg) {
        final call = codec.decodeMethodCall(msg);
        if (call.method == 'startVideoEncoding') {
          capturedStartArgs = Map<String, dynamic>.from(call.arguments as Map);
          return Future<ByteData?>.value(
            codec.encodeSuccessEnvelope({
              'ok': true,
              'binaryStreamSupported': true,
              'parallelAudioStarted': true,
            }),
          );
        }
        if (call.method == 'finishVideoEncoding') {
          return Future<ByteData?>.value(
            codec.encodeSuccessEnvelope({
              'outputPath': '${tempDir.path}/out.mp4',
              'fileSizeBytes': 123456,
              'encodedFrames': streamedFrameCount,
              'audioIncluded': true,
              'audioClipsCount': 2,
            }),
          );
        }
        if (call.method == 'cancelVideoEncoding') {
          return Future<ByteData?>.value(codec.encodeSuccessEnvelope(true));
        }
        return Future<ByteData?>.value(codec.encodeSuccessEnvelope(true));
      });
      messenger.setMockMessageHandler('com.paradox.studio/video_frame_stream', (msg) {
        expect(msg, isNotNull);
        expect(msg!.lengthInBytes, 854 * 480 * 4);
        streamedFrameCount++;
        final ack = ByteData(1)..setUint8(0, 1);
        return Future<ByteData?>.value(ack);
      });
      addTearDown(() {
        messenger.setMockMessageHandler('com.paradox.studio/video_encoder', null);
        messenger.setMockMessageHandler('com.paradox.studio/video_frame_stream', null);
      });

      final progressUpdates = <ExportProgress>[];
      var controllerNotifiesDuringExport = 0;
      void countNotifies() => controllerNotifiesDuringExport++;

      final res = await tester.runAsync(() async {
        controller.addListener(countNotifies);
        try {
          return await controller.videoExporterService.exportMp4Video(
            project: customProj,
            imageCache: controller.imageCache,
            settings: const VideoExportSettings(
              resolution: VideoResolutionPreset.p480,
              fps: 24,
              parallelWorkers: 4,
              includeAudio: true,
              startSeconds: 0.0,
              endSeconds: 0.5,
            ),
            onDetailedProgress: progressUpdates.add,
          );
        } finally {
          controller.removeListener(countNotifies);
        }
      });

      expect(res, isNotNull);
      expect(streamedFrameCount, 12);
      expect(capturedStartArgs, isNotNull);
      expect(capturedStartArgs!['includeAudio'], isTrue);
      final audioClips = capturedStartArgs!['audioClips'] as List<dynamic>;
      expect(audioClips.length, 2);
      expect(
        audioClips.any((c) => (c as Map)['path'] == mp3File.path),
        isTrue,
      );
      expect(res!.audioIncluded, isTrue);
      expect(res.audioClipsCount, 2);
      expect(controllerNotifiesDuringExport, 0);
      expect(progressUpdates, isNotEmpty);
      expect(progressUpdates.last.activeWorkers, 4);
    },
  );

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

  testWidgets('Shots UI flow creates, enters, adds nested layer, exits without overflow at 1280x800 and 1024x640', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('paradox_shots_ui_');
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

    final initialMasterLayers = controller.project.layers.length;
    expect(controller.project.shots, isEmpty);

    // 1. Tap "+ لقطة" button on Master timeline
    final addShotBtn = find.byKey(const Key('timeline_add_shot_button'));
    expect(addShotBtn, findsOneWidget);
    await tester.tap(addShotBtn);
    await tester.pumpAndSettle();

    expect(controller.project.shots.length, 1);
    expect(controller.selectedShotId, controller.project.shots.first.id);

    // 2. Tap "دخول اللقطة" button to open its internal timeline
    final enterShotBtn = find.byKey(const Key('timeline_enter_shot_button'));
    expect(enterShotBtn, findsOneWidget);
    await tester.ensureVisible(enterShotBtn);
    await tester.tap(enterShotBtn);
    await tester.pumpAndSettle();

    expect(controller.isInsideShot, isTrue);
    expect(find.byKey(const Key('exit_shot_button')), findsOneWidget);

    // 3. Add a layer while inside the Shot -> goes inside Shot, NOT master
    final addInside = controller.dispatch('add_layer', {
      'name': 'عنصر اللقطة',
      'proceduralPreset': 'floating_crystal',
    });
    expect(addInside.ok, isTrue);
    await tester.pumpAndSettle();

    expect(
      controller.project.shots.first.layers.any((l) => l.name == 'عنصر اللقطة'),
      isTrue,
    );
    expect(controller.project.layers.length, initialMasterLayers);

    // 4. Verify narrower 1024x640 tablet viewport renders breadcrumb + shot timeline cleanly
    tester.view.physicalSize = const Size(1024, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 5. Tap "المشهد الرئيسي" to exit Shot
    await tester.tap(find.byKey(const Key('exit_shot_button')));
    await tester.pumpAndSettle();

    expect(controller.isInsideShot, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'VideoExporterService surfaces UTF-8 diagnostic message on binary frame ack failure',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('paradox_ack_err_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final storage = ProjectStorageService(overrideBaseDirectory: tempDir);
      final controller = StudioController(
        initialProject: ParadoxProject.createDemoProject(),
        storageService: storage,
        autoStartAiServer: false,
        enableAudioPlayback: false,
        autoSaveEnabled: false,
      );
      addTearDown(controller.dispose);

      var cancelCalled = false;
      const codec = StandardMethodCodec();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler('com.paradox.studio/video_encoder', (msg) {
        final call = codec.decodeMethodCall(msg);
        if (call.method == 'startVideoEncoding') {
          return Future<ByteData?>.value(
            codec.encodeSuccessEnvelope({
              'ok': true,
              'binaryStreamSupported': true,
              'parallelAudioStarted': false,
            }),
          );
        }
        if (call.method == 'cancelVideoEncoding') {
          cancelCalled = true;
          return Future<ByteData?>.value(codec.encodeSuccessEnvelope(true));
        }
        return Future<ByteData?>.value(codec.encodeSuccessEnvelope(true));
      });
      messenger.setMockMessageHandler('com.paradox.studio/video_frame_stream', (msg) {
        final errBytes = utf8.encode('Codec surface error');
        final ack = ByteData(1 + errBytes.length);
        ack.setUint8(0, 0);
        for (var i = 0; i < errBytes.length; i++) {
          ack.setUint8(1 + i, errBytes[i]);
        }
        return Future<ByteData?>.value(ack);
      });
      addTearDown(() {
        messenger.setMockMessageHandler('com.paradox.studio/video_encoder', null);
        messenger.setMockMessageHandler('com.paradox.studio/video_frame_stream', null);
      });

      Object? caught;
      await tester.runAsync(() async {
        try {
          await controller.videoExporterService.exportMp4Video(
            project: controller.project,
            imageCache: controller.imageCache,
            settings: const VideoExportSettings(
              resolution: VideoResolutionPreset.p480,
              fps: 24,
              parallelWorkers: 1,
              includeAudio: false,
              startSeconds: 0.0,
              endSeconds: 0.25,
            ),
          );
        } catch (err) {
          caught = err;
        }
      });

      expect(caught, isA<Exception>());
      expect(caught.toString(), contains('تعذر ترميز الإطار رقم 1'));
      expect(caught.toString(), contains('Codec surface error'));
      expect(cancelCalled, isTrue);
    },
  );
}
