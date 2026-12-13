import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';

/// Stylus-friendly numeric scrub field: drag horizontally with S-Pen or finger
/// to scrub values smoothly, or tap to enter an exact number.
class NumericScrubField extends StatefulWidget {
  const NumericScrubField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.min = -4000.0,
    this.max = 4000.0,
    this.step = 1.0,
    this.decimals = 1,
    this.suffix = '',
    this.accentColor = ParadoxColors.accentBlue,
    this.onKeyframeTap,
    this.hasKeyframe = false,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final double min;
  final double max;
  final double step;
  final int decimals;
  final String suffix;
  final Color accentColor;
  final VoidCallback? onKeyframeTap;
  final bool hasKeyframe;

  @override
  State<NumericScrubField> createState() => _NumericScrubFieldState();
}

class _NumericScrubFieldState extends State<NumericScrubField> {
  bool _scrubbing = false;

  Future<void> _openExactDialog() async {
    final controller = TextEditingController(
      text: widget.value.toStringAsFixed(widget.decimals),
    );
    final result = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ParadoxColors.bgElevated,
        title: Text(
          widget.label,
          style: const TextStyle(fontSize: 14, color: ParadoxColors.textPrimary),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(
            signed: true,
            decimal: true,
          ),
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            suffixText: widget.suffix,
          ),
          onSubmitted: (raw) {
            final parsed = double.tryParse(raw.trim());
            Navigator.of(ctx).pop(parsed);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = double.tryParse(controller.text.trim());
              Navigator.of(ctx).pop(parsed);
            },
            child: const Text('تطبيق'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result != null) {
      widget.onChanged(result.clamp(widget.min, widget.max));
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _openExactDialog,
      onHorizontalDragStart: (_) => setState(() => _scrubbing = true),
      onHorizontalDragUpdate: (details) {
        // Note: horizontal drag right increases value intuitively
        final next = (widget.value + details.delta.dx * widget.step)
            .clamp(widget.min, widget.max);
        widget.onChanged(next);
      },
      onHorizontalDragEnd: (_) => setState(() => _scrubbing = false),
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: _scrubbing
              ? widget.accentColor.withValues(alpha: 0.16)
              : ParadoxColors.bgDeep,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: _scrubbing ? widget.accentColor : ParadoxColors.borderSubtle,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 3,
              height: 14,
              decoration: BoxDecoration(
                color: widget.accentColor,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: ParadoxColors.textSecondary,
                  letterSpacing: 0,
                ),
              ),
            ),
            Text(
              '${widget.value.toStringAsFixed(widget.decimals)}${widget.suffix}',
              textDirection: TextDirection.ltr,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: ParadoxColors.textPrimary,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            if (widget.onKeyframeTap != null) ...[
              const SizedBox(width: 5),
              InkWell(
                onTap: widget.onKeyframeTap,
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    Icons.diamond_rounded,
                    size: 13,
                    color: widget.hasKeyframe
                        ? ParadoxColors.accentAmber
                        : ParadoxColors.textMuted,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
