import 'dart:math' as math;

import '../engine/scene_evaluator.dart';
import '../engine/wav_waveform_extractor.dart';
import '../math/bezier_curve.dart';
import '../math/transform_25d.dart';
import '../models/audio_track.dart';
import '../models/camera_25d.dart';
import '../models/keyframe.dart';
import '../models/layer_node.dart';
import '../models/media_asset.dart';
import '../models/paradox_project.dart';
import '../models/shot_clip.dart';
import 'command_result.dart';

typedef PlayheadCallback = void Function({double? time, bool? playing});
typedef SelectionCallback = void Function({
  String? layerId,
  String? trackId,
  String? shotId,
  bool? selectCamera,
});
typedef ShotNavigationCallback = void Function({
  String? enterShotId,
  bool exitToMaster,
});

/// Unified deterministic Command Engine for Paradox.
///
/// Every user gesture, inspector edit, stylus path stroke, and external AI
/// request executes through this engine so the entire application is 100%
/// scriptable, inspectable, auditable, and undoable.
class CommandEngine {
  CommandEngine({
    required ParadoxProject initialProject,
    this.onProjectChanged,
    this.onPlayheadCommand,
    this.onSelectionCommand,
    this.onShotNavigationCommand,
    this.onLogAdded,
    this.maxHistory = 80,
  }) : _project = initialProject;

  static const Set<String> _shotScopedCommands = {
    'add_layer',
    'update_layer',
    'delete_layer',
    'duplicate_layer',
    'reorder_layer',
    'move_layer_span',
    'set_layer_parent',
    'set_keyframe',
    'delete_keyframe',
    'set_keyframe_easing',
    'set_motion_path',
    'update_motion_path_node',
    'clear_motion_path',
    'update_camera',
    'set_camera_keyframe',
    'delete_camera_keyframe',
    'add_audio_track',
    'update_audio_track',
    'delete_audio_track',
    'add_audio_clip',
    'update_audio_clip',
    'delete_audio_clip',
    'apply_parallax_preset',
    'generate_smooth_orbit_path',
  };

  ParadoxProject _project;
  final int maxHistory;
  final void Function(ParadoxProject project, int stateVersion)?
      onProjectChanged;
  final PlayheadCallback? onPlayheadCommand;
  final SelectionCallback? onSelectionCommand;
  final ShotNavigationCallback? onShotNavigationCommand;
  final void Function(CommandLogEntry entry)? onLogAdded;

  final List<ParadoxProject> _undoStack = [];
  final List<ParadoxProject> _redoStack = [];
  final List<CommandLogEntry> _logs = [];

  int _stateVersion = 1;
  int _idCounter = 100;
  String? activeShotId;

  ParadoxProject get project => _project;
  int get stateVersion => _stateVersion;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  List<CommandLogEntry> get logs => List.unmodifiable(_logs);

  String _nextId(String prefix) {
    _idCounter++;
    return '${prefix}_$_idCounter';
  }

  /// Executes a command by [type] and [params] JSON payload.
  CommandResult execute(
    String type,
    Map<String, dynamic> params, {
    String source = 'ui',
    bool recordUndo = true,
  }) {
    if (type == 'undo') {
      return _executeUndo(source: source);
    }
    if (type == 'redo') {
      return _executeRedo(source: source);
    }
    if (type == 'batch') {
      return _executeBatch(params, source: source);
    }

    final snapshotBefore = _project;
    final outcome = _applySingle(type, params, _project);

    if (!outcome.ok) {
      _recordLog(
        source: source,
        type: type,
        ok: false,
        summary: outcome.message,
        params: params,
      );
      return CommandResult.failure(
        commandType: type,
        stateVersion: _stateVersion,
        errorCode: outcome.errorCode ?? 'command_failed',
        message: outcome.message,
      );
    }

    if (outcome.mutated && outcome.nextProject != null) {
      if (recordUndo) {
        _pushUndo(snapshotBefore);
      }
      _project = outcome.nextProject!;
      if (type == 'load_project' || type == 'reset_demo_project') {
        activeShotId = null;
      } else if (activeShotId != null && _project.findShot(activeShotId!) == null) {
        activeShotId = null;
      }
      _stateVersion++;
      onProjectChanged?.call(_project, _stateVersion);
    }

    if (outcome.enterShotId != null) {
      activeShotId = outcome.enterShotId;
      onShotNavigationCommand?.call(
        enterShotId: outcome.enterShotId,
        exitToMaster: false,
      );
    } else if (outcome.exitToMaster) {
      activeShotId = null;
      onShotNavigationCommand?.call(enterShotId: null, exitToMaster: true);
    }

    _recordLog(
      source: source,
      type: type,
      ok: true,
      summary: outcome.message,
      params: params,
    );

    return CommandResult.success(
      commandType: type,
      stateVersion: _stateVersion,
      message: outcome.message,
      data: outcome.data,
    );
  }

  CommandResult _executeBatch(
    Map<String, dynamic> params, {
    required String source,
  }) {
    final rawCommands = params['commands'] as List<dynamic>?;
    if (rawCommands == null || rawCommands.isEmpty) {
      return CommandResult.failure(
        commandType: 'batch',
        stateVersion: _stateVersion,
        errorCode: 'empty_batch',
        message: 'حزمة الأوامر فارغة.',
      );
    }

    final snapshotBefore = _project;
    var working = _project;
    var anyMutated = false;
    var batchActiveShotId = activeShotId;
    String? finalEnterShotId;
    var finalExitToMaster = false;
    final subResults = <Map<String, dynamic>>[];

    for (var i = 0; i < rawCommands.length; i++) {
      final item = rawCommands[i];
      if (item is! Map) {
        return CommandResult.failure(
          commandType: 'batch',
          stateVersion: _stateVersion,
          errorCode: 'invalid_batch_item',
          message: 'العنصر رقم $i في الحزمة ليس أمراً صالحاً.',
        );
      }
      final subType = (item['type'] ?? item['command'] ?? '').toString();
      final rawSubParams = item['params'];
      final subParams = rawSubParams is Map<String, dynamic>
          ? rawSubParams
          : (rawSubParams is Map
              ? Map<String, dynamic>.from(rawSubParams)
              : const <String, dynamic>{});
      final out = _applySingle(
        subType,
        subParams,
        working,
        overrideShotId: subParams.containsKey('shotId')
            ? null
            : (batchActiveShotId ?? ''),
      );
      if (!out.ok) {
        _recordLog(
          source: source,
          type: 'batch',
          ok: false,
          summary: 'فشل الأمر #$i ($subType): ${out.message}',
          params: params,
        );
        return CommandResult.failure(
          commandType: 'batch',
          stateVersion: _stateVersion,
          errorCode: out.errorCode ?? 'batch_step_failed',
          message: 'فشل تنفيذ الأمر رقم ${i + 1} ($subType): ${out.message}',
        );
      }
      if (out.enterShotId != null) {
        batchActiveShotId = out.enterShotId;
        finalEnterShotId = out.enterShotId;
        finalExitToMaster = false;
      } else if (out.exitToMaster) {
        batchActiveShotId = null;
        finalEnterShotId = null;
        finalExitToMaster = true;
      }
      if (out.mutated && out.nextProject != null) {
        working = out.nextProject!;
        anyMutated = true;
        if (batchActiveShotId != null && working.findShot(batchActiveShotId) == null) {
          batchActiveShotId = null;
        }
      }
      subResults.add({'command': subType, 'message': out.message, 'data': out.data});
    }

    if (anyMutated) {
      _pushUndo(snapshotBefore);
      _project = working;
      if (activeShotId != null && _project.findShot(activeShotId!) == null) {
        activeShotId = null;
      }
      _stateVersion++;
      onProjectChanged?.call(_project, _stateVersion);
    }

    if (finalExitToMaster) {
      activeShotId = null;
      onShotNavigationCommand?.call(enterShotId: null, exitToMaster: true);
    } else if (finalEnterShotId != null) {
      activeShotId = finalEnterShotId;
      onShotNavigationCommand?.call(
        enterShotId: finalEnterShotId,
        exitToMaster: false,
      );
    }

    final label = (params['label'] as String?) ?? 'تنفيذ ${rawCommands.length} أوامر';
    _recordLog(
      source: source,
      type: 'batch',
      ok: true,
      summary: label,
      params: {'count': rawCommands.length},
    );

    return CommandResult.success(
      commandType: 'batch',
      stateVersion: _stateVersion,
      message: label,
      data: {'executed': rawCommands.length, 'results': subResults},
    );
  }

  CommandResult _executeUndo({required String source}) {
    if (_undoStack.isEmpty) {
      return CommandResult.failure(
        commandType: 'undo',
        stateVersion: _stateVersion,
        errorCode: 'nothing_to_undo',
        message: 'لا يوجد إجراء للتراجع عنه.',
      );
    }
    _redoStack.add(_project);
    _project = _undoStack.removeLast();
    if (activeShotId != null && _project.findShot(activeShotId!) == null) {
      activeShotId = null;
    }
    _stateVersion++;
    onProjectChanged?.call(_project, _stateVersion);
    _recordLog(source: source, type: 'undo', ok: true, summary: 'تراجع عن آخر تعديل');
    return CommandResult.success(
      commandType: 'undo',
      stateVersion: _stateVersion,
      message: 'تم التراجع بنجاح.',
    );
  }

