import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../core/engine/scene_evaluator.dart';
import '../../core/models/audio_track.dart';
import '../../core/models/camera_25d.dart';
import '../../core/models/keyframe.dart';
import '../../core/models/layer_node.dart';
import '../../core/models/shot_clip.dart';
import '../../state/studio_controller.dart';
import '../../state/stylus_controller.dart';
import '../common/numeric_scrub_field.dart';

/// Monochrome 2.5D Shot, Layer, Camera, and Audio Clip Properties Inspector inside «مخصص».
class PropertiesInspector extends StatelessWidget {
  const PropertiesInspector({
    super.key,
    required this.controller,
  });

  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    if (controller.cameraSelected) {
      return _buildCameraInspector();
    }

    if (controller.selectedAudioTrackId != null &&
        controller.selectedLayer == null) {
      return _buildAudioInspector();
    }

    final selectedShot = controller.selectedShot;
    if (!controller.isInsideShot &&
        selectedShot != null &&
        controller.selectedLayer == null) {
      return _buildShotInspector(context, selectedShot);
    }

    final layer = controller.selectedLayer;
    final eval = controller.selectedEvaluatedLayer;
    if (layer == null || eval == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'اختر لقطة أو طبقة صورة أو الكاميرا أو مقطعاً صوتياً لتعديل خصائصه',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              color: ParadoxColors.textMuted,
              letterSpacing: 0,
            ),
          ),
        ),
      );
    }

    final t = eval.localTransform;
    final scopeProj = controller.activeTimelineProject;
    final availableParents = scopeProj.layers
        .where(
          (l) =>
              l.id != layer.id &&
              !SceneEvaluator.wouldCreateHierarchyCycle(
                scopeProj,
                layer.id,
                l.id,
              ),
        )
        .toList();

    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        // Layer header + actions
        Row(
          children: [
            Expanded(
              child: Text(
                layer.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: ParadoxColors.textPrimary,
                  letterSpacing: 0,
                ),
              ),
            ),
            _smallIconBtn(
              icon: Icons.restart_alt_rounded,
              tooltip: 'إعادة ضبط التحويلات',
              onTap: controller.resetSelectedTransform,
            ),
            const SizedBox(width: 4),
            _smallIconBtn(
              icon: Icons.copy_outlined,
              tooltip: 'تكرار الطبقة',
              onTap: () => controller.dispatch('duplicate_layer', {
                'layerId': layer.id,
              }),
            ),
            const SizedBox(width: 4),
            _smallIconBtn(
              icon: Icons.delete_outline_rounded,
              tooltip: 'حذف الطبقة',
              color: ParadoxColors.accentRose,
              onTap: () => controller.dispatch('delete_layer', {
                'layerId': layer.id,
              }),
            ),
          ],
        ),
        const SizedBox(height: 8),

        // Z-Depth calm monochrome card
        Container(
          padding: const EdgeInsets.fromLTRB(9, 7, 9, 4),
          decoration: BoxDecoration(
            color: ParadoxColors.bgDeep,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: ParadoxColors.borderSubtle),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'العمق شبه ثلاثي الأبعاد (Z)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: ParadoxColors.textSecondary,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    t.z.toStringAsFixed(0),
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: ParadoxColors.textPrimary,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              Slider(
                value: t.z.clamp(-600.0, 400.0),
                min: -600.0,
                max: 400.0,
                onChangeStart: (_) => controller.captureUndoSnapshot(),
                onChanged: (v) => controller.setLayerPropertyValue(
                  layer.id,
                  AnimProperty.z,
                  v,
                  recordUndo: false,
                ),
                onChangeEnd: (_) => controller.setStatusMessage(null),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // Position X / Y
        Row(
          children: [
            Expanded(
              child: NumericScrubField(
                label: 'X',
                value: t.x,
                resetValue: 0.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                hasKeyframe: _hasKeyframeNear(layer, AnimProperty.x),
                onKeyframeTap: () => _toggleLayerKey(layer, AnimProperty.x, t.x),
                onChanged: (v) => controller.setLayerPropertyValue(
                  layer.id,
                  AnimProperty.x,
                  v,
                  recordUndo: false,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: NumericScrubField(
                label: 'Y',
                value: t.y,
                resetValue: 0.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                hasKeyframe: _hasKeyframeNear(layer, AnimProperty.y),
                onKeyframeTap: () => _toggleLayerKey(layer, AnimProperty.y, t.y),
                onChanged: (v) => controller.setLayerPropertyValue(
                  layer.id,
                  AnimProperty.y,
                  v,
                  recordUndo: false,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),

        // Scale X / Y
        Row(
          children: [
            Expanded(
              child: NumericScrubField(
                label: 'حجم X',
                value: t.scaleX,
                resetValue: 1.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: 0.05,
                max: 6.0,
                step: 0.01,
                decimals: 2,
                hasKeyframe: _hasKeyframeNear(layer, AnimProperty.scaleX),
                onKeyframeTap: () =>
                    _toggleLayerKey(layer, AnimProperty.scaleX, t.scaleX),
                onChanged: (v) => controller.setLayerPropertyValue(
                  layer.id,
                  AnimProperty.scaleX,
                  v,
                  recordUndo: false,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: NumericScrubField(
                label: 'حجم Y',
                value: t.scaleY,
                resetValue: 1.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: 0.05,
                max: 6.0,
                step: 0.01,
                decimals: 2,
                hasKeyframe: _hasKeyframeNear(layer, AnimProperty.scaleY),
                onKeyframeTap: () =>
                    _toggleLayerKey(layer, AnimProperty.scaleY, t.scaleY),
                onChanged: (v) => controller.setLayerPropertyValue(
                  layer.id,
                  AnimProperty.scaleY,
                  v,
                  recordUndo: false,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),

        // 3D Rotations X / Y
        Row(
          children: [
            Expanded(
              child: NumericScrubField(
                label: 'ميل X',
                value: t.rotXDeg,
                resetValue: 0.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: -180,
                max: 180,
                step: 0.6,
                suffix: '°',
                hasKeyframe: _hasKeyframeNear(layer, AnimProperty.rotX),
                onKeyframeTap: () =>
                    _toggleLayerKey(layer, AnimProperty.rotX, t.rotXDeg),
                onChanged: (v) => controller.setLayerPropertyValue(
                  layer.id,
                  AnimProperty.rotX,
                  v,
                  recordUndo: false,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: NumericScrubField(
                label: 'التفاف Y',
                value: t.rotYDeg,
                resetValue: 0.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: -180,
                max: 180,
                step: 0.6,
                suffix: '°',
                hasKeyframe: _hasKeyframeNear(layer, AnimProperty.rotY),
                onKeyframeTap: () =>
                    _toggleLayerKey(layer, AnimProperty.rotY, t.rotYDeg),
                onChanged: (v) => controller.setLayerPropertyValue(
                  layer.id,
                  AnimProperty.rotY,
                  v,
                  recordUndo: false,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: NumericScrubField(
                label: 'دوران Z',
                value: t.rotZDeg,
                resetValue: 0.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: -720,
                max: 720,
                step: 0.8,
                suffix: '°',
                hasKeyframe: _hasKeyframeNear(layer, AnimProperty.rotZ),
                onKeyframeTap: () =>
                    _toggleLayerKey(layer, AnimProperty.rotZ, t.rotZDeg),
                onChanged: (v) => controller.setLayerPropertyValue(
                  layer.id,
                  AnimProperty.rotZ,
                  v,
                  recordUndo: false,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: NumericScrubField(
                label: 'الشفافية',
                value: t.opacity * 100.0,
                resetValue: 100.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: 0,
                max: 100,
                step: 1.0,
                decimals: 0,
                suffix: '%',
                hasKeyframe: _hasKeyframeNear(layer, AnimProperty.opacity),
                onKeyframeTap: () =>
                    _toggleLayerKey(layer, AnimProperty.opacity, t.opacity),
                onChanged: (v) => controller.setLayerPropertyValue(
                  layer.id,
                  AnimProperty.opacity,
                  (v / 100.0).clamp(0.0, 1.0),
                  recordUndo: false,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),

        // Parent-Child Hierarchy picker
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: ParadoxColors.bgDeep,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: ParadoxColors.borderSubtle),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.account_tree_outlined,
                size: 14,
                color: ParadoxColors.textSecondary,
              ),
              const SizedBox(width: 6),
              const Text(
                'الطبقة الأب:',
                style: TextStyle(
                  fontSize: 11,
                  color: ParadoxColors.textSecondary,
                  letterSpacing: 0,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String?>(
                    isExpanded: true,
                    isDense: true,
                    dropdownColor: ParadoxColors.bgElevated,
                    value: layer.parentId,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: ParadoxColors.textPrimary,
                      letterSpacing: 0,
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('بدون (مستقلة)'),
                      ),
                      for (final p in availableParents)
                        DropdownMenuItem<String?>(
                          value: p.id,
                          child: Text(p.name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (parentId) {
                      controller.dispatch('set_layer_parent', {
                        'layerId': layer.id,
                        'parentId': parentId,
                      });
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // Motion Path quick controls
        Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: ParadoxColors.bgDeep,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: ParadoxColors.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.gesture_rounded,
                    size: 13,
                    color: ParadoxColors.textSecondary,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      layer.motionPath.isEmpty
                          ? 'مسار الحركة (غير محدد)'
                          : 'مسار منحني (${layer.motionPath.length} نقاط)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: ParadoxColors.textPrimary,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                  if (layer.motionPath.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => controller.dispatch('clear_motion_path', {
                        'layerId': layer.id,
                      }),
                      child: const Text(
                        'مسح',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: ParadoxColors.accentRose,
                          letterSpacing: 0,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                onPressed: () =>
                    controller.stylus.setTool(StylusTool.drawPath),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                ),
                icon: const Icon(Icons.draw_outlined, size: 14),
                label: const Text(
                  'ارسم المسار بالقلم',
                  style: TextStyle(fontSize: 11, letterSpacing: 0),
                ),
              ),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'توجيه الطبقة مع اتجاه المنحنى',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: ParadoxColors.textSecondary,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                  Transform.scale(
                    scale: 0.76,
                    child: Switch(
                      value: layer.orientToPath,
                      onChanged: (v) => controller.dispatch('update_layer', {
                        'layerId': layer.id,
                        'orientToPath': v,
                      }),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showRenameShotDialog(BuildContext context, ShotClip shot) async {
    final ctrl = TextEditingController(text: shot.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تسمية اللقطة', style: TextStyle(fontSize: 14)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'اسم اللقطة'),
          onSubmitted: (_) => Navigator.of(ctx).pop(true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    final trimmed = ctrl.text.trim();
    ctrl.dispose();
    if (ok == true && trimmed.isNotEmpty) {
      controller.dispatch('update_shot', {
        'shotId': shot.id,
        'name': trimmed,
      });
    }
  }

  Widget _buildShotInspector(BuildContext context, ShotClip shot) {
    final accent = Color(shot.accentColorValue);
    final canSplit = !shot.locked &&
        controller.currentTime >= shot.startTime + 0.25 &&
        controller.currentTime <= shot.endTime - 0.25;

    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        Row(
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                shot.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: ParadoxColors.textPrimary,
                  letterSpacing: 0,
                ),
              ),
            ),
            _smallIconBtn(
              icon: Icons.edit_outlined,
              tooltip: 'تسمية اللقطة',
              onTap: () => _showRenameShotDialog(context, shot),
            ),
            const SizedBox(width: 4),
            _smallIconBtn(
              icon: Icons.copy_outlined,
              tooltip: 'تكرار اللقطة',
              onTap: () => controller.duplicateShot(shot.id),
            ),
            const SizedBox(width: 4),
            _smallIconBtn(
              icon: Icons.delete_outline_rounded,
              tooltip: 'حذف اللقطة',
              color: ParadoxColors.accentRose,
              onTap: () => controller.dispatch('delete_shot', {
                'shotId': shot.id,
              }),
            ),
          ],
        ),
        const SizedBox(height: 8),

        // Primary CTA: open nested Shot timeline
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () => controller.enterShot(shot.id),
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 9),
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text(
              'فتح التايم لاين الداخلي للقطة',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 8),

        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: ParadoxColors.bgDeep,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: ParadoxColors.borderSubtle),
          ),
          child: Text(
            '${shot.layers.length} طبقات • ${shot.audioTracks.length} مسار صوتي • المحتوى ${shot.internalDuration.toStringAsFixed(1)}ث',
            style: const TextStyle(
              fontSize: 10.5,
              color: ParadoxColors.textSecondary,
            ),
          ),
        ),
        const SizedBox(height: 8),

        Row(
          children: [
            Expanded(
              child: NumericScrubField(
                label: 'البداية',
                value: shot.startTime,
                resetValue: 0.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: 0,
                max: 86400,
                step: 0.05,
                decimals: 2,
                suffix: 'ث',
                onChanged: (v) => controller.dispatch(
                  'update_shot',
                  {'shotId': shot.id, 'startTime': v},
                  recordUndo: false,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: NumericScrubField(
                label: 'المدة',
                value: shot.duration,
                resetValue: 4.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: 0.25,
                max: 86400,
                step: 0.05,
                decimals: 2,
                suffix: 'ث',
                onChanged: (v) => controller.dispatch(
                  'update_shot',
                  {'shotId': shot.id, 'duration': v},
                  recordUndo: false,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        NumericScrubField(
          label: 'إزاحة داخلية (Trim)',
          value: shot.trimStart,
          resetValue: 0.0,
          onScrubStart: controller.captureUndoSnapshot,
          onScrubEnd: () => controller.setStatusMessage(null),
          min: 0,
          max: 86400,
          step: 0.05,
          decimals: 2,
          suffix: 'ث',
          onChanged: (v) => controller.dispatch(
            'update_shot',
            {'shotId': shot.id, 'trimStart': v},
            recordUndo: false,
          ),
        ),
        const SizedBox(height: 8),

        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ActionChip(
              avatar: const Icon(Icons.fit_screen_outlined, size: 14),
              label: const Text('مطابقة المدة', style: TextStyle(fontSize: 10.5)),
              onPressed: () => controller.fitShotDurationToContent(shot.id),
            ),
            ActionChip(
              avatar: const Icon(Icons.call_split_rounded, size: 14),
              label: const Text('تقسيم عند المؤشر', style: TextStyle(fontSize: 10.5)),
              onPressed: canSplit
                  ? () => controller.splitShotAtPlayhead(shot.id)
                  : null,
            ),
            ActionChip(
              avatar: Icon(
                shot.visible
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 14,
              ),
              label: Text(
                shot.visible ? 'ظاهرة' : 'مخفية',
                style: const TextStyle(fontSize: 10.5),
              ),
              onPressed: () => controller.dispatch('update_shot', {
                'shotId': shot.id,
                'visible': !shot.visible,
              }),
            ),
            ActionChip(
              avatar: Icon(
                shot.locked ? Icons.lock_outline_rounded : Icons.lock_open_rounded,
                size: 14,
              ),
              label: Text(
                shot.locked ? 'مقفلة' : 'مفتوحة',
                style: const TextStyle(fontSize: 10.5),
              ),
              onPressed: () => controller.dispatch('update_shot', {
                'shotId': shot.id,
                'locked': !shot.locked,
              }),
            ),
          ],
        ),
        const SizedBox(height: 10),

        const Text(
          'لون تمييز اللقطة',
          style: TextStyle(
            fontSize: 10.5,
            color: ParadoxColors.textSecondary,
          ),
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: 8,
          children: [
            for (final c in ShotClip.paletteColors)
              InkWell(
                onTap: () => controller.dispatch('update_shot', {
                  'shotId': shot.id,
                  'accentColor': c,
                }),
                borderRadius: BorderRadius.circular(99),
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: shot.accentColorValue == c
                          ? Colors.white
                          : Colors.transparent,
                      width: 2,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),

        const Text(
          'خلفية اللقطة المستقلة',
          style: TextStyle(
            fontSize: 10.5,
            color: ParadoxColors.textSecondary,
          ),
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ChoiceChip(
              label: const Text('خلفية المشروع', style: TextStyle(fontSize: 10)),
              selected: shot.backgroundColorValue == null,
              onSelected: (_) => controller.dispatch('update_shot', {
                'shotId': shot.id,
                'clearBackground': true,
              }),
            ),
            for (final preset in const [
              (color: 0xFF050507, label: 'أسود'),
              (color: 0xFF0A1124, label: 'كحلي ليلي'),
              (color: 0xFF130B20, label: 'بنفسجي عميق'),
            ])
              ChoiceChip(
                label: Text(preset.label, style: const TextStyle(fontSize: 10)),
                selected: shot.backgroundColorValue == preset.color,
                onSelected: (_) => controller.dispatch('update_shot', {
                  'shotId': shot.id,
                  'backgroundColor': preset.color,
                }),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildCameraInspector() {
    final cam = controller.evaluatedScene.camera;
    void setCam(CameraProperty prop, double val) {
      if (controller.autoKeyframe) {
        controller.dispatch(
          'set_camera_keyframe',
          {
            'property': prop.key,
            'time': controller.currentTime,
            'value': val,
          },
          recordUndo: false,
        );
      } else {
        controller.dispatch(
          'update_camera',
          {prop.key: val},
          recordUndo: false,
        );
      }
    }

    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                controller.isInsideShot
                    ? 'كاميرا اللقطة: ${controller.activeShot!.name}'
                    : 'خصائص الكاميرا 2.5D',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: ParadoxColors.textPrimary,
                  letterSpacing: 0,
                ),
              ),
            ),
            _smallIconBtn(
              icon: Icons.restart_alt_rounded,
              tooltip: 'إعادة ضبط الكاميرا',
              onTap: controller.resetSelectedTransform,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: NumericScrubField(
                label: 'X',
                value: cam.x,
                resetValue: 0.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                onChanged: (v) => setCam(CameraProperty.x, v),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: NumericScrubField(
                label: 'Y',
                value: cam.y,
                resetValue: 0.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                onChanged: (v) => setCam(CameraProperty.y, v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: NumericScrubField(
                label: 'اقتراب Z',
                value: cam.z,
                resetValue: 0.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: -500,
                max: 500,
                onChanged: (v) => setCam(CameraProperty.z, v),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: NumericScrubField(
                label: 'تكبير',
                value: cam.zoom,
                resetValue: 1.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: 0.3,
                max: 3.5,
                step: 0.02,
                decimals: 2,
                onChanged: (v) => setCam(CameraProperty.zoom, v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        NumericScrubField(
          label: 'البعد البؤري (المنظور)',
          value: cam.focalLength,
          resetValue: 900.0,
          onScrubStart: controller.captureUndoSnapshot,
          onScrubEnd: () => controller.setStatusMessage(null),
          min: 350,
          max: 2400,
          step: 8,
          decimals: 0,
          onChanged: (v) => setCam(CameraProperty.focalLength, v),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: NumericScrubField(
                label: 'إمالة X',
                value: cam.rotXDeg,
                resetValue: 0.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: -35,
                max: 35,
                step: 0.25,
                suffix: '°',
                onChanged: (v) => setCam(CameraProperty.rotX, v),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: NumericScrubField(
                label: 'التفاف Y',
                value: cam.rotYDeg,
                resetValue: 0.0,
                onScrubStart: controller.captureUndoSnapshot,
                onScrubEnd: () => controller.setStatusMessage(null),
                min: -35,
                max: 35,
                step: 0.25,
                suffix: '°',
                onChanged: (v) => setCam(CameraProperty.rotY, v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => controller.dispatch('apply_parallax_preset', const {}),
          icon: const Icon(Icons.auto_fix_high_outlined, size: 15),
          label: const Text(
            'توليد حركة بارالاكس سينمائية',
            style: TextStyle(fontSize: 11, letterSpacing: 0),
          ),
        ),
      ],
    );
  }

  Widget _buildAudioInspector() {
    final trackId = controller.selectedAudioTrackId;
    final AudioTrack? track = trackId == null
        ? null
        : controller.activeTimelineProject.findAudioTrack(trackId);
    if (track == null) return const SizedBox.shrink();

    AudioClip? selectedClip;
    for (final c in track.clips) {
      if (c.id == controller.selectedAudioClipId) {
        selectedClip = c;
        break;
      }
    }

    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                track.name,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                ),
              ),
            ),
            _smallIconBtn(
              icon: Icons.delete_outline_rounded,
              tooltip: 'حذف المسار الصوتي',
              color: ParadoxColors.accentRose,
              onTap: () => controller.dispatch('delete_audio_track', {
                'trackId': track.id,
              }),
            ),
          ],
        ),
        const SizedBox(height: 8),
        NumericScrubField(
          label: 'مستوى الصوت',
          value: track.volume * 100,
          resetValue: 100.0,
          onScrubStart: controller.captureUndoSnapshot,
          onScrubEnd: () => controller.setStatusMessage(null),
          min: 0,
          max: 150,
          step: 1,
          decimals: 0,
          suffix: '%',
          onChanged: (v) => controller.dispatch(
            'update_audio_track',
            {'trackId': track.id, 'volume': v / 100.0},
            recordUndo: false,
          ),
        ),
        if (selectedClip != null) ...[
          const SizedBox(height: 10),
          Text(
            'المقطع: ${selectedClip.name}',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: ParadoxColors.textSecondary,
              letterSpacing: 0,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: NumericScrubField(
                  label: 'البداية',
                  value: selectedClip.startTime,
                  resetValue: 0.0,
                  onScrubStart: controller.captureUndoSnapshot,
                  onScrubEnd: () => controller.setStatusMessage(null),
                  min: 0,
                  max: 86400,
                  step: 0.05,
                  decimals: 2,
                  suffix: 'ث',
                  onChanged: (v) => controller.dispatch(
                    'update_audio_clip',
                    {
                      'trackId': track.id,
                      'clipId': selectedClip!.id,
                      'startTime': v,
                    },
                    recordUndo: false,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: NumericScrubField(
                  label: 'المدة',
                  value: selectedClip.duration,
                  onScrubStart: controller.captureUndoSnapshot,
                  onScrubEnd: () => controller.setStatusMessage(null),
                  min: 0.2,
                  max: 86400,
                  step: 0.05,
                  decimals: 2,
                  suffix: 'ث',
                  onChanged: (v) => controller.dispatch(
                    'update_audio_clip',
                    {
                      'trackId': track.id,
                      'clipId': selectedClip!.id,
                      'duration': v,
                    },
                    recordUndo: false,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: NumericScrubField(
                  label: 'تلاشي دخول',
                  value: selectedClip.fadeIn,
                  resetValue: 0.0,
                  onScrubStart: controller.captureUndoSnapshot,
                  onScrubEnd: () => controller.setStatusMessage(null),
                  min: 0,
                  max: 4,
                  step: 0.05,
                  decimals: 2,
                  suffix: 'ث',
                  onChanged: (v) => controller.dispatch(
                    'update_audio_clip',
                    {
                      'trackId': track.id,
                      'clipId': selectedClip!.id,
                      'fadeIn': v,
                    },
                    recordUndo: false,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: NumericScrubField(
                  label: 'تلاشي خروج',
                  value: selectedClip.fadeOut,
                  resetValue: 0.0,
                  onScrubStart: controller.captureUndoSnapshot,
                  onScrubEnd: () => controller.setStatusMessage(null),
                  min: 0,
                  max: 4,
                  step: 0.05,
                  decimals: 2,
                  suffix: 'ث',
                  onChanged: (v) => controller.dispatch(
                    'update_audio_clip',
                    {
                      'trackId': track.id,
                      'clipId': selectedClip!.id,
                      'fadeOut': v,
                    },
                    recordUndo: false,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => controller.dispatch('delete_audio_clip', {
              'trackId': track.id,
              'clipId': selectedClip!.id,
            }),
            style: OutlinedButton.styleFrom(
              foregroundColor: ParadoxColors.accentRose,
              side: BorderSide(
                color: ParadoxColors.accentRose.withValues(alpha: 0.45),
              ),
            ),
            icon: const Icon(Icons.delete_outline_rounded, size: 14),
            label: const Text(
              'حذف المقطع الصوتي',
              style: TextStyle(fontSize: 11, letterSpacing: 0),
            ),
          ),
        ],
      ],
    );
  }

  bool _hasKeyframeNear(ImageLayer layer, AnimProperty prop) {
    final list = layer.tracks[prop];
    if (list == null) return false;
    return list.any((k) => (k.time - controller.currentTime).abs() < 0.04);
  }

  void _toggleLayerKey(ImageLayer layer, AnimProperty prop, double value) {
    if (_hasKeyframeNear(layer, prop)) {
      controller.dispatch('delete_keyframe', {
        'layerId': layer.id,
        'property': prop.key,
        'time': controller.currentTime,
      });
    } else {
      controller.dispatch('set_keyframe', {
        'layerId': layer.id,
        'property': prop.key,
        'time': controller.currentTime,
        'value': value,
      });
    }
  }

  Widget _smallIconBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color color = ParadoxColors.textSecondary,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: ParadoxColors.bgInteractive,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(icon, size: 14, color: color),
        ),
      ),
    );
  }
}
