import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../core/commands/command_engine.dart';
import '../core/commands/command_result.dart';
import '../core/engine/scene_evaluator.dart';
import '../core/math/bezier_curve.dart';
import '../core/math/path_fitter.dart';
import '../core/models/audio_track.dart';
import '../core/models/camera_25d.dart';
import '../core/models/keyframe.dart';
import '../core/models/layer_node.dart';
import '../core/models/media_asset.dart';
import '../core/models/paradox_project.dart';
import '../core/models/shot_clip.dart';
import '../services/ai_automation_server.dart';
import '../services/asset_image_cache.dart';
import '../services/audio_sync_service.dart';
import '../services/cloud_mcp_bridge_service.dart';
import '../services/frame_exporter_service.dart';
import '../services/mcp_media_handler.dart';
import '../services/project_storage_service.dart';
import '../services/video_exporter_service.dart';
import 'stylus_controller.dart';

/// Contextual tabs inside Region 3: «مخصص» (Bottom-Left Custom Panel).
enum CustomPanelTab {
  properties('الخصائص'),
  curves('المنحنيات'),
  ai('الذكاء AI'),
  stylus('القلم');

  const CustomPanelTab(this.labelAr);
  final String labelAr;
}

/// High-performance central controller for Paradox.
///
/// Decouples 60–120fps playback & scrubbing ([playheadNotifier],
/// [evaluatedSceneNotifier], [canvasRepaintNotifier]) from structural UI state
/// ([ChangeNotifier]) so the Viewport, Playhead, and Timecode repaint smoothly
/// without triggering full-screen widget tree rebuilds.
class StudioController extends ChangeNotifier {
  StudioController({
    ParadoxProject? initialProject,
    ProjectStorageService? storageService,
    bool autoStartAiServer = true,
    bool enableAudioPlayback = true,
    this.autoSaveEnabled = true,
  }) : stylus = StylusController() {
    this.storageService = storageService ?? ProjectStorageService();
    exporterService = FrameExporterService(storageService: this.storageService);
    videoExporterService = VideoExporterService(
      storageService: this.storageService,
    );
    audioSyncService = AudioSyncService(enabled: enableAudioPlayback);
    imageCache = AssetImageCache(
      onImageReady: (_) => _bumpCanvasRepaint(),
    );

    final startProj = initialProject ?? ParadoxProject.createDemoProject();
    commandEngine = CommandEngine(
      initialProject: startProj,
      onProjectChanged: _handleProjectChanged,
      onPlayheadCommand: _handlePlayheadCommand,
      onSelectionCommand: _handleSelectionCommand,
      onShotNavigationCommand: _handleShotNavigationCommand,
      onLogAdded: (_) {},
    );

    mcpMediaHandler = McpMediaHandler(
      commandEngine: commandEngine,
      storageService: this.storageService,
      frameExporter: exporterService,
      imageCache: imageCache,
      currentTimeProvider: () => _currentTime,
      localBaseUrlProvider: () => aiServer.baseUrl,
    );

    aiServer = AiAutomationServer(
      commandEngine: commandEngine,
      mediaHandler: mcpMediaHandler,
      onStatusChanged: _safeNotifyListeners,
    );

    cloudBridge = CloudMcpBridgeService(
      aiServer: aiServer,
      storageService: this.storageService,
      projectNameProvider: () => project.name,
      onStatusChanged: _safeNotifyListeners,
    );

    stylus.addListener(_handleStylusChanged);

    _selectDefaultLayerFor(startProj);

    final initialScene = SceneEvaluator.evaluate(startProj, 0.0);
    playheadNotifier = ValueNotifier<double>(0.0);
    evaluatedSceneNotifier = ValueNotifier<EvaluatedScene>(initialScene);
    isPlayingNotifier = ValueNotifier<bool>(false);
    canvasRepaintNotifier = ValueNotifier<int>(0);
    exportProgressNotifier = ValueNotifier<ExportProgress>(
      const ExportProgress(),
    );

    unawaited(_initializeLibrary());

    if (autoStartAiServer) {
      unawaited(startAiServer());
    }
  }

  late final CommandEngine commandEngine;
  late final McpMediaHandler mcpMediaHandler;
  late final AiAutomationServer aiServer;
  late final CloudMcpBridgeService cloudBridge;
  late final AudioSyncService audioSyncService;
  late final ProjectStorageService storageService;
  late final FrameExporterService exporterService;
  late final VideoExporterService videoExporterService;
  late final AssetImageCache imageCache;
  final StylusController stylus;

  /// Fine-grained high-frequency notifiers (do NOT rebuild the full screen).
  late final ValueNotifier<double> playheadNotifier;
  late final ValueNotifier<EvaluatedScene> evaluatedSceneNotifier;
  late final ValueNotifier<bool> isPlayingNotifier;
  late final ValueNotifier<int> canvasRepaintNotifier;
  late final ValueNotifier<ExportProgress> exportProgressNotifier;

  double _currentTime = 0.0;
  bool _isPlaying = false;
  bool _loop = true;
  bool _autoKeyframe = true;
  bool _showMotionPaths = true;
  bool _showDepthGrid = false;
  double _timelinePixelsPerSecond = 105.0;

  String? _activeShotId;
  String? _selectedShotId;
  double _savedMasterTime = 0.0;
  String? _selectedLayerId;
  String? _selectedAudioTrackId;
  String? _selectedAudioClipId;
  bool _cameraSelected = false;
  AnimProperty _selectedCurveProperty = AnimProperty.x;
  CustomPanelTab _customTab = CustomPanelTab.properties;

  Ticker? _playbackTicker;
  Duration? _lastTickerElapsed;
  DateTime _lastAudioSyncWall = DateTime.fromMillisecondsSinceEpoch(0);

  String? _currentFilePath;
  bool _hasUnsavedChanges = false;
  bool _isSaving = false;
  DateTime? _lastSavedAt;
  final bool autoSaveEnabled;
  Timer? _autoSaveTimer;

  String? _statusBanner;
  bool _isExporting = false;
  bool _cancelExportRequested = false;
  String? _previewingAudioAssetId;
  bool _libraryLoaded = false;
  List<SavedProjectInfo> _savedProjects = const [];
  bool _disposed = false;

