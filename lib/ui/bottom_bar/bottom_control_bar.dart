import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../state/studio_controller.dart';
import '../../state/stylus_controller.dart';

/// Region 5 (Very Bottom under Timeline): Minimal Samsung Studio pure-black
/// playback and quick-tool bar with isolated high-FPS timecode & play button.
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
    final tenths = ((rem - rem.floor()) * 10).floor();
    return '$mins:$wholeSec.$tenths';
  }

  @override
  Widget build(BuildContext context) {
    final stylus = controller.stylus;
    final aiRunning = controller.aiServer.isRunning;
    final cloudConnected = controller.cloudBridge.isConnected;
    final anyAiActive = aiRunning || cloudConnected;

    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: ParadoxColors.bgBlack,
        border: Border(
          top: BorderSide(color: ParadoxColors.borderSubtle),
        ),
      ),
      child: Row(
        children: [
          // Transport controls (LTR-aligned to match LTR timeline)
          _transportControls(),
          const SizedBox(width: 10),

          // Isolated high-FPS timecode pill (never triggers full-screen rebuild!)
          ValueListenableBuilder<double>(
            valueListenable: controller.playheadNotifier,
            builder: (_, sec, _) {
              return Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: ParadoxColors.bgElevated,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: ParadoxColors.borderSubtle),
                ),
                child: Text(
                  '${_formatTimecode(sec)} / ${_formatTimecode(controller.effectiveDuration)}',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: ParadoxColors.textPrimary,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              );
            },
          ),

          const SizedBox(width: 12),
          Container(width: 1, height: 22, color: ParadoxColors.borderSubtle),
          const SizedBox(width: 10),

          // Scrollable Stylus tools & Palm rejection
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _toolPill(
                    tool: StylusTool.select,
                    icon: Icons.near_me_outlined,
                    label: 'تحديد',
                  ),
                  const SizedBox(width: 5),
                  _toolPill(
                    tool: StylusTool.drawPath,
                    icon: Icons.gesture_rounded,
                    label: 'مسار قلم',
                  ),
                  const SizedBox(width: 5),
                  _toolPill(
                    tool: StylusTool.rotate3d,
                    icon: Icons.threed_rotation_rounded,
                    label: 'تدوير 2.5D',
                  ),
                  const SizedBox(width: 5),
                  _toolPill(
                    tool: StylusTool.camera,
                    icon: Icons.videocam_outlined,
                    label: 'كاميرا',
                  ),
                  const SizedBox(width: 10),
                  Tooltip(
                    message: stylus.palmRejectionMode.descriptionAr,
                    child: InkWell(
                      onTap: stylus.cyclePalmRejectionMode,
                      borderRadius: BorderRadius.circular(99),
                      child: Container(
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: stylus.palmRejectionMode !=
                                  PalmRejectionMode.allInput
                              ? ParadoxColors.bgInteractive
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: ParadoxColors.borderSubtle,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.pan_tool_alt_outlined,
                              size: 14,
                              color: ParadoxColors.textSecondary,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              stylus.palmRejectionMode.labelAr,
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: ParadoxColors.textPrimary,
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

          // Samsung Studio grouped Undo / Redo pill capsule
          Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: ParadoxColors.bgElevated,
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: ParadoxColors.borderSubtle),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _capsuleIcon(
                  icon: Icons.undo_rounded,
                  tooltip: 'تراجع',
                  enabled: controller.canUndo,
                  onTap: controller.undo,
                ),
                Container(
                  width: 1,
                  height: 16,
                  color: ParadoxColors.borderSubtle,
                ),
                _capsuleIcon(
                  icon: Icons.redo_rounded,
                  tooltip: 'إعادة',
                  enabled: controller.canRedo,
                  onTap: controller.redo,
                ),
              ],
            ),
          ),

          const SizedBox(width: 8),

          // Restrained AI Server status pill
          InkWell(
            onTap: () => controller.setCustomTab(CustomPanelTab.ai),
            borderRadius: BorderRadius.circular(99),
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: ParadoxColors.bgElevated,
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: ParadoxColors.borderSubtle),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: anyAiActive
                          ? ParadoxColors.accentEmerald
                          : ParadoxColors.textMuted,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    cloudConnected
                        ? 'AI Cloud'
                        : (aiRunning ? 'AI :${controller.aiServer.port}' : 'AI'),
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                      color: ParadoxColors.textSecondary,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _transportControls() {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: ParadoxColors.bgElevated,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: ParadoxColors.borderSubtle),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _capsuleIcon(
              icon: Icons.skip_previous_rounded,
              tooltip: 'البداية',
              onTap: controller.stop,
            ),
            _capsuleIcon(
              icon: Icons.chevron_left_rounded,
              tooltip: 'إطار سابق',
              onTap: () => controller.stepFrame(-1),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: controller.isPlayingNotifier,
              builder: (_, playing, _) {
                return InkWell(
                  onTap: controller.togglePlay,
                  borderRadius: BorderRadius.circular(99),
                  child: Container(
                    width: 34,
                    height: 30,
                    decoration: BoxDecoration(
                      color: ParadoxColors.accentPrimary,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      size: 19,
                      color: ParadoxColors.bgBlack,
                    ),
                  ),
                );
              },
            ),
            _capsuleIcon(
              icon: Icons.chevron_right_rounded,
              tooltip: 'إطار تالٍ',
              onTap: () => controller.stepFrame(1),
            ),
            _capsuleIcon(
              icon: Icons.repeat_rounded,
              tooltip: 'تكرار',
              color: controller.loop
                  ? ParadoxColors.textPrimary
                  : ParadoxColors.textMuted,
              onTap: () => controller.setLoop(!controller.loop),
            ),
          ],
        ),
      ),
    );
  }

  Widget _capsuleIcon({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool enabled = true,
    Color? color,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(99),
        child: SizedBox(
          width: 32,
          height: 30,
          child: Icon(
            icon,
            size: 18,
            color: enabled
                ? (color ?? ParadoxColors.textPrimary)
                : ParadoxColors.textMuted.withValues(alpha: 0.4),
          ),
        ),
      ),
    );
  }

  Widget _toolPill({
    required StylusTool tool,
    required IconData icon,
    required String label,
  }) {
    final active = controller.stylus.activeTool == tool;
    return Tooltip(
      message: tool.tooltipAr,
      child: InkWell(
        onTap: () => controller.stylus.setTool(tool),
        borderRadius: BorderRadius.circular(99),
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: active
                ? ParadoxColors.accentPrimary
                : ParadoxColors.bgElevated,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: active
                  ? ParadoxColors.accentPrimary
                  : ParadoxColors.borderSubtle,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: active
                    ? ParadoxColors.bgBlack
                    : ParadoxColors.textSecondary,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: active
                      ? ParadoxColors.bgBlack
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
}
