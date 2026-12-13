import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/commands/command_engine.dart';
import '../core/commands/command_result.dart';
import '../core/engine/scene_evaluator.dart';
import '../core/math/bezier_curve.dart';
import '../core/math/path_fitter.dart';
import '../core/models/keyframe.dart';
import '../core/models/layer_node.dart';
import '../core/models/media_asset.dart';
import '../core/models/paradox_project.dart';
import '../services/ai_automation_server.dart';
import '../services/asset_image_cache.dart';
import '../services/audio_sync_service.dart';
import '../services/frame_exporter_service.dart';
import '../services/project_storage_service.dart';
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

/// Central application controller uniting Paradox's 2.5D scene engine,
/// unified CommandEngine, embedded AI HTTP/MCP server, audio synchronization,
/// stylus ergonomics, project persistence, and PNG frame sequence exporter.
class StudioController extends ChangeNotifier {
  StudioController({
    ParadoxProject? initialProject,
    bool autoStartAiServer = true,
    bool enableAudioPlayback = true,
  }) : stylus = StylusController() {
    storageService = ProjectStorageService();
    exporterService = FrameExporterService(storageService: storageService);
    audioSyncService = AudioSyncService(enabled: enableAudioPlayback);
    imageCache = AssetImageCache(onImageReady: (_) => notifyListeners());

    commandEngine = CommandEngine(
      initialProject: initialProject ?? ParadoxProject.createDemoProject(),
      onProjectChanged: _handleProjectChanged,
      onPlayheadCommand: _handlePlayheadCommand,
      onSelectionCommand: _handleSelectionCommand,
      onLogAdded: (_) => notifyListeners(),
    );

    aiServer = AiAutomationServer(
      commandEngine: commandEngine,
      onStatusChanged: notifyListeners,
    );

    stylus.addListener(notifyListeners);

    // Select the animated hero layer by default so curves & motion path shine immediately.
    if (project.findLayer('layer_glider') != null) {
      _selectedLayerId = 'layer_glider';
    } else if (project.layers.isNotEmpty) {
      _selectedLayerId = project.layers.first.id;
    }

    _recomputeEvaluatedScene();
    refreshSavedProjects();

    if (autoStartAiServer) {
      unawaited(startAiServer());
    }
  }

  late final CommandEngine commandEngine;
  late final AiAutomationServer aiServer;
  late final AudioSyncService audioSyncService;
  late final ProjectStorageService storageService;
  late final FrameExporterService exporterService;
  late final AssetImageCache imageCache;
  final StylusController stylus;

  double _currentTime = 0.0;
  bool _isPlaying = false;
  bool _loop = true;
  bool _autoKeyframe = true;
  bool _showMotionPaths = true;
  bool _showDepthGrid = true;
  double _timelinePixelsPerSecond = 110.0;

  String? _selectedLayerId;
  String? _selectedAudioTrackId;
  String? _selectedAudioClipId;
  bool _cameraSelected = false;
  AnimProperty _selectedCurveProperty = AnimProperty.x;
  CustomPanelTab _customTab = CustomPanelTab.properties;

  late EvaluatedScene _evaluatedScene;
  Timer? _playbackTimer;
  DateTime? _lastTick;

  String? _currentFilePath;
  String? _statusBanner;
  bool _isExporting = false;
  int _exportDoneFrames = 0;
  int _exportTotalFrames = 0;
  bool _cancelExportRequested = false;
  List<SavedProjectInfo> _savedProjects = const [];

  // Getters
  ParadoxProject get project => commandEngine.project;
  EvaluatedScene get evaluatedScene => _evaluatedScene;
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
  String? get statusBanner => _statusBanner;
  bool get isExporting => _isExporting;
  int get exportDoneFrames => _exportDoneFrames;
  int get exportTotalFrames => _exportTotalFrames;
  List<SavedProjectInfo> get savedProjects => _savedProjects;