  void _safeNotifyListeners() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  // Getters
  ParadoxProject get project => commandEngine.project;
  String? get activeShotId => _activeShotId;
  ShotClip? get activeShot =>
      _activeShotId == null ? null : project.findShot(_activeShotId!);
  bool get isInsideShot => activeShot != null;
  String? get selectedShotId => _selectedShotId;
  ShotClip? get selectedShot =>
      _selectedShotId == null ? null : project.findShot(_selectedShotId!);

  /// Active timeline scope: the open Shot's isolated timeline when inside a
  /// Shot, or the master project when at the root.
  ParadoxProject get activeTimelineProject =>
      activeShot?.toSubProject(project) ?? project;
  List<ImageLayer> get activeLayers => activeTimelineProject.layers;
  List<AudioTrack> get activeAudioTracks => activeTimelineProject.audioTracks;
  Camera25D get activeCamera => activeTimelineProject.camera;

  double get effectiveDuration =>
      activeShot != null ? activeShot!.duration : project.effectiveDuration;
  EvaluatedScene get evaluatedScene => evaluatedSceneNotifier.value;
  double get currentTime => _currentTime;
  int get currentFrame => (_currentTime * project.fps).round();
  bool get isPlaying => _isPlaying;
  bool get loop => _loop;
  bool get autoKeyframe => _autoKeyframe;
  bool get showMotionPaths => _showMotionPaths;
  bool get showDepthGrid => _showDepthGrid;
  double get timelinePixelsPerSecond => _timelinePixelsPerSecond;

  String? get selectedLayerId => _selectedLayerId;
  String? get selectedAudioTrackId => _selectedAudioTrackId;
  String? get selectedAudioClipId => _selectedAudioClipId;
  bool get cameraSelected => _cameraSelected;
  AnimProperty get selectedCurveProperty => _selectedCurveProperty;
  CustomPanelTab get customTab => _customTab;

  String? get currentFilePath => _currentFilePath;
  bool get hasUnsavedChanges => _hasUnsavedChanges;
  bool get isSaving => _isSaving;
  DateTime? get lastSavedAt => _lastSavedAt;
  String? get statusBanner => _statusBanner;
  bool get isExporting => _isExporting;
  int get exportDoneFrames => exportProgressNotifier.value.doneFrames;
  int get exportTotalFrames => exportProgressNotifier.value.totalFrames;
  String get exportPhaseLabel => exportProgressNotifier.value.phaseAr;
  String? get previewingAudioAssetId => _previewingAudioAssetId;
  bool get libraryLoaded => _libraryLoaded;
  List<SavedProjectInfo> get savedProjects => _savedProjects;

  ImageLayer? get selectedLayer =>
      _selectedLayerId == null ? null : activeTimelineProject.findLayer(_selectedLayerId!);

  EvaluatedLayer? get selectedEvaluatedLayer => _selectedLayerId == null
      ? null
      : evaluatedSceneNotifier.value.layerById[_selectedLayerId!];

  bool get canUndo => commandEngine.canUndo;
  bool get canRedo => commandEngine.canRedo;
  List<CommandLogEntry> get commandLogs => commandEngine.logs;

  void _bumpCanvasRepaint() {
    canvasRepaintNotifier.value = canvasRepaintNotifier.value + 1;
  }

  void _handleStylusChanged() {
    _bumpCanvasRepaint();
    notifyListeners();
  }

  void _selectDefaultLayerFor(ParadoxProject proj) {
    if (proj.findLayer('layer_glider') != null) {
      _selectedLayerId = 'layer_glider';
      _selectedShotId = null;
    } else if (proj.layers.isNotEmpty) {
      _selectedLayerId = proj.layers.last.id;
      _selectedShotId = null;
    } else if (proj.shots.isNotEmpty) {
      _selectedLayerId = null;
      _selectedShotId = proj.shots.first.id;
    } else {
      _selectedLayerId = null;
      _selectedShotId = null;
    }
    _cameraSelected = false;
    _selectedAudioTrackId = null;
    _selectedAudioClipId = null;
  }

  Future<void> _initializeLibrary() async {
    await cloudBridge.loadSavedConfig();
    await refreshSavedProjects();
    // Seed a starter saved demo project on first launch so Home gallery is ready.
    if (_savedProjects.isEmpty) {
      try {
        final demo = ParadoxProject.createDemoProject();
        await storageService.saveProject(demo);
        await refreshSavedProjects();
      } catch (_) {}
    }
    _libraryLoaded = true;
    _safeNotifyListeners();
  }

  // --- Selection, Shot Navigation & Panel Controls ---

  void setCustomTab(CustomPanelTab tab) {
    if (_customTab == tab) return;
    _customTab = tab;
    notifyListeners();
  }

  void selectShot(String? shotId) {
    if (_selectedShotId == shotId &&
        _selectedLayerId == null &&
        !_cameraSelected &&
        _selectedAudioTrackId == null) {
      return;
    }
    _selectedShotId = shotId;
    if (shotId != null) {
      _selectedLayerId = null;
      _cameraSelected = false;
      _selectedAudioTrackId = null;
      _selectedAudioClipId = null;
    }
    _bumpCanvasRepaint();
    notifyListeners();
  }

  void enterShot(String shotId) {
    final shot = project.findShot(shotId);
    if (shot == null) return;
    pause();
    if (_activeShotId == null) {
      _savedMasterTime = _currentTime;
    }
    _activeShotId = shot.id;
    _selectedShotId = shot.id;
    commandEngine.activeShotId = shot.id;

    final localT = shot.containsTime(_savedMasterTime)
        ? shot.masterToLocalTime(_savedMasterTime)
        : 0.0;
    _currentTime = localT;
    playheadNotifier.value = localT;

    _cameraSelected = false;
    _selectedAudioTrackId = null;
    _selectedAudioClipId = null;
    _selectedLayerId = shot.layers.isNotEmpty ? shot.layers.last.id : null;
    _recomputeEvaluatedScene();
    _statusBanner = 'تحرير التايم لاين الداخلي للقطة «${shot.name}»';
    notifyListeners();
  }

