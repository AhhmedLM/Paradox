import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../core/engine/scene_evaluator.dart';
import '../../core/models/audio_track.dart';
import '../../core/models/camera_25d.dart';
import '../../core/models/keyframe.dart';
import '../../core/models/layer_node.dart';
import '../../state/studio_controller.dart';
import '../../state/stylus_controller.dart';
import '../common/numeric_scrub_field.dart';

/// Monochrome 2.5D Layer, Camera, and Audio Clip Properties Inspector inside «مخصص».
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

    final layer = controller.selectedLayer;
    final eval = controller.selectedEvaluatedLayer;
    if (layer == null || eval == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'اختر طبقة صورة أو الكاميرا أو مقطعاً صوتياً لتعديل خصائصه',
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
    final availableParents = controller.project.layers
        .where(
          (l) =>
              l.id != layer.id &&
              !SceneEvaluator.wouldCreateHierarchyCycle(
                controller.project,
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
                onChanged: (v) => controller.setLayerPropertyValue(
                  layer.id,
                  AnimProperty.z,
                  v,
                  recordUndo: false,
                ),
                onChangeEnd: (v) => controller.setLayerPropertyValue(
                  layer.id,
                  AnimProperty.z,
                  v,
                ),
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
        const Text(
          'خصائص الكاميرا 2.5D',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: ParadoxColors.textPrimary,
            letterSpacing: 0,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: NumericScrubField(
                label: 'X',
                value: cam.x,
                onChanged: (v) => setCam(CameraProperty.x, v),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: NumericScrubField(
                label: 'Y',
                value: cam.y,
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
    final AudioTrack? track =
        trackId == null ? null : controller.project.findAudioTrack(trackId);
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
                  min: 0,
                  max: controller.project.duration,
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
                  min: 0.2,
                  max: controller.project.duration,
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