  ImageLayer? get selectedLayer =>
      _selectedLayerId == null ? null : project.findLayer(_selectedLayerId!);

  EvaluatedLayer? get selectedEvaluatedLayer => _selectedLayerId == null
      ? null
      : _evaluatedScene.layerById[_selectedLayerId!];

  bool get canUndo => commandEngine.canUndo;
  bool get canRedo => commandEngine.canRedo;
  List<CommandLogEntry> get commandLogs => commandEngine.logs;

  // --- Selection & Panel Controls ---

  void setCustomTab(CustomPanelTab tab) {
    if (_customTab == tab) return;
    _customTab = tab;
    notifyListeners();
  }

  void selectLayer(String? layerId) {
    _selectedLayerId = layerId;
    _cameraSelected = false;
    if (layerId != null) {
      _selectedAudioTrackId = null;
      _selectedAudioClipId = null;
    }
    notifyListeners();
  }

  void selectCamera() {
    _cameraSelected = true;
    _selectedLayerId = null;
    _selectedAudioTrackId = null;
    _selectedAudioClipId = null;
    _customTab = CustomPanelTab.properties;
    notifyListeners();
  }

  void selectAudioClip(String trackId, String clipId) {
    _selectedAudioTrackId = trackId;
    _selectedAudioClipId = clipId;
    _cameraSelected = false;
    notifyListeners();
  }

  void selectAudioTrack(String trackId) {
    _selectedAudioTrackId = trackId;
    _selectedAudioClipId = null;
    _cameraSelected = false;
    notifyListeners();
  }

  void setSelectedCurveProperty(AnimProperty prop) {
    _selectedCurveProperty = prop;
    notifyListeners();
  }

  void setAutoKeyframe(bool value) {
    _autoKeyframe = value;
    notifyListeners();
  }

  void setShowMotionPaths(bool value) {
    _showMotionPaths = value;
    notifyListeners();
  }

  void setShowDepthGrid(bool value) {
    _showDepthGrid = value;
    notifyListeners();
  }

  void setLoop(bool value) {
    _loop = value;
    notifyListeners();
  }

  void setTimelineZoom(double pxPerSec) {
    _timelinePixelsPerSecond = pxPerSec.clamp(45.0, 260.0);
    notifyListeners();
  }

  void setStatusMessage(String message) {
    _statusBanner = message;
    notifyListeners();
  }

  // --- Playback & Timeline Scrubbing ---

