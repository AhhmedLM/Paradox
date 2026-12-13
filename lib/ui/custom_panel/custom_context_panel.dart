import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../state/studio_controller.dart';
import 'ai_console_panel.dart';
import 'curve_editor_widget.dart';
import 'properties_inspector.dart';
import 'stylus_settings_panel.dart';

/// Region 3 (Bottom-Left under Media Browser): Contextual «مخصص» area hosting
/// Properties, Smooth Curves, AI Automation Console, and Stylus Ergonomics.
class CustomContextPanel extends StatelessWidget {
  const CustomContextPanel({
    super.key,
    required this.controller,
  });

  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final tab = controller.customTab;

    return Container(
      color: ParadoxColors.bgSurface,
      child: Column(
        children: [
          // Header with contextual tab pills
          Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: const BoxDecoration(
              color: ParadoxColors.bgElevated,
              border: Border(
                bottom: BorderSide(color: ParadoxColors.borderSubtle),
              ),
            ),
            child: Row(
              children: [
                const Text(
                  'مخصص',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: ParadoxColors.textSecondary,
                    letterSpacing: 0,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Row(
                    children: [
                      _tabChip(
                        CustomPanelTab.properties,
                        Icons.tune_rounded,
                        ParadoxColors.accentBlue,
                      ),
                      const SizedBox(width: 3),
                      _tabChip(
                        CustomPanelTab.curves,
                        Icons.show_chart_rounded,
                        ParadoxColors.accentCyan,
                      ),
                      const SizedBox(width: 3),
                      _tabChip(
                        CustomPanelTab.ai,
                        Icons.auto_awesome_rounded,
                        ParadoxColors.accentPurple,
                      ),
                      const SizedBox(width: 3),
                      _tabChip(
                        CustomPanelTab.stylus,
                        Icons.draw_rounded,
                        ParadoxColors.accentEmerald,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Active contextual content
          Expanded(
            child: switch (tab) {
              CustomPanelTab.properties =>
                PropertiesInspector(controller: controller),
              CustomPanelTab.curves =>
                CurveEditorWidget(controller: controller),
              CustomPanelTab.ai => AiConsolePanel(controller: controller),
              CustomPanelTab.stylus =>
                StylusSettingsPanel(stylus: controller.stylus),
            },
          ),
        ],
      ),
    );
  }

  Widget _tabChip(CustomPanelTab target, IconData icon, Color accent) {
    final active = controller.customTab == target;
    return Expanded(
      child: InkWell(
        onTap: () => controller.setCustomTab(target),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: active
                ? accent.withValues(alpha: 0.20)
                : ParadoxColors.bgDeep.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: active ? accent : ParadoxColors.borderSubtle,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 12,
                color: active ? accent : ParadoxColors.textMuted,
              ),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  target.labelAr,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active
                        ? ParadoxColors.textPrimary
                        : ParadoxColors.textSecondary,
                    letterSpacing: 0,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