  CommandResult _executeRedo({required String source}) {
    if (_redoStack.isEmpty) {
      return CommandResult.failure(
        commandType: 'redo',
        stateVersion: _stateVersion,
        errorCode: 'nothing_to_redo',
        message: 'لا يوجد إجراء لإعادته.',
      );
    }
    _undoStack.add(_project);
    _project = _redoStack.removeLast();
    if (activeShotId != null && _project.findShot(activeShotId!) == null) {
      activeShotId = null;
    }
    _stateVersion++;
    onProjectChanged?.call(_project, _stateVersion);
    _recordLog(source: source, type: 'redo', ok: true, summary: 'إعادة الإجراء');
    return CommandResult.success(
      commandType: 'redo',
      stateVersion: _stateVersion,
      message: 'تمت الإعادة بنجاح.',
    );
  }

  void _pushUndo(ParadoxProject snapshot) {
    _undoStack.add(snapshot);
    if (_undoStack.length > maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  /// Captures a single undo checkpoint before a continuous gesture (canvas
  /// drag, timeline trim, numeric scrub) that applies `recordUndo: false` edits.
  void pushUndoSnapshot() {
    if (_undoStack.isNotEmpty && identical(_undoStack.last, _project)) {
      return;
    }
    _pushUndo(_project);
  }

  void _recordLog({
    required String source,
    required String type,
    required bool ok,
    required String summary,
    Map<String, dynamic> params = const {},
  }) {
    final entry = CommandLogEntry(
      timestamp: DateTime.now(),
      source: source,
      commandType: type,
      ok: ok,
      summary: summary,
      params: params,
    );
    _logs.insert(0, entry);
    if (_logs.length > 120) {
      _logs.removeLast();
    }
    onLogAdded?.call(entry);
  }

  _ApplyOutcome _applySingle(
    String type,
    Map<String, dynamic> p,
    ParadoxProject current, {
    String? overrideShotId,
  }) {
    final String? targetShotId;
    if (overrideShotId != null) {
      targetShotId = overrideShotId.isEmpty ? null : overrideShotId;
    } else if (p.containsKey('shotId')) {
      final rawShot = p['shotId'] as String?;
      targetShotId = (rawShot != null && rawShot.isNotEmpty) ? rawShot : null;
    } else {
      targetShotId = activeShotId;
    }

    if (_shotScopedCommands.contains(type) && targetShotId != null) {
      final shot = current.findShot(targetShotId);
      if (shot == null) {
        return _ApplyOutcome.error(
          'shot_not_found',
          'اللقطة غير موجودة: $targetShotId',
        );
      }
      final subOut = _applySingle(
        type,
        p,
        shot.toSubProject(current),
        overrideShotId: '',
      );
      if (!subOut.ok || !subOut.mutated || subOut.nextProject == null) {
        return subOut;
      }
      final updatedSub = subOut.nextProject!;
      final updatedShot = shot.copyWith(
        layers: updatedSub.layers,
        audioTracks: updatedSub.audioTracks,
        camera: updatedSub.camera,
      );
      final nextProj = _replaceShot(current, updatedShot).copyWith(
        assets: updatedSub.assets,
      );
      return _ApplyOutcome.mutated(
        nextProj,
        subOut.message,
        data: {...subOut.data, 'shotId': shot.id},
      );
    }

    switch (type) {
      case 'get_project_state':
        final includeBytes = (p['includeEmbeddedBytes'] as bool?) ?? false;
        final evalTime = (p['evaluateAt'] as num?)?.toDouble();
        final evalShotId = (p['shotId'] as String?);
        final data = <String, dynamic>{
          'activeShotId': activeShotId,
          'project': current.toJson(includeEmbeddedBytes: includeBytes),
        };
        if (evalTime != null) {
          final targetEvalProject =
              (evalShotId != null && evalShotId.isNotEmpty)
                  ? (current.findShot(evalShotId)?.toSubProject(current) ??
                      current)
                  : current;
          final scene = SceneEvaluator.evaluate(targetEvalProject, evalTime);
          data['evaluated'] = {
            'time': scene.time,
            if (evalShotId != null && evalShotId.isNotEmpty)
              'shotId': evalShotId,
            'camera': {
              'x': scene.camera.x,
              'y': scene.camera.y,
              'z': scene.camera.z,
              'zoom': scene.camera.zoom,
              'focalLength': scene.camera.focalLength,
              'rotX': scene.camera.rotXDeg,
              'rotY': scene.camera.rotYDeg,
              'rotZ': scene.camera.rotZDeg,
            },
            if (scene.activeShots.isNotEmpty)
              'activeShots': [
                for (final es in scene.activeShots)
                  {
                    'shotId': es.shot.id,
                    'name': es.shot.name,
                    'localTime': es.localTime,
                    'visibleLayerCount': es.scene.layersBackToFront.length,
                  },
              ],
            'visibleLayersBackToFront': [
              for (final el in scene.layersBackToFront)
                {
                  'id': el.layer.id,
                  'name': el.layer.name,
                  'worldPosition': el.worldPosition.toJson(),
                  'stageProjected': el.projectedCenter.stagePosition.toJson(),
                  'perspectiveScale': el.projectedCenter.perspectiveScale,
                  'opacity': el.effectiveOpacity,
                },
            ],
            'activeAudioClips': [
              for (final ac in scene.activeAudioClips)
                {
                  'trackId': ac.track.id,
                  'clipId': ac.clip.id,
                  if (ac.sourceShotId != null) 'shotId': ac.sourceShotId,
                  'gain': ac.effectiveGain,
                  'localTime': ac.clipLocalTime,
                },
            ],
          };
        }
        return _ApplyOutcome.readOnly('تمت قراءة حالة المشروع.', data: data);

      case 'update_project':
        final rawDur = (p['duration'] as num?)?.toDouble();
        final next = current.copyWith(
          name: p['name'] as String?,
          description: p['description'] as String?,
          duration: rawDur != null && rawDur > 0.1 ? rawDur : null,
          fps: (p['fps'] as num?)?.toInt().clamp(12, 120),
          stageWidth: (p['stageWidth'] as num?)?.toInt().clamp(320, 4096),
          stageHeight: (p['stageHeight'] as num?)?.toInt().clamp(240, 4096),
          backgroundColorValue: (p['backgroundColor'] as num?)?.toInt(),
        );
        return _ApplyOutcome.mutated(next, 'تم تحديث إعدادات المشروع.');

      case 'load_project':
        final raw = p['project'];
        if (raw is! Map<String, dynamic>) {
          return _ApplyOutcome.error('invalid_project', 'بيانات المشروع غير صالحة.');
        }
        final loaded = ParadoxProject.fromJson(raw);
        return _ApplyOutcome.mutated(loaded, 'تم تحميل المشروع «${loaded.name}».');

      case 'reset_demo_project':
        final demo = ParadoxProject.createDemoProject();
        return _ApplyOutcome.mutated(demo, 'تمت إعادة تهيئة المشهد التجريبي 2.5D.');

      case 'add_asset':
        final name = (p['name'] as String?)?.trim();
        if (name == null || name.isEmpty) {
          return _ApplyOutcome.error('missing_name', 'اسم الوسائط مطلوب.');
        }
        final id = (p['id'] as String?) ?? _nextId('asset');
        if (current.findAsset(id) != null) {
          return _ApplyOutcome.error('duplicate_id', 'المعرف $id مستخدم بالفعل.');
        }
        final typeEnum = MediaAssetType.fromKey(p['type'] as String?);
        final asset = MediaAsset(
          id: id,
          name: name,
          type: typeEnum,
          filePath: p['filePath'] as String?,
          remoteUrl: p['remoteUrl'] as String?,
          mimeType: p['mimeType'] as String?,
          sizeBytes: (p['sizeBytes'] as num?)?.toInt(),
          proceduralPreset: p['proceduralPreset'] as String?,
          embeddedBase64: p['embeddedBase64'] as String?,
          width: (p['width'] as num?)?.toInt() ?? 512,
          height: (p['height'] as num?)?.toInt() ?? 512,
          durationSeconds: (p['durationSeconds'] as num?)?.toDouble() ??
              (typeEnum == MediaAssetType.audio ? 4.0 : 0.0),
          waveformPeaks: (p['waveformPeaks'] as List<dynamic>?)
                  ?.map((e) => (e as num).toDouble())
                  .toList() ??
              const [],
          tags: (p['tags'] as List<dynamic>?)
                  ?.map((e) => e.toString())
                  .toList() ??
              const [],
        );
        final next = current.copyWith(assets: [...current.assets, asset]);
        return _ApplyOutcome.mutated(
          next,
          'تمت إضافة الوسائط «${asset.name}».',
          data: {'assetId': asset.id},
        );

      case 'remove_asset':
        final assetId = p['assetId'] as String?;
        if (assetId == null || current.findAsset(assetId) == null) {
          return _ApplyOutcome.error('asset_not_found', 'عنصر الوسائط غير موجود.');
        }
        final next = current.copyWith(
          assets: current.assets.where((a) => a.id != assetId).toList(),
        );
        return _ApplyOutcome.mutated(next, 'تم حذف عنصر الوسائط.');

      case 'add_layer':
        final name = (p['name'] as String?)?.trim() ?? 'طبقة جديدة';
        final layerId = (p['id'] as String?) ?? _nextId('layer');
        if (current.findLayer(layerId) != null) {
          return _ApplyOutcome.error('duplicate_id', 'معرف الطبقة $layerId موجود بالفعل.');
        }
        final isGroup = (p['isGroup'] as bool?) ?? false;
        var assets = current.assets;
        var assetId = p['assetId'] as String?;
        final preset = p['proceduralPreset'] as String?;
        if (isGroup) {
          assetId = '';
        } else {
          if ((assetId == null || current.findAsset(assetId) == null) &&
              preset != null) {
            final existing =
                assets.where((a) => a.proceduralPreset == preset).toList();
            if (existing.isNotEmpty) {
              assetId = existing.first.id;
            } else {
              final newAssetId = _nextId('asset');
              assets = [
                ...assets,
                MediaAsset(
                  id: newAssetId,
                  name: name,
                  type: MediaAssetType.image,
                  proceduralPreset: preset,
                ),
              ];
              assetId = newAssetId;
            }
          }
          assetId ??= assets
                  .where((a) => a.type == MediaAssetType.image)
                  .map((a) => a.id)
                  .firstOrNull ??
              '';
        }

        final parentId = p['parentId'] as String?;
        if (parentId != null && current.findLayer(parentId) == null) {
          return _ApplyOutcome.error('parent_not_found', 'الطبقة الأب غير موجودة.');
        }

        final colorVal = (p['accentColor'] as num?)?.toInt() ?? 0xFFA3A3A3;
        final rawStart = (p['startTime'] as num?)?.toDouble() ?? 0.0;
        final startTime = rawStart < 0.0 ? 0.0 : rawStart;
        final rawEnd = (p['endTime'] as num?)?.toDouble();
        final endTime = rawEnd != null
            ? math.max(startTime + 0.25, rawEnd)
            : (startTime > 0.01
                ? startTime + 5.0
                : math.max(5.0, current.effectiveDuration));

        final layer = ImageLayer(
          id: layerId,
          name: name,
          assetId: assetId,
          parentId: parentId,
          width: (p['width'] as num?)?.toDouble() ?? (isGroup ? 160.0 : 340.0),
          height: (p['height'] as num?)?.toDouble() ?? (isGroup ? 160.0 : 340.0),
          startTime: startTime,
          endTime: endTime,
          accentColorValue: colorVal,
          orientToPath: (p['orientToPath'] as bool?) ?? false,
          baseTransform: Transform25D(
            x: (p['x'] as num?)?.toDouble() ?? 0.0,
            y: (p['y'] as num?)?.toDouble() ?? 0.0,
            z: (p['z'] as num?)?.toDouble() ?? 0.0,
            scaleX: (p['scaleX'] as num?)?.toDouble() ?? 1.0,
            scaleY: (p['scaleY'] as num?)?.toDouble() ?? 1.0,
            rotXDeg: (p['rotX'] as num?)?.toDouble() ?? 0.0,
            rotYDeg: (p['rotY'] as num?)?.toDouble() ?? 0.0,
            rotZDeg: (p['rotZ'] as num?)?.toDouble() ?? 0.0,
            opacity: ((p['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0),
          ),
        );
        final next = current.copyWith(
          assets: assets,
          layers: [...current.layers, layer],
        );
        return _ApplyOutcome.mutated(
          next,
          'تمت إضافة الطبقة «${layer.name}».',
          data: {'layerId': layer.id},
        );

      case 'update_layer':
        final layerId = p['layerId'] as String?;
        final target = layerId == null ? null : current.findLayer(layerId);
        if (target == null) {
          return _ApplyOutcome.error('layer_not_found', 'الطبقة غير موجودة.');
        }
        final updatedTransform = target.baseTransform.copyWith(
          x: (p['x'] as num?)?.toDouble(),
          y: (p['y'] as num?)?.toDouble(),
          z: (p['z'] as num?)?.toDouble(),
          scaleX: (p['scaleX'] as num?)?.toDouble(),
          scaleY: (p['scaleY'] as num?)?.toDouble(),
          rotXDeg: (p['rotX'] as num?)?.toDouble(),
          rotYDeg: (p['rotY'] as num?)?.toDouble(),
          rotZDeg: (p['rotZ'] as num?)?.toDouble(),
          pivotX: (p['pivotX'] as num?)?.toDouble(),
          pivotY: (p['pivotY'] as num?)?.toDouble(),
          opacity: (p['opacity'] as num?)?.toDouble().clamp(0.0, 1.0),
        );
        final rawStart = (p['startTime'] as num?)?.toDouble();
        final rawEnd = (p['endTime'] as num?)?.toDouble();
        final nextStart =
            rawStart != null ? math.max(0.0, rawStart) : target.startTime;
        final nextEnd = rawEnd != null
            ? math.max(nextStart + 0.2, rawEnd)
            : math.max(nextStart + 0.2, target.endTime);

        final updated = target.copyWith(
          name: p['name'] as String?,
          visible: p['visible'] as bool?,
          locked: p['locked'] as bool?,
          orientToPath: p['orientToPath'] as bool?,
          width: (p['width'] as num?)?.toDouble(),
          height: (p['height'] as num?)?.toDouble(),
          startTime: nextStart,
          endTime: nextEnd,
          accentColorValue: (p['accentColor'] as num?)?.toInt(),
          baseTransform: updatedTransform,
        );
        final next = _replaceLayer(current, updated);
        return _ApplyOutcome.mutated(
          next,
          'تم تحديث الطبقة «${updated.name}».',
          data: {'layerId': updated.id},
        );

      case 'move_layer_span':
        final layerId = p['layerId'] as String?;
        final target = layerId == null ? null : current.findLayer(layerId);
        if (target == null) {
          return _ApplyOutcome.error('layer_not_found', 'الطبقة غير موجودة.');
        }
        final requestedStart = (p['startTime'] as num?)?.toDouble();
        if (requestedStart == null) {
          return _ApplyOutcome.error('missing_start', 'حدد startTime.');
        }
        final safeStart = math.max(0.0, requestedStart);
        final delta = safeStart - target.startTime;
        final span = math.max(0.25, target.endTime - target.startTime);
        final shiftKeys = (p['shiftKeyframes'] as bool?) ?? true;

        var nextTracks = target.tracks;
        var nextPath = target.motionPath;
        if (shiftKeys && delta.abs() > 1e-4) {
          nextTracks = {
            for (final entry in target.tracks.entries)
              entry.key: [
                for (final kf in entry.value)
                  kf.copyWith(time: math.max(0.0, kf.time + delta)),
              ],
          };
          nextPath = [
            for (final node in target.motionPath)
              node.copyWith(time: math.max(0.0, node.time + delta)),
          ];
        }

        final updated = target.copyWith(
          startTime: safeStart,
          endTime: safeStart + span,
          tracks: nextTracks,
          motionPath: nextPath,
        );
        return _ApplyOutcome.mutated(
          _replaceLayer(current, updated),
          'تم تحريك توقيت الطبقة «${target.name}».',
        );

      case 'reorder_layer':
        final layerId = p['layerId'] as String?;
        final newIndex = (p['newIndex'] as num?)?.toInt();
        if (layerId == null || newIndex == null) {
          return _ApplyOutcome.error('invalid_reorder', 'حدد layerId و newIndex.');
        }
        final list = List<ImageLayer>.from(current.layers);
        final oldIndex = list.indexWhere((l) => l.id == layerId);
        if (oldIndex < 0) {
          return _ApplyOutcome.error('layer_not_found', 'الطبقة غير موجودة.');
        }
        final item = list.removeAt(oldIndex);
        final clampedNew = newIndex.clamp(0, list.length);
        list.insert(clampedNew, item);
        return _ApplyOutcome.mutated(
          current.copyWith(layers: list),
          'تمت إعادة ترتيب الطبقة «${item.name}».',
        );

      case 'delete_layer':
        final layerId = p['layerId'] as String?;
        final target = layerId == null ? null : current.findLayer(layerId);
        if (target == null) {
          return _ApplyOutcome.error('layer_not_found', 'الطبقة غير موجودة.');
        }
        // Detach any children referencing this layer
        final remaining = current.layers
            .where((l) => l.id != layerId)
            .map((l) => l.parentId == layerId ? l.copyWith(parentId: null) : l)
            .toList();
        final next = current.copyWith(layers: remaining);
        return _ApplyOutcome.mutated(next, 'تم حذف الطبقة «${target.name}».');

      case 'duplicate_layer':
        final layerId = p['layerId'] as String?;
        final target = layerId == null ? null : current.findLayer(layerId);
        if (target == null) {
          return _ApplyOutcome.error('layer_not_found', 'الطبقة غير موجودة.');
        }
        final copy = target.copyWith(
          id: _nextId('layer'),
          name: '${target.name} (نسخة)',
          baseTransform: target.baseTransform.copyWith(
            x: target.baseTransform.x + 36,
            y: target.baseTransform.y + 24,
            z: target.baseTransform.z + 20,
          ),
        );
        final next = current.copyWith(layers: [...current.layers, copy]);
        return _ApplyOutcome.mutated(
          next,
          'تم نسخ الطبقة «${target.name}».',
          data: {'layerId': copy.id},
        );

      case 'set_layer_parent':
        final layerId = p['layerId'] as String?;
        final parentId = p['parentId'] as String?;
        final target = layerId == null ? null : current.findLayer(layerId);
        if (target == null) {
          return _ApplyOutcome.error('layer_not_found', 'الطبقة غير موجودة.');
        }
        if (parentId != null && current.findLayer(parentId) == null) {
          return _ApplyOutcome.error('parent_not_found', 'الطبقة الأب غير موجودة.');
        }
        if (SceneEvaluator.wouldCreateHierarchyCycle(current, layerId!, parentId)) {
          return _ApplyOutcome.error(
            'hierarchy_cycle',
            'لا يمكن ربط الطبقة لأن ذلك يسبب حلقة دائرية في شجرة الأب/الابن.',
          );
        }
        final updated = target.copyWith(parentId: parentId);
        return _ApplyOutcome.mutated(
          _replaceLayer(current, updated),
          parentId == null
              ? 'تم فك ارتباط الطبقة «${target.name}».'
              : 'تم ربط الطبقة «${target.name}» بالطبقة الأب.',
        );

      case 'set_keyframe':
        final layerId = p['layerId'] as String?;
        final propKey = p['property'] as String?;
        final time = (p['time'] as num?)?.toDouble();
        final value = (p['value'] as num?)?.toDouble();
        final target = layerId == null ? null : current.findLayer(layerId);
        final prop = propKey == null ? null : AnimProperty.fromKey(propKey);
        if (target == null || prop == null || time == null || value == null) {
          return _ApplyOutcome.error(
            'invalid_keyframe',
            'بيانات مفتاح الحركة غير مكتملة (layerId, property, time, value).',
          );
        }
        final clampedTime = math.max(0.0, time);
        final easing = _parseEasing(p['easing']);
        final nextTracks = Map<AnimProperty, List<ScalarKeyframe>>.from(
          target.tracks,
        );
        final existing = List<ScalarKeyframe>.from(nextTracks[prop] ?? const []);
        final idx = existing.indexWhere((k) => (k.time - clampedTime).abs() < 0.02);
        final kf = ScalarKeyframe(
          id: idx >= 0 ? existing[idx].id : _nextId('kf'),
          time: clampedTime,
          value: value,
          easing: easing ?? (idx >= 0 ? existing[idx].easing : CubicBezierEasing.smooth),
        );
        if (idx >= 0) {
          existing[idx] = kf;
        } else {
          existing.add(kf);
          existing.sort((a, b) => a.time.compareTo(b.time));
        }
        nextTracks[prop] = existing;
        final updated = target.copyWith(tracks: nextTracks);
        return _ApplyOutcome.mutated(
          _replaceLayer(current, updated),
          'تم تعيين مفتاح حركة لـ ${prop.labelAr} عند ${clampedTime.toStringAsFixed(2)}ث.',
          data: {'keyframeId': kf.id},
        );

      case 'delete_keyframe':
        final layerId = p['layerId'] as String?;
        final propKey = p['property'] as String?;
        final target = layerId == null ? null : current.findLayer(layerId);
        final prop = propKey == null ? null : AnimProperty.fromKey(propKey);
        if (target == null || prop == null) {
          return _ApplyOutcome.error('invalid_params', 'الطبقة أو الخاصية غير صالحة.');
        }
        final time = (p['time'] as num?)?.toDouble();
        final kfId = p['keyframeId'] as String?;
        final nextTracks = Map<AnimProperty, List<ScalarKeyframe>>.from(
          target.tracks,
        );
        final existing = List<ScalarKeyframe>.from(nextTracks[prop] ?? const []);
        existing.removeWhere(
          (k) =>
              (kfId != null && k.id == kfId) ||
              (time != null && (k.time - time).abs() < 0.03),
        );
        if (existing.isEmpty) {
          nextTracks.remove(prop);
        } else {
          nextTracks[prop] = existing;
        }
        return _ApplyOutcome.mutated(
          _replaceLayer(current, target.copyWith(tracks: nextTracks)),
          'تم حذف مفتاح الحركة.',
        );

      case 'set_keyframe_easing':
        final layerId = p['layerId'] as String?;
        final target = layerId == null ? null : current.findLayer(layerId);
        final easing = _parseEasing(p['easing']);
        if (target == null || easing == null) {
          return _ApplyOutcome.error('invalid_easing', 'بيانات منحنى التسارع غير صالحة.');
        }
        final propKey = p['property'] as String?;
        final time = (p['time'] as num?)?.toDouble();
        if (propKey == 'motionPath') {
          final nodes = List<MotionPathNode>.from(target.motionPath);
          var changed = false;
          for (var i = 0; i < nodes.length; i++) {
            if (time == null || (nodes[i].time - time).abs() < 0.05) {
              nodes[i] = nodes[i].copyWith(easing: easing);
              changed = true;
            }
          }
          if (!changed) {
            return _ApplyOutcome.error('node_not_found', 'لا توجد عقدة مسار عند هذا الزمن.');
          }
          return _ApplyOutcome.mutated(
            _replaceLayer(current, target.copyWith(motionPath: nodes)),
            'تم تحديث منحنى التسارع لمسار الحركة.',
          );
        }

        final prop = propKey == null ? null : AnimProperty.fromKey(propKey);
        final nextTracks = Map<AnimProperty, List<ScalarKeyframe>>.from(
          target.tracks,
        );
        var updatedCount = 0;
        final propsToUpdate = prop != null ? [prop] : nextTracks.keys.toList();
        for (final pr in propsToUpdate) {
          final list = List<ScalarKeyframe>.from(nextTracks[pr] ?? const []);
          for (var i = 0; i < list.length; i++) {
            if (time == null || (list[i].time - time).abs() < 0.05) {
              list[i] = list[i].copyWith(easing: easing);
              updatedCount++;
            }
          }
          nextTracks[pr] = list;
        }
        if (updatedCount == 0 && target.motionPath.isNotEmpty) {
          final nodes = target.motionPath
              .map((n) => n.copyWith(easing: easing))
              .toList();
          return _ApplyOutcome.mutated(
            _replaceLayer(current, target.copyWith(motionPath: nodes)),
            'تم تطبيق منحنى التسارع على مسار الحركة.',
          );
        }
        return _ApplyOutcome.mutated(
          _replaceLayer(current, target.copyWith(tracks: nextTracks)),
          'تم تحديث منحنى التسارع السلس ($updatedCount مفتاح).',
        );

      case 'set_motion_path':
        final layerId = p['layerId'] as String?;
        final target = layerId == null ? null : current.findLayer(layerId);
        final rawNodes = p['nodes'] as List<dynamic>?;
        if (target == null || rawNodes == null || rawNodes.isEmpty) {
          return _ApplyOutcome.error(
            'invalid_motion_path',
            'يجب تحديد layerId وقائمة nodes صالحة لمسار الحركة.',
          );
        }
        final nodes = rawNodes
            .whereType<Map<String, dynamic>>()
            .map(MotionPathNode.fromJson)
            .toList()
          ..sort((a, b) => a.time.compareTo(b.time));
        final updated = target.copyWith(
          motionPath: nodes,
          orientToPath: (p['orientToPath'] as bool?) ?? target.orientToPath,
        );
        return _ApplyOutcome.mutated(
          _replaceLayer(current, updated),
          'تم تطبيق مسار حركة منحني سلس (${nodes.length} نقاط) على «${target.name}».',
        );

      case 'update_motion_path_node':
        final layerId = p['layerId'] as String?;
        final nodeIndex = (p['nodeIndex'] as num?)?.toInt();
        final target = layerId == null ? null : current.findLayer(layerId);
        if (target == null ||
            nodeIndex == null ||
            nodeIndex < 0 ||
            nodeIndex >= target.motionPath.length) {
          return _ApplyOutcome.error('node_not_found', 'نقطة المسار غير موجودة.');
        }
        final nodes = List<MotionPathNode>.from(target.motionPath);
        final cur = nodes[nodeIndex];
        final rawNodeTime = (p['time'] as num?)?.toDouble();
        nodes[nodeIndex] = cur.copyWith(
          time: rawNodeTime != null ? math.max(0.0, rawNodeTime) : null,
          position: p['position'] is Map<String, dynamic>
              ? Vec3.fromJson(p['position'] as Map<String, dynamic>)
              : Vec3(
                  (p['x'] as num?)?.toDouble() ?? cur.position.x,
                  (p['y'] as num?)?.toDouble() ?? cur.position.y,
                  (p['z'] as num?)?.toDouble() ?? cur.position.z,
                ),
          inHandle: p['inHandle'] is Map<String, dynamic>
              ? Vec3.fromJson(p['inHandle'] as Map<String, dynamic>)
              : null,
          outHandle: p['outHandle'] is Map<String, dynamic>
              ? Vec3.fromJson(p['outHandle'] as Map<String, dynamic>)
              : null,
          easing: _parseEasing(p['easing']),
        );
        nodes.sort((a, b) => a.time.compareTo(b.time));
        return _ApplyOutcome.mutated(
          _replaceLayer(current, target.copyWith(motionPath: nodes)),
          'تم تعديل نقطة منحنى الحركة.',
        );

      case 'clear_motion_path':
        final layerId = p['layerId'] as String?;
        final target = layerId == null ? null : current.findLayer(layerId);
        if (target == null) {
          return _ApplyOutcome.error('layer_not_found', 'الطبقة غير موجودة.');
        }
        return _ApplyOutcome.mutated(
          _replaceLayer(current, target.copyWith(motionPath: const [])),
          'تم مسح مسار الحركة من «${target.name}».',
        );

      case 'update_camera':
        final cam = current.camera.copyWith(
          x: (p['x'] as num?)?.toDouble(),
          y: (p['y'] as num?)?.toDouble(),
          z: (p['z'] as num?)?.toDouble(),
          zoom: (p['zoom'] as num?)?.toDouble().clamp(0.2, 5.0),
          focalLength: (p['focalLength'] as num?)?.toDouble().clamp(300.0, 3000.0),
          rotXDeg: (p['rotX'] as num?)?.toDouble(),
          rotYDeg: (p['rotY'] as num?)?.toDouble(),
          rotZDeg: (p['rotZ'] as num?)?.toDouble(),
        );
        return _ApplyOutcome.mutated(
          current.copyWith(camera: cam),
          'تم تحديث الكاميرا 2.5D.',
        );

      case 'set_camera_keyframe':
        final propKey = p['property'] as String?;
        final prop = propKey == null ? null : CameraProperty.fromKey(propKey);
        final time = (p['time'] as num?)?.toDouble();
        final value = (p['value'] as num?)?.toDouble();
        if (prop == null || time == null || value == null) {
          return _ApplyOutcome.error('invalid_camera_kf', 'بيانات مفتاح الكاميرا غير مكتملة.');
        }
        final clampedTime = math.max(0.0, time);
        final easing = _parseEasing(p['easing']);
        final nextTracks = Map<CameraProperty, List<ScalarKeyframe>>.from(
          current.camera.tracks,
        );
        final existing = List<ScalarKeyframe>.from(nextTracks[prop] ?? const []);
        final idx = existing.indexWhere((k) => (k.time - clampedTime).abs() < 0.02);
        final kf = ScalarKeyframe(
          id: idx >= 0 ? existing[idx].id : _nextId('camkf'),
          time: clampedTime,
          value: value,
          easing: easing ?? CubicBezierEasing.cinematic,
        );
        if (idx >= 0) {
          existing[idx] = kf;
        } else {
          existing.add(kf);
          existing.sort((a, b) => a.time.compareTo(b.time));
        }
        nextTracks[prop] = existing;
        return _ApplyOutcome.mutated(
          current.copyWith(camera: current.camera.copyWith(tracks: nextTracks)),
          'تم تحديث مفتاح الكاميرا (${prop.labelAr}).',
        );

      case 'delete_camera_keyframe':
        final propKey = p['property'] as String?;
        final prop = propKey == null ? null : CameraProperty.fromKey(propKey);
        final time = (p['time'] as num?)?.toDouble();
        if (prop == null || time == null) {
          return _ApplyOutcome.error('invalid_params', 'حدد property و time.');
        }
        final nextTracks = Map<CameraProperty, List<ScalarKeyframe>>.from(
          current.camera.tracks,
        );
        final existing = List<ScalarKeyframe>.from(nextTracks[prop] ?? const []);
        existing.removeWhere((k) => (k.time - time).abs() < 0.03);
        if (existing.isEmpty) {
          nextTracks.remove(prop);
        } else {
          nextTracks[prop] = existing;
        }
        return _ApplyOutcome.mutated(
          current.copyWith(camera: current.camera.copyWith(tracks: nextTracks)),
          'تم حذف مفتاح الكاميرا.',
        );

      case 'add_audio_track':
        final track = AudioTrack(
          id: (p['id'] as String?) ?? _nextId('audio_track'),
          name: (p['name'] as String?) ?? 'مسار صوتي ${current.audioTracks.length + 1}',
          volume: ((p['volume'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 2.0),
          colorValue: (p['color'] as num?)?.toInt() ?? 0xFFA6B4C4,
        );
        return _ApplyOutcome.mutated(
          current.copyWith(audioTracks: [...current.audioTracks, track]),
          'تمت إضافة المسار الصوتي «${track.name}».',
          data: {'trackId': track.id},
        );

      case 'update_audio_track':
        final trackId = p['trackId'] as String?;
        final track = trackId == null ? null : current.findAudioTrack(trackId);
        if (track == null) {
          return _ApplyOutcome.error('track_not_found', 'المسار الصوتي غير موجود.');
        }
        final updated = track.copyWith(
          name: p['name'] as String?,
          volume: (p['volume'] as num?)?.toDouble().clamp(0.0, 2.0),
          muted: p['muted'] as bool?,
          solo: p['solo'] as bool?,
          locked: p['locked'] as bool?,
        );
        return _ApplyOutcome.mutated(
          _replaceAudioTrack(current, updated),
          'تم تحديث المسار الصوتي «${updated.name}».',
        );

      case 'delete_audio_track':
        final trackId = p['trackId'] as String?;
        if (trackId == null || current.findAudioTrack(trackId) == null) {
          return _ApplyOutcome.error('track_not_found', 'المسار الصوتي غير موجود.');
        }
        return _ApplyOutcome.mutated(
          current.copyWith(
            audioTracks:
                current.audioTracks.where((t) => t.id != trackId).toList(),
          ),
          'تم حذف المسار الصوتي.',
        );

      case 'add_audio_clip':
        final trackId = p['trackId'] as String?;
        final assetId = p['assetId'] as String?;
        final track = trackId == null ? null : current.findAudioTrack(trackId);
        final asset = assetId == null ? null : current.findAsset(assetId);
        if (track == null || asset == null) {
          return _ApplyOutcome.error(
            'audio_not_found',
            'تأكد من وجود المسار الصوتي وملف الصوت المحدد.',
          );
        }
        final rawAudioStart = (p['startTime'] as num?)?.toDouble() ?? 0.0;
        final rawAudioDur = (p['duration'] as num?)?.toDouble() ??
            (asset.durationSeconds > 0 ? asset.durationSeconds : 3.0);
        final clip = AudioClip(
          id: (p['id'] as String?) ?? _nextId('clip'),
          assetId: asset.id,
          name: (p['name'] as String?) ?? asset.name,
          startTime: math.max(0.0, rawAudioStart),
          duration: math.max(0.1, rawAudioDur),
          trimStart: math.max(0.0, (p['trimStart'] as num?)?.toDouble() ?? 0.0),
          volume: ((p['volume'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 2.0),
          fadeIn: (p['fadeIn'] as num?)?.toDouble() ?? 0.15,
          fadeOut: (p['fadeOut'] as num?)?.toDouble() ?? 0.2,
        );
        final updated = track.copyWith(clips: [...track.clips, clip]);
        return _ApplyOutcome.mutated(
          _replaceAudioTrack(current, updated),
          'تمت إضافة المقطع الصوتي «${clip.name}».',
          data: {'clipId': clip.id},
        );

      case 'update_audio_clip':
        final trackId = p['trackId'] as String?;
        final clipId = p['clipId'] as String?;
        final track = trackId == null ? null : current.findAudioTrack(trackId);
        if (track == null || clipId == null) {
          return _ApplyOutcome.error('clip_not_found', 'المقطع الصوتي غير موجود.');
        }
        var found = false;
        final nextClips = track.clips.map((c) {
          if (c.id != clipId) return c;
          found = true;
          final s = (p['startTime'] as num?)?.toDouble();
          final d = (p['duration'] as num?)?.toDouble();
          final ts = (p['trimStart'] as num?)?.toDouble();
          return c.copyWith(
            startTime: s != null ? math.max(0.0, s) : null,
            duration: d != null ? math.max(0.1, d) : null,
            trimStart: ts != null ? math.max(0.0, ts) : null,
            volume: (p['volume'] as num?)?.toDouble().clamp(0.0, 2.0),
            fadeIn: (p['fadeIn'] as num?)?.toDouble().clamp(0.0, 10.0),
            fadeOut: (p['fadeOut'] as num?)?.toDouble().clamp(0.0, 10.0),
          );
        }).toList();
        if (!found) {
          return _ApplyOutcome.error('clip_not_found', 'المقطع الصوتي غير موجود.');
        }
        return _ApplyOutcome.mutated(
          _replaceAudioTrack(current, track.copyWith(clips: nextClips)),
          'تم تحديث توقيت المقطع الصوتي.',
        );

      case 'delete_audio_clip':
        final trackId = p['trackId'] as String?;
        final clipId = p['clipId'] as String?;
        final track = trackId == null ? null : current.findAudioTrack(trackId);
        if (track == null || clipId == null) {
          return _ApplyOutcome.error('clip_not_found', 'المقطع الصوتي غير موجود.');
        }
        final updated = track.copyWith(
          clips: track.clips.where((c) => c.id != clipId).toList(),
        );
        return _ApplyOutcome.mutated(
          _replaceAudioTrack(current, updated),
          'تم حذف المقطع الصوتي.',
        );

      case 'apply_parallax_preset':
        final spread = ((p['depthSpread'] as num?)?.toDouble() ?? 620.0)
            .clamp(120.0, 1200.0);
        final sweepX = ((p['cameraSweepX'] as num?)?.toDouble() ?? 115.0)
            .clamp(10.0, 450.0);
        final dollyZ = ((p['cameraDollyZ'] as num?)?.toDouble() ?? 70.0)
            .clamp(0.0, 250.0);
        final rootLayers = current.layers.where((l) => l.parentId == null).toList();
        final nextLayers = <ImageLayer>[];
        for (final layer in current.layers) {
          if (layer.parentId != null) {
            nextLayers.add(layer);
            continue;
          }
          final idx = rootLayers.indexWhere((r) => r.id == layer.id);
          final frac = rootLayers.length <= 1
              ? 0.5
              : idx / (rootLayers.length - 1);
          final targetZ = -spread * 0.65 + frac * spread;
          nextLayers.add(
            layer.copyWith(
              baseTransform: layer.baseTransform.copyWith(z: targetZ),
            ),
          );
        }
        final dur = current.effectiveDuration;
        final nextCam = current.camera.copyWith(
          tracks: {
            ...current.camera.tracks,
            CameraProperty.x: [
              ScalarKeyframe(id: _nextId('ck'), time: 0, value: -sweepX, easing: CubicBezierEasing.cinematic),
              ScalarKeyframe(id: _nextId('ck'), time: dur * 0.5, value: sweepX, easing: CubicBezierEasing.cinematic),
              ScalarKeyframe(id: _nextId('ck'), time: dur, value: -sweepX, easing: CubicBezierEasing.smooth),
            ],
            CameraProperty.z: [
              ScalarKeyframe(id: _nextId('ck'), time: 0, value: -dollyZ * 0.4, easing: CubicBezierEasing.smooth),
              ScalarKeyframe(id: _nextId('ck'), time: dur * 0.5, value: dollyZ, easing: CubicBezierEasing.smooth),
              ScalarKeyframe(id: _nextId('ck'), time: dur, value: -dollyZ * 0.4, easing: CubicBezierEasing.smooth),
            ],
            CameraProperty.rotY: [
              ScalarKeyframe(id: _nextId('ck'), time: 0, value: -4.2, easing: CubicBezierEasing.cinematic),
              ScalarKeyframe(id: _nextId('ck'), time: dur * 0.5, value: 4.2, easing: CubicBezierEasing.cinematic),
              ScalarKeyframe(id: _nextId('ck'), time: dur, value: -4.2, easing: CubicBezierEasing.cinematic),
            ],
          },
        );
        return _ApplyOutcome.mutated(
          current.copyWith(layers: nextLayers, camera: nextCam),
          'تم توزيع العمق 2.5D وتوليد حركة كاميرا بارالاكس سينمائية.',
        );

      case 'generate_smooth_orbit_path':
        final layerId = p['layerId'] as String?;
        final target = layerId == null ? null : current.findLayer(layerId);
        if (target == null) {
          return _ApplyOutcome.error('layer_not_found', 'الطبقة غير موجودة.');
        }
        final rx = (p['radiusX'] as num?)?.toDouble() ?? 260.0;
        final ry = (p['radiusY'] as num?)?.toDouble() ?? 110.0;
        final dz = (p['depthWave'] as num?)?.toDouble() ?? 75.0;
        final pattern = (p['pattern'] as String?) ?? 'figure8';
        final baseZ = target.baseTransform.z;
        final dur = current.effectiveDuration;

        final List<MotionPathNode> nodes;
        if (pattern == 'arc') {
          nodes = [
            MotionPathNode(
              id: _nextId('mp'),
              time: 0.0,
              position: Vec3(-rx, ry * 0.5, baseZ - dz * 0.5),
              outHandle: Vec3(rx * 0.55, -ry * 1.1, dz * 0.6),
              easing: CubicBezierEasing.cinematic,
            ),
            MotionPathNode(
              id: _nextId('mp'),
              time: dur * 0.5,
              position: Vec3(0, -ry * 0.75, baseZ + dz),
              inHandle: Vec3(-rx * 0.45, 0, 0),
              outHandle: Vec3(rx * 0.45, 0, 0),
              easing: CubicBezierEasing.smooth,
            ),
            MotionPathNode(
              id: _nextId('mp'),
              time: dur,
              position: Vec3(rx, ry * 0.5, baseZ - dz * 0.5),
              inHandle: Vec3(-rx * 0.55, -ry * 1.1, dz * 0.6),
              easing: CubicBezierEasing.easeOut,
            ),
          ];
        } else if (pattern == 'orbit') {
          const k = 0.55228;
          nodes = [
            MotionPathNode(
              id: _nextId('mp'),
              time: 0.0,
              position: Vec3(rx, 0, baseZ),
              inHandle: Vec3(0, -ry * k, -dz * 0.4),
              outHandle: Vec3(0, ry * k, dz * 0.4),
              easing: CubicBezierEasing.smooth,
            ),
            MotionPathNode(
              id: _nextId('mp'),
              time: dur * 0.25,
              position: Vec3(0, ry, baseZ + dz),
              inHandle: Vec3(rx * k, 0, 0),
              outHandle: Vec3(-rx * k, 0, 0),
              easing: CubicBezierEasing.smooth,
            ),
            MotionPathNode(
              id: _nextId('mp'),
              time: dur * 0.5,
              position: Vec3(-rx, 0, baseZ),
              inHandle: Vec3(0, ry * k, dz * 0.4),
              outHandle: Vec3(0, -ry * k, -dz * 0.4),
              easing: CubicBezierEasing.smooth,
            ),
            MotionPathNode(
              id: _nextId('mp'),
              time: dur * 0.75,
              position: Vec3(0, -ry, baseZ - dz),
              inHandle: Vec3(-rx * k, 0, 0),
              outHandle: Vec3(rx * k, 0, 0),
              easing: CubicBezierEasing.smooth,
            ),
            MotionPathNode(
              id: _nextId('mp'),
              time: dur,
              position: Vec3(rx, 0, baseZ),
              inHandle: Vec3(0, -ry * k, -dz * 0.4),
              outHandle: Vec3(0, ry * k, dz * 0.4),
              easing: CubicBezierEasing.smooth,
            ),
          ];
        } else {
          // Smooth Lissajous figure-8 in 2.5D depth space
          final pts = <Vec3>[];
          const segs = 4;
          for (var i = 0; i <= segs; i++) {
            final a = (i / segs) * math.pi * 2.0;
            pts.add(Vec3(
              math.sin(a) * rx,
              math.sin(a * 2.0) * ry,
              baseZ + math.cos(a) * dz,
            ));
          }
          nodes = List.generate(segs + 1, (i) {
            final prev = pts[(i - 1 + segs) % segs];
            final nextPt = pts[(i + 1) % segs];
            final tan = (nextPt - prev) * 0.22;
            return MotionPathNode(
              id: _nextId('mp'),
              time: dur * (i / segs),
              position: pts[i],
              inHandle: tan * -1.0,
              outHandle: tan,
              easing: CubicBezierEasing.cinematic,
            );
          });
        }
        return _ApplyOutcome.mutated(
          _replaceLayer(
            current,
            target.copyWith(motionPath: nodes, orientToPath: true),
          ),
          'تم توليد مسار 2.5D سلس ($pattern) للطبقة «${target.name}».',
        );

      case 'analyze_audio_beats':
        final assetId = p['assetId'] as String?;
        final asset = assetId == null ? null : current.findAsset(assetId);
        if (asset == null || asset.type != MediaAssetType.audio) {
          return _ApplyOutcome.error(
            'audio_not_found',
            'ملف الصوت غير موجود في المشروع.',
          );
        }
        final sensitivity =
            ((p['sensitivity'] as num?)?.toDouble() ?? 0.65).clamp(0.1, 0.95);
        final duration = asset.durationSeconds > 0.1 ? asset.durationSeconds : 4.0;
        final peaks = asset.waveformPeaks.isNotEmpty
            ? asset.waveformPeaks
            : WavWaveformExtractor.generateFallbackWaveform(
                null,
                bucketCount: 64,
                seed: asset.id,
              );
        var minPeak = 1.0;
        var maxPeak = 0.0;
        for (final v in peaks) {
          if (v < minPeak) minPeak = v;
          if (v > maxPeak) maxPeak = v;
        }
        final range = math.max(0.05, maxPeak - minPeak);
        final threshold = minPeak + range * (1.0 - sensitivity * 0.7);
        final beats = <Map<String, dynamic>>[];
        var lastBeatTime = -1.0;
        const minSpacing = 0.18;

        for (var i = 0; i < peaks.length; i++) {
          final v = peaks[i];
          if (v < threshold) continue;
          final prev = i > 0 ? peaks[i - 1] : 0.0;
          final nextVal = i + 1 < peaks.length ? peaks[i + 1] : 0.0;
          final isLocalPeak = v >= prev && v >= nextVal && (v > prev || v > nextVal || i == 0);
          if (!isLocalPeak) continue;
          final t = ((i / math.max(1, peaks.length)) * duration);
          if (lastBeatTime >= 0 && (t - lastBeatTime) < minSpacing) continue;
          lastBeatTime = t;
          beats.add({
            'time': (t * 1000).round() / 1000.0,
            'strength': (v * 1000).round() / 1000.0,
          });
        }

        double? estimatedBpm;
        if (beats.length >= 2) {
          var totalInterval = 0.0;
          for (var i = 1; i < beats.length; i++) {
            totalInterval +=
                (beats[i]['time'] as double) - (beats[i - 1]['time'] as double);
          }
          final avgInterval = totalInterval / (beats.length - 1);
          if (avgInterval > 0.05) {
            estimatedBpm = ((60.0 / avgInterval).clamp(40.0, 220.0) * 10).round() / 10.0;
          }
        }

        return _ApplyOutcome.readOnly(
          'تم تحليل إيقاع «${asset.name}» (${beats.length} ضربة).',
          data: {
            'assetId': asset.id,
            'name': asset.name,
            'durationSeconds': duration,
            'estimatedBpm': estimatedBpm,
            'beatCount': beats.length,
            'beats': beats,
            'waveformPeaks': peaks,
          },
        );

      case 'add_shot':
        final shotId = (p['id'] as String?) ?? _nextId('shot');
        if (current.findShot(shotId) != null) {
          return _ApplyOutcome.error('duplicate_id', 'معرف اللقطة $shotId مستخدم بالفعل.');
        }
        final name = (p['name'] as String?)?.trim().isNotEmpty == true
            ? (p['name'] as String).trim()
            : 'لقطة ${current.shots.length + 1}';
        final defaultStart = current.shots.isEmpty
            ? 0.0
            : current.shots.map((s) => s.endTime).reduce(math.max);
        final startTime = math.max(
          0.0,
          (p['startTime'] as num?)?.toDouble() ?? defaultStart,
        );
        final duration = math.max(
          0.25,
          (p['duration'] as num?)?.toDouble() ?? 4.0,
        );
        final trimStart = math.max(
          0.0,
          (p['trimStart'] as num?)?.toDouble() ?? 0.0,
        );
        final accentColor = (p['accentColor'] as num?)?.toInt() ??
            ShotClip.paletteColors[
                current.shots.length % ShotClip.paletteColors.length];
        final bgColor = (p['backgroundColor'] as num?)?.toInt();

        var nextAssets = current.assets;
        final starterLayers = <ImageLayer>[];
        if ((p['withStarterLayer'] as bool?) == true) {
          var starterAssetId = nextAssets
              .where((a) => a.type == MediaAssetType.image)
              .map((a) => a.id)
              .firstOrNull;
          if (starterAssetId == null) {
            final newAssetId = _nextId('asset');
            nextAssets = [
              ...nextAssets,
              const MediaAsset(
                id: 'starter_crystal_shot',
                name: 'بلورة طاقة',
                type: MediaAssetType.image,
                proceduralPreset: 'floating_crystal',
                width: 280,
                height: 280,
              ).copyWith(id: newAssetId),
            ];
            starterAssetId = newAssetId;
          }
          starterLayers.add(
            ImageLayer(
              id: _nextId('layer'),
              name: '$name - عنصر',
              assetId: starterAssetId,
              width: 260,
              height: 260,
              startTime: 0.0,
              endTime: duration,
              accentColorValue: accentColor,
            ),
          );
        }

        final shot = ShotClip(
          id: shotId,
          name: name,
          startTime: startTime,
          duration: duration,
          trimStart: trimStart,
          accentColorValue: accentColor,
          backgroundColorValue: bgColor,
          layers: starterLayers,
        );
        return _ApplyOutcome.mutated(
          current.copyWith(
            assets: nextAssets,
            shots: [...current.shots, shot],
          ),
          'تمت إضافة اللقطة «${shot.name}».',
          data: {'shotId': shot.id},
        );

      case 'update_shot':
        final shotId = p['shotId'] as String?;
        final target = shotId == null ? null : current.findShot(shotId);
        if (target == null) {
          return _ApplyOutcome.error('shot_not_found', 'اللقطة غير موجودة.');
        }
        final fitToContent = (p['fitDurationToContent'] as bool?) ?? false;
        final rawStart = (p['startTime'] as num?)?.toDouble();
        final rawDur = fitToContent
            ? math.max(0.5, target.internalDuration)
            : (p['duration'] as num?)?.toDouble();
        final rawTrim = (p['trimStart'] as num?)?.toDouble();
        final clearBg = (p['clearBackground'] as bool?) ?? false;
        final updated = target.copyWith(
          name: p['name'] as String?,
          startTime: rawStart != null ? math.max(0.0, rawStart) : null,
          duration: rawDur != null ? math.max(0.25, rawDur) : null,
          trimStart: rawTrim != null ? math.max(0.0, rawTrim) : null,
          visible: p['visible'] as bool?,
          locked: p['locked'] as bool?,
          accentColorValue: (p['accentColor'] as num?)?.toInt(),
          backgroundColorValue: (p['backgroundColor'] as num?)?.toInt(),
          clearBackgroundColor: clearBg,
        );
        return _ApplyOutcome.mutated(
          _replaceShot(current, updated),
          'تم تحديث اللقطة «${updated.name}».',
          data: {'shotId': updated.id},
        );

      case 'delete_shot':
        final shotId = p['shotId'] as String?;
        final target = shotId == null ? null : current.findShot(shotId);
        if (target == null) {
          return _ApplyOutcome.error('shot_not_found', 'اللقطة غير موجودة.');
        }
        return _ApplyOutcome.mutated(
          current.copyWith(
            shots: current.shots.where((s) => s.id != shotId).toList(),
          ),
          'تم حذف اللقطة «${target.name}».',
        );

      case 'duplicate_shot':
        final shotId = p['shotId'] as String?;
        final target = shotId == null ? null : current.findShot(shotId);
        if (target == null) {
          return _ApplyOutcome.error('shot_not_found', 'اللقطة غير موجودة.');
        }
        final nextStart = math.max(
          0.0,
          (p['startTime'] as num?)?.toDouble() ?? target.endTime,
        );
        final nextName =
            (p['name'] as String?) ?? '${target.name} (نسخة)';
        final cloned = _cloneShotWithFreshIds(
          target,
          id: _nextId('shot'),
          name: nextName,
          startTime: nextStart,
        );
        return _ApplyOutcome.mutated(
          current.copyWith(shots: [...current.shots, cloned]),
          'تم نسخ اللقطة «${target.name}».',
          data: {'shotId': cloned.id},
        );

      case 'reorder_shot':
        final shotId = p['shotId'] as String?;
        final newIndex = (p['newIndex'] as num?)?.toInt();
        if (shotId == null || newIndex == null) {
          return _ApplyOutcome.error('invalid_reorder', 'حدد shotId و newIndex.');
        }
        final list = List<ShotClip>.from(current.shots);
        final oldIndex = list.indexWhere((s) => s.id == shotId);
        if (oldIndex < 0) {
          return _ApplyOutcome.error('shot_not_found', 'اللقطة غير موجودة.');
        }
        final item = list.removeAt(oldIndex);
        list.insert(newIndex.clamp(0, list.length), item);
        if ((p['autoChainTimes'] as bool?) == true) {
          var cursor = 0.0;
          for (var i = 0; i < list.length; i++) {
            list[i] = list[i].copyWith(startTime: cursor);
            cursor += list[i].duration;
          }
        }
        return _ApplyOutcome.mutated(
          current.copyWith(shots: list),
          'تمت إعادة ترتيب اللقطة «${item.name}».',
        );

      case 'pack_layers_into_shot':
        final rawIds = (p['layerIds'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toSet();
        final packAll = rawIds == null || rawIds.isEmpty;
        final packed = packAll
            ? List<ImageLayer>.from(current.layers)
            : current.layers.where((l) => rawIds.contains(l.id)).toList();
        if (packed.isEmpty) {
          return _ApplyOutcome.error(
            'no_layers_to_pack',
            'لا توجد طبقات في المشهد الرئيسي لتحويلها إلى لقطة.',
          );
        }
        final packedIds = {for (final l in packed) l.id};
        var minStart = double.infinity;
        var maxEnd = 0.0;
        for (final l in packed) {
          if (l.startTime < minStart) minStart = l.startTime;
          if (l.endTime > maxEnd) maxEnd = l.endTime;
        }
        if (!minStart.isFinite) minStart = 0.0;
        if (maxEnd <= minStart + 0.1) {
          maxEnd = math.max(minStart + 4.0, current.effectiveDuration);
        }
        final shotStart = math.max(
          0.0,
          (p['startTime'] as num?)?.toDouble() ?? minStart,
        );
        final shotDur = math.max(0.5, maxEnd - minStart);
        final includeCamera = (p['includeCamera'] as bool?) ?? packAll;

        final shiftedLayers = [
          for (final l in packed)
            _shiftLayerTime(
              l.parentId != null && !packedIds.contains(l.parentId)
                  ? l.copyWith(parentId: null)
                  : l,
              -minStart,
            ),
        ];
        final packedCam = includeCamera
            ? _shiftCameraTime(current.camera, -minStart)
            : const Camera25D();
        final shotName = (p['name'] as String?)?.trim().isNotEmpty == true
            ? (p['name'] as String).trim()
            : 'لقطة ${current.shots.length + 1}';
        final newShot = ShotClip(
          id: _nextId('shot'),
          name: shotName,
          startTime: shotStart,
          duration: shotDur,
          accentColorValue: ShotClip.paletteColors[
              current.shots.length % ShotClip.paletteColors.length],
          camera: packedCam,
          layers: shiftedLayers,
        );

        final remainingLayers = current.layers
            .where((l) => !packedIds.contains(l.id))
            .map(
              (l) => l.parentId != null && packedIds.contains(l.parentId)
                  ? l.copyWith(parentId: null)
                  : l,
            )
            .toList();

        return _ApplyOutcome.mutated(
          current.copyWith(
            layers: remainingLayers,
            camera: includeCamera ? const Camera25D() : null,
            shots: [...current.shots, newShot],
          ),
          'تم تجميع ${shiftedLayers.length} طبقات في «${newShot.name}».',
          data: {
            'shotId': newShot.id,
            'packedLayerCount': shiftedLayers.length,
          },
        );

      case 'split_shot':
        final shotId = p['shotId'] as String?;
        final target = shotId == null ? null : current.findShot(shotId);
        final splitTime = (p['time'] as num?)?.toDouble();
        if (target == null) {
          return _ApplyOutcome.error('shot_not_found', 'اللقطة غير موجودة.');
        }
        if (splitTime == null ||
            splitTime < target.startTime + 0.25 ||
            splitTime > target.endTime - 0.25) {
          return _ApplyOutcome.error(
            'invalid_split_time',
            'ضع المؤشر داخل اللقطة (بعيداً عن الطرفين بـ 0.25ث على الأقل) لتقسيمها.',
          );
        }
        final leftDur = splitTime - target.startTime;
        final rightDur = target.endTime - splitTime;
        final left = target.copyWith(duration: leftDur);
        final right = _cloneShotWithFreshIds(
          target,
          id: _nextId('shot'),
          name: '${target.name} (2)',
          startTime: splitTime,
          duration: rightDur,
          trimStart: target.trimStart + leftDur,
        );
        final nextShots = <ShotClip>[];
        for (final s in current.shots) {
          if (s.id == target.id) {
            nextShots.add(left);
            nextShots.add(right);
          } else {
            nextShots.add(s);
          }
        }
        return _ApplyOutcome.mutated(
          current.copyWith(shots: nextShots),
          'تم تقسيم اللقطة «${target.name}» إلى لقطتين.',
          data: {'leftShotId': left.id, 'rightShotId': right.id},
        );

      case 'enter_shot':
        final shotId = p['shotId'] as String?;
        final target = shotId == null ? null : current.findShot(shotId);
        if (target == null) {
          return _ApplyOutcome.error('shot_not_found', 'اللقطة غير موجودة.');
        }
        return _ApplyOutcome.readOnly(
          'تم فتح التايم لاين الداخلي لـ «${target.name}».',
          data: {'shotId': target.id},
          enterShotId: target.id,
        );

      case 'exit_shot':
        return _ApplyOutcome.readOnly(
          'تمت العودة إلى المشهد الرئيسي.',
          exitToMaster: true,
        );

      case 'set_playhead':
        onPlayheadCommand?.call(
          time: (p['time'] as num?)?.toDouble(),
          playing: p['playing'] as bool?,
        );
        return _ApplyOutcome.readOnly('تم تحديث مؤشر التشغيل.');

      case 'select_target':
        onSelectionCommand?.call(
          layerId: p['layerId'] as String?,
          trackId: p['trackId'] as String?,
          shotId: p['shotId'] as String?,
          selectCamera: p['selectCamera'] as bool?,
        );
        return _ApplyOutcome.readOnly('تم تحديث التحديد.');

      default:
        return _ApplyOutcome.error(
          'unknown_command',
          'الأمر غير معروف: $type',
        );
    }
  }

  ParadoxProject _replaceLayer(ParadoxProject project, ImageLayer updated) {
    return project.copyWith(
      layers: [
        for (final l in project.layers) l.id == updated.id ? updated : l,
      ],
    );
  }

  ParadoxProject _replaceAudioTrack(ParadoxProject project, AudioTrack updated) {
    return project.copyWith(
      audioTracks: [
        for (final t in project.audioTracks) t.id == updated.id ? updated : t,
      ],
    );
  }

  ParadoxProject _replaceShot(ParadoxProject project, ShotClip updated) {
    return project.copyWith(
      shots: [
        for (final s in project.shots) s.id == updated.id ? updated : s,
      ],
    );
  }

  ShotClip _cloneShotWithFreshIds(
    ShotClip source, {
    required String id,
    required String name,
    double? startTime,
    double? duration,
    double? trimStart,
  }) {
    final layerIdMap = <String, String>{
      for (final l in source.layers) l.id: _nextId('layer'),
    };
    final clonedLayers = [
      for (final l in source.layers)
        l.copyWith(
          id: layerIdMap[l.id]!,
          parentId: l.parentId != null ? layerIdMap[l.parentId!] : null,
        ),
    ];
    final clonedAudio = [
      for (final t in source.audioTracks)
        t.copyWith(
          id: _nextId('audio_track'),
          clips: [
            for (final c in t.clips) c.copyWith(id: _nextId('clip')),
          ],
        ),
    ];
    return source.copyWith(
      id: id,
      name: name,
      startTime: startTime,
      duration: duration,
      trimStart: trimStart,
      layers: clonedLayers,
      audioTracks: clonedAudio,
    );
  }

  ImageLayer _shiftLayerTime(ImageLayer layer, double delta) {
    if (delta.abs() < 1e-6) return layer;
    final shiftedStart = math.max(0.0, layer.startTime + delta);
    final shiftedEnd = math.max(shiftedStart + 0.25, layer.endTime + delta);
    final nextTracks = <AnimProperty, List<ScalarKeyframe>>{
      for (final entry in layer.tracks.entries)
        entry.key: [
          for (final kf in entry.value)
            kf.copyWith(time: math.max(0.0, kf.time + delta)),
        ],
    };
    final nextPath = [
      for (final n in layer.motionPath)
        n.copyWith(time: math.max(0.0, n.time + delta)),
    ];
    return layer.copyWith(
      startTime: shiftedStart,
      endTime: shiftedEnd,
      tracks: nextTracks,
      motionPath: nextPath,
    );
  }

  Camera25D _shiftCameraTime(Camera25D camera, double delta) {
    if (delta.abs() < 1e-6 || camera.tracks.isEmpty) return camera;
    final nextTracks = <CameraProperty, List<ScalarKeyframe>>{
      for (final entry in camera.tracks.entries)
        entry.key: [
          for (final kf in entry.value)
            kf.copyWith(time: math.max(0.0, kf.time + delta)),
        ],
    };
    return camera.copyWith(tracks: nextTracks);
  }

  CubicBezierEasing? _parseEasing(dynamic raw) {
    if (raw == null) return null;
    if (raw is String) return CubicBezierEasing.fromPreset(raw);
    if (raw is Map<String, dynamic>) return CubicBezierEasing.fromJson(raw);
    return null;
  }
}

class _ApplyOutcome {
  const _ApplyOutcome._({
    required this.ok,
    required this.mutated,
    required this.message,
    this.nextProject,
    this.data = const {},
    this.errorCode,
    this.enterShotId,
    this.exitToMaster = false,
  });

  final bool ok;
  final bool mutated;
  final String message;
  final ParadoxProject? nextProject;
  final Map<String, dynamic> data;
  final String? errorCode;
  final String? enterShotId;
  final bool exitToMaster;

  factory _ApplyOutcome.mutated(
    ParadoxProject next,
    String message, {
    Map<String, dynamic> data = const {},
  }) =>
      _ApplyOutcome._(
        ok: true,
        mutated: true,
        message: message,
        nextProject: next,
        data: data,
      );

  factory _ApplyOutcome.readOnly(
    String message, {
    Map<String, dynamic> data = const {},
    String? enterShotId,
    bool exitToMaster = false,
  }) =>
      _ApplyOutcome._(
        ok: true,
        mutated: false,
        message: message,
        data: data,
        enterShotId: enterShotId,
        exitToMaster: exitToMaster,
      );

  factory _ApplyOutcome.error(String code, String message) => _ApplyOutcome._(
        ok: false,
        mutated: false,
        message: message,
        errorCode: code,
      );
}