  void seek(double timeSeconds) {
    _currentTime = timeSeconds.clamp(0.0, project.duration);
    _recomputeEvaluatedScene();
    if (_isPlaying) {
      unawaited(
        audioSyncService.sync(
          project: project,
          scene: _evaluatedScene,
          isPlaying: true,
          forceSeek: true,
        ),
      );
    }
    notifyListeners();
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
    if (_currentTime >= project.duration - 0.01) {
      _currentTime = 0.0;
    }
    _isPlaying = true;
    _lastTick = DateTime.now();
    _recomputeEvaluatedScene();
    unawaited(
      audioSyncService.sync(
        project: project,
        scene: _evaluatedScene,
        isPlaying: true,
        forceSeek: true,
      ),
    );
    _playbackTimer?.cancel();
    _playbackTimer = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _onPlaybackTick(),
    );
    notifyListeners();
  }

  void pause() {
    if (!_isPlaying) return;
    _isPlaying = false;
    _playbackTimer?.cancel();
    _playbackTimer = null;
    _lastTick = null;
    unawaited(audioSyncService.pauseAll());
    notifyListeners();
  }

  void stop() {
    pause();
    _currentTime = 0.0;
    _recomputeEvaluatedScene();
    unawaited(audioSyncService.stopAll());
    notifyListeners();
  }

  void _onPlaybackTick() {
    if (!_isPlaying) return;
    final now = DateTime.now();
    final dt = _lastTick == null
        ? 0.016
        : now.difference(_lastTick!).inMicroseconds / 1000000.0;
    _lastTick = now;

    var nextTime = _currentTime + dt.clamp(0.0, 0.1);
    var looped = false;
    if (nextTime >= project.duration) {
      if (_loop) {
        nextTime = nextTime % project.duration;
        looped = true;
      } else {
        nextTime = project.duration;
        pause();
      }
    }
    _currentTime = nextTime;
    _recomputeEvaluatedScene();
    unawaited(
      audioSyncService.sync(
        project: project,
        scene: _evaluatedScene,
        isPlaying: _isPlaying,
        forceSeek: looped,
      ),
    );
    notifyListeners();
  }

  // --- Unified Command Execution Helpers ---

  CommandResult dispatch(
    String type,
    Map<String, dynamic> params, {
    String source = 'ui',
    bool recordUndo = true,
  }) {
    final res = commandEngine.execute(
      type,
      params,
      source: source,
      recordUndo: recordUndo,
    );
    _statusBanner = res.message;
    notifyListeners();
    return res;
  }

  CommandResult undo() => dispatch('undo', const {});
  CommandResult redo() => dispatch('redo', const {});

  /// Parses and executes a raw JSON command or batch script from the AI Console.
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

  /// Applies a stylus-drawn freehand stroke on the Viewport to the selected
  /// layer as a silky-smooth Cubic Bézier spatial motion path.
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

    final remainingDur = (project.duration - _currentTime).clamp(1.2, project.duration);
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

    final baseZ = selectedEvaluatedLayer?.localTransform.z ?? layer.baseTransform.z;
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
      {
        'layerId': layer.id,
        'nodes': nodesJson,
      },
      source: 'stylus',
    );
  }

  /// Updates a single layer property, automatically keying it at current time
  /// if [autoKeyframe] is enabled or the track already has keyframes.
  void setLayerPropertyValue(
    String layerId,
    AnimProperty prop,
    double value, {
    String source = 'ui',
    bool recordUndo = true,
  }) {
    final layer = project.findLayer(layerId);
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
      );
    } else {
      dispatch(
        'update_layer',
        {'layerId': layerId, prop.key: value},
        source: source,
        recordUndo: recordUndo,
      );
    }
  }

  /// Adds an image asset to the 2.5D stage as a new layer.
  void addImageAssetToStage(MediaAsset asset) {
    final res = dispatch(
      'add_layer',
      {
        'name': asset.name,
        'assetId': asset.id,
        'width': asset.width.toDouble().clamp(160.0, 900.0),
        'height': asset.height.toDouble().clamp(160.0, 900.0),
        'z': 40.0,
        'startTime': 0.0,
        'endTime': project.duration,
      },
      source: 'ui',
    );
    final newId = res.data['layerId'] as String?;
    if (newId != null) {
      selectLayer(newId);
    }
  }

  /// Places an audio asset onto the selected (or first) audio track at playhead.
  void addAudioAssetToTimeline(MediaAsset asset) {
    String? trackId = _selectedAudioTrackId ??
        (project.audioTracks.isNotEmpty ? project.audioTracks.first.id : null);
    if (trackId == null) {
      final created = dispatch(
        'add_audio_track',
        {'name': 'مسار صوتي 1'},
        source: 'ui',
      );
      trackId = created.data['trackId'] as String?;
    }
    if (trackId == null) return;
    final clipRes = dispatch(
      'add_audio_clip',
      {
        'trackId': trackId,
        'assetId': asset.id,
        'startTime': _currentTime,
        'duration': asset.durationSeconds > 0.2
            ? asset.durationSeconds.clamp(0.5, project.duration)
            : 3.5,
      },
      source: 'ui',
    );
    final clipId = clipRes.data['clipId'] as String?;
    if (clipId != null) {
      selectAudioClip(trackId, clipId);
    }
  }

  /// Adds a quick keyframe for the selected layer's current 2.5D transform.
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

  /// Resolves the active easing curve for the Curve Editor in «مخصص».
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

  // --- Storage, Import & Export ---

  Future<void> refreshSavedProjects() async {
    _savedProjects = await storageService.listSavedProjects();
    notifyListeners();
  }

  Future<String?> saveCurrentProject() async {
    try {
      final path = await storageService.saveProject(
        project,
        customFilePath: _currentFilePath,
      );
      _currentFilePath = path;
      _statusBanner = 'تم حفظ المشروع بنجاح في $path';
      await refreshSavedProjects();
      notifyListeners();
      return path;
    } catch (e) {
      _statusBanner = 'تعذر حفظ المشروع: $e';
      notifyListeners();
      return null;
    }
  }

  Future<bool> openProjectFile(String filePath) async {
    try {
      final loaded = await storageService.loadProjectFromFile(filePath);
      _currentFilePath = filePath;
      dispatch('load_project', {'project': loaded.toJson()});
      _currentTime = 0.0;
      _recomputeEvaluatedScene();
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
      _currentFilePath = picked.path;
      dispatch('load_project', {'project': picked.project.toJson()});
      _currentTime = 0.0;
      _recomputeEvaluatedScene();
      notifyListeners();
      return true;
    } catch (e) {
      _statusBanner = 'تعذر استيراد ملف المشروع: $e';
      notifyListeners();
      return false;
    }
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

  Future<String?> exportCurrentFramePng() async {
    try {
      final path = await exporterService.exportSingleFrame(
        project: project,
        timeSeconds: _currentTime,
        imageCache: imageCache,
      );
      _statusBanner = 'تم تصدير الإطار الحالي كصورة PNG: $path';
      notifyListeners();
      return path;
    } catch (e) {
      _statusBanner = 'فشل تصدير الإطار: $e';
      notifyListeners();
      return null;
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
    _exportDoneFrames = 0;
    _exportTotalFrames = (project.duration * (fps ?? project.fps)).ceil();
    notifyListeners();

    try {
      final result = await exporterService.exportFrameSequenceBundle(
        project: project,
        imageCache: imageCache,
        overrideFps: fps,
        resolutionScale: resolutionScale,
        onProgress: (done, total) {
          _exportDoneFrames = done;
          _exportTotalFrames = total;
          notifyListeners();
        },
        isCancelled: () => _cancelExportRequested,
      );
      _statusBanner =
          'تم تصدير ${result.frameCount} إطار PNG وحزمة المشروع إلى ${result.outputDirectory}';
      return result;
    } catch (e) {
      _statusBanner = 'فشل التصدير: $e';
      return null;
    } finally {
      _isExporting = false;
      notifyListeners();
    }
  }

  void cancelExport() {
    _cancelExportRequested = true;
  }

  // --- Internal Callbacks ---

  void _handleProjectChanged(ParadoxProject next, int version) {
    if (_selectedLayerId != null && next.findLayer(_selectedLayerId!) == null) {
      _selectedLayerId = next.layers.isNotEmpty ? next.layers.last.id : null;
    }
    if (_currentTime > next.duration) {
      _currentTime = next.duration;
    }
    _recomputeEvaluatedScene();
    aiServer.broadcastStateEvent('project_updated', {
      'projectId': next.id,
      'stateVersion': version,
      'layerCount': next.layers.length,
      'audioTrackCount': next.audioTracks.length,
    });
    notifyListeners();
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
    bool? selectCamera,
  }) {
    if (selectCamera == true) {
      this.selectCamera();
    } else if (layerId != null) {
      selectLayer(layerId);
    } else if (trackId != null) {
      selectAudioTrack(trackId);
    }
  }

  void _recomputeEvaluatedScene() {
    _evaluatedScene = SceneEvaluator.evaluate(project, _currentTime);
  }

  @override
  void dispose() {
    _playbackTimer?.cancel();
    stylus.removeListener(notifyListeners);
    stylus.dispose();
    unawaited(aiServer.stop());
    unawaited(audioSyncService.dispose());
    imageCache.dispose();
    super.dispose();
  }
}
