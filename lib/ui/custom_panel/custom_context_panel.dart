import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../state/studio_controller.dart';
import 'ai_console_panel.dart';
import 'curve_editor_widget.dart';
import 'properties_inspector.dart';
import 'stylus_settings_panel.dart';

/// Region 3 (Bottom-Left under Media Browser): Calm monochrome «مخصص»
/// contextual panel hosting Properties, Smooth Curves, AI Console, and Stylus.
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
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: ParadoxColors.textMuted,
                    letterSpacing: 0,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    height: 26,
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: ParadoxColors.bgDeep,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: ParadoxColors.borderSubtle),
                    ),
                    child: Row(
                      children: [
                        _tabPill(CustomPanelTab.properties),
                        _tabPill(CustomPanelTab.curves),
                        _tabPill(CustomPanelTab.ai),
                        _tabPill(CustomPanelTab.stylus),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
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

  Widget _tabPill(CustomPanelTab target) {
    final active = controller.customTab == target;
    return Expanded(
      child: GestureDetector(
        onTap: () => controller.setCustomTab(target),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? ParadoxColors.bgHover : Colors.transparent,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            target.labelAr,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: active
                  ? ParadoxColors.textPrimary
                  : ParadoxColors.textSecondary,
              letterSpacing: 0,
            ),
          ),
        ),
      ),
    );
  }
}