  void exitShot() {
    final prevId = _activeShotId;
    if (prevId == null) return;
    pause();
    final prevShot = project.findShot(prevId);
    final mappedMaster = prevShot != null
        ? (prevShot.startTime + (_currentTime - prevShot.trimStart))
            .clamp(0.0, double.infinity)
        : _savedMasterTime;

    _activeShotId = null;
    commandEngine.activeShotId = null;
    _selectedShotId = prevShot?.id;
    _selectedLayerId = null;
    _cameraSelected = false;
    _selectedAudioTrackId = null;
    _selectedAudioClipId = null;
    _currentTime = mappedMaster;
    playheadNotifier.value = mappedMaster;
    _recomputeEvaluatedScene();
    _statusBanner = 'العودة إلى التايم لاين الرئيسي';
    notifyListeners();
  }

  Future<String?> createNewShot({
    String? name,
    double duration = 4.0,
    double? startTime,
    bool enterImmediately = false,
    bool withStarterLayer = true,
  }) async {
    if (_activeShotId != null) {
      exitShot();
    }
    final res = dispatch('add_shot', {
      'name': ?name,
      'startTime': ?startTime,
      'duration': duration,
      'withStarterLayer': withStarterLayer,
    });
    final newId = res.data['shotId'] as String?;
    if (newId != null) {
      if (enterImmediately) {
        enterShot(newId);
      } else {
        selectShot(newId);
      }
    }
    return newId;
  }

  void duplicateShot(String shotId) {
    final res = dispatch('duplicate_shot', {'shotId': shotId});
    final newId = res.data['shotId'] as String?;
    if (newId != null && _activeShotId == null) {
      selectShot(newId);
    }
  }

  void splitShotAtPlayhead(String shotId) {
    dispatch('split_shot', {'shotId': shotId, 'time': _currentTime});
  }

  void packMasterIntoShot({String? name}) {
    final res = dispatch('pack_layers_into_shot', {
      'name': ?name,
    });
    final newId = res.data['shotId'] as String?;
    if (newId != null) {
      _selectedLayerId = null;
      _cameraSelected = false;
      selectShot(newId);
    }
  }

  void fitShotDurationToContent(String shotId) {
    dispatch('update_shot', {
      'shotId': shotId,
      'fitDurationToContent': true,
    });
  }

  void selectLayer(String? layerId) {
    if (_selectedLayerId == layerId && !_cameraSelected && _selectedShotId == null) {
      return;
    }
    _selectedLayerId = layerId;
    _cameraSelected = false;
    if (layerId != null) {
      if (_activeShotId == null) _selectedShotId = null;
      _selectedAudioTrackId = null;
      _selectedAudioClipId = null;
    }
    _bumpCanvasRepaint();
    notifyListeners();
  }

  void selectCamera() {
    _cameraSelected = true;
    _selectedLayerId = null;
    if (_activeShotId == null) _selectedShotId = null;
    _selectedAudioTrackId = null;
    _selectedAudioClipId = null;
    _customTab = CustomPanelTab.properties;
    _bumpCanvasRepaint();
    notifyListeners();
  }

  void selectAudioClip(String trackId, String clipId) {
    _selectedAudioTrackId = trackId;
    _selectedAudioClipId = clipId;
    _selectedLayerId = null;
    if (_activeShotId == null) _selectedShotId = null;
    _cameraSelected = false;
    _bumpCanvasRepaint();
    notifyListeners();
  }

  void selectAudioTrack(String trackId) {
    _selectedAudioTrackId = trackId;
    _selectedAudioClipId = null;
    _selectedLayerId = null;
    if (_activeShotId == null) _selectedShotId = null;
    _cameraSelected = false;
    _bumpCanvasRepaint();
    notifyListeners();
  }

  void setSelectedCurveProperty(AnimProperty prop) {
    if (_selectedCurveProperty == prop) return;
    _selectedCurveProperty = prop;
    notifyListeners();
  }

  void setAutoKeyframe(bool value) {
    if (_autoKeyframe == value) return;
    _autoKeyframe = value;
    notifyListeners();
  }

  void setShowMotionPaths(bool value) {
    if (_showMotionPaths == value) return;
    _showMotionPaths = value;
    _bumpCanvasRepaint();
    notifyListeners();
  }

  void setShowDepthGrid(bool value) {
    if (_showDepthGrid == value) return;
    _showDepthGrid = value;
    _bumpCanvasRepaint();
    notifyListeners();
  }

  void setLoop(bool value) {
    if (_loop == value) return;
    _loop = value;
    notifyListeners();
  }

  void setTimelineZoom(double pxPerSec) {
    final next = pxPerSec.clamp(45.0, 240.0);
    if ((next - _timelinePixelsPerSecond).abs() < 0.2) return;
    _timelinePixelsPerSecond = next;
    notifyListeners();
  }

  void setStatusMessage(String? message) {
    _statusBanner = message;
    notifyListeners();
  }

  // --- VSync-Aligned High-FPS Playback & Scrubbing ---

  /// Moves the playhead without rebuilding structural panels!
  /// Unbounded forward so artists can scrub and drop clips at any timestamp.
  void seek(double timeSeconds, {bool notifyStructural = false}) {
    final safeTime = timeSeconds < 0.0 ? 0.0 : timeSeconds;
    _currentTime = safeTime;
    playheadNotifier.value = safeTime;
    _recomputeEvaluatedScene();
    if (_isPlaying) {
      unawaited(
        audioSyncService.sync(
          project: activeTimelineProject,
          scene: evaluatedSceneNotifier.value,
          isPlaying: true,
          forceSeek: true,
        ),
      );
    }
    if (notifyStructural) {
      notifyListeners();
    }
  }

  void stepFrame(int deltaFrames) {
    final step = deltaFrames / project.fps;
    seek(_currentTime + step);
  }

  void togglePlay() {
    if (_isPlaying) {
      pause();
    } else {
      play();
    }
  }

