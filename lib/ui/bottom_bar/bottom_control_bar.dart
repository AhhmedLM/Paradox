import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../state/studio_controller.dart';
import '../../state/stylus_controller.dart';

/// Region 5 (Very Bottom under Timeline): Extended quick-access control and
/// playback bar designed for Android Tablet landscape ergonomics.
class BottomControlBar extends StatelessWidget {
  const BottomControlBar({
    super.key,
    required this.controller,
  });

  final StudioController controller;

  String _formatTimecode(double sec) {
    final clamped = sec.clamp(0.0, 3599.99);
    final mins = (clamped ~/ 60).toString().padLeft(2, '0');
    final rem = clamped % 60;
    final wholeSec = rem.floor().toString().padLeft(2, '0');
    final hundredths = ((rem - rem.floor()) * 100).round().clamp(0, 99).toString().padLeft(2, '0');
    return '$mins:$wholeSec.$hundredths';
  }

  Future<void> _showExportDialog(BuildContext context) async {
    double scale = 0.5;
    int fps = controller.project.fps;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: ParadoxColors.bgElevated,
          title: const Row(
            children: [
              Icon(Icons.movie_creation_rounded, color: ParadoxColors.accentBlue),
              SizedBox(width: 8),
              Text(
                'تصدير المشهد 2.5D',
                style: TextStyle(fontSize: 15, letterSpacing: 0),
              ),
            ],
          ),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'تصدير المشهد كصورة PNG للإطار الحالي أو كسلسلة إطارات PNG مع ملفات الصوت وملف .paradox ومخطط FFmpeg الجاهز.',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: ParadoxColors.textSecondary,
                    letterSpacing: 0,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text(
                      'الدقة:',
                      style: TextStyle(fontSize: 12, letterSpacing: 0),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SegmentedButton<double>(
                        segments: const [
                          ButtonSegment(value: 0.5, label: Text('50% سريع')),
                          ButtonSegment(value: 1.0, label: Text('100% كاملة')),
                        ],
                        selected: {scale},
                        onSelectionChanged: (s) =>
                            setDialogState(() => scale = s.first),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Text(
                      'الإطارات/ث:',
                      style: TextStyle(fontSize: 12, letterSpacing: 0),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 24, label: Text('24')),
                          ButtonSegment(value: 30, label: Text('30')),
                          ButtonSegment(value: 60, label: Text('60')),
                        ],
                        selected: {fps},
                        onSelectionChanged: (s) =>
                            setDialogState(() => fps = s.first),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('إغلاق'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await controller.exportCurrentFramePng();
              },
              icon: const Icon(Icons.photo_camera_rounded, size: 15),
              label: const Text('إطار PNG واحد'),
            ),
            FilledButton.icon(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await controller.exportAnimationBundle(
                  fps: fps,
                  resolutionScale: scale,
                );
              },
              icon: const Icon(Icons.burst_mode_rounded, size: 15),
              label: const Text('تصدير حزمة PNG'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stylus = controller.stylus;
    final aiRunning = controller.aiServer.isRunning;

    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        color: ParadoxColors.bgElevated,
        border: Border(
          top: BorderSide(color: ParadoxColors.borderSubtle),
        ),
      ),
      child: Row(
        children: [
          // Brand emblem + Playback transport controls
          _brandTag(),
          const SizedBox(width: 10),
          _transportControls(),
          const SizedBox(width: 10),

          // Live Timecode & Frame HUD
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: ParadoxColors.bgDeep,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: ParadoxColors.borderSubtle),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _formatTimecode(controller.currentTime),
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ParadoxColors.textPrimary,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'F${controller.currentFrame}/${controller.project.totalFrames}',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: ParadoxColors.textMuted,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 10),
          Container(width: 1, height: 26, color: ParadoxColors.borderSubtle),
          const SizedBox(width: 10),

          // Scrollable Stylus tools + Quick actions (prevents any overflow on smaller tablets)
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _toolChip(
                    tool: StylusTool.select,
                    icon: Icons.near_me_rounded,
                    label: 'تحديد',
                  ),
                  const SizedBox(width: 4),
                  _toolChip(
                    tool: StylusTool.drawPath,
                    icon: Icons.gesture_rounded,
                    label: 'مسار قلم',
                    activeColor: ParadoxColors.accentPurple,
                  ),
                  const SizedBox(width: 4),
                  _toolChip(
                    tool: StylusTool.rotate3d,
                    icon: Icons.threed_rotation_rounded,
                    label: 'تدوير 2.5D',
                    activeColor: ParadoxColors.accentCyan,
                  ),
                  const SizedBox(width: 4),
                  _toolChip(
                    tool: StylusTool.camera,
                    icon: Icons.videocam_rounded,
                    label: 'كاميرا',
                    activeColor: ParadoxColors.accentAmber,
                  ),
                  const SizedBox(width: 10),

                  // Palm Rejection Quick Pill
                  Tooltip(
                    message: stylus.palmRejectionMode.descriptionAr,
                    child: InkWell(
                      onTap: stylus.cyclePalmRejectionMode,
                      borderRadius: BorderRadius.circular(7),
                      child: Container(
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 9),
                        decoration: BoxDecoration(
                          color: stylus.palmRejectionMode !=
                                  PalmRejectionMode.allInput
                              ? ParadoxColors.accentEmerald
                                  .withValues(alpha: 0.16)
                              : ParadoxColors.bgDeep,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            color: stylus.palmRejectionMode !=
                                    PalmRejectionMode.allInput
                                ? ParadoxColors.accentEmerald
                                : ParadoxColors.borderSubtle,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.pan_tool_alt_rounded,
                              size: 14,
                              color: stylus.palmRejectionMode !=
                                      PalmRejectionMode.allInput
                                  ? ParadoxColors.accentEmerald
                                  : ParadoxColors.textMuted,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              stylus.palmRejectionMode.labelAr,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: stylus.palmRejectionMode !=
                                        PalmRejectionMode.allInput
                                    ? ParadoxColors.accentEmerald
                                    : ParadoxColors.textSecondary,
                                letterSpacing: 0,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(width: 8),

          // Undo / Redo
          _iconButton(
            icon: Icons.undo_rounded,
            tooltip: 'تراجع',
            enabled: controller.canUndo,
            onTap: controller.undo,
          ),
          const SizedBox(width: 4),
          _iconButton(
            icon: Icons.redo_rounded,
            tooltip: 'إعادة',
            enabled: controller.canRedo,
            onTap: controller.redo,
          ),
          const SizedBox(width: 8),

          // Live AI Server badge
          InkWell(
            onTap: () => controller.setCustomTab(CustomPanelTab.ai),
            borderRadius: BorderRadius.circular(7),
            child: Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: aiRunning
                    ? ParadoxColors.accentPurple.withValues(alpha: 0.18)
                    : ParadoxColors.bgDeep,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: aiRunning
                      ? ParadoxColors.accentPurple
                      : ParadoxColors.borderSubtle,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: aiRunning
                          ? ParadoxColors.accentEmerald
                          : ParadoxColors.textMuted,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    aiRunning ? 'AI :${controller.aiServer.port}' : 'AI متوقف',
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: ParadoxColors.textPrimary,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),

          // Save & Export buttons
          _iconButton(
            icon: Icons.save_rounded,
            tooltip: 'حفظ مشروع .paradox',
            onTap: controller.saveCurrentProject,
          ),
          const SizedBox(width: 4),
          if (controller.isExporting)
            InkWell(
              onTap: controller.cancelExport,
              borderRadius: BorderRadius.circular(7),
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(
                  color: ParadoxColors.accentAmber.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: ParadoxColors.accentAmber),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: ParadoxColors.accentAmber,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${controller.exportDoneFrames}/${controller.exportTotalFrames}',
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: ParadoxColors.accentAmber,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            FilledButton.icon(
              onPressed: () => _showExportDialog(context),
              style: FilledButton.styleFrom(
                backgroundColor: ParadoxColors.accentBlue,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(7),
                ),
              ),
              icon: const Icon(Icons.ios_share_rounded, size: 14),
              label: const Text(
                'تصدير',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _brandTag() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF253563), Color(0xFF2D1E52)],
        ),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: ParadoxColors.accentBlue.withValues(alpha: 0.45),
        ),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.change_history_rounded,
            size: 14,
            color: ParadoxColors.accentCyan,
          ),
          SizedBox(width: 5),
          Text(
            'PARADOX',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: ParadoxColors.textPrimary,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }

  Widget _transportControls() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: BoxDecoration(
        color: ParadoxColors.bgDeep,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ParadoxColors.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _transportIcon(
            icon: Icons.skip_next_rounded,
            tooltip: 'العودة للبداية',
            onTap: controller.stop,
          ),
          _transportIcon(
            icon: Icons.chevron_right_rounded,
            tooltip: 'إطار سابق',
            onTap: () => controller.stepFrame(-1),
          ),
          const SizedBox(width: 2),
          InkWell(
            onTap: controller.togglePlay,
            borderRadius: BorderRadius.circular(6),
            child: Container(
              width: 34,
              height: 28,
              decoration: BoxDecoration(
                color: controller.isPlaying
                    ? ParadoxColors.accentRose
                    : ParadoxColors.accentBlue,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(
                controller.isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                size: 19,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 2),
          _transportIcon(
            icon: Icons.chevron_left_rounded,
            tooltip: 'إطار تالٍ',
            onTap: () => controller.stepFrame(1),
          ),
          _transportIcon(
            icon: Icons.repeat_rounded,
            tooltip: 'تكرار التشغيل',
            color: controller.loop
                ? ParadoxColors.accentCyan
                : ParadoxColors.textMuted,
            onTap: () => controller.setLoop(!controller.loop),
          ),
        ],
      ),
    );
  }

  Widget _transportIcon({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color color = ParadoxColors.textPrimary,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(5),
        child: SizedBox(
          width: 26,
          height: 28,
          child: Icon(icon, size: 17, color: color),
        ),
      ),
    );
  }

  Widget _toolChip({
    required StylusTool tool,
    required IconData icon,
    required String label,
    Color activeColor = ParadoxColors.accentBlue,
  }) {
    final active = controller.stylus.activeTool == tool;
    return Tooltip(
      message: tool.tooltipAr,
      child: InkWell(
        onTap: () => controller.stylus.setTool(tool),
        borderRadius: BorderRadius.circular(7),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: active
                ? activeColor.withValues(alpha: 0.22)
                : ParadoxColors.bgDeep,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: active ? activeColor : ParadoxColors.borderSubtle,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: active ? activeColor : ParadoxColors.textSecondary,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active
                      ? ParadoxColors.textPrimary
                      : ParadoxColors.textSecondary,
                  letterSpacing: 0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _iconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool enabled = true,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: ParadoxColors.bgDeep,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: ParadoxColors.borderSubtle),
          ),
          child: Icon(
            icon,
            size: 16,
            color: enabled
                ? ParadoxColors.textPrimary
                : ParadoxColors.textMuted.withValues(alpha: 0.4),
          ),
        ),
      ),
    );
  }
}
