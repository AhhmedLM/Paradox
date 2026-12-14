import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';

/// Calm monochrome stylus- and touch-friendly numeric scrub field.
class NumericScrubField extends StatefulWidget {
  const NumericScrubField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.onScrubStart,
    this.onScrubEnd,
    this.resetValue,
    this.min = -4000.0,
    this.max = 4000.0,
    this.step = 1.0,
    this.decimals = 1,
    this.suffix = '',
    this.accentColor = ParadoxColors.textSecondary,
    this.onKeyframeTap,
    this.hasKeyframe = false,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final VoidCallback? onScrubStart;
  final VoidCallback? onScrubEnd;
  final double? resetValue;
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
          decoration: InputDecoration(suffixText: widget.suffix),
          onSubmitted: (raw) =>
              Navigator.of(ctx).pop(double.tryParse(raw.trim())),
        ),
        actions: [
          if (widget.resetValue != null)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(widget.resetValue),
              child: const Text('إعادة ضبط'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx)
                .pop(double.tryParse(controller.text.trim())),
            child: const Text('تطبيق'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result != null) {
      widget.onScrubStart?.call();
      widget.onChanged(result.clamp(widget.min, widget.max));
      widget.onScrubEnd?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _openExactDialog,
      onDoubleTap: widget.resetValue == null
          ? null
          : () {
              widget.onScrubStart?.call();
              widget.onChanged(
                widget.resetValue!.clamp(widget.min, widget.max),
              );
              widget.onScrubEnd?.call();
            },
      onHorizontalDragStart: (_) {
        widget.onScrubStart?.call();
        setState(() => _scrubbing = true);
      },
      onHorizontalDragUpdate: (details) {
        final next = (widget.value + details.delta.dx * widget.step)
            .clamp(widget.min, widget.max);
        widget.onChanged(next);
      },
      onHorizontalDragEnd: (_) {
        setState(() => _scrubbing = false);
        widget.onScrubEnd?.call();
      },
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          color: _scrubbing ? ParadoxColors.bgInteractive : ParadoxColors.bgDeep,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: _scrubbing
                ? ParadoxColors.accentPrimary
                : ParadoxColors.borderSubtle,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: ParadoxColors.textSecondary,
                  letterSpacing: 0,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Flexible(
              fit: FlexFit.loose,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '${widget.value.toStringAsFixed(widget.decimals)}${widget.suffix}',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: ParadoxColors.textPrimary,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            if (widget.onKeyframeTap != null) ...[
              const SizedBox(width: 3),
              InkWell(
                onTap: widget.onKeyframeTap,
                borderRadius: BorderRadius.circular(5),
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Icon(
                    Icons.diamond_rounded,
                    size: 12,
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