  void play() {
    if (_isPlaying) return;
    final endLimit = effectiveDuration;
    if (_currentTime >= endLimit - 0.01) {
      _currentTime = 0.0;
      playheadNotifier.value = 0.0;
    }
    _isPlaying = true;
    isPlayingNotifier.value = true;
    _lastTickerElapsed = null;
    _recomputeEvaluatedScene();

    unawaited(
      audioSyncService.sync(
        project: activeTimelineProject,
        scene: evaluatedSceneNotifier.value,
        isPlaying: true,
        forceSeek: true,
      ),
    );

    _playbackTicker?.dispose();
    _playbackTicker = Ticker(_onVsyncTick)..start();
  }

  void pause() {
    if (!_isPlaying) return;
    _isPlaying = false;
    isPlayingNotifier.value = false;
    _playbackTicker?.stop();
    _playbackTicker?.dispose();
    _playbackTicker = null;
    _lastTickerElapsed = null;
    unawaited(audioSyncService.pauseAll());
    notifyListeners();
  }

  void stop() {
    pause();
    _currentTime = 0.0;
    playheadNotifier.value = 0.0;
    _recomputeEvaluatedScene();
    unawaited(audioSyncService.stopAll());
    notifyListeners();
  }

  void _onVsyncTick(Duration elapsed) {
    if (!_isPlaying) return;
    final dt = _lastTickerElapsed == null
        ? 0.016
        : (elapsed - _lastTickerElapsed!).inMicroseconds / 1000000.0;
    _lastTickerElapsed = elapsed;

    final endLimit = effectiveDuration;
    var nextTime = _currentTime + dt.clamp(0.0, 0.08);
    var looped = false;
    if (nextTime >= endLimit) {
      if (_loop) {
        nextTime = endLimit > 0.05 ? nextTime % endLimit : 0.0;
        looped = true;
      } else {
        nextTime = endLimit;
        _currentTime = nextTime;
        playheadNotifier.value = nextTime;
        _recomputeEvaluatedScene();
        pause();
        return;
      }
    }

    _currentTime = nextTime;
    playheadNotifier.value = nextTime;
    _recomputeEvaluatedScene();

    // Throttle async audio drift checks (~6Hz instead of 60–120Hz)
    final now = DateTime.now();
    if (looped || now.difference(_lastAudioSyncWall).inMilliseconds >= 160) {
      _lastAudioSyncWall = now;
      unawaited(
        audioSyncService.sync(
          project: activeTimelineProject,
          scene: evaluatedSceneNotifier.value,
          isPlaying: _isPlaying,
          forceSeek: looped,
        ),
      );
    }
  }

  // --- Unified Command Execution Helpers ---

  CommandResult dispatch(
    String type,
    Map<String, dynamic> params, {
    String source = 'ui',
    bool recordUndo = true,
    bool lightweight = false,
  }) {
    final res = commandEngine.execute(
      type,
      params,
      source: source,
      recordUndo: recordUndo,
    );
    if (!lightweight) {
      _statusBanner = res.message;
      notifyListeners();
    }
    return res;
  }

  CommandResult undo() => dispatch('undo', const {});
  CommandResult redo() => dispatch('redo', const {});

