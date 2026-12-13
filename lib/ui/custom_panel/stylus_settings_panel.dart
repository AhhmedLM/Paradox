import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../state/stylus_controller.dart';

/// Android Tablet & S-Pen Ergonomics settings panel inside Region 3 («مخصص»).
class StylusSettingsPanel extends StatelessWidget {
  const StylusSettingsPanel({
    super.key,
    required this.stylus,
  });

  final StylusController stylus;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        // Palm Rejection mode card
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: ParadoxColors.bgDeep,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: ParadoxColors.accentEmerald.withValues(alpha: 0.4),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.pan_tool_alt_rounded,
                    size: 14,
                    color: ParadoxColors.accentEmerald,
                  ),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'عزل راحة اليد (Palm Rejection)',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                  if (stylus.palmRejectedCount > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: ParadoxColors.accentEmerald.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        'عُزل ${stylus.palmRejectedCount}',
                        style: const TextStyle(
                          fontSize: 9.5,
                          color: ParadoxColors.accentEmerald,
                          letterSpacing: 0,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  for (final mode in PalmRejectionMode.values)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: InkWell(
                          onTap: () => stylus.setPalmRejectionMode(mode),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: stylus.palmRejectionMode == mode
                                  ? ParadoxColors.accentEmerald
                                      .withValues(alpha: 0.22)
                                  : ParadoxColors.bgElevated,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: stylus.palmRejectionMode == mode
                                    ? ParadoxColors.accentEmerald
                                    : ParadoxColors.borderSubtle,
                              ),
                            ),
                            child: Text(
                              mode.labelAr,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: stylus.palmRejectionMode == mode
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: stylus.palmRejectionMode == mode
                                    ? ParadoxColors.textPrimary
                                    : ParadoxColors.textSecondary,
                                letterSpacing: 0,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                stylus.palmRejectionMode.descriptionAr,
                style: const TextStyle(
                  fontSize: 10,
                  color: ParadoxColors.textMuted,
                  letterSpacing: 0,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // S-Pen Side Barrel Button action
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: ParadoxColors.bgDeep,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: ParadoxColors.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'وظيفة الزر الجانبي للقلم (S-Pen)',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: ParadoxColors.textSecondary,
                  letterSpacing: 0,
                ),
              ),
              const SizedBox(height: 4),
              DropdownButtonHideUnderline(
                child: DropdownButton<StylusSideButtonAction>(
                  isExpanded: true,
                  isDense: true,
                  dropdownColor: ParadoxColors.bgElevated,
                  value: stylus.sideButtonAction,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: ParadoxColors.textPrimary,
                    letterSpacing: 0,
                  ),
                  items: [
                    for (final a in StylusSideButtonAction.values)
                      DropdownMenuItem(
                        value: a,
                        child: Text(a.labelAr),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) stylus.setSideButtonAction(v);
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // Switches for hover reticle & pressure
        _switchRow(
          label: 'مؤشر التحويم قبل اللمس (Hover)',
          value: stylus.showHoverReticle,
          onChanged: stylus.setShowHoverReticle,
        ),
        _switchRow(
          label: 'استجابة حساسية ضغط القلم',
          value: stylus.pressureAffectsStroke,
          onChanged: stylus.setPressureAffectsStroke,
        ),

        // Smoothing slider for freehand curve fitting
        const SizedBox(height: 4),
        Row(
          children: [
            const Expanded(
              child: Text(
                'تنعيم مسار القلم (Smooth Curve)',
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
              '${(stylus.pathSmoothing * 100).round()}%',
              style: const TextStyle(
                fontSize: 11,
                color: ParadoxColors.accentCyan,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        Slider(
          value: stylus.pathSmoothing,
          min: 0.0,
          max: 1.0,
          activeColor: ParadoxColors.accentCyan,
          onChanged: stylus.setPathSmoothing,
        ),

        // Live Stylus Telemetry HUD
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: ParadoxColors.bgElevated,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: ParadoxColors.borderSubtle),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _telemetryItem('الإدخال', stylus.lastDeviceKind.name),
              _telemetryItem(
                'الضغط',
                '${(stylus.lastPressure * 100).round()}%',
              ),
              _telemetryItem(
                'التحويم',
                stylus.isHovering
                    ? '${stylus.hoverStagePosition.x.round()}, ${stylus.hoverStagePosition.y.round()}'
                    : '—',
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _switchRow({
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: ParadoxColors.textPrimary,
              letterSpacing: 0,
            ),
          ),
        ),
        Transform.scale(
          scale: 0.78,
          child: Switch(value: value, onChanged: onChanged),
        ),
      ],
    );
  }

  Widget _telemetryItem(String title, String val) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 9.5,
            color: ParadoxColors.textMuted,
            letterSpacing: 0,
          ),
        ),
        Text(
          val,
          textDirection: TextDirection.ltr,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: ParadoxColors.textPrimary,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