  CommandResult executeRawJsonScript(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is List) {
        return dispatch(
          'batch',
          {'label': 'أوامر AI مجمعة (${decoded.length})', 'commands': decoded},
          source: 'ai_console',
        );
      }
      if (decoded is Map<String, dynamic>) {
        if (decoded.containsKey('commands')) {
          return dispatch('batch', decoded, source: 'ai_console');
        }
        final type = (decoded['type'] ?? decoded['command'] ?? '').toString();
        final params =
            (decoded['params'] as Map<String, dynamic>?) ?? const {};
        if (type.isEmpty) {
          return CommandResult.failure(
            commandType: 'script',
            stateVersion: commandEngine.stateVersion,
            errorCode: 'missing_type',
            message: 'يجب تحديد الحقل "type" في أمر JSON.',
          );
        }
        return dispatch(type, params, source: 'ai_console');
      }
      return CommandResult.failure(
        commandType: 'script',
        stateVersion: commandEngine.stateVersion,
        errorCode: 'invalid_json_root',
        message: 'يجب أن يكون الأمر كائن JSON أو مصفوفة أوامر.',
      );
    } catch (e) {
      final fail = CommandResult.failure(
        commandType: 'script',
        stateVersion: commandEngine.stateVersion,
        errorCode: 'json_parse_error',
        message: 'خطأ في صيغة JSON: $e',
      );
      _statusBanner = fail.message;
      notifyListeners();
      return fail;
    }
  }

  CommandResult applyStylusMotionStroke(List<StylusStrokeSample> samples) {
    final layer = selectedLayer;
    if (layer == null) {
      return CommandResult.failure(
        commandType: 'set_motion_path',
        stateVersion: commandEngine.stateVersion,
        errorCode: 'no_layer_selected',
        message: 'اختر طبقة صورة أولاً لرسم مسار حركتها بالقلم.',
      );
    }

    final remainingDur = (effectiveDuration - _currentTime).clamp(2.5, 30.0);
    final fitted = PathFitter.fitStylusStroke(
      samples,
      startTime: _currentTime,
      targetDuration: remainingDur,
      smoothingStrength: stylus.pathSmoothing,
      simplifyEpsilon: stylus.simplifyTolerance,
    );
    if (fitted.length < 2) {
      return CommandResult.failure(
        commandType: 'set_motion_path',
        stateVersion: commandEngine.stateVersion,
        errorCode: 'stroke_too_short',
        message: 'المسار المرسوم قصير جداً، ارسم حركة أطول بالقلم.',
      );
    }

    final baseZ =
        selectedEvaluatedLayer?.localTransform.z ?? layer.baseTransform.z;
    final nodesJson = [
      for (final node in fitted)
        {
          'time': node.timeSeconds,
          'position': {'x': node.position.x, 'y': node.position.y, 'z': baseZ},
          'inHandle': {'x': node.inHandle.x, 'y': node.inHandle.y, 'z': 0.0},
          'outHandle': {'x': node.outHandle.x, 'y': node.outHandle.y, 'z': 0.0},
          'easing': 'smooth',
        },
    ];

    return dispatch(
      'set_motion_path',
      {'layerId': layer.id, 'nodes': nodesJson},
      source: 'stylus',
    );
  }

  void setLayerPropertyValue(
    String layerId,
    AnimProperty prop,
    double value, {
    String source = 'ui',
    bool recordUndo = true,
    bool lightweight = false,
  }) {
    final layer = activeTimelineProject.findLayer(layerId);
    if (layer == null || layer.locked) return;
    final hasTrack = (layer.tracks[prop]?.isNotEmpty ?? false);
    if (_autoKeyframe || hasTrack) {
      dispatch(
        'set_keyframe',
        {
          'layerId': layerId,
          'property': prop.key,
          'time': _currentTime,
          'value': value,
        },
        source: source,
        recordUndo: recordUndo,
        lightweight: lightweight,
      );
    } else {
      dispatch(
        'update_layer',
        {'layerId': layerId, prop.key: value},
        source: source,
        recordUndo: recordUndo,
        lightweight: lightweight,
      );
    }
  }

  void addImageAssetToStage(
    MediaAsset asset, {
    double x = 0.0,
    double y = 0.0,
    double z = 40.0,
    double? startTime,
    double? spanDuration,
  }) {
    final start = (startTime ?? _currentTime).clamp(0.0, double.infinity);
    final dur = spanDuration ??
        (start < 0.05 ? effectiveDuration.clamp(4.0, 30.0) : 4.0);
    final res = dispatch(
      'add_layer',
      {
        'name': asset.name,
        'assetId': asset.id,
        'width': asset.width.toDouble().clamp(160.0, 900.0),
        'height': asset.height.toDouble().clamp(160.0, 900.0),
        'x': x,
        'y': y,
        'z': z,
        'startTime': start,
        'endTime': start + dur,
      },
      source: 'ui',
    );
    final newId = res.data['layerId'] as String?;
    if (newId != null) {
      selectLayer(newId);
    }
  }

  void createEmptyGroupLayer({String? name}) {
    final start = _currentTime;
    final dur = start < 0.05 ? effectiveDuration.clamp(4.0, 30.0) : 4.0;
    final res = dispatch(
      'add_layer',
      {
        'name': name ?? 'مجموعة أب ${activeLayers.length + 1}',
        'isGroup': true,
        'z': 0.0,
        'startTime': start,
        'endTime': start + dur,
      },
      source: 'ui',
    );
    final newId = res.data['layerId'] as String?;
    if (newId != null) {
      selectLayer(newId);
    }
  }

  void reorderImageLayer(String layerId, int newIndex) {
    dispatch(
      'reorder_layer',
      {'layerId': layerId, 'newIndex': newIndex},
      source: 'ui',
    );
  }

  void addAudioAssetToTimeline(
    MediaAsset asset, {
    String? targetTrackId,
    double? startTime,
  }) {
    String? trackId = targetTrackId ??
        _selectedAudioTrackId ??
        (activeAudioTracks.isNotEmpty ? activeAudioTracks.first.id : null);
    if (trackId == null) {
      final created = dispatch(
        'add_audio_track',
        {'name': 'مسار صوتي 1'},
        source: 'ui',
      );
      trackId = created.data['trackId'] as String?;
    }
    if (trackId == null) return;
    final start = (startTime ?? _currentTime).clamp(0.0, double.infinity);
    final clipRes = dispatch(
      'add_audio_clip',
      {
        'trackId': trackId,
        'assetId': asset.id,
        'startTime': start,
        'duration': asset.durationSeconds > 0.2 ? asset.durationSeconds : 3.5,
      },
      source: 'ui',
    );
    final clipId = clipRes.data['clipId'] as String?;
    if (clipId != null) {
      selectAudioClip(trackId, clipId);
    }
  }

  void stampTransformKeyframesAtPlayhead() {
    final eval = selectedEvaluatedLayer;
    if (eval == null) return;
    final t = eval.localTransform;
    dispatch(
      'batch',
      {
        'label': 'تثبيت مفاتيح الحركة لـ «${eval.layer.name}»',
        'commands': [
          {'type': 'set_keyframe', 'params': {'layerId': eval.layer.id, 'property': 'x', 'time': _currentTime, 'value': t.x}},
          {'type': 'set_keyframe', 'params': {'layerId': eval.layer.id, 'property': 'y', 'time': _currentTime, 'value': t.y}},
          {'type': 'set_keyframe', 'params': {'layerId': eval.layer.id, 'property': 'z', 'time': _currentTime, 'value': t.z}},
          {'type': 'set_keyframe', 'params': {'layerId': eval.layer.id, 'property': 'rotZ', 'time': _currentTime, 'value': t.rotZDeg}},
          {'type': 'set_keyframe', 'params': {'layerId': eval.layer.id, 'property': 'scaleX', 'time': _currentTime, 'value': t.scaleX}},
          {'type': 'set_keyframe', 'params': {'layerId': eval.layer.id, 'property': 'scaleY', 'time': _currentTime, 'value': t.scaleY}},
        ],
      },
      source: 'ui',
    );
  }

  CubicBezierEasing getActiveEasingCurve() {
    final layer = selectedLayer;
    if (layer == null) return CubicBezierEasing.smooth;
    if (layer.motionPath.isNotEmpty) {
      for (final node in layer.motionPath.reversed) {
        if (node.time <= _currentTime + 0.05) return node.easing;
      }
      return layer.motionPath.first.easing;
    }
    final track = layer.tracks[_selectedCurveProperty];
    if (track != null && track.isNotEmpty) {
      for (final kf in track.reversed) {
        if (kf.time <= _currentTime + 0.05) return kf.easing;
      }
      return track.first.easing;
    }
    return CubicBezierEasing.smooth;
  }

  void updateActiveEasingCurve(CubicBezierEasing easing) {
    final layer = selectedLayer;
    if (layer == null) return;
    if (layer.motionPath.isNotEmpty) {
      dispatch(
        'set_keyframe_easing',
        {
          'layerId': layer.id,
          'property': 'motionPath',
          'easing': easing.toJson(),
        },
        source: 'ui',
      );
      return;
    }
    dispatch(
      'set_keyframe_easing',
      {
        'layerId': layer.id,
        'property': _selectedCurveProperty.key,
        'easing': easing.toJson(),
      },
      source: 'ui',
    );
  }

  // --- AI Server Controls ---

  Future<bool> startAiServer({int port = 7420, bool allowLan = false}) =>
      aiServer.start(port: port, allowLanConnections: allowLan);

  Future<void> stopAiServer() => aiServer.stop();

  Future<bool> connectCloudMcp(String serverUrl) =>
      cloudBridge.connect(serverUrl);

  Future<void> disconnectCloudMcp() => cloudBridge.disconnect();

  // --- Save, Home Library & Project Management ---

  Future<void> refreshSavedProjects() async {
    _savedProjects = await storageService.listSavedProjects();
    notifyListeners();
  }

  /// Creates and saves a fresh project (blank or from template) and loads it
  /// into the Studio editor.
  Future<void> createAndOpenProject(ParadoxProject template) async {
    pause();
    _currentFilePath = null;
    _activeShotId = null;
    _selectedShotId = null;
    commandEngine.activeShotId = null;
    dispatch('load_project', {'project': template.toJson()}, recordUndo: false);
    _selectDefaultLayerFor(project);
    _currentTime = 0.0;
    playheadNotifier.value = 0.0;
    _recomputeEvaluatedScene();
    await saveCurrentProject(generateThumbnail: true, silent: true);
    _statusBanner = 'تم إنشاء المشروع «${project.name}»';
    notifyListeners();
  }

  /// Saves the current project (plus a fast 320×180 thumbnail PNG for the
  /// Home Screen gallery).
  Future<String?> saveCurrentProject({
    bool generateThumbnail = true,
    bool silent = false,
  }) async {
    if (_isSaving) return _currentFilePath;
    _isSaving = true;
    if (!silent) notifyListeners();
    try {
      List<int>? thumbBytes;
      if (generateThumbnail) {
        try {
          thumbBytes = await exporterService.renderFramePngBytes(
            project: project,
            timeSeconds: _currentTime,
            imageCache: imageCache,
            scale: 0.25,
          );
        } catch (_) {
          // Thumbnail rendering is optional (e.g. headless environments)
        }
      }

      final info = await storageService.saveProject(
        project,
        customFilePath: _currentFilePath,
        thumbnailPngBytes: thumbBytes,
      );
      _currentFilePath = info.filePath;
      _hasUnsavedChanges = false;
      _lastSavedAt = DateTime.now();
      if (!silent) {
        _statusBanner = 'تم الحفظ بنجاح';
      }
      await refreshSavedProjects();
      return info.filePath;
    } catch (e) {
      if (!silent) {
        _statusBanner = 'تعذر حفظ المشروع: $e';
      }
      return null;
    } finally {
      _isSaving = false;
      notifyListeners();
    }
  }

  /// Saves a duplicate copy under a new title and switches to it.
  Future<String?> saveProjectAs(String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return null;
    final newId = 'proj_${DateTime.now().millisecondsSinceEpoch}';
    final copy = project.copyWith(id: newId, name: trimmed);
    _currentFilePath = null;
    _activeShotId = null;
    _selectedShotId = null;
    commandEngine.activeShotId = null;
    dispatch('load_project', {'project': copy.toJson()}, recordUndo: false);
    return saveCurrentProject(generateThumbnail: true);
  }

  Future<void> renameCurrentProject(String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty || trimmed == project.name) return;
    dispatch('update_project', {'name': trimmed});
    if (_currentFilePath != null) {
      await saveCurrentProject(generateThumbnail: false, silent: true);
    }
  }

  Future<bool> openProjectFile(String filePath) async {
    try {
      pause();
      final loaded = await storageService.loadProjectFromFile(filePath);
      _currentFilePath = filePath;
      _activeShotId = null;
      _selectedShotId = null;
      commandEngine.activeShotId = null;
      dispatch('load_project', {'project': loaded.toJson()}, recordUndo: false);
      _selectDefaultLayerFor(project);
      _currentTime = 0.0;
      playheadNotifier.value = 0.0;
      _hasUnsavedChanges = false;
      _lastSavedAt = DateTime.now();
      _recomputeEvaluatedScene();
      _statusBanner = 'تم فتح «${loaded.name}»';
      notifyListeners();
      return true;
    } catch (e) {
      _statusBanner = 'تعذر فتح ملف المشروع: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> pickAndOpenProject() async {
    try {
      final picked = await storageService.pickAndLoadProject();
      if (picked == null) return false;
      pause();
      _currentFilePath = null;
      _activeShotId = null;
      _selectedShotId = null;
      commandEngine.activeShotId = null;
      dispatch('load_project', {'project': picked.project.toJson()}, recordUndo: false);
      _selectDefaultLayerFor(project);
      _currentTime = 0.0;
      playheadNotifier.value = 0.0;
      _recomputeEvaluatedScene();
      await saveCurrentProject(generateThumbnail: true, silent: true);
      _statusBanner = 'تم استيراد «${picked.project.name}»';
      notifyListeners();
      return true;
    } catch (e) {
      _statusBanner = 'تعذر استيراد ملف المشروع: $e';
      notifyListeners();
      return false;
    }
  }

  Future<void> toggleStarSavedProject(String filePath) async {
    await storageService.toggleStar(filePath);
    await refreshSavedProjects();
  }

  Future<void> renameSavedProject(String filePath, String newName) async {
    await storageService.renameSavedProject(filePath, newName);
    if (_currentFilePath == filePath) {
      dispatch('update_project', {'name': newName}, recordUndo: false);
    }
    await refreshSavedProjects();
  }

  Future<void> duplicateSavedProject(String filePath) async {
    await storageService.duplicateSavedProject(filePath);
    await refreshSavedProjects();
  }

  Future<void> deleteSavedProject(String filePath) async {
    await storageService.deleteSavedProject(filePath);
    if (_currentFilePath == filePath) {
      _currentFilePath = null;
    }
    await refreshSavedProjects();
  }

  void _scheduleAutoSave() {
    if (!autoSaveEnabled || _currentFilePath == null) return;
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(seconds: 3), () {
      if (_hasUnsavedChanges && !_isSaving && _currentFilePath != null) {
        unawaited(saveCurrentProject(generateThumbnail: false, silent: true));
      }
    });
  }

  Future<void> importImageFromDevice() async {
    try {
      final asset = await storageService.pickImageAsset();
      if (asset == null) return;
      dispatch('add_asset', asset.toJson());
      imageCache.ensureLoaded(asset);
      addImageAssetToStage(asset);
    } catch (e) {
      _statusBanner = 'تعذر استيراد الصورة: $e';
      notifyListeners();
    }
  }

  Future<void> importAudioFromDevice() async {
    try {
      final asset = await storageService.pickAudioAsset();
      if (asset == null) return;
      dispatch('add_asset', asset.toJson());
      addAudioAssetToTimeline(asset);
    } catch (e) {
      _statusBanner = 'تعذر استيراد الصوت: $e';
      notifyListeners();
    }
  }

  void captureUndoSnapshot() {
    commandEngine.pushUndoSnapshot();
  }

  void centerSelectedLayer() {
    final layer = selectedLayer;
    if (layer == null || layer.locked) return;
    captureUndoSnapshot();
    setLayerPropertyValue(
      layer.id,
      AnimProperty.x,
      0.0,
      recordUndo: false,
      lightweight: true,
    );
    setLayerPropertyValue(
      layer.id,
      AnimProperty.y,
      0.0,
      recordUndo: false,
      lightweight: true,
    );
    setStatusMessage('تم توسيط «${layer.name}»');
  }

  void resetSelectedTransform() {
    if (cameraSelected) {
      dispatch('update_camera', {
        'x': 0.0,
        'y': 0.0,
        'z': 0.0,
        'zoom': 1.0,
        'focalLength': 900.0,
        'rotX': 0.0,
        'rotY': 0.0,
        'rotZ': 0.0,
      });
      return;
    }
    final layer = selectedLayer;
    if (layer == null || layer.locked) return;
    captureUndoSnapshot();
    setLayerPropertyValue(layer.id, AnimProperty.x, 0.0, recordUndo: false, lightweight: true);
    setLayerPropertyValue(layer.id, AnimProperty.y, 0.0, recordUndo: false, lightweight: true);
    setLayerPropertyValue(layer.id, AnimProperty.z, 40.0, recordUndo: false, lightweight: true);
    setLayerPropertyValue(layer.id, AnimProperty.scaleX, 1.0, recordUndo: false, lightweight: true);
    setLayerPropertyValue(layer.id, AnimProperty.scaleY, 1.0, recordUndo: false, lightweight: true);
    setLayerPropertyValue(layer.id, AnimProperty.rotX, 0.0, recordUndo: false, lightweight: true);
    setLayerPropertyValue(layer.id, AnimProperty.rotY, 0.0, recordUndo: false, lightweight: true);
    setLayerPropertyValue(layer.id, AnimProperty.rotZ, 0.0, recordUndo: false, lightweight: true);
    setLayerPropertyValue(layer.id, AnimProperty.opacity, 1.0, recordUndo: false, lightweight: true);
    setStatusMessage('تمت إعادة ضبط تحويلات «${layer.name}»');
  }

  void trimSelectedToPlayhead() {
    final layer = selectedLayer;
    if (layer != null && !layer.locked) {
      if (_currentTime > layer.startTime + 0.3) {
        dispatch('update_layer', {
          'layerId': layer.id,
          'endTime': _currentTime,
        });
      } else {
        setStatusMessage('ضع المؤشر الزمني بعد بداية الطبقة لقص نهايتها');
      }
      return;
    }

    final trackId = _selectedAudioTrackId;
    final clipId = _selectedAudioClipId;
    if (trackId != null && clipId != null) {
      final track = activeTimelineProject.findAudioTrack(trackId);
      if (track == null || track.locked) return;
      for (final clip in track.clips) {
        if (clip.id == clipId) {
          if (_currentTime > clip.startTime + 0.25) {
            dispatch('update_audio_clip', {
              'trackId': trackId,
              'clipId': clipId,
              'duration': _currentTime - clip.startTime,
            });
          } else {
            setStatusMessage('ضع المؤشر الزمني بعد بداية المقطع لقص مدته');
          }
          return;
        }
      }
    }

    final shot = selectedShot;
    if (!isInsideShot && shot != null && !shot.locked) {
      if (_currentTime > shot.startTime + 0.25) {
        dispatch('update_shot', {
          'shotId': shot.id,
          'duration': _currentTime - shot.startTime,
        });
      } else {
        setStatusMessage('ضع المؤشر الزمني بعد بداية اللقطة لقص مدتها');
      }
    }
  }

  Future<void> togglePreviewAudioAsset(MediaAsset asset) async {
    if (_previewingAudioAssetId == asset.id) {
      _previewingAudioAssetId = null;
      notifyListeners();
      await audioSyncService.stopPreview();
    } else {
      _previewingAudioAssetId = asset.id;
      notifyListeners();
      await audioSyncService.previewAsset(asset);
    }
  }

  Future<String?> exportCurrentFramePng() async {
    try {
      final path = await exporterService.exportSingleFrame(
        project: activeTimelineProject,
        timeSeconds: _currentTime,
        imageCache: imageCache,
      );
      _statusBanner = 'تم تصدير الإطار الحالي: $path';
      notifyListeners();
      return path;
    } catch (e) {
      _statusBanner = 'فشل تصدير الإطار: $e';
      notifyListeners();
      return null;
    }
  }

  Future<VideoExportResult?> exportMp4Video(
    VideoExportSettings settings, {
    bool exportActiveShotOnly = false,
  }) async {
    if (_isExporting) return null;
    pause();
    _isExporting = true;
    _cancelExportRequested = false;
    final targetProj = (exportActiveShotOnly && activeShot != null)
        ? activeShot!.toSubProject(project)
        : project;
    final start = settings.startSeconds ?? 0.0;
    final end = settings.endSeconds ?? targetProj.effectiveDuration;
    final dur = (end - start).clamp(0.5, 36000.0);
    final estTotal = (dur * settings.fps).ceil();
    final dims = settings.resolveDimensions(targetProj);
    exportProgressNotifier.value = ExportProgress(
      doneFrames: 0,
      totalFrames: estTotal,
      phaseAr: 'تهيئة تصدير الفيديو المتعدد...',
      activeWorkers: settings.resolveWorkerCount(dims.width, dims.height),
    );
    notifyListeners();

    try {
      final result = await videoExporterService.exportMp4Video(
        project: targetProj,
        imageCache: imageCache,
        settings: settings,
        onDetailedProgress: (progress) {
          exportProgressNotifier.value = progress;
        },
        isCancelled: () => _cancelExportRequested,
      );
      final sizeMb = (result.fileSizeBytes / (1024 * 1024)).toStringAsFixed(1);
      final fpsStr = result.averageFps > 0.1
          ? ' • ${result.averageFps.toStringAsFixed(0)} إطار/ث'
          : '';
      final audioTag = !settings.includeAudio
          ? ' • بدون صوت'
          : (result.audioIncluded
              ? ' • مع الصوت AAC (${result.audioClipsCount})'
              : (result.audioWarning != null
                  ? ' • تنبيه صوت: ${result.audioWarning}'
                  : ' • بدون صوت (لا توجد مقاطع نشطة)'));

      _statusBanner = result.galleryUri != null
          ? 'تم تصدير MP4 ($sizeMb MB$fpsStr$audioTag) إلى المعرض Movies/Paradox'
          : 'تم تصدير MP4 ($sizeMb MB$fpsStr$audioTag) في ${result.outputPath}';
      return result;
    } catch (e) {
      _statusBanner = 'تعذر تصدير الفيديو MP4: $e';
      return null;
    } finally {
      _isExporting = false;
      exportProgressNotifier.value = const ExportProgress();
      notifyListeners();
    }
  }

  Future<ExportBundleResult?> exportAnimationBundle({
    int? fps,
    double resolutionScale = 0.5,
  }) async {
    if (_isExporting) return null;
    pause();
    _isExporting = true;
    _cancelExportRequested = false;
    final estTotal =
        (project.effectiveDuration * (fps ?? project.fps)).ceil();
    exportProgressNotifier.value = ExportProgress(
      doneFrames: 0,
      totalFrames: estTotal,
      phaseAr: 'تصدير إطارات PNG المتعدد...',
      activeWorkers: 4,
    );
    notifyListeners();

    try {
      final result = await exporterService.exportFrameSequenceBundle(
        project: project,
        imageCache: imageCache,
        overrideFps: fps,
        resolutionScale: resolutionScale,
        onProgress: (done, total) {
          exportProgressNotifier.value = ExportProgress(
            doneFrames: done,
            totalFrames: total,
            phaseAr: 'تصدير إطارات PNG...',
            activeWorkers: 4,
          );
        },
        isCancelled: () => _cancelExportRequested,
      );
      _statusBanner =
          'تم تصدير ${result.frameCount} إطار PNG بنجاح إلى ${result.outputDirectory}';
      return result;
    } catch (e) {
      _statusBanner = 'فشل التصدير: $e';
      return null;
    } finally {
      _isExporting = false;
      exportProgressNotifier.value = const ExportProgress();
      notifyListeners();
    }
  }

  void cancelExport() {
    _cancelExportRequested = true;
  }

  // --- Internal Callbacks ---

  void _handleProjectChanged(ParadoxProject next, int version) {
    if (_activeShotId != null && next.findShot(_activeShotId!) == null) {
      _activeShotId = null;
      commandEngine.activeShotId = null;
    }
    if (_selectedShotId != null && next.findShot(_selectedShotId!) == null) {
      _selectedShotId = null;
    }
    final scopeProj = activeTimelineProject;
    if (_selectedLayerId != null && scopeProj.findLayer(_selectedLayerId!) == null) {
      _selectedLayerId =
          scopeProj.layers.isNotEmpty ? scopeProj.layers.last.id : null;
    }
    _hasUnsavedChanges = true;
    _recomputeEvaluatedScene();
    _scheduleAutoSave();
    aiServer.broadcastStateEvent('project_updated', {
      'projectId': next.id,
      'stateVersion': version,
      'shotCount': next.shots.length,
      'activeShotId': _activeShotId,
      'layerCount': next.totalLayerCount,
      'audioTrackCount': next.audioTracks.length,
    });
    cloudBridge.notifyProjectChanged(next.name);
  }

  void _handlePlayheadCommand({double? time, bool? playing}) {
    if (time != null) {
      seek(time);
    }
    if (playing == true) {
      play();
    } else if (playing == false) {
      pause();
    }
  }

  void _handleSelectionCommand({
    String? layerId,
    String? trackId,
    String? shotId,
    bool? selectCamera,
  }) {
    if (shotId != null && _activeShotId == null) {
      selectShot(shotId);
    } else if (selectCamera == true) {
      this.selectCamera();
    } else if (layerId != null) {
      selectLayer(layerId);
    } else if (trackId != null) {
      selectAudioTrack(trackId);
    }
  }

  void _handleShotNavigationCommand({
    String? enterShotId,
    bool exitToMaster = false,
  }) {
    if (exitToMaster) {
      exitShot();
    } else if (enterShotId != null) {
      enterShot(enterShotId);
    }
  }

  void _recomputeEvaluatedScene() {
    evaluatedSceneNotifier.value =
        SceneEvaluator.evaluate(activeTimelineProject, _currentTime);
    _bumpCanvasRepaint();
  }

  @override
  void dispose() {
    _disposed = true;
    _autoSaveTimer?.cancel();
    _playbackTicker?.stop();
    _playbackTicker?.dispose();
    stylus.removeListener(_handleStylusChanged);
    stylus.dispose();
    playheadNotifier.dispose();
    evaluatedSceneNotifier.dispose();
    isPlayingNotifier.dispose();
    canvasRepaintNotifier.dispose();
    exportProgressNotifier.dispose();
    unawaited(cloudBridge.dispose());
    unawaited(aiServer.stop());
    unawaited(audioSyncService.dispose());
    imageCache.dispose();
    super.dispose();
  }
}
